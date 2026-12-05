import Foundation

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

    /// Nil for anything that isn't an http(s) URL with a host.
    public init?(site: URL) {
        guard let scheme = site.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = site.host(percentEncoded: false)?.lowercased(), !host.isEmpty
        else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if let port = site.port { host += ":\(port)" }
        var segments = site.path.split(separator: "/").map(String.init)
        if SharedHosts.pathBased.contains(host) { segments = Array(segments.prefix(1)) }
        self.raw = ([host] + segments).joined(separator: "/")
    }

    private var host: Substring { raw.prefix { $0 != "/" } }

    /// True when the person lives under a path on a shared host.
    public var isPathBased: Bool { SharedHosts.pathBased.contains(String(host)) }

    /// Where to look for `/.well-known/` SocialSpec files; nil on path-based shared hosts.
    public var probeOrigin: URL? {
        isPathBased ? nil : URL(string: "https://\(host)")
    }
}
