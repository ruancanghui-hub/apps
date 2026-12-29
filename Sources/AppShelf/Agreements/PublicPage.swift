import Darwin
import Foundation

/// Checks in this type are local only, except for resolve, which runs on explicit probes.
enum PublicPage {
    enum Blocked: Error { case unsafeAddress }

    private static let credentials: Set<String> = [
        "access_token", "refresh_token", "token", "password", "authorization",
        "client_secret", "api_key", "apikey", "x-amz-signature", "x-goog-signature",
    ]

    static func url(_ raw: String) -> URL? {
        guard !raw.isEmpty, !raw.contains("\\"),
            raw.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
            let url = URL(string: raw),
            url.scheme?.lowercased() == "https",
            url.user == nil, url.password == nil,
            let host = url.host, !host.contains("%"),
            url.port.map({ (1...65535).contains($0) }) ?? true
        else { return nil }
        if url.query != nil,
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .contains(where: { credentials.contains($0.name.lowercased()) }) == true
        {
            return nil
        }
        let name = unbracket(host.lowercased())
        if let numeric = numericAddress(name) {
            return numeric ? url : nil
        }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last,
            !["local", "localhost", "internal", "localdomain", "lan", "home", "intranet", "arpa", "onion"].contains(
                tld),
            tld.contains(where: { $0.isLetter }),
            labels.allSatisfy({ label in
                !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                    && label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
            })
        else { return nil }
        return url
    }

    private static func unbracket(_ host: String) -> String {
        if host.first == "[", host.last == "]" { return String(host.dropFirst().dropLast()) }
        return host
    }

    private static func numericAddress(_ host: String) -> Bool? {
        var ipv4 = in_addr()
        if inet_aton(host, &ipv4) == 1 {
            // Disallow shorthand, hex and octal spellings accepted by some resolvers.
            let octets = host.split(separator: ".", omittingEmptySubsequences: false)
            guard octets.count == 4,
                octets.allSatisfy({ component in
                    guard let number = UInt8(component) else { return false }
                    return String(number) == component
                }), inet_pton(AF_INET, host, &ipv4) == 1
            else { return false }
            return isPublic(ipv4)
        }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, host, &ipv6) == 1 { return isPublic(ipv6) }
        return nil
    }

    private static func isPublic(_ address: in_addr) -> Bool {
        let number = UInt32(bigEndian: address.s_addr)
        let a = number >> 24
        let b = (number >> 16) & 255
        let c = (number >> 8) & 255
        if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
        if a == 100 && (64...127).contains(b) { return false }
        if a == 169 && b == 254 || a == 172 && (16...31).contains(b) { return false }
        if a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99)) { return false }
        if a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)) { return false }
        if a == 203 && b == 0 && c == 113 { return false }
        return true
    }

    private static func isPublic(_ address: in6_addr) -> Bool {
        // Global unicast only, excluding IPv4 embedding, special ranges and documentation space.
        withUnsafeBytes(of: address) { bytes in
            guard bytes[0] & 0xe0 == 0x20 else { return false }
            if bytes[0] == 0x20, bytes[1] == 0x02 { return false }
            if bytes[0] == 0x20, bytes[1] == 0x01 {
                if bytes[2] < 2 || (bytes[2] == 0x0d && bytes[3] == 0xb8) { return false }
            }
            return !(bytes[0] == 0x3f && bytes[1] == 0xff && bytes[2] < 0x10)
        }
    }

    /// Check every DNS answer. A hostname resolving to both public and private
    /// destinations is unsafe even if the first answer is public.
    static func resolve(_ url: URL) async throws {
        guard let name = url.host else { throw Blocked.unsafeAddress }
        let host = unbracket(name)
        if let allowed = numericAddress(host) {
            if !allowed { throw Blocked.unsafeAddress }
            return
        }
        try await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM
            var first: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &first) == 0, let head = first else {
                throw URLError(.cannotFindHost)
            }
            defer { freeaddrinfo(head) }
            var current = first
            while let entry = current?.pointee {
                guard let pointer = entry.ai_addr else { throw Blocked.unsafeAddress }
                let allowed: Bool
                switch entry.ai_family {
                case AF_INET:
                    allowed = pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                        isPublic($0.pointee.sin_addr)
                    }
                case AF_INET6:
                    allowed = pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                        isPublic($0.pointee.sin6_addr)
                    }
                default:
                    allowed = false
                }
                if !allowed { throw Blocked.unsafeAddress }
                current = entry.ai_next
            }
        }.value
    }
}
