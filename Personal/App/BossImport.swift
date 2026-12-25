import Foundation
import ZIPFoundation

enum BossImport: LocalizedError {
    case archive, ambiguous, link

    var errorDescription: String? {
        switch self {
        case .archive: return "Проверь ZIP из AmneziaWG или распакуй его и выбери сам профиль Boss."
        case .ambiguous: return "В архиве несколько подходящих профилей. Распакуй его и выбери Boss."
        case .link: return "Это ссылка AmneziaVPN. Нужен экспорт в формате AmneziaWG с разделами [Interface] и [Peer]."
        }
    }

    static func parse(_ data: Data) throws -> Boss {
        guard data.starts(with: [0x50, 0x4b, 3, 4]) else {
            if String(decoding: data.prefix(64), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("vpn://") {
                throw Self.link
            }
            return try Boss(data: data)
        }
        guard data.count <= 4194304,
              let archive = try? Archive(data: data, accessMode: .read) else { throw Self.archive }
        let entries = Array(archive.prefix(257))
        guard entries.count <= 256 else { throw Self.archive }
        let files = entries.filter { $0.type == .file && !$0.path.hasPrefix("__MACOSX/") }
        let named = files.filter {
            let name = ($0.path as NSString).lastPathComponent.lowercased()
            return name == "boss" || name == "boss.conf"
        }
        guard named.count <= 1 else { throw Self.ambiguous }
        var result: Boss?
        var remaining = 4194304
        for entry in named.isEmpty ? files : named {
            guard entry.uncompressedSize <= 65536 else { continue }
            var buffer = Data()
            let crc = try archive.extract(entry) { chunk in
                remaining -= chunk.count
                guard remaining >= 0, buffer.count + chunk.count <= 65536 else { throw Self.archive }
                buffer.append(chunk)
            }
            guard crc == entry.checksum else { throw Self.archive }
            if let boss = try? Boss(data: buffer) {
                guard result == nil else { throw Self.ambiguous }
                result = boss
            }
        }
        guard let boss = result else { throw BossError.file }
        return boss
    }
}
