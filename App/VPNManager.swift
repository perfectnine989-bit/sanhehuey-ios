import Combine
import Foundation
import NetworkExtension
import UIKit

@MainActor
final class VPNManager: ObservableObject {
    /// Один экземпляр на всё приложение.
    static let shared = VPNManager()

    @Published var status: NEVPNStatus = .disconnected
    @Published var connectedDate: Date?
    @Published var errorText: String?
    @Published var mode: RouteMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "routeMode") }
    }

    @Published var linkChoice = UserDefaults.standard.string(forKey: "linkChoice105") ?? "auto" {
        didSet { UserDefaults.standard.set(linkChoice, forKey: "linkChoice105") }
    }

    let traffic = TrafficMonitor()
    @Published private(set) var routeState = ""
    @Published private var verified = false
    private var missed = 0
    private var lastRetry = Date.distantPast
    private var generation = 0

    private func checked(_ result: Int?) {
        guard status == .connected, mode != .direct else { return }
        missed = result == nil ? missed + 1 : 0
        if result != nil { verified = true }
        if missed >= 2 { verified = false }
        let retry = missed >= 2 && Date().timeIntervalSince(lastRetry) >= 18
        if retry { lastRetry = Date() }
        guard let session = manager?.connection as? NETunnelProviderSession else { return }
        let ticket = generation
        try? session.sendProviderMessage(Data((retry ? "recheck" : "health").utf8)) { [weak self] data in
            guard let data else { return }
            let value = String(decoding: data, as: UTF8.self)
            Task { @MainActor in
                guard let self, self.generation == ticket, self.status == .connected else { return }
                self.routeState = value
            }
        }
    }

    /// Стратегия для режима «Без сервера», которую сейчас пробует подбор (nil — сохранённая для текущей сети).
    var strategyOverride: DPIStrategy?
    /// Во время подбора стратегии не вибрируем и не считаем сессии на каждом перезапуске.
    var quiet = false

    var currentStrategy: DPIStrategy { strategyOverride ?? StrategyStore.load(NetworkWatcher.shared.kind) }

    /// Вход WARP, который сейчас пробует проверка (nil — сохранённый для текущей сети).
    var warpEndpointOverride: WarpEndpoint?

    private var manager: NETunnelProviderManager?
    private var cancellable: AnyCancellable?
    private var sessionStart: Date?

    init() {
        let saved = UserDefaults.standard.string(forKey: "routeMode") ?? ""
        mode = RouteMode(rawValue: saved) ?? .smart

        cancellable = NotificationCenter.default
            .publisher(for: .NEVPNStatusDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let conn = note.object as? NEVPNConnection else { return }
                self.apply(conn.status, conn.connectedDate, silent: false)
            }

        traffic.onCheck = { [weak self] value in self?.checked(value) }
        Task { await refresh() }
    }

    var isOn: Bool { status == .connected || status == .connecting || status == .reasserting }

    var routeSummary: String {
        switch routeState {
        case "": return "Жду ответ туннеля"
        case "checking": return "Проверка маршрутов"
        case "unavailable": return "Нет ответа от узлов"
        default:
            let label = routeState.hasPrefix("cdn-") ? "CDN" : (routeState.hasPrefix("fi-") ? "FI" : "Reality")
            return label + (verified ? " · связь есть" : " · узел отвечает, проверяю интернет")
        }
    }

    var statusText: String {
        switch status {
        case .connected:
            if mode == .direct { return "Обход включён" }
            if verified && routeState != "unavailable" { return "Защищено" }
            if routeState == "unavailable" { return "Нет связи · повтор" }
            return missed >= 2 ? "Проверяю сеть…" : "Проверяю связь…"
        case .connecting, .reasserting: return "Подключение…"
        case .disconnecting: return "Отключение…"
        default: return "Не подключено"
        }
    }

    private func apply(_ newStatus: NEVPNStatus, _ date: Date?, silent: Bool) {
        let previous = status
        if previous != newStatus {
            generation += 1
            verified = false
            missed = 0
            routeState = ""
            lastRetry = .distantPast
        }
        status = newStatus
        connectedDate = date

        if newStatus == .connected, previous != .connected {
            sessionStart = date ?? Date()
            StatsStore.shared.markActiveToday()
            traffic.start()
            if !silent && !quiet {
                Haptics.connected()
            }
        }
        if newStatus != .connected, previous == .connected {
            if let start = sessionStart, !quiet {
                StatsStore.shared.finishSession(seconds: Date().timeIntervalSince(start))
            }
            sessionStart = nil
            traffic.stop()
            if !quiet { Haptics.disconnected() }
        }
    }

    /// Находим bundle id расширения прямо внутри приложения (на случай, если подпись переименует ID).
    private func extensionBundleID() -> String {
        // Находим расширение сетевого туннеля по типу.
        if let url = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            for appex in items where appex.pathExtension == "appex" {
                guard let bundle = Bundle(url: appex),
                      let info = bundle.infoDictionary?["NSExtension"] as? [String: Any],
                      let point = info["NSExtensionPointIdentifier"] as? String,
                      point == "com.apple.networkextension.packet-tunnel",
                      let id = bundle.bundleIdentifier
                else { continue }
                return id
            }
        }
        return (Bundle.main.bundleIdentifier ?? "") + ".tunnel"
    }

    private func refresh() async {
        do {
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            manager = all.first
            if let conn = manager?.connection {
                apply(conn.status, conn.connectedDate, silent: true)
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func prepare() async throws -> NETunnelProviderManager {
        let m = manager ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = extensionBundleID()
        proto.serverAddress = "SanHeHuey"
        var settings: [String: Any] = [
            "mode": mode.rawValue,
            "strategy": currentStrategy.rawValue,
            "bdargs": StrategyStore.customArgs,
            "linkChoice": linkChoice
        ]
        // WARP касается только режима «Без сервера»
        if mode == .direct, WarpStore.enabled, let account = WarpStore.account {
            let endpoint = warpEndpointOverride ?? WarpStore.endpoint(NetworkWatcher.shared.kind)
            settings["warp"] = account.json
            settings["warpep"] = endpoint.id
        }
        proto.providerConfiguration = settings
        m.protocolConfiguration = proto
        m.localizedDescription = "SanHeHuey"
        m.isEnabled = true
        try await m.saveToPreferences()
        try await m.loadFromPreferences()
        manager = m
        return m
    }

    func toggle() {
        Haptics.press()
        errorText = nil
        if isOn {
            manager?.connection.stopVPNTunnel()
        } else {
            Task {
                do {
                    let m = try await prepare()
                    try m.connection.startVPNTunnel()
                } catch {
                    errorText = error.localizedDescription
                }
            }
        }
    }

    /// Перезапускает туннель с текущими настройками и ждёт, пока он поднимется.
    func restartAndWait() async -> Bool {
        errorText = nil
        if isOn || status == .disconnecting {
            manager?.connection.stopVPNTunnel()
            for _ in 0..<40 {
                if status == .disconnected || status == .invalid { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        do {
            let m = try await prepare()
            try m.connection.startVPNTunnel()
        } catch {
            errorText = error.localizedDescription
            return false
        }
        for _ in 0..<100 {
            if status == .connected { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return status == .connected
    }

    func setMode(_ newMode: RouteMode) {
        guard newMode != mode else { return }
        mode = newMode
        if isOn {
            // Перезапускаем туннель, чтобы применились новые правила.
            manager?.connection.stopVPNTunnel()
            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                do {
                    let m = try await prepare()
                    try m.connection.startVPNTunnel()
                } catch {
                    errorText = error.localizedDescription
                }
            }
        }
    }
}

