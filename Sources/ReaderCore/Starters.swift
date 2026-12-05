import Foundation

/// The built-in "Just look around" list: people whose sites publish at least one SocialSpec file.
/// Shipped as a data file (`starters.json`), so it can be replaced without a code change.
public enum Starters {
    /// One entry of `starters.json`.
    public struct Entry: Codable, Sendable, Hashable {
        public var name: String
        public var site: URL
        public var feed: URL?
        /// Which SocialSpec files the site publishes: "about", "following", "contact". Missing means all three.
        public var files: [String]?
        public init(name: String, site: URL, feed: URL? = nil, files: [String]? = nil) {
            self.name = name; self.site = site; self.feed = feed; self.files = files
        }

        public var socialFiles: SocialFiles {
            guard let files else { return [.about, .following, .contact] }
            var out: SocialFiles = []
            for f in files {
                switch f {
                case "about": out.insert(.about)
                case "following": out.insert(.following)
                case "contact": out.insert(.contact)
                default: break
                }
            }
            return out
        }
    }

    /// Most files first, then by name, then by site, so the output is stable.
    public static func sorted(_ entries: [Entry]) -> [Entry] {
        entries.sorted {
            let (a, b) = ($0.socialFiles.rawValue.nonzeroBitCount, $1.socialFiles.rawValue.nonzeroBitCount)
            if a != b { return a > b }
            let (n0, n1) = ($0.name.lowercased(), $1.name.lowercased())
            if n0 != n1 { return n0 < n1 }
            return $0.site.absoluteString < $1.site.absoluteString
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
                          files: e.socialFiles, addedAt: now, probedAt: nil)
        }
    }
}
