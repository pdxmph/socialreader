import Foundation
import Observation
import ReaderCore
import SocialSpecCore

/// The app's shared state: the following list, themes, feed cache and the loaders on top of one fetcher.
@MainActor @Observable
final class AppModel {
    static let noProfileTitle = "No SocialSpec profile yet"
    static let refreshDeadline: Duration = .seconds(25)
    static let probeConcurrency = 6

    let follows: FollowStore
    let themes: ThemeStore
    let cache: FeedCache
    let refresher: Refresher
    let loader: PersonLoader
    let pipeline: ReaderPipeline
    @ObservationIgnored private let fetcher: Fetching
    @ObservationIgnored private let startersURL: URL?

    /// Cached feeds by URL, as of the last refresh.
    private(set) var feeds: [URL: CachedFeed] = [:]
    private(set) var isStarting = false
    private(set) var isRefreshing = false
    /// A plain message when the last start failed; nil otherwise.
    var startError: String?
    /// The background probe started by `start`; tests await it.
    @ObservationIgnored private(set) var probeTask: Task<Void, Never>?

    /// The real app: Application Support/SocialReader/{follows,feeds,themes}.
    convenience init() {
        let root = URL.applicationSupportDirectory.appendingPathComponent("SocialReader", isDirectory: true)
        self.init(fetcher: ReaderCore.makeFetcher(), directory: root, extractor: ReadabilityExtractor(),
                  startersURL: Bundle.main.url(forResource: "starters", withExtension: "json"))
    }

    init(fetcher: Fetching, directory: URL, extractor: ArticleExtracting, startersURL: URL?) {
        self.fetcher = fetcher
        self.startersURL = startersURL
        follows = FollowStore(directory: directory.appendingPathComponent("follows", isDirectory: true))
        themes = ThemeStore(directory: directory.appendingPathComponent("themes", isDirectory: true))
        cache = FeedCache(directory: directory.appendingPathComponent("feeds", isDirectory: true))
        refresher = Refresher(fetcher: fetcher, cache: cache)
        loader = PersonLoader(fetcher: fetcher)
        pipeline = ReaderPipeline(fetcher: fetcher, extractor: extractor, sanitizer: Sanitizer())
    }

    // MARK: Starting out

    /// What the user typed: a bare host or a URL. Anything that isn't an http(s) site gives a plain error.
    func start(fromText text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let withScheme = t.contains("://") ? t : "https://" + t
        guard !t.isEmpty, !t.contains(" "), let url = URL(string: withScheme), PersonKey(site: url) != nil,
              url.host(percentEncoded: false)?.contains(".") == true else {
            startError = "That doesn't look like a website address. Try something like example.com."
            return
        }
        await start(from: url)
    }

    /// Probes the site. A following list becomes the start of your list; otherwise the person is followed.
    func start(from site: URL) async {
        guard let key = PersonKey(site: site) else {
            startError = "That doesn't look like a website address."
            return
        }
        isStarting = true
        startError = nil
        defer { isStarting = false }
        let host = site.host(percentEncoded: false) ?? key.raw
        let profile = await loader.load(key, site: site, knownFeed: nil)
        if profile.unreachable {
            startError = "Couldn't reach \(host). Check the address and your connection."
            return
        }
        if profile.following != nil, let origin = key.probeOrigin {
            let url = origin.appending(path: ".well-known/following.opml")
            let r = await fetcher.get(url)
            if r.status == 200, let text = r.text {
                let result = follows.importOPML(text)
                if result.added == 0 && follows.people.isEmpty {
                    startError = "\(host)'s following list had no sites we could use."
                    return
                }
            }
        } else {
            guard !profile.files.isEmpty || profile.feed != nil else {
                startError = "\(host) doesn't publish a SocialSpec profile or a feed we could find."
                return
            }
            follows.follow(Person(id: key, name: profile.name, site: site, feed: profile.feed,
                                  files: profile.files, probedAt: Date(), summary: profile.summary))
        }
        guard !follows.people.isEmpty else {
            startError = "Couldn't read \(host)'s following list."
            return
        }
        record(profile)
        startProbing()
        Task { await refreshAll(force: false) }
    }

    /// Follows everyone in the bundled starters.json.
    func startWithStarters() {
        guard let startersURL else { return }
        for p in Starters.load(from: startersURL) { follows.follow(p) }
        startProbing()
        Task { await refreshAll(force: false) }
    }

    // MARK: Probing

    private func startProbing() {
        probeTask = Task { await probeUnprobed() }
    }

    /// Fills in name, files, feed and probedAt for everyone not yet probed, six at a time.
    func probeUnprobed() async {
        let todo = follows.people.filter { $0.probedAt == nil }.map { ($0.id, $0.site, $0.feed) }
        guard !todo.isEmpty else { return }
        let loader = self.loader
        await withTaskGroup(of: PersonProfile.self) { group in
            var next = 0
            func addNext() {
                guard next < todo.count else { return }
                let (key, site, feed) = todo[next]; next += 1
                group.addTask { await loader.load(key, site: site, knownFeed: feed) }
            }
            for _ in 0..<Self.probeConcurrency { addNext() }
            while let profile = await group.next() {
                record(profile)
                addNext()
            }
        }
        await refreshAll(force: false)
    }

    /// Writes what a probe learned into the follow list. An unreachable probe changes nothing, so it is retried.
    private func record(_ profile: PersonProfile) {
        guard !profile.unreachable else { return }
        let host = profile.site.host(percentEncoded: false) ?? profile.key.raw
        follows.update(profile.key) { p in
            // Keep the name the list gave us when the probe found nothing better than the host.
            if profile.name != host || p.name.isEmpty { p.name = profile.name }
            p.summary = profile.summary
            p.files = profile.files
            p.feed = profile.feed ?? p.feed
            p.probedAt = Date()
        }
    }

    // MARK: Refreshing

    /// Refreshes every followed feed (stale ones, or all with `force`) within 25 s, then updates newest-post dates.
    func refreshAll(force: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let urls = follows.people.compactMap(\.feed)
        guard !urls.isEmpty else { return }
        let refresher = self.refresher
        var result = await Deadline.run(Self.refreshDeadline) { await refresher.refresh(urls, force: force) }
        if result == nil {
            // Out of time: show whatever is cached.
            var cached: [URL: CachedFeed] = [:]
            for u in urls { if let c = await cache.get(u) { cached[u] = c } }
            result = cached
        }
        feeds = result ?? [:]
        for p in follows.people {
            guard let u = p.feed, let newest = feeds[u]?.items.compactMap(\.date).max() else { continue }
            follows.update(p.id) { $0.newestPost = newest }
        }
    }

    // MARK: People list

    /// The People list: people with a profile first, then those without under a heading;
    /// each group newest post first, undated last, ties by name.
    static func sections(_ people: [Person]) -> [(title: String?, people: [Person])] {
        func sorted(_ ps: [Person]) -> [Person] {
            ps.sorted { a, b in
                switch (a.newestPost, b.newestPost) {
                case let (x?, y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
                }
            }
        }
        let withProfile = sorted(people.filter { !$0.files.isEmpty })
        let without = sorted(people.filter { $0.files.isEmpty })
        var out: [(title: String?, people: [Person])] = []
        if !withProfile.isEmpty { out.append((nil, withProfile)) }
        if !without.isEmpty { out.append((noProfileTitle, without)) }
        return out
    }
}
