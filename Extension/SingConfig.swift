import Foundation

/// Собирает конфиг sing-box (формат 1.12) под выбранный режим.
enum SingConfig {
    /// Домены, которые всегда идут напрямую в умном режиме.
    static let directSuffixes: [String] = [
        "ru", "su", "xn--p1ai", "xn--80asehdb", "xn--80aswg",
        "yandex.net", "yandex.com", "yastatic.net", "ya.ru", "yandexcloud.net",
        "vk.com", "vk.me", "vkuser.net", "vkuseraudio.net", "userapi.com", "vk-cdn.net",
        "mycdn.me", "okcdn.ru", "mail.ru", "imgsmail.ru",
        "sberbank.com", "tbank.ru", "tinkoff.ru", "gosuslugi.ru", "mos.ru",
        "2gis.com", "2gis.ru", "kinopoisk.ru", "avito.ru", "ozon.ru", "wildberries.ru",
        "wb.ru", "rutube.ru", "dzen.ru", "sber.ru", "alfabank.ru", "vtb.ru"
    ]

    // MARK: - Режим «Без сервера»

    /// Сайты, которые чаще всего режут по имени (DPI). Для точечных стратегий фрагментация только для них.
    static let blockedSuffixes: [String] = [
        "youtube.com", "youtu.be", "googlevideo.com", "ytimg.com", "ggpht.com", "youtube-nocookie.com",
        "youtubei.googleapis.com", "youtubekids.com", "yt.be", "gvt1.com",
        "instagram.com", "cdninstagram.com", "facebook.com", "fbcdn.net", "fb.com", "messenger.com",
        "whatsapp.com", "whatsapp.net", "x.com", "twitter.com", "twimg.com", "t.co",
        "discord.com", "discord.gg", "discordapp.com", "discordapp.net", "discord.media",
        "linkedin.com", "licdn.com", "rutracker.org", "rutracker.cc", "medium.com", "patreon.com",
        "signal.org", "proton.me", "protonmail.com", "soundcloud.com", "sndcdn.com", "viber.com"
    ]

    /// ИИ-сервисы: не пускают из России (гео), обход DPI тут не помогает. В «Без сервера» идут через WARP.
    static let aiSuffixes: [String] = [
        "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com", "sora.com",
        "anthropic.com", "claude.ai", "claude.com", "claudeusercontent.com",
        "gemini.google.com", "aistudio.google.com", "notebooklm.google.com", "ai.google.dev",
        "generativelanguage.googleapis.com", "bard.google.com",
        "grok.com", "x.ai", "perplexity.ai", "copilot.microsoft.com"
    ]

    /// Telegram режут по адресам, поэтому ловим и домены, и подсети.
    static let telegramSuffixes: [String] = [
        "telegram.org", "t.me", "telegram.me", "tdesktop.com", "telegra.ph", "telesco.pe",
        "tg.dev", "cdn-telegram.org", "telegram-cdn.org"
    ]
    static let telegramNets: [String] = [
        "91.108.4.0/22", "91.108.8.0/22", "91.108.12.0/22", "91.108.16.0/22", "91.108.20.0/22",
        "91.108.56.0/22", "91.105.192.0/23", "95.161.64.0/20", "149.154.160.0/20", "185.76.151.0/24",
        "2001:67c:4e8::/48", "2001:b28:f23c::/48", "2001:b28:f23d::/48", "2001:b28:f23f::/48", "2a0a:f280::/32"
    ]

    /// Порт встроенного движка ByeDPI (слушает только 127.0.0.1 внутри расширения).
    static let enginePort = 10801

    /// Конфиг без единого соединения с сервером: всё напрямую, обход DPI на телефоне.
    static func buildDirect(strategy: DPIStrategy, customArgs: String,
                            warp: (account: WarpAccount, endpoint: WarpEndpoint)? = nil) -> String {
        let useEngine = strategy.engineArgs(custom: customArgs) != nil

        var routeRules: [[String: Any]] = [
            ["action": "sniff"],
            ["protocol": "dns", "action": "hijack-dns"],
            // QUIC режем, чтобы приложения ушли на TCP, где работает обход
            ["network": "udp", "port": 443, "action": "reject"],
            ["ip_is_private": true, "action": "route", "outbound": "direct"],
            // Россия — обычное прямое соединение, без обхода
            ["domain_suffix": directSuffixes, "action": "route", "outbound": "direct"]
        ]
        var ruleSets: [[String: Any]] = []

        // ИИ и Telegram — через WARP (если он включён). Стоит раньше остальных правил обхода.
        if warp != nil {
            routeRules.append(["domain_suffix": aiSuffixes + telegramSuffixes, "action": "route", "outbound": "warp"])
            routeRules.append(["ip_cidr": telegramNets, "action": "route", "outbound": "warp"])
        }

        // Как отправлять то, что нужно обходить
        func bypassRule(_ match: [String: Any]) -> [String: Any] {
            var rule = match
            rule["action"] = "route"
            if useEngine {
                rule["outbound"] = "desync"
            } else {
                rule["outbound"] = "direct"
                for (key, value) in strategy.fragment ?? [:] { rule[key] = value }
            }
            return rule
        }

        // 1) Известные заблокированные — всегда через обход, даже если сервер внутри России (кэши Google)
        routeRules.append(bypassRule(["domain_suffix": blockedSuffixes]))

        // 2) Остальные российские адреса — напрямую
        if let path = Bundle.main.path(forResource: "geoip-ru", ofType: "srs") {
            ruleSets.append(["type": "local", "tag": "geoip-ru", "format": "binary", "path": path])
            routeRules.append(["rule_set": ["geoip-ru"], "action": "route", "outbound": "direct"])
        }

        // 3) Весь прочий веб (HTTPS и HTTP) — тоже через обход
        routeRules.append(bypassRule(["network": "tcp", "port": [443, 80]]))

        var route: [String: Any] = [
            "rules": routeRules,
            "final": "direct",
            "auto_detect_interface": true,
            "default_domain_resolver": "dns-doh"
        ]
        if !ruleSets.isEmpty { route["rule_set"] = ruleSets }

        let doh: [String: Any] = [
            "type": "https",
            "tag": "dns-doh",
            "server": "77.88.8.8",
            "path": "/dns-query",
            "tls": ["enabled": true, "server_name": "common.dot.dns.yandex.net"]
        ]
        let tun: [String: Any] = [
            "type": "tun",
            "tag": "tun-in",
            "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
            "mtu": 1400,
            "auto_route": true,
            "stack": "mixed"
        ]
        var outbounds: [[String: Any]] = [["type": "direct", "tag": "direct"]]
        if useEngine {
            outbounds.append([
                "type": "socks",
                "tag": "desync",
                "server": "127.0.0.1",
                "server_port": enginePort,
                "version": "5"
            ])
        }
        let dns: [String: Any] = ["servers": [doh], "final": "dns-doh", "strategy": "ipv4_only"]

        var config: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": dns,
            "inbounds": [tun],
            "outbounds": outbounds,
            "route": route
        ]
        if let warp {
            var addresses = [warp.account.v4 + "/32"]
            if !warp.account.v6.isEmpty { addresses.append(warp.account.v6 + "/128") }
            let peer: [String: Any] = [
                "address": warp.endpoint.host,
                "port": warp.endpoint.port,
                "public_key": warp.account.peerKey,
                "allowed_ips": ["0.0.0.0/0", "::/0"],
                "persistent_keepalive_interval": 25,
                "reserved": warp.account.reserved
            ]
            let endpoint: [String: Any] = [
                "type": "wireguard",
                "tag": "warp",
                "mtu": 1280,
                "address": addresses,
                "private_key": warp.account.privateKey,
                "peers": [peer]
            ]
            config["endpoints"] = [endpoint]
        }
        let data = (try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    // MARK: - CDN (Cloudflare)

    private static func cdnOutbound(tag: String, address: String, relay: Bool = false) -> [String: Any] {
        let tls: [String: Any] = [
            "enabled": true,
            "server_name": Credentials.cdnSNI,
            "alpn": ["http/1.1"],
            "utls": ["enabled": true, "fingerprint": "chrome"]
        ]
        let transport: [String: Any] = [
            "type": "ws",
            "path": Credentials.cdnPath,
            "headers": ["Host": Credentials.cdnHost]
        ]
        return [
            "type": "vless",
            "tag": tag,
            "server": address,
            "server_port": relay ? FinlandRelay.port : Credentials.cdnPort,
            "uuid": Credentials.cdnUUID,
            "packet_encoding": "xudp",
            "tls": tls,
            "transport": transport
        ]
    }

    private static func realityOutbound(tag: String, server: String) -> [String: Any] {
            return [
                "type": "vless",
                "tag": tag,
                "server": server,
                "server_port": Credentials.realityPort,
                "uuid": Credentials.realityUUID,
                "flow": "xtls-rprx-vision",
                "packet_encoding": "xudp",
                "tls": [
                    "enabled": true,
                    "server_name": Credentials.realitySNI,
                    "utls": ["enabled": true, "fingerprint": "chrome"],
                    "reality": [
                        "enabled": true,
                        "public_key": Credentials.realityPublicKey,
                        "short_id": Credentials.realityShortID
                    ]
                ]
            ]
    }

    /// `server` — уже готовый IP-адрес сервера (см. ServerResolver), чтобы запуск не зависел от DNS.
    static func build(mode: RouteMode, server: String, cdn: Bool, backup: String? = nil, alternate: String? = nil) -> String {
        var dnsRules: [[String: Any]] = []
        var routeRules: [[String: Any]] = [
            ["action": "sniff"],
            ["protocol": "dns", "action": "hijack-dns"],
            // Сохраняем существующую политику UDP 443 для совместимости.
            ["network": "udp", "port": 443, "action": "reject"],
            ["ip_is_private": true, "action": "route", "outbound": "direct"]
        ]
        var ruleSets: [[String: Any]] = []

        if mode == .smart {
            dnsRules.append(["domain_suffix": directSuffixes, "action": "route", "server": "dns-local"])
            routeRules.append(["domain_suffix": directSuffixes, "action": "route", "outbound": "direct"])
            if let path = Bundle.main.path(forResource: "geoip-ru", ofType: "srs") {
                ruleSets.append([
                    "type": "local",
                    "tag": "geoip-ru",
                    "format": "binary",
                    "path": path
                ])
                routeRules.append(["rule_set": ["geoip-ru"], "action": "route", "outbound": "direct"])
            }
        }

        var route: [String: Any] = [
            "rules": routeRules,
            "final": "proxy",
            "auto_detect_interface": true,
            "default_domain_resolver": "dns-local"
        ]
        if !ruleSets.isEmpty { route["rule_set"] = ruleSets }

        let direct: [String: Any] = ["type": "direct", "tag": "direct"]
        let outbounds: [[String: Any]]
        if cdn {
            // Проверку выходов выполняет расширение внутри Libbox.
            var nodes = SiteAndTunnelNodes.cloudflareNodes(primary: server)
            if let alternate, !nodes.contains(alternate) { nodes.insert(alternate, at: min(1, nodes.count)) }
            var exits = nodes.indices.map { cdnOutbound(tag: "cdn-\($0)", address: nodes[$0]) }
            var tags = nodes.indices.map { "cdn-\($0)" }
            // The core tests four routes concurrently. Include both independent IPs in the first batch.
            for (index, address) in FinlandRelay.addresses.enumerated() {
                let tag = "fi-\(index)"
                exits.append(cdnOutbound(tag: tag, address: address, relay: true))
                tags.insert(tag, at: min(2 + index, tags.count))
            }
            if let backup {
                exits.append(realityOutbound(tag: "backup", server: backup))
                tags.append("backup")
            }
            let selector: [String: Any] = [
                "type": "selector", "tag": "proxy", "outbounds": tags,
                "default": tags[0], "interrupt_exist_connections": true
            ]
            outbounds = [selector] + exits + [direct]
        } else {
            outbounds = [realityOutbound(tag: "proxy", server: server), direct]
        }

        let config: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [
                    ["type": "udp", "tag": "dns-local", "server": "77.88.8.8"],
                    ["type": "https", "tag": "dns-remote", "server": "1.1.1.1", "detour": "proxy"]
                ],
                "rules": dnsRules,
                "final": "dns-remote",
                "strategy": "ipv4_only"
            ],
            "inbounds": [[
                "type": "tun",
                "tag": "tun-in",
                "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
                "mtu": 1280,
                "auto_route": true,
                "stack": "mixed"
            ]],
            "outbounds": outbounds,
            "route": route
        ]

        let data = (try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

