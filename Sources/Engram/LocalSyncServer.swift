import CoreImage
import AppKit
import Foundation
import Network

/// Lightweight local HTTP server for direct Tailscale device-to-device sync.
///
/// Security model:
/// - Disabled by default; started explicitly by the user.
/// - Accepts connections only from loopback or Tailscale IP ranges (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`).
/// - Requires a Bearer token matching the generated shared secret (constant-time compare).
/// - Exposes read-only endpoints plus `POST /api/reads` for marking feed articles read.
final class LocalSyncServer: @unchecked Sendable {
    struct HTTPResponse: Sendable {
        var status: Int
        var statusText: String
        var contentType: String
        var body: Data

        static func json<T: Encodable>(_ value: T, status: Int = 200, statusText: String = "OK") -> HTTPResponse {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = (try? encoder.encode(value)) ?? Data("{}".utf8)
            return HTTPResponse(status: status, statusText: statusText, contentType: "application/json; charset=utf-8", body: data)
        }

        static func error(_ status: Int, _ statusText: String, message: String) -> HTTPResponse {
            json(["error": message], status: status, statusText: statusText)
        }
    }

    struct DataProvider: Sendable {
        var fetchFeeds: @Sendable () async -> FeedsPayload
        var markReads: @Sendable ([String]) async -> Int
        var fetchTomes: @Sendable () async -> [TomeSummary]
        var fetchArticles: @Sendable () async -> [ArticleSummary]
        var fetchMarkdown: @Sendable (String) async -> String?
        var fetchHTML: @Sendable (String) async -> String?
        var fetchAsset: @Sendable (String, String) async -> (Data, String)?
    }

    struct SyncFeedArticle: Codable, Sendable {
        var id: String
        var feed: String
        var title: String
        var link: String
        var date: Date
        /// Derived from `readAt != nil` for compatibility with Android clients.
        var read: Bool
        var readAt: Date?
        var image: String?
        var excerpt: String?

        init(_ article: FeedArticle) {
            self.id = article.id
            self.feed = article.feed
            self.title = article.title
            self.link = article.link
            self.date = article.date
            self.read = article.read
            self.readAt = article.readAt
            self.image = article.image
            self.excerpt = article.excerpt
        }
    }

    struct FeedsPayload: Codable, Sendable {
        var feeds: [Feed]
        var articles: [SyncFeedArticle]

        init(feeds: [Feed], articles: [FeedArticle]) {
            self.feeds = feeds
            self.articles = articles.map(SyncFeedArticle.init)
        }
    }

    struct TomeSummary: Codable, Sendable {
        var id: String
        var title: String
        var isReadLater: Bool
        var entryCount: Int
        var articleIDs: [String]
    }

    struct ArticleSummary: Codable, Sendable {
        var id: String
        var title: String
        var url: String
        var author: [String]
        var site: String?
        var published: String?
        var saved: Date
        var conversion: String
        /// Changes whenever `/api/articles/<id>/html` would return different content.
        var revision: String
    }

    struct ReadsRequest: Codable, Sendable {
        var keys: [String]
    }

    private struct ReadsResponse: Codable, Sendable {
        var updated: Int
    }

    private struct PingResponse: Codable, Sendable {
        var ok: Bool
        var app: String
        var version: Int
    }

    static let defaultPort: UInt16 = 19840
    static let allowedAssetExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "avif"]
    static let maxRequestBytes = 2 * 1024 * 1024

    private let queue = DispatchQueue(label: "local.engram.sync-server", qos: .utility)
    private var listener: NWListener?
    private let port: UInt16
    private var token: String
    private let provider: DataProvider
    private let onFailure: (@Sendable (Error) -> Void)?

    init(
        port: UInt16 = defaultPort,
        token: String,
        provider: DataProvider,
        onFailure: (@Sendable (Error) -> Void)? = nil
    ) {
        self.port = port
        self.token = token
        self.provider = provider
        self.onFailure = onFailure
    }

    func updateToken(_ newToken: String) {
        queue.async { [weak self] in
            self?.token = newToken
        }
    }

    func start() throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "LocalSyncServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid port"])
        }
        let listener = try NWListener(using: .tcp, on: nwPort)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleNewConnection(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                self?.onFailure?(error)
                self?.stop()
            }
        }
        queue.sync {
            if self.listener == nil {
                listener.start(queue: queue)
                self.listener = listener
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.listener?.cancel()
            self?.listener = nil
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        guard let remoteHost = Self.extractHostString(from: connection.endpoint),
              Self.isAllowedRemoteIP(remoteHost)
        else {
            connection.cancel()
            return
        }

        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var next = buffer
            if let data { next.append(data) }
            if next.count > Self.maxRequestBytes {
                self.send(response: .error(413, "Payload Too Large", message: "Request too large"), on: connection)
                return
            }

            switch Self.parseHTTPRequest(from: next) {
            case .parsed(let parsed):
                let expectedToken = self.token
                let provider = self.provider
                Task {
                    let response = await Self.route(
                        method: parsed.method,
                        path: parsed.path,
                        headers: parsed.headers,
                        body: parsed.body,
                        expectedToken: expectedToken,
                        provider: provider
                    )
                    self.queue.async {
                        self.send(response: response, on: connection)
                    }
                }
                return
            case .invalid:
                self.send(response: .error(400, "Bad Request", message: "Invalid HTTP request"), on: connection)
                return
            case .tooLarge:
                self.send(response: .error(413, "Payload Too Large", message: "Request too large"), on: connection)
                return
            case .incomplete:
                break
            }

            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.receiveRequest(on: connection, buffer: next)
        }
    }

    private func send(response: HTTPResponse, on connection: NWConnection) {
        let extraCSP = response.contentType == "image/svg+xml" ? "Content-Security-Policy: sandbox\r\n" : ""
        let header = "HTTP/1.1 \(response.status) \(response.statusText)\r\n"
            + "Content-Type: \(response.contentType)\r\n"
            + "Content-Length: \(response.body.count)\r\n"
            + "X-Content-Type-Options: nosniff\r\n"
            + extraCSP
            + "Cache-Control: no-store\r\n"
            + "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(response.body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: Request parsing & routing

    struct ParsedRequest: Sendable {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    enum ParseResult: Sendable {
        case incomplete
        case invalid
        case tooLarge
        case parsed(ParsedRequest)
    }

    static func parseHTTPRequest(from data: Data) -> ParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = data.range(of: separator) else { return .incomplete }
        guard let headerText = String(data: data[..<headerEnd.lowerBound], encoding: .utf8) else { return .invalid }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .invalid }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return .invalid }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        let contentLength: Int
        if let rawLength = headers["content-length"] {
            guard let parsed = Int(rawLength), parsed >= 0 else { return .invalid }
            if parsed > maxRequestBytes { return .tooLarge }
            contentLength = parsed
        } else {
            contentLength = 0
        }

        let bodyStart = headerEnd.upperBound
        if bodyStart + contentLength > maxRequestBytes { return .tooLarge }
        guard data.count - bodyStart >= contentLength else { return .incomplete }
        let body = data[bodyStart..<(bodyStart + contentLength)]
        return .parsed(ParsedRequest(method: method, path: path, headers: headers, body: Data(body)))
    }

    static func route(
        method: String,
        path: String,
        headers: [String: String],
        body: Data,
        expectedToken: String,
        provider: DataProvider
    ) async -> HTTPResponse {
        guard !expectedToken.isEmpty, isAuthorized(headers: headers, expectedToken: expectedToken) else {
            return .error(401, "Unauthorized", message: "Missing or invalid bearer token")
        }

        // Split on raw `/` first, then percent-decode each segment so `%2f` cannot alter segment boundaries.
        let rawComponents = path.split(separator: "/").map(String.init)
        let components = rawComponents.compactMap { $0.removingPercentEncoding }
        guard components.count == rawComponents.count else {
            return .error(400, "Bad Request", message: "Invalid percent-encoding in path")
        }

        if method == "GET" && components == ["api", "ping"] {
            return .json(PingResponse(ok: true, app: "Engram", version: 1))
        }
        if method == "GET" && components == ["api", "feeds"] {
            let payload = await provider.fetchFeeds()
            return .json(payload)
        }
        if method == "POST" && components == ["api", "reads"] {
            guard let req = try? JSONDecoder().decode(ReadsRequest.self, from: body) else {
                return .error(400, "Bad Request", message: "Expected JSON {\"keys\": [...]}")
            }
            let updated = await provider.markReads(req.keys)
            return .json(ReadsResponse(updated: updated))
        }
        if method == "GET" && components == ["api", "tomes"] {
            let tomes = await provider.fetchTomes()
            return .json(tomes)
        }
        if method == "GET" && components == ["api", "articles"] {
            let articles = await provider.fetchArticles()
            return .json(articles)
        }

        // /api/articles/<id>/markdown
        if method == "GET", components.count == 4, components[0] == "api", components[1] == "articles", components[3] == "markdown" {
            let articleID = components[2]
            guard isSafeSegment(articleID), let md = await provider.fetchMarkdown(articleID) else {
                return .error(404, "Not Found", message: "Article not found")
            }
            return HTTPResponse(status: 200, statusText: "OK", contentType: "text/markdown; charset=utf-8", body: Data(md.utf8))
        }

        // /api/articles/<id>/html
        if method == "GET", components.count == 4, components[0] == "api", components[1] == "articles", components[3] == "html" {
            let articleID = components[2]
            guard isSafeSegment(articleID), let html = await provider.fetchHTML(articleID) else {
                return .error(404, "Not Found", message: "Article not found")
            }
            return HTTPResponse(status: 200, statusText: "OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
        }

        // /api/articles/<id>/assets/<file>
        if method == "GET", components.count == 5, components[0] == "api", components[1] == "articles", components[3] == "assets" {
            let articleID = components[2]
            let fileName = components[4]
            let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
            guard isSafeSegment(articleID),
                  isSafeSegment(fileName),
                  allowedAssetExtensions.contains(ext),
                  let (data, mime) = await provider.fetchAsset(articleID, fileName)
            else {
                return .error(404, "Not Found", message: "Asset not found")
            }
            return HTTPResponse(status: 200, statusText: "OK", contentType: mime, body: data)
        }

        return .error(404, "Not Found", message: "Unknown endpoint")
    }

    static func isSafeSegment(_ segment: String) -> Bool {
        guard !segment.isEmpty,
              !segment.contains(".."),
              !segment.contains("/"),
              !segment.contains("\\"),
              !segment.contains("\0")
        else { return false }
        return true
    }

    static func isAuthorized(headers: [String: String], expectedToken: String) -> Bool {
        guard let auth = headers["authorization"],
              auth.lowercased().hasPrefix("bearer ")
        else { return false }
        let provided = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        return constantTimeEquals(provided, expectedToken)
    }

    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= ab[i] ^ bb[i]
        }
        return diff == 0
    }

    // MARK: IP filtering & Tailscale detection

    static func extractHostString(from endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let addr):
            return "\(addr)"
        case .ipv6(let addr):
            return "\(addr)"
        case .name(let name, _):
            return name
        @unknown default:
            return nil
        }
    }

    /// Permits only loopback (`127.0.0.1`, `::1`) and Tailscale ranges (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`).
    static func isAllowedRemoteIP(_ rawIP: String) -> Bool {
        let ip = rawIP
            .split(separator: "%", maxSplits: 1).first.map(String.init) ?? rawIP
        let lower = ip.lowercased()

        if lower == "::1" || lower == "localhost" { return true }
        let ipv4Part = lower.hasPrefix("::ffff:") ? String(lower.dropFirst(7)) : lower
        if let v4 = parseIPv4(ipv4Part) {
            // 127.0.0.0/8
            if v4 & 0xFF00_0000 == 0x7F00_0000 { return true }
            // Tailscale CGNAT: 100.64.0.0/10 (100.64.0.0 – 100.127.255.255)
            if v4 & 0xFFC0_0000 == 0x6440_0000 { return true }
            return false
        }
        // Tailscale ULA IPv6: fd7a:115c:a1e0::/48
        if lower.hasPrefix("fd7a:115c:a1e0:") { return true }
        return false
    }

    private static func parseIPv4(_ s: String) -> UInt32? {
        let octets = s.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        var result: UInt32 = 0
        for part in octets {
            guard let byte = UInt32(part), byte <= 255 else { return nil }
            result = (result << 8) | byte
        }
        return result
    }

    /// Finds the local machine's Tailscale IPv4 address (`100.64.0.0/10`) via `getifaddrs`.
    static func detectTailscaleIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let addr = current.pointee.ifa_addr
            if let addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    if let v4 = parseIPv4(ip), (v4 & 0xFFC0_0000) == 0x6440_0000 {
                        return ip
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return nil
    }

    // MARK: Pairing helpers

    static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func pairingURLString(host: String, port: UInt16, token: String) -> String {
        let formattedHost = (host.contains(":") && !host.hasPrefix("[")) ? "[\(host)]" : host
        var comps = URLComponents()
        comps.scheme = "engram-sync"
        comps.host = "pair"
        comps.queryItems = [
            URLQueryItem(name: "url", value: "http://\(formattedHost):\(port)"),
            URLQueryItem(name: "token", value: token),
        ]
        return comps.string ?? ""
    }

    static func makeQRCodeImage(from string: String, size: CGFloat = 220) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let scaleX = size / output.extent.width
        let scaleY = size / output.extent.height
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        let rep = NSCIImageRep(ciImage: transformed)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    static func mimeType(for ext: String) -> String {
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "avif": return "image/avif"
        default: return "application/octet-stream"
        }
    }
}
