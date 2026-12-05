import Foundation
import SocialSpecCore

/// Everything the person page and the home list need about one person.
public struct PersonProfile: Sendable {
    public var key: PersonKey
    public var name: String
    public var summary: String?
    public var site: URL
    public var files: SocialFiles
    public var about: AboutDocument?
    public var aboutBase: URL?
    public var following: OPMLDocument?
    public var contact: ContactCard?
    public var feed: URL?
    public var unreachable: Bool
    /// True when `name` came from about.md or the contact card rather than the feed title or host.
    public var nameFromProfile: Bool = false
}

/// Probes a person's site (unless it is a shared host) and works out a display name.
public struct PersonLoader: Sendable {
    let fetcher: Fetching
    let deadline: Duration

    public init(fetcher: Fetching, deadline: Duration = .seconds(25)) {
        self.fetcher = fetcher
        self.deadline = deadline
    }

    public func load(_ key: PersonKey, site: URL, knownFeed: URL?) async -> PersonProfile {
        let fetcher = self.fetcher
        let limit = deadline
        let result = await Deadline.run(limit) {
            await Self.loadUnbounded(key, site: site, knownFeed: knownFeed, fetcher: fetcher, deadline: limit)
        }
        return result ?? PersonProfile(key: key, name: Self.hostName(key, site), summary: nil, site: site, files: [],
                                       about: nil, aboutBase: nil, following: nil, contact: nil,
                                       feed: knownFeed, unreachable: true)
    }

    static func hostName(_ key: PersonKey, _ site: URL) -> String { site.host() ?? key.raw }

    private static func loadUnbounded(_ key: PersonKey, site: URL, knownFeed: URL?, fetcher: Fetching,
                                      deadline: Duration) async -> PersonProfile {
        var probe: SiteProbe?
        if !key.isPathBased, let origin = key.probeOrigin {
            probe = await Prober.probe(origin, using: fetcher)
        }
        let parsed = probe.map(ParsedSite.init)
        var files: SocialFiles = []
        if probe?.about != nil { files.insert(.about) }
        if probe?.following != nil { files.insert(.following) }
        if probe?.contact != nil { files.insert(.contact) }
        let feed = probe?.feedURL ?? knownFeed

        // Name: about.md front matter title/name, first heading, contact FN, feed title, host.
        var name: String?
        var summary: String?
        if let text = probe?.about {
            let fm = FrontMatter.split(text)
            name = clean(fm.meta["title"]) ?? clean(fm.meta["name"]) ?? firstHeading(fm.body)
            summary = clean(fm.meta["summary"], max: 280) ?? clean(fm.meta["description"], max: 280)
        }
        if name == nil { name = clean(parsed?.contact?.name) }
        let nameFromProfile = name != nil
        if name == nil, let feed, probe?.unreachable != true {
            name = await feedTitle(feed, fetcher: fetcher, deadline: deadline)
        }
        return PersonProfile(key: key, name: name ?? hostName(key, site), summary: summary, site: site, files: files,
                             about: parsed?.about, aboutBase: probe?.aboutURL ?? probe?.origin,
                             following: parsed?.following, contact: parsed?.contact, feed: feed,
                             unreachable: probe?.unreachable ?? false, nameFromProfile: nameFromProfile)
    }

    /// Whitespace and control characters become single spaces; at most `max` characters.
    private static func clean(_ s: String?, max: Int = 120) -> String? {
        guard let s else { return nil }
        var out = ""
        var pendingSpace = false
        for ch in s {
            if ch.isWhitespace || ch.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
                pendingSpace = true
            } else {
                if pendingSpace, !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.append(ch)
            }
        }
        if out.isEmpty { return nil }
        return out.count > max ? String(out.prefix(max - 1)) + "…" : out
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func firstHeading(_ body: String) -> String? {
        for line in body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if let m = line.wholeMatch(of: /#[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*/), let t = clean(String(m.1)) { return t }
        }
        return nil
    }

    private static func feedTitle(_ url: URL, fetcher: Fetching, deadline: Duration) async -> String? {
        let title: String?? = await Deadline.run(deadline) {
            let r = await fetcher.get(url)
            guard r.status == 200, let text = r.text else { return nil }
            return FeedParser.parse(text, baseURL: r.finalURL, maxItems: 1)?.title
        }
        return clean(title ?? nil)
    }
}
