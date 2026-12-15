// Заглушка. GitHub Actions подставляет CDN_LINK и VLESS_LINK.
enum Credentials {
    // VLESS Reality (секрет VLESS_LINK). Пустой uuid — Reality не настроен.
    static let realityServer = ""
    static let realityPort = 8443
    static let realityUUID = ""
    static let realityPublicKey = ""
    static let realityShortID = ""
    static let realitySNI = ""
    // CDN: VLESS + WebSocket + TLS через Cloudflare (секрет CDN_LINK). Пустой uuid — CDN не настроен.
    static let cdnServer = ""
    static let cdnPort = 443
    static let cdnUUID = ""
    static let cdnSNI = ""
    static let cdnHost = ""
    static let cdnPath = "/"
}
