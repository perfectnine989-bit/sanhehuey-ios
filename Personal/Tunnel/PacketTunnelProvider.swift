import NetworkExtension
import WireGuardKit

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private lazy var adapter = WireGuardAdapter(with: self) { _, _ in }

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        do {
            guard let proto = protocolConfiguration as? NETunnelProviderProtocol,
                  let revision = proto.providerConfiguration?["revision"] as? String else { throw BossError.profile }
            let boss: Boss
            if let data = options?["boss"] as? Data {
                guard let supplied = try? JSONDecoder().decode(Boss.self, from: data) else { throw BossError.profile }
                boss = supplied
            } else if let stored = try Boss.read() {
                boss = stored
            } else { throw BossError.profile }
            guard boss.revision == revision else { throw BossError.profile }
            let tunnel = try boss.tunnel()
            guard let file = Bundle.main.url(forResource: "ru", withExtension: "txt"),
                  let list = try? String(contentsOf: file, encoding: .utf8) else { throw BossError.routes }
            let routes = try list.split(separator: "\n").map { line -> IPAddressRange in
                guard let route = IPAddressRange(from: String(line)), route.networkPrefixLength > 0 else {
                    throw BossError.routes
                }
                return route
            }
            guard !routes.isEmpty else { throw BossError.routes }
            tunnel.peers[0].excludeIPs = routes
            if options?["boss"] != nil { try boss.save() }
            adapter.start(tunnelConfiguration: tunnel) { error in
                completionHandler(error == nil ? nil : BossError.startup)
            }
        } catch { completionHandler(error) }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        adapter.stop { _ in completionHandler() }
    }
}
