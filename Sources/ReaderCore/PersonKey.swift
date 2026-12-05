import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Hosts where a person lives under a path rather than at the host root.
/// Only the bare host counts: `x.blogspot.com` is a whole-host site (its own
/// origin), while `blogspot.com/x` is path-based. For these hosts the key keeps
/// the first path segment only (`medium.com/@jan`, `github.com/user`), and the
/// origin's `/.well-known/` files aren't the person's, so they are never probed.
/// Keep this set small; add a host only when people really live under its paths.
public enum SharedHosts {
    public static let pathBased: Set<String> = [
        "medium.com", "github.com", "tumblr.com", "wordpress.com", "blogspot.com",
    ]
}

/// One person, keyed by their site: scheme-less lowercase host plus path, no
/// trailing slash, no `www.`, no query or fragment.
public struct PersonKey: Hashable, Codable, Sendable {
    public let raw: String

    /// Nil for anything that isn't an http(s) URL with a host, and for hosts on the phone's own network
    /// (see `isLocalHost`): a followed site must never point the app at a router or printer.
    public init?(site: URL) {
        guard let scheme = site.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = site.host(percentEncoded: false)?.lowercased()
        else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, !Self.isLocalHost(host) else { return nil }
        var segments = site.path.split(separator: "/").map(String.init)
        if SharedHosts.pathBased.contains(host) {
            // A bare shared host (no first segment) isn't a person.
            guard let first = segments.first else { return nil }
            segments = [first]
        }
        if host.contains(":") { host = "[\(host)]" }  // IPv6 literal
        // The key carries no scheme and the app only fetches https, so drop 443 and 80 whatever the scheme.
        if let port = site.port, port != 443, port != 80 { host += ":\(port)" }
        self.raw = ([host] + segments).joined(separator: "/")
    }

    /// True for `localhost`, `*.local`, and IP literals that are loopback, private, link-local or unspecified:
    /// 127/8, 10/8, 172.16/12, 192.168/16, 169.254/16, 0/8, multicast 224/4, 255.255.255.255, ::1, ::, fe80::/10, fc00::/7, and IPv4-mapped forms of these.
    /// Takes a bare host, with or without IPv6 brackets or a trailing dot.
    public static func isLocalHost(_ host: String) -> Bool {
        var h = host.lowercased()
        if h.hasPrefix("["), h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        if h.hasSuffix(".") { h.removeLast() }
        if h == "localhost" || h.hasSuffix(".localhost") || h == "local" || h.hasSuffix(".local") { return true }
        var v4 = in_addr()
        if !h.contains(":"), inet_aton(h, &v4) != 0 {
            return isLocalIPv4(UInt32(bigEndian: v4.s_addr))
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, h, &v6) == 1 else { return false }
        let b = withUnsafeBytes(of: v6) { Array($0) }
        if b[0..<15].allSatisfy({ $0 == 0 }) && (b[15] == 0 || b[15] == 1) { return true }      // :: and ::1
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return true }                               // fe80::/10
        if (b[0] & 0xfe) == 0xfc { return true }                                                // fc00::/7
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {               // ::ffff:a.b.c.d
            return isLocalIPv4(UInt32(b[12]) << 24 | UInt32(b[13]) << 16 | UInt32(b[14]) << 8 | UInt32(b[15]))
        }
        return false
    }

    private static func isLocalIPv4(_ a: UInt32) -> Bool {
        let first = a >> 24, second = (a >> 16) & 0xff
        if a == 0xFFFF_FFFF { return true }          // limited broadcast
        if (224...239).contains(first) { return true } // multicast, 224.0.0.0/4
        switch first {
        case 0, 10, 127: return true
        case 172: return (16...31).contains(second)
        case 192: return second == 168
        case 169: return second == 254
        default: return false
        }
    }

    private var host: Substring { raw.prefix { $0 != "/" } }

    /// True when the person lives under a path on a shared host.
    public var isPathBased: Bool { SharedHosts.pathBased.contains(String(host)) }

    /// Where to look for `/.well-known/` SocialSpec files; nil on path-based shared hosts.
    /// Always https, even for a site that was linked over http: App Transport Security
    /// blocks cleartext, and Inspector probes http sites over https too.
    public var probeOrigin: URL? {
        isPathBased ? nil : URL(string: "https://\(host)")
    }
}
