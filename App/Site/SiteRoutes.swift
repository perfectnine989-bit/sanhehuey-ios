import Foundation
import Network
import Darwin

// A loopback-only CONNECT bridge pins the TCP destination. URLSession still
// owns TLS, SNI, trust evaluation, cookies and HTTP framing for the original URL.
private final class SiteBridge: @unchecked Sendable {
    private let queue = DispatchQueue(label: "online.sanhehuey.site.bridge")
    private let listener: NWListener
    private let target: NWEndpoint.Host
    private let port: NWEndpoint.Port
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    init(ip: String) throws {
        target = NWEndpoint.Host(ip)
        port = FinlandRelay.addresses.contains(ip) ? NWEndpoint.Port(rawValue: UInt16(FinlandRelay.port))! : 443
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func open() async throws -> NWEndpoint {
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<NWEndpoint, Error>) in
            var pending = true
            func finish(_ result: Result<NWEndpoint, Error>) {
                guard pending else { return }
                pending = false
                reply.resume(with: result)
            }
            listener.newConnectionHandler = { [weak self] client in
                guard let self, self.connections.count < 16 else { client.cancel(); return }
                self.connections[ObjectIdentifier(client)] = client
                client.start(queue: self.queue)
                self.header(client, Data())
            }
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if let port = self?.listener.port { finish(.success(.hostPort(host: "127.0.0.1", port: port))) }
                case .failed(let error): finish(.failure(error))
                case .cancelled: finish(.failure(URLError(.cancelled)))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 1) { finish(.failure(URLError(.timedOut))) }
            listener.start(queue: queue)
        }
    }

    private func close(_ connection: NWConnection) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        connection.cancel()
    }

    private func header(_ client: NWConnection, _ start: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, done, error in
            guard let self else { return }
            guard !done, error == nil, let bytes, start.count + bytes.count <= 8192 else { self.close(client); return }
            let data = start + bytes
            guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { self.header(client, data); return }
            guard end.upperBound == data.count,
                  String(decoding: data, as: UTF8.self).lowercased().hasPrefix("connect sanhehuey.online:443 http/1.") else {
                self.close(client); return
            }
            let remote = NWConnection(host: self.target, port: self.port, using: .tcp)
            self.connections[ObjectIdentifier(remote)] = remote
            remote.stateUpdateHandler = { [weak self, weak remote] state in
                guard let self, let remote else { return }
                switch state {
                case .ready:
                    remote.stateUpdateHandler = nil
                    client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8),
                                completion: .contentProcessed { [weak self] error in
                        guard let self else { return }
                        if error != nil { self.close(client); self.close(remote); return }
                        self.pipe(client, remote)
                        self.pipe(remote, client)
                    })
                case .failed, .waiting, .cancelled: self.close(client); self.close(remote)
                default: break
                }
            }
            remote.start(queue: self.queue)
        }
    }

    private func pipe(_ from: NWConnection, _ to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            guard let data, !data.isEmpty, error == nil else { self.close(from); self.close(to); return }
            to.send(content: data, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if done || error != nil { self.close(from); self.close(to) }
                else { self.pipe(from, to) }
            })
        }
    }

    deinit {
        listener.cancel()
        connections.values.forEach { $0.cancel() }
    }
}

private final class SiteRoute: @unchecked Sendable {
    let session: URLSession
    private let bridge: SiteBridge?

    init(ip: String?) async throws {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 12
        if let ip {
            let relay = try SiteBridge(ip: ip)
            let endpoint = try await relay.open()
            config.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)]
            bridge = relay
        } else { bridge = nil }
        session = URLSession(configuration: config)
    }

    // Never share cookies, credentials, or cached /api/me responses with a probe.
    func check(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.proxyConfigurations = session.configuration.proxyConfigurations
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 7
        let probeSession = URLSession(configuration: config)
        defer { probeSession.invalidateAndCancel(); withExtendedLifetime(self) {} }
        return try await probeSession.data(for: request)
    }

    func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        defer { withExtendedLifetime(self) {} }
        return try await session.data(for: request)
    }

    deinit { session.finishTasksAndInvalidate() }
}

actor SiteRoutes {
    static let shared = SiteRoutes()
    private static let host = "sanhehuey.online"
    private var selected: SiteRoute?
    private var until = Date.distantPast
    private var pending: Task<SiteRoute?, Never>?
    private let monitor = NWPathMonitor()
    private var epoch = 0

    private var pathKey: String?
    private func changed(_ key: String) {
        defer { pathKey = key }
        guard let old = pathKey, old != key else { return }
        reset()
        NotificationCenter.default.post(name: .siteNetworkChanged, object: nil)
    }

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let key = "\(path.status)-\(path.usesInterfaceType(.wifi))-\(path.usesInterfaceType(.cellular))-\(path.usesInterfaceType(.other))"
            Task { await self?.changed(key) }
        }
        monitor.start(queue: DispatchQueue(label: "online.sanhehuey.site.path"))
    }

    private func reset() {
        epoch += 1
        pending?.cancel()
        pending = nil
        selected = nil
    }

    private static func valid(_ ip: String) -> Bool {
        guard let address = IPv4Address(ip) else { return false }
        let b = Array(address.rawValue)
        return b[0] > 0 && b[0] < 224 && ![10,127].contains(b[0])
            && !(b[0] == 169 && b[1] == 254) && !(b[0] == 192 && b[1] == 168)
            && !(b[0] == 172 && (16...31).contains(b[1]))
    }

    private final class DNSReply: @unchecked Sendable {
        private let lock = NSLock()
        private var reply: CheckedContinuation<[String], Never>?
        init(_ value: CheckedContinuation<[String], Never>) { reply = value }
        func resume(returning values: [String]) {
            lock.lock()
            let current = reply
            reply = nil
            lock.unlock()
            current?.resume(returning: values)
        }
    }

    private static func addresses() async -> [String] {
        await withCheckedContinuation { continuation in
            let reply = DNSReply(continuation)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { reply.resume(returning: []) }
            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo()
                hints.ai_family = AF_INET
                hints.ai_socktype = SOCK_STREAM
                var root: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(host, nil, &hints, &root) == 0 else { reply.resume(returning: []); return }
                defer { if let root { freeaddrinfo(root) } }
                var item = root
                var values = [String]()
                while let entry = item?.pointee {
                    var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(entry.ai_addr, entry.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: buf)
                        if valid(ip), !values.contains(ip) { values.append(ip) }
                    }
                    item = entry.ai_next
                }
                reply.resume(returning: values)
            }
        }
    }

    private static func alternate() async -> [String] {
        let url = URL(string: "https://dns.google/resolve?name=\(host)&type=A&edns_client_subnet=0.0.0.0/0")!
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpShouldHandleCookies = false
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["Answer"] as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard row["type"] as? Int == 1, row["name"] as? String == host + ".",
                  let ip = row["data"] as? String, valid(ip) else { return nil }
            return ip
        }
    }

    private static func race(_ candidates: [String?]) async -> SiteRoute? {
        await withTaskGroup(of: SiteRoute?.self) { group in
            for ip in candidates.prefix(10) {
                group.addTask {
                    guard let route = try? await SiteRoute(ip: ip) else { return nil }
                    var probe = URLRequest(url: URL(string: "https://\(host)/api/me")!,
                                           cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
                    probe.httpMethod = "GET"
                    probe.httpShouldHandleCookies = false
                    probe.setValue("no-store", forHTTPHeaderField: "Cache-Control")
                    probe.setValue("application/json", forHTTPHeaderField: "Accept")
                    guard let (body, raw) = try? await route.check(probe), let http = raw as? HTTPURLResponse,
                          http.url?.host == host, http.url?.scheme == "https",
                          [200, 401].contains(http.statusCode), body.count <= 262144,
                          (try? JSONSerialization.jsonObject(with: body)) is [String: Any] else { return nil }
                    return route
                }
            }
            for await result in group {
                if let result { group.cancelAll(); return result }
            }
            return nil
        }
    }

    private func choose() async -> SiteRoute? {
        if let selected, until > Date() { return selected }
        if let pending {
            let version = epoch
            let result = await pending.value
            if version != epoch { return await choose() }
            return result
        }
        let version = epoch
        let job = Task.detached { () -> SiteRoute? in
            // Race the native route and seven independent CDN routes even when DNS is unavailable.
            let nodes = SiteAndTunnelNodes.cloudflareNodes(primary: Self.host)
            let first: [String?] = [nil] + nodes.dropFirst().map { Optional($0) }
            if let best = await Self.race(first + FinlandRelay.addresses.map { Optional($0) }) { return best }
            guard !Task.isCancelled else { return nil }
            async let system = Self.addresses()
            async let alternate = Self.alternate()
            let addresses = await (system, alternate)
            var seen = Set(nodes)
            let extra = (addresses.0 + addresses.1).filter { seen.insert($0).inserted }
            return await Self.race(extra.map { Optional($0) })
        }
        pending = job
        let best = await job.value
        if version == epoch {
            pending = nil
            selected = best
            until = Date().addingTimeInterval(60)
        }
        if version != epoch { return await choose() }
        return best
    }

    func tunnelReady() {
        reset()
        preferTunnelUntil = Date().addingTimeInterval(45)
    }

    private var preferTunnelUntil = Date.distantPast

    func warmUp() async { _ = await choose() }

    func send(_ request: URLRequest, fallback: URLSession) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        if preferTunnelUntil > Date(), request.httpMethod == "GET",
           request.url?.host == Self.host, ["/api/me", "/api/balance", "/api/telegram/avatar"].contains(request.url?.path ?? "") {
            var native = request
            native.timeoutInterval = 5
            let session = URLSession(configuration: fallback.configuration)
            defer { session.finishTasksAndInvalidate() }
            if let result = try? await session.data(for: native),
               let status = (result.1 as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) { return result }
            try Task.checkCancellation()
            preferTunnelUntil = .distantPast
        }
        do { return try await performOnce(request, fallback: fallback) }
        catch {
            let e = error as NSError
            guard !Task.isCancelled, e.domain == NSURLErrorDomain, e.code == NSURLErrorCancelled,
                  request.httpMethod == "GET", request.url?.host == Self.host,
                  ["/api/me", "/api/balance", "/api/telegram/avatar"].contains(request.url?.path ?? "") else { throw error }
            // One fresh session on transport cancellation, never replay auth or writes.
            try await Task.sleep(nanoseconds: 450_000_000)
            let config = fallback.configuration
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            return try await session.data(for: request)
        }
    }

    private func performOnce(_ request: URLRequest, fallback: URLSession) async throws -> (Data, URLResponse) {
        guard request.url?.host == Self.host, request.url?.scheme == "https" else { return try await fallback.data(for: request) }
        guard let route = await choose() else {
            var direct = request
            if direct.httpMethod == "GET" { direct.timeoutInterval = 6 }
            return try await fallback.data(for: direct)
        }
        do {
            let pair = try await route.perform(request)
            if let http = pair.1 as? HTTPURLResponse, (http.statusCode == 403 || (500...599).contains(http.statusCode)),
               request.httpMethod == "GET", ["/api/me", "/api/balance", "/api/telegram/avatar"].contains(request.url?.path ?? "") {
                if selected === route { reset() }
                if let next = await choose(), let retry = try? await next.perform(request) { return retry }
            }
            return pair
        }
        catch {
            if selected === route { reset() }
            // Never replay mutations or login links.
            guard !Task.isCancelled, request.httpMethod == "GET",
                  ["/api/me", "/api/balance", "/api/telegram/avatar"].contains(request.url?.path ?? ""),
                  let next = await choose() else { throw error }
            return try await next.perform(request)
        }
    }
}

extension Notification.Name { static let siteNetworkChanged = Notification.Name("site.network.changed") }
