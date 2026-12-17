import SwiftUI
import UIKit

enum LoginState: Equatable {
    case idle
    case waiting
    case failed(String)
}

/// Аккаунт с сайта: вход через Telegram, баланс, аватарка и статус Telegram, уровень семьи.
@MainActor
final class SiteSession: ObservableObject {
    @Published var user: [String: Any] = [:]
    @Published var balance: Double = 0
    @Published var avatar: UIImage?
    @Published var login: LoginState = .idle
    @Published var loaded = false

    private var loginToken: String?
    private var pollTask: Task<Void, Never>?
    private let api = SiteAPI.shared

    var isLoggedIn: Bool { jBool(user["exists"]) }
    var telegramLinked: Bool { jBool(user["telegram_linked"]) || jStr(user["auth_source"]) == "telegram" }
    var tgUsername: String { jStr(user["tg_username"]).replacingOccurrences(of: "@", with: "") }

    var displayName: String {
        let name = jStr(user["client_name"])
        if !name.isEmpty { return name }
        if !tgUsername.isEmpty { return "@" + tgUsername }
        return "Гость"
    }

    var dailyCaseLast: Date? { Self.parseDate(jStr(user["daily_case_last"])) }

    static func parseDate(_ s: String) -> Date? {
        if s.isEmpty { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"] {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = format
            if let d = df.date(from: s) { return d }
        }
        return nil
    }

    // MARK: загрузка данных

    @Published var checking = false
    @Published var sessionNote: String?
    @Published var issue: String?
    @Published var savedName: String?
    private var revision = 0
    private var snapshot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("account-preview-v1")
    }
    private struct Preview: Codable {
        let name: String
        let image: Data?
        let date: Date
    }

    init() {
        guard let data = try? Data(contentsOf: snapshot),
              let preview = try? JSONDecoder().decode(Preview.self, from: data),
              Date().timeIntervalSince(preview.date) < 86400 else { return }
        savedName = preview.name
        avatar = preview.image.flatMap { UIImage(data: $0) }
    }

    private func forget() {
        try? FileManager.default.removeItem(at: snapshot)
        savedName = nil
        avatar = nil
        balance = 0
        user = [:]
    }

    private func failure(_ stage: String, _ error: Error) -> String {
        if let apiError = error as? APIError { return stage + " · " + apiError.message }
        let e = error as NSError
        if error is CancellationError || (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) {
            return stage + " · запрос отменён (−999)"
        }
        return stage + " · " + e.domain + " " + String(e.code)
    }

    // The session owns this task: cancelling a SwiftUI .task must not cancel the HTTP request.
    private var activeLoad: Task<Void, Never>?
    private var pendingNetworkRefresh = false

    private func invalidateLoad() {
        revision += 1
        activeLoad?.cancel()
        activeLoad = nil
        checking = false
        pendingNetworkRefresh = false
    }

    func refresh(networkChanged: Bool = false) async {
        if let running = activeLoad {
            if networkChanged { pendingNetworkRefresh = true }
            await running.value
            return
        }
        revision += 1
        let ticket = revision
        checking = true
        let job = Task { @MainActor in
            defer {
                if self.revision == ticket {
                    self.activeLoad = nil
                    self.checking = false
                    self.pendingNetworkRefresh = false
                }
            }
            await self.loadProfile(ticket)
            guard self.revision == ticket, !Task.isCancelled,
                  self.pendingNetworkRefresh, self.issue != nil else { return }
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard self.revision == ticket, !Task.isCancelled else { return }
            await self.loadProfile(ticket)
        }
        activeLoad = job
        await job.value
    }

    private func loadProfile(_ ticket: Int) async {
        let hadCookies = api.hasProfileCookies
        var stage = "Профиль"
        do {
            try Task.checkCancellation()
            let r = try await api.json("/api/me")
            guard ticket == revision else { return }
            loaded = true
            if r.status == 401 {
                forget()
                issue = nil
                sessionNote = "HTTP 401 · Сервер требует повторный вход"
                return
            }
            guard r.status == 200 else { throw APIError("HTTP " + String(r.status)) }
            guard r.obj["exists"] != nil else { throw APIError("неожиданный ответ") }
            if !jBool(r.obj["exists"]) {
                forget()
                issue = nil
                sessionNote = hadCookies
                    ? "HTTP 200 · Сервер вернул гостевой профиль при наличии cookies"
                    : "HTTP 200 · На устройстве нет cookies для профиля"
                return
            }
            sessionNote = nil
            let name = jStr(r.obj["client_name"])
            if (savedName ?? displayName) != (name.isEmpty ? "Пользователь" : name) ||
                (!user.isEmpty && jStr(r.obj["tg_username"]) != tgUsername) {
                avatar = nil
                balance = 0
            }
            user = r.obj
            savedName = nil
            issue = nil
            api.saveCookies()
            if !telegramLinked { avatar = nil }
            savePreview()
            async let funds = api.json("/api/balance")
            var imageIssue: String?
            if telegramLinked {
                do {
                    let (status, data) = try await api.request("/api/telegram/avatar")
                    guard ticket == revision else { return }
                    guard status == 200 else { throw APIError("HTTP " + String(status)) }
                    guard let photo = UIImage(data: data) else { throw APIError("неполное изображение") }
                    avatar = photo
                    savePreview()
                } catch { imageIssue = failure("Фото", error) }
            }
            stage = "Баланс"
            let b = try await funds
            guard ticket == revision else { return }
            guard b.status == 200 else { throw APIError("HTTP " + String(b.status)) }
            balance = jNum(b.obj["balance"])
            issue = imageIssue
        } catch {
            guard ticket == revision else { return }
            loaded = true
            sessionNote = nil
            issue = failure(stage, error)
        }
    }

    private func savePreview() {
        let preview = Preview(name: displayName, image: avatar?.jpegData(compressionQuality: 0.8), date: Date())
        try? JSONEncoder().encode(preview).write(to: snapshot, options: [.atomic, .completeFileProtection])
    }

    // MARK: вход через Telegram

    func startTelegramLogin(link: Bool = false) async {
        pollTask?.cancel()
        login = .waiting
        do {
            let d = try await api.jsonOK(link ? "/api/auth/link-request" : "/api/auth/request")
            if jStr(d["status"]) == "already_linked" {
                login = .idle
                await refresh()
                return
            }
            let token = jStr(d["token"])
            guard !token.isEmpty else { throw APIError("Сервер не выдал токен входа") }
            loginToken = token
            let botURL = jStr(d["bot_url"])
            let primary = link ? botURL : "tg://resolve?domain=SanHaHuay_Bot&start=auth_\(token)"
            openTelegram(primary, fallback: botURL)
            poll(token)
        } catch {
            login = .failed(error.localizedDescription)
        }
    }

    private func openTelegram(_ primary: String, fallback: String) {
        guard let url = URL(string: primary) else { return }
        UIApplication.shared.open(url) { ok in
            if !ok, let fb = URL(string: fallback) {
                UIApplication.shared.open(fb)
            }
        }
    }

    private func poll(_ token: String) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            for _ in 0..<120 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                guard let self else { return }
                if await self.checkToken(token) { return }
            }
            self?.login = .failed("Время ожидания вышло. Попробуй ещё раз.")
        }
    }

    private var verifying = false
    @discardableResult
    func checkToken(_ token: String) async -> Bool {
        guard !verifying, loginToken == token else { return false }
        verifying = true
        defer { verifying = false }
        guard let r = try? await api.json("/api/auth/verify/\(token)") else { return false }
        guard loginToken == token else { return false }
        switch jStr(r.obj["status"]) {
        case "ok", "linked":
            invalidateLoad()
            api.saveCookies()
            forget()
            loginToken = nil
            login = .idle
            await refresh()
            return true
        case "expired", "invalid":
            loginToken = nil
            login = .failed("Ссылка входа устарела. Попробуй ещё раз.")
            return true
        default:
            return false
        }
    }

    /// Вызывается, когда приложение снова стало активным (после возврата из Telegram).
    func resumeLoginCheck() {
        guard let token = loginToken else { return }
        Task { _ = await checkToken(token) }
    }

    func cancelLogin() {
        pollTask?.cancel()
        loginToken = nil
        login = .idle
    }

    func logout() async {
        _ = try? await api.json("/api/auth/logout", method: "POST")
        invalidateLoad()
        forget()
        issue = nil
        checking = false
        sessionNote = "Вы вышли из аккаунта"
        api.clearCookies()
        user = [:]
        balance = 0
        avatar = nil
    }
}
