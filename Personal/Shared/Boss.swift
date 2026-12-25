import Foundation
import Security
import WireGuardKit

enum BossError: LocalizedError {
    case file, store, routes, profile, startup
    var errorDescription: String? {
        switch self {
        case .file: return "Проверь конфигурацию AmneziaWG. Нужен один узел 31.59.74.116:30015 с маршрутом 0.0.0.0/0."
        case .store: return "Связка ключей недоступна. Разблокируй iPhone и повтори."
        case .routes: return "Не удалось загрузить список сетей России."
        case .profile: return "Открой SanHeHuey и подключи Boss из приложения."
        case .startup: return "Не удалось запустить туннель. Проверь разрешение VPN и подпись расширения."
        }
    }
}

// App and extension each use their own device-only Keychain. No shared group
// required when re-signing. Only a random revision is stored in VPN preferences.
struct Boss: Codable {
    let revision: String
    let config: String

    init(data: Data) throws {
        guard data.count <= 65536, let text = String(data: data, encoding: .utf8) else { throw BossError.file }
        revision = UUID().uuidString
        config = text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
        _ = try tunnel()
    }

    func tunnel() throws -> TunnelConfiguration {
        guard let c = try? TunnelConfiguration(fromWgQuickConfig: config, called: "Boss"),
              c.peers.count == 1, !c.interface.addresses.isEmpty,
              c.peers[0].endpoint?.stringRepresentation == "31.59.74.116:30015",
              c.peers[0].allowedIPs.contains(where: { $0.stringRepresentation == "0.0.0.0/0" })
        else { throw BossError.file }
        // Keep both default routes even with an IPv4-only export. Without
        // a native tunnel IPv6 address, foreign IPv6 must not escape via LTE.
        if !c.interface.addresses.contains(where: { $0.stringRepresentation.contains(":") }),
           let local = IPAddressRange(from: "fd36:ab07:4f81::2/128") {
            c.interface.addresses.append(local)
        }
        c.peers[0].allowedIPs = ["0.0.0.0/0", "::/0"].compactMap { IPAddressRange(from: $0) }
        c.interface.mtu = 1280
        return c
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "SanHeHuey") + ".boss",
         kSecAttrAccount as String: "Boss"]
    }

    static func read() throws -> Boss? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let boss = try? JSONDecoder().decode(Self.self, from: data) else { throw BossError.store }
        return boss
    }

    func save() throws {
        let changes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(self),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(Self.query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            let item = Self.query.merging(changes) { _, value in value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw BossError.store }
        } else if status != errSecSuccess { throw BossError.store }
    }
}
