import Foundation
import Libbox
import NetworkExtension

class PacketTunnelProvider: NEPacketTunnelProvider {
    private var service: LibboxBoxService?
    private var platform: PlatformInterface?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let raw = (protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["mode"] as? String
        let mode = RouteMode(rawValue: raw ?? "") ?? .smart
        let rawStrategy = (protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["strategy"] as? String
        let strategy = DPIStrategy(rawValue: rawStrategy ?? "") ?? .auto
        let customArgs = (protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["bdargs"] as? String ?? ""
        let warpJSON = (protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["warp"] as? String ?? ""
        let warpEndpoint = (protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["warpep"] as? String ?? ""
        let rawEntry = (protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["entry"] as? String
        let entry = ServerEntry(rawValue: rawEntry ?? "") ?? .cdn
        let warp: (account: WarpAccount, endpoint: WarpEndpoint)?
        if let account = WarpAccount.from(json: warpJSON), let endpoint = WarpEndpoint(id: warpEndpoint) {
            warp = (account, endpoint)
        } else {
            warp = nil
        }

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            do {
                try start(mode: mode, strategy: strategy, customArgs: customArgs, warp: warp, entry: entry)
                completionHandler(nil)
            } catch {
                NSLog("[Sanhehuey] start failed: \(error.localizedDescription)")
                completionHandler(error)
            }
        }
    }

    private func start(mode: RouteMode, strategy: DPIStrategy, customArgs: String,
                       warp: (account: WarpAccount, endpoint: WarpEndpoint)?, entry: ServerEntry) throws {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let working = base.appendingPathComponent("working", isDirectory: true)
        let temp = base.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)

        let setup = LibboxSetupOptions()
        setup.basePath = base.path
        setup.workingPath = working.path
        setup.tempPath = temp.path
        var error: NSError?
        LibboxSetup(setup, &error)
        if let error { throw error }

        // Ограничение памяти нужно, иначе iOS убьёт расширение (лимит ~50 МБ).
        LibboxSetMemoryLimit(true)

        let platform = PlatformInterface(self)
        self.platform = platform

        let config: String
        if mode == .direct {
            // Режим «Без сервера»: сервер не трогаем совсем, даже адрес не ищем.
            NSLog("[Sanhehuey] direct mode, strategy \(strategy.rawValue), warp \(warp?.endpoint.id ?? "off")")
            if let args = strategy.engineArgs(custom: customArgs) {
                ByeDPIEngine.start(port: SingConfig.enginePort, strategyArgs: args)
            }
            config = SingConfig.buildDirect(strategy: strategy, customArgs: customArgs, warp: warp)
        } else {
            // CDN first. Only use a complete, provisioned backup.
            let useCDN = !Credentials.cdnUUID.isEmpty && !Credentials.cdnServer.isEmpty
            guard useCDN || (!Credentials.realityUUID.isEmpty && !Credentials.realityServer.isEmpty) else {
                throw NSError(domain: "Sanhehuey", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "Не настроено подключение CDN или Reality"])
            }
            let host = useCDN ? Credentials.cdnServer : Credentials.realityServer
            var alternate: String?
            let serverIP = useCDN ? SiteAndTunnelNodes.primaryAddress(host) { endpoint in
                let resolved = ServerResolver.addresses(endpoint)
                alternate = resolved.dropFirst().first
                return resolved.first ?? endpoint
            } : ServerResolver.resolve(host)
            let label = useCDN ? "cdn" : "reality"
            NSLog("[Sanhehuey] \(label) \(host) -> \(serverIP)")
            let backupReady = useCDN && !Credentials.realityUUID.isEmpty &&
                !Credentials.realityServer.isEmpty && !Credentials.realityPublicKey.isEmpty &&
                !Credentials.realitySNI.isEmpty
            config = SingConfig.build(mode: mode, server: serverIP, cdn: useCDN,
                                      backup: backupReady ? ServerResolver.resolve(Credentials.realityServer) : nil, alternate: alternate)
        }
        let service = LibboxNewService(config, platform, &error)
        if let error { throw error }
        guard let service else {
            throw NSError(domain: "Sanhehuey", code: 1, userInfo: [NSLocalizedDescriptionKey: "service is nil"])
        }
        try service.start()
        self.service = service
        if mode != .direct { service.startRouteChecks() }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            try? service?.close()
            service = nil
            platform?.reset()
            platform = nil
            completionHandler()
            if ByeDPIEngine.isRunning {
                // Движок нельзя перезапустить в том же процессе: выходим, iOS поднимет расширение заново
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { exit(0) }
            }
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        let command = String(decoding: messageData, as: UTF8.self)
        if command == "health" || command == "recheck" {
            if command == "recheck" { service?.checkRouteNow() }
            let state: String = service?.routeStatus() ?? ""
            completionHandler?(Data(state.utf8))
            return
        }
        completionHandler?(messageData)
    }
}

