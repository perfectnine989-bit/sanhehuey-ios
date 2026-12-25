import SwiftUI
import NetworkExtension

@MainActor
final class VPNManager: ObservableObject {
    @Published private(set) var status = NEVPNStatus.disconnected
    @Published private(set) var ready = false
    @Published private(set) var busy = true
    @Published var importing = false
    @Published var errorText: String?
    private var manager: NETunnelProviderManager?
    private var observer: NSObjectProtocol?
    var connectedDate: Date? { manager?.connection.connectedDate }
    var canEdit: Bool { !busy && (status == .invalid || status == .disconnected) }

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

    func load() async {
        defer { busy = false }
        do {
            ready = try Boss.read() != nil
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            manager = all.first {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == extensionBundleID()
            } ?? NETunnelProviderManager()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange,
                object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
            refresh()
        } catch { errorText = error.localizedDescription }
    }

    func refresh() { status = manager?.connection.status ?? .disconnected }

    func put(_ url: URL) {
        guard canEdit else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            put(try file.read(upToCount: 4194305) ?? Data())
        } catch { errorText = "Не удалось открыть файл. Сохрани его в «На iPhone» и повтори." }
    }

    func put(_ data: Data) {
        guard canEdit else { return }
        do {
            let boss = try BossImport.parse(data)
            try boss.save()
            ready = true
            errorText = nil
        } catch { errorText = (error as? BossError ?? .file).localizedDescription }
    }

    func toggle() {
        guard !busy else { return }
        if status == .connected || status == .connecting || status == .reasserting {
            manager?.connection.stopVPNTunnel()
            return
        }
        guard canEdit else { return }
        guard ready else { importing = true; return }
        busy = true
        errorText = nil
        Task {
            defer { busy = false; refresh() }
            do {
                if manager == nil { await load(); busy = true }
                guard let manager, let boss = try Boss.read() else { throw BossError.profile }
                let proto = NETunnelProviderProtocol()
                proto.providerBundleIdentifier = extensionBundleID()
                proto.serverAddress = "31.59.74.116"
                proto.providerConfiguration = ["revision": boss.revision]
                manager.localizedDescription = "SanHeHuey · Boss"
                manager.protocolConfiguration = proto
                manager.isEnabled = true
                try await manager.saveToPreferences()
                try await manager.loadFromPreferences()
                guard let session = manager.connection as? NETunnelProviderSession else { throw BossError.startup }
                try session.startTunnel(options: ["boss": try JSONEncoder().encode(boss) as NSData])
            } catch { errorText = error.localizedDescription }
        }
    }
}
