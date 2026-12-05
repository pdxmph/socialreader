import Foundation

public enum Route: Equatable, Sendable {
    case person(PersonKey)
    case read(URL)
    case safari(URL)
    case external(URL)
    /// Not openable at all (`javascript:`, `data:`, `file:` and the like).
    case drop
}

/// Decides what a tapped link does. Links open only http(s), mailto and tel.
public struct LinkRouter: Sendable {
    public let known: Set<PersonKey>

    public init(known: Set<PersonKey>) { self.known = known }

    public func route(_ url: URL) -> Route {
        switch url.scheme?.lowercased() {
        case "mailto", "tel":
            return .external(url)
        case "http", "https":
            guard url.host(percentEncoded: false)?.isEmpty == false else { return .drop }
            if let key = PersonKey(site: url), known.contains(key), url.path.isEmpty || url.path == "/" {
                return .person(key)
            }
            // A path-based person (medium.com/@jan) is the page at that path.
            if let key = PersonKey(site: url), key.isPathBased, known.contains(key),
               url.path.split(separator: "/").count == 1 {
                return .person(key)
            }
            return .read(url)
        default:
            return .drop
        }
    }
}
