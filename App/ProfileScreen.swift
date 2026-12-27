import SwiftUI

struct ProfileScreen: View {
    @EnvironmentObject var vpn: VPNManager
    @EnvironmentObject var site: SiteSession
    @ObservedObject private var stats = StatsStore.shared
    let palette: Palette

    private var relayLabel: String? {
        guard vpn.mode != .direct, vpn.routeState.hasPrefix("fi-"),
              let index = Int(vpn.routeState.dropFirst(3)), FinlandRelay.addresses.indices.contains(index) else { return nil }
        return "Финляндия №\(index + 1)"
    }

    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var sinceText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateStyle = .long
        return formatter.string(from: stats.firstLaunch)
    }

    private func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        let hours = minutes / 60
        return hours > 0 ? "\(hours) ч \(minutes % 60) м" : "\(minutes) мин"
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                identity
                if !site.loaded && !site.checking && site.issue == nil {
                    Button("Загрузить профиль") { Task { await site.refresh() } }
                        .buttonStyle(.bordered)
                        .tint(Theme.goldLight)
                    Text("Для подключения VPN профиль не требуется.")
                        .font(Theme.body(13)).foregroundColor(Theme.muted)
                }
                if site.checking {
                    ProgressView("Проверяю профиль…").font(Theme.body(13))
                } else if let issue = site.issue {
                    Text(issue + " · VPN можно включить без профиля")
                        .font(Theme.body(13)).foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                if !site.checking, let note = site.sessionNote {
                    Text(note).font(Theme.body(13)).foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                if site.isLoggedIn { accountCard }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    statTile(duration(stats.totalSeconds), "ПОД ЗАЩИТОЙ", "shield.lefthalf.filled")
                    statTile("\(stats.sessions)", "СЕССИЙ", "bolt.fill")
                    statTile(ByteCountFormatter.string(fromByteCount: Int64(stats.totalBytes), countStyle: .file), "ТРАФИК", "arrow.up.arrow.down")
                    statTile("\(stats.streak) дн", "СЕРИЯ ДНЕЙ", "flame.fill")
                }

                infoCard(title: "СОЕДИНЕНИЕ", rows: [
                    ("Протокол", vpn.mode == .direct ? "Без сервера" : ((vpn.routeState.hasPrefix("reality") || vpn.linkChoice == "reality") ? ServerEntry.reality.protocolName : (relayLabel == nil ? ServerEntry.cdn.protocolName : "VLESS · Финляндия"))),
                    ("Маскировка", vpn.mode == .direct ? "Обход DPI на телефоне" : ((vpn.routeState.hasPrefix("reality") || vpn.linkChoice == "reality") ? ServerEntry.reality.masking : (relayLabel ?? ServerEntry.cdn.masking))),
                    ("Режим", vpn.mode.title),
                    ("Статус", vpn.statusText)
                ])
                infoCard(title: "ПРИЛОЖЕНИЕ", rows: [("Версия", appVersion), ("С нами с", sinceText)])

                if site.isLoggedIn {
                    Button {
                        Task { await site.logout() }
                    } label: {
                        Text("Выйти из аккаунта")
                            .font(Theme.body(14))
                            .foregroundColor(Theme.muted)
                            .padding(.vertical, 10)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
        .refreshable { await site.refresh() }
    }

    // MARK: верхняя карточка

    private var identity: some View {
        VStack(spacing: 14) {
            Group {
                if let avatar = site.avatar {
                    Image(uiImage: avatar).resizable().scaledToFill()
                } else {
                    Image("avatar").resizable().scaledToFill()
                }
            }
            .frame(width: 108, height: 108)
            .clipShape(Circle())
            .overlay(Circle().stroke(Theme.goldGradient, lineWidth: 2.5))
            .shadow(color: palette.glow.opacity(0.55), radius: 18)

            if site.isLoggedIn {
                VStack(spacing: 6) {
                    Text(site.displayName)
                        .font(Theme.hero(28))
                        .foregroundStyle(Theme.goldGradient)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if !site.tgUsername.isEmpty {
                        Text("@" + site.tgUsername)
                            .font(Theme.body(14))
                            .foregroundColor(Theme.muted)
                    }
                }
                if !site.telegramLinked {
                    LoginButton(link: true).padding(.horizontal, 12)
                }
            } else if let saved = site.savedName {
                Text(saved).font(Theme.hero(28)).foregroundStyle(Theme.goldGradient)
                Text("Сохранённый профиль").font(Theme.body(13)).foregroundColor(Theme.muted)
                if site.issue != nil && !site.checking {
                    Button("Повторить загрузку") { Task { await site.refresh() } }
                }
            } else if site.checking || !site.loaded {
                EmptyView()
            } else if site.issue != nil {
                Button("Повторить загрузку") { Task { await site.refresh() } }
            } else {
                VStack(spacing: 6) {
                    Text("BossTriad")
                        .font(Theme.hero(28))
                        .foregroundStyle(Theme.goldGradient)
                    Text("Войди через Telegram, и здесь появятся твоя аватарка и баланс.")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                LoginButton().padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 22)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .liquidGlass(RoundedRectangle(cornerRadius: 30, style: .continuous), tint: Color.black.opacity(0.22))
    }

    // MARK: аккаунт

    private var accountCard: some View {
        var rows: [(String, String)] = [("Баланс", "\(Int(site.balance.rounded())) ₽")]
        let expires = jStr(site.user["expires_at"])
        let days = jInt(site.user["days_left"])
        if !expires.isEmpty {
            rows.append(("Подписка до", days > 3000 || expires.hasPrefix("01.01.2099") ? "Бессрочно" : expires))
            if days > 0 && days <= 3000 { rows.append(("Осталось", "\(days) дн.")) }
        } else {
            rows.append(("Подписка", jBool(site.user["active"]) ? "Активна" : "Нет"))
        }
        if site.telegramLinked && !site.tgUsername.isEmpty { rows.append(("Telegram", "@" + site.tgUsername)) }
        return infoCard(title: "АККАУНТ", rows: rows)
    }

    private func statTile(_ value: String, _ title: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11)).foregroundColor(palette.light)
                Text(title).font(Theme.label(11)).tracking(2).foregroundColor(Theme.goldDim)
            }
            Text(value)
                .font(Theme.digits(24))
                .foregroundColor(Theme.goldLight)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: Color.black.opacity(0.22))
    }

    private func infoCard(title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.label(12)).tracking(4).foregroundColor(Theme.goldDim)
            ForEach(0..<rows.count, id: \.self) { i in
                HStack {
                    Text(rows[i].0).font(Theme.body(15)).foregroundColor(Theme.muted)
                    Spacer()
                    Text(rows[i].1).font(Theme.body(15)).foregroundColor(Theme.text).multilineTextAlignment(.trailing)
                }
                if i < rows.count - 1 {
                    Rectangle().fill(Theme.goldDim.opacity(0.18)).frame(height: 1)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(RoundedRectangle(cornerRadius: 24, style: .continuous), tint: Color.black.opacity(0.22))
    }
}

