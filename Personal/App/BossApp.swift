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
    @State private var incoming: URL?
    private var palette: Palette { .forStatus(vpn.status) }
    private var state: String {
        if vpn.busy { return "Подготовка" }
        if !vpn.ready { return "Добавь профиль Boss" }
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
                    .accessibilityLabel(!vpn.ready ? "Импортировать Boss" : vpn.status == .connected ? "Отключить" : "Подключить")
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
                        HStack(spacing: 16) {
                            Button(vpn.ready ? "Заменить файл" : "Выбрать файл") { vpn.importing = true }
                                .buttonStyle(.bordered).tint(Theme.goldLight)
                            PasteButton(payloadType: String.self) { values in
                                if let text = values.first { vpn.put(Data(text.utf8)) }
                            }.tint(Theme.goldLight)
                        }
                        Button("Загрузить из папки SanHeHuey") { vpn.readFolder() }
                            .foregroundStyle(Theme.goldLight)
                        Text("1.0.2 · Скопируй один файл Boss или ZIP в «На iPhone → SanHeHuey»")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding(18).liquidGlass(RoundedRectangle(cornerRadius: 26), tint: .black.opacity(0.35))
            }
            .foregroundStyle(Theme.text).padding(.horizontal, 22).padding(.vertical, 16)
        }
        .sheet(isPresented: $vpn.importing) {
            BossPicker { url in
                vpn.importing = false
                if let url { vpn.put(url) }
            }
        }
        .onOpenURL { url in
            if url.isFileURL { incoming = url }
        }
        .alert("Импортировать Boss?", isPresented: Binding(
            get: { incoming != nil && !vpn.busy && vpn.errorText == nil },
            set: { if !$0 { incoming = nil } }
        ), presenting: incoming) { url in
            Button("Импортировать") { vpn.put(url) }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("При успешной проверке файл заменит текущий профиль. Используй только собственный экспорт.")
        }
        .alert("SanHeHuey", isPresented: Binding(get: { vpn.errorText != nil }, set: { if !$0 { vpn.errorText = nil } })) {
            Button("Закрыть") { vpn.errorText = nil }
        } message: { Text(vpn.errorText ?? "") }
    }
}


private struct BossPicker: UIViewControllerRepresentable {
    let finish: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .zip, .plainText], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: (URL?) -> Void
        init(_ finish: @escaping (URL?) -> Void) { self.finish = finish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    }
}
