import Foundation
import Darwin

enum ServerResolver {
    private final class ResultBox {
        var addresses = [String]()
    }

    static func resolve(_ host: String) -> String {
        addresses(host).first ?? host
    }

    static func addresses(_ host: String) -> [String] {
        let box = ResultBox()
        let ready = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            box.addresses = lookup(host)
            ready.signal()
        }
        let key = "endpoint.addresses.v2." + host
        if ready.wait(timeout: .now() + 3) == .success, !box.addresses.isEmpty {
            UserDefaults.standard.set(box.addresses, forKey: key)
            return box.addresses
        }
        if let saved = UserDefaults.standard.stringArray(forKey: key), !saved.isEmpty { return saved }
        return [UserDefaults.standard.string(forKey: "server.ip.v4." + host) ?? host]
    }

    static func lookup(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var first: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &first) == 0, let head = first else { return [] }
        defer { freeaddrinfo(head) }
        var result = [String]()
        var families = Set<Int32>()
        var cursor = first
        while let node = cursor {
            let item = node.pointee
            cursor = item.ai_next
            guard item.ai_family == AF_INET6 || item.ai_family == AF_INET,
                  !families.contains(item.ai_family), let addr = item.ai_addr else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, item.ai_addrlen, &buf, socklen_t(NI_MAXHOST), nil, 0, NI_NUMERICHOST) == 0 {
                families.insert(item.ai_family)
                result.append(String(cString: buf))
            }
        }
        return result
    }
}
