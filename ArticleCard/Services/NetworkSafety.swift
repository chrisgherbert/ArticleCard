import Foundation

public enum LinkError: LocalizedError, Equatable {
    case notWebLink
    case privateAddress
    case tooLarge
    case wrongType
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notWebLink: return "Only http and https links are accepted."
        case .privateAddress: return "Links to this Mac or a private network are not accepted."
        case .tooLarge: return "The file is too large."
        case .wrongType: return "The file is not a supported image."
        case .failed(let why): return why
        }
    }
}

/// Decides which addresses the app is willing to contact.
public enum HostSafety {
    /// Throws unless the link is http(s) to a public host.
    public static func validate(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { throw LinkError.notWebLink }
        guard isPublic(host: host) else { throw LinkError.privateAddress }
    }

    /// Quick check on the URL text alone, with no DNS lookup.
    public static func looksAcceptable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
            || host.hasSuffix(".internal") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") { return false }
        if !host.contains(".") && !host.contains(":") { return false }
        if let v4 = parseIPv4(host) { return !isPrivate(v4: v4) }
        if host.contains(":") { return !isPrivate(v6Text: host) }
        return true
    }

    /// Resolves the name and refuses it if any address is local or private.
    public static func isPublic(host rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard let probe = URL(string: "https://\(host.contains(":") ? "[\(host)]" : host)/"), looksAcceptable(probe) else { return false }

        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return false }
        defer { freeaddrinfo(result) }
        var seen = 0
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let info = node {
            defer { node = info.pointee.ai_next }
            guard let addr = info.pointee.ai_addr else { continue }
            if info.pointee.ai_family == AF_INET {
                let v4 = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                if isPrivate(v4: v4) { return false }
                seen += 1
            } else if info.pointee.ai_family == AF_INET6 {
                let bytes = addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p -> [UInt8] in
                    withUnsafeBytes(of: p.pointee.sin6_addr) { Array($0) }
                }
                if isPrivate(v6: bytes) { return false }
                seen += 1
            }
        }
        return seen > 0
    }

    static func parseIPv4(_ host: String) -> UInt32? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else {
            // Bare numbers such as "2130706433" are also IPv4 to most resolvers. Refuse them outright.
            if !host.isEmpty, host.allSatisfy({ $0.isNumber || $0 == "x" || $0 == "X" }) { return 0 }
            return nil
        }
        var value: UInt32 = 0
        for part in parts {
            guard let n = UInt32(part), n <= 255 else { return nil }
            value = value << 8 | n
        }
        return value
    }

    static func isPrivate(v4: UInt32) -> Bool {
        let a = v4 >> 24, b = (v4 >> 16) & 0xFF
        return a == 0 || a == 10 || a == 127 || a >= 224
            || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
            || (a == 100 && (64...127).contains(b)) || (a == 198 && (18...19).contains(b))
    }

    static func isPrivate(v6 b: [UInt8]) -> Bool {
        guard b.count == 16 else { return true }
        if b.allSatisfy({ $0 == 0 }) { return true }                                   // ::
        if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }              // ::1
        if b[0] & 0xFE == 0xFC { return true }                                          // fc00::/7
        if b[0] == 0xFE && b[1] & 0xC0 == 0x80 { return true }                          // fe80::/10
        if b[0] == 0xFF { return true }                                                 // multicast
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {        // ::ffff:a.b.c.d
            return isPrivate(v4: UInt32(b[12]) << 24 | UInt32(b[13]) << 16 | UInt32(b[14]) << 8 | UInt32(b[15]))
        }
        return false
    }

    static func isPrivate(v6Text: String) -> Bool {
        var addr = in6_addr()
        let text = v6Text.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard inet_pton(AF_INET6, text, &addr) == 1 else { return true }
        return isPrivate(v6: withUnsafeBytes(of: addr) { Array($0) })
    }
}

/// Downloads small files with a size cap, a host check on every hop, and no cookies or cache.
public final class SafeDownloader: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public static let shared = SafeDownloader()

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    public func data(from url: URL, maxBytes: Int, userAgent: String? = nil, referer: URL? = nil) async throws -> (Data, HTTPURLResponse) {
        try await Task.detached { try HostSafety.validate(url) }.value
        var request = URLRequest(url: url)
        request.setValue(userAgent ?? PageFetcher.userAgent, forHTTPHeaderField: "User-Agent")
        if let referer { request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw LinkError.failed("The server answered \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        if http.expectedContentLength > Int64(maxBytes) { throw LinkError.tooLarge }
        var data = Data()
        data.reserveCapacity(Int(max(0, min(http.expectedContentLength, Int64(maxBytes)))))
        for try await byte in bytes {
            data.append(byte)
            if data.count > maxBytes { throw LinkError.tooLarge }
        }
        return (data, http)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, (try? HostSafety.validate(url)) != nil else { return nil }
        return request
    }
}
