import Foundation

@main
struct OfflineMain {
    static func main() {
        for name in ["sanhehuey.online", "www.sanhehuey.online", "SANHEHUEY.RU.", "www.sanhehuey.ru"] {
            let first = SiteAndTunnelNodes.primaryAddress(name) { _ in fatalError("website DNS called") }
            let nodes = SiteAndTunnelNodes.cloudflareNodes(primary: first)
            precondition(!nodes.isEmpty && !nodes.contains("") && !nodes.contains(name))
        }
        let custom = SiteAndTunnelNodes.primaryAddress("cdn.example.org") { _ in "192.0.2.1" }
        precondition(SiteAndTunnelNodes.cloudflareNodes(primary: custom).first == "192.0.2.1")
        precondition(ServerResolver.lookup("::1") == ["::1"])
        precondition(ServerResolver.lookup("127.0.0.1") == ["127.0.0.1"])
        print("Independent startup tests passed")
    }
}

