import Foundation

enum SiteAndTunnelNodes {
    /// Диапазоны Cloudflare: (первый адрес, размер).
    private static let cloudflareRanges: [(base: UInt32, size: UInt32)] = [
        (0xBC72_6000, 4096),    // 188.114.96.0/20
        (0xA29E_0000, 131072),  // 162.158.0.0/15
        (0xAC40_0000, 524288),  // 172.64.0.0/13
        (0x6810_0000, 524288)   // 104.16.0.0/13
    ]

    // Never use the account website as a bootstrap DNS dependency.
    // The configured TLS name and WebSocket host are independent of the dial address.
    static func primaryAddress(_ host: String, resolve: (String) -> String) -> String {
        switch host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
        case "sanhehuey.online", "www.sanhehuey.online", "sanhehuey.ru", "www.sanhehuey.ru":
            return ""
        default:
            return resolve(host)
        }
    }

    /// Основной адрес (домен, уже превращённый в IP) и несколько случайных адресов Cloudflare.
    static func cloudflareNodes(primary: String, extra: Int = 7) -> [String] {
        var nodes: [String] = primary.isEmpty ? [] : [primary]
        for i in 0..<extra {
            let range = cloudflareRanges[i % cloudflareRanges.count]
            let ip = range.base + UInt32.random(in: 1..<(range.size - 1))
            nodes.append("\(ip >> 24).\((ip >> 16) & 255).\((ip >> 8) & 255).\(ip & 255)")
        }
        return nodes
    }

}
