import SwiftUI
import NetworkExtension
import UniformTypeIdentifiers

@main
struct BossApp: App {
    @StateObject private var vpn = VPNManager()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            BossView().environmentObject(vpn).preferredColorScheme(.dark)
                .task { await vpn.load() }
                .onChange(of: phase) { _, value in if value == .active { vpn.refresh() } }
        }
    }
}

struct BossView: View {
    @EnvironmentObject var vpn: VPNManager
    private var palette: Palette { .forStatus(vpn.status) }
    private var state: String {
        if vpn.busy { return "Подготовка" }
        if !vpn.ready { return "Выбери Boss.conf" }
        switch vpn.status {
        case .connected: return "Подключено"
        case .reasserting: return "Восстанавливаем связь"
        case .connecting: return "Подключение"
        case .disconnecting: return "Отключение"
        default: return "Отключено"
        }
    }
    var body: some View {
        ZStack {
            SceneBackground(palette: palette, isOn: vpn.status == .connected)
            VStack(spacing: 10) {
                Text("SanHeHuey").font(Theme.title(27)).tracking(1.5)
                Text("B O S S   /   П О Л Ь Ш А").font(.caption2.weight(.medium)).foregroundStyle(Theme.goldLight)
                Spacer(minLength: 0)
                PowerButton(palette: palette).disabled(vpn.busy)
                    .accessibilityLabel(!vpn.ready ? "Импортировать Boss.conf" : vpn.status == .connected ? "Отключить" : "Подключить")
                Text(state).font(Theme.title(21)).foregroundStyle(palette.light)
                if vpn.status == .connected, let since = vpn.connectedDate {
                    Text(since, style: .timer).monospacedDigit().foregroundStyle(Theme.goldLight)
                }
                Spacer(minLength: 0)
                VStack(spacing: 12) {
                    HStack {
                        Image(systemName: "arrow.triangle.branch").foregroundStyle(palette.light)
                        Text("Умный").font(.headline)
                        Spacer()
                        Text("MTU 1280").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Text("Российские IP напрямую, остальные через Польшу.")
                        .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    if vpn.canEdit {
                        Divider()
                        Button(vpn.ready ? "Заменить Boss.conf" : "Импортировать Boss.conf") { vpn.importing = true }
                            .foregroundStyle(Theme.goldLight)
                    }
                }
                .padding(18).liquidGlass(RoundedRectangle(cornerRadius: 26), tint: .black.opacity(0.35))
            }
            .foregroundStyle(Theme.text).padding(.horizontal, 22).padding(.vertical, 16)
        }
        .fileImporter(isPresented: $vpn.importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): vpn.put(url)
            case .failure(let error): vpn.errorText = error.localizedDescription
            }
        }
        .alert("SanHeHuey", isPresented: Binding(get: { vpn.errorText != nil }, set: { if !$0 { vpn.errorText = nil } })) {
            Button("Закрыть") { vpn.errorText = nil }
        } message: { Text(vpn.errorText ?? "") }
    }
}
