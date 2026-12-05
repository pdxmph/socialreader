import Foundation

/// The built-in "Just look around" list: people whose sites publish all three SocialSpec files.
/// Shipped as a data file (`starters.json`), so it can be replaced without a code change.
public enum Starters {
    /// One entry of `starters.json`.
    public struct Entry: Codable, Sendable, Hashable {
        public var name: String
        public var site: URL
        public var feed: URL?
        public init(name: String, site: URL, feed: URL? = nil) {
            self.name = name; self.site = site; self.feed = feed
        }
    }

    /// Reads the file; an unreadable or corrupt file gives an empty list. Entries with no usable site are skipped.
    public static func load(from url: URL) -> [Person] {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        let now = Date()
        return entries.compactMap { e in
            guard let key = PersonKey(site: e.site) else { return nil }
            return Person(id: key, name: e.name, site: e.site, feed: e.feed,
                          files: [.about, .following, .contact], addedAt: now, probedAt: nil)
        }
    }
}
