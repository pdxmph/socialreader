import Foundation
import Observation
import ReaderCore
import SocialSpecCore

/// The app's shared state: the following list, themes, feed cache and the loaders on top of one fetcher.
@MainActor @Observable
final class AppModel {
    static let noProfileTitle = "No SocialSpec profile yet"
    static let reprobeAfter: TimeInterval = 7 * 86_400
    /// How long to wait before probing someone with no SocialSpec files again: 1, then 3, then 7 days.
    static func reprobeEmptyAfter(misses: Int?) -> TimeInterval {
        switch misses ?? 0 {
        case ...1: return 86_400
        case 2: return 3 * 86_400
        default: return 7 * 86_400
        }
    }
    static let probeConcurrency = 6
    /// A probe that was tried (even unsuccessfully) is not tried again for this long.
    static let probeRetryGap: TimeInterval = 15 * 60

    let follows: FollowStore
    let themes: ThemeStore
    let cache: FeedCache
    let refresher: Refresher
    let loader: PersonLoader
    let pipeline: ReaderPipeline
    @ObservationIgnored let fetcher: Fetching
    @ObservationIgnored private let startersURL: URL?
    @ObservationIgnored let refreshDeadline: Duration

    /// Cached feeds by URL, as of the last refresh.
    private(set) var feeds: [URL: CachedFeed] = [:]
    private(set) var isStarting = false
    @ObservationIgnored private var feedsVersion = 0
    @ObservationIgnored private var listingKey: ListingKey?
    @ObservationIgnored private var listingCache = LatestListing(rows: [], unreachable: [])
    private struct ListingKey: Equatable {
        let version: Int
        let people: [Entry]
        struct Entry: Equatable { let id: PersonKey; let name: String; let feed: URL? }
    }

    /// The Latest tab's rows. Rebuilt only when the feeds or the people's names or feeds change.
    var latestListing: LatestListing {
        let key = ListingKey(version: feedsVersion,
                             people: follows.people.map { .init(id: $0.id, name: $0.name, feed: $0.feed) })
        if key != listingKey {
            listingCache = buildLatestListing(feeds, people: follows.people)
            listingKey = key
        }
        return listingCache
    }
    private(set) var isRefreshing = false
    /// The in-flight refresh loop; later callers join it instead of starting another.
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private(set) var needsRerun = false
    @ObservationIgnored private var rerunForce = false
    /// True while a probe pass is running; keeps `resume()` single-flight.
    @ObservationIgnored private var isProbing = false
    @ObservationIgnored private var probeGeneration = 0
    @ObservationIgnored private(set) var startTask: Task<Void, Never>?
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

    init(fetcher: Fetching, directory: URL, extractor: ArticleExtracting, startersURL: URL?,
         refreshDeadline: Duration = .seconds(25)) {
        self.fetcher = fetcher
        self.refreshDeadline = refreshDeadline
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
        if let following = profile.following {
            let result = follows.importOPML(following)
            if result.added == 0 && follows.people.isEmpty {
                startError = "\(host)'s following list had no sites we could use."
                return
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
        follows.batch { record(profile) }
        startProbing()
        Task { await refreshAll(force: false) }
    }

    /// Follows everyone in the bundled starters.json.
    func startWithStarters() {
        guard !isStarting else { return }
        let starters = startersURL.map { Starters.load(from: $0) } ?? []
        guard !starters.isEmpty else {
            startError = "Couldn't load the starter list"
            return
        }
        isStarting = true
        startError = nil
        probeTask?.cancel()
        follows.batch { for p in starters { follows.follow(p) } }
        startProbing()
        startTask = Task {
            await refreshAll(force: false)
            isStarting = false
        }
    }

    // MARK: Importing

    /// Merges a following list from a URL (a bare host works too). Returns what to tell the person.
    func importFollowing(fromText text: String) async -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" "), let url = URL(string: t.contains("://") ? t : "https://" + t),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil else {
            return "That doesn't look like a web address."
        }
        let fetcher = self.fetcher
        let r = await Deadline.run(refreshDeadline) { await fetcher.get(url, headers: ["Accept": "text/x-opml, text/xml, */*;q=0.5"]) }
        guard let r, (200..<300).contains(r.status), let body = r.text else { return "Couldn't fetch that list." }
        let result = follows.importOPML(body)
        if result.added == 0 && result.skippedDuplicates == 0 && result.skippedInvalid == 0 {
            return "Couldn't find any sites in that file."
        }
        if result.added > 0 {
            resume()
            Task { await refreshAll(force: false) }
        }
        return Self.importSummary(result)
    }

    static func importSummary(_ r: ImportResult) -> String {
        "Added \(r.added), skipped \(r.skippedDuplicates + r.skippedInvalid)"
    }

    // MARK: Importing

    /// Merges a following list from a URL (a bare host works too). Returns what to tell the person.
    func importFollowing(fromText text: String) async -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" "), let url = URL(string: t.contains("://") ? t : "https://" + t),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil else {
            return "That doesn't look like a web address."
        }
        let fetcher = self.fetcher
        let r = await Deadline.run(refreshDeadline) { await fetcher.get(url, headers: ["Accept": "text/x-opml, text/xml, */*;q=0.5"]) }
        guard let r, (200..<300).contains(r.status), let body = r.text else { return "Couldn't fetch that list." }
        let result = follows.importOPML(body)
        if result.added == 0 && result.skippedDuplicates == 0 && result.skippedInvalid == 0 {
            return "Couldn't find any sites in that file."
        }
        if result.added > 0 {
            resume()
            Task { await refreshAll(force: false) }
        }
        return Self.importSummary(result)
    }

    static func importSummary(_ r: ImportResult) -> String {
        "Added \(r.added), skipped \(r.skippedDuplicates + r.skippedInvalid)"
    }

    // MARK: Probing

    private func startProbing() {
        probeGeneration += 1
        let generation = probeGeneration
        isProbing = true
        probeTask = Task {
            await probeUnprobed()
            if generation == probeGeneration { isProbing = false }
        }
    }

    /// Picks probing back up after a launch (or an interrupted session): anyone still unprobed gets probed.
    /// Does nothing while a probe is already running.
    func resume() {
        let now = Date()
        guard !isProbing, follows.people.contains(where: { Self.needsProbe($0, now: now) }) else { return }
        startProbing()
    }

    /// Never probed; probed over a week ago; or probed without finding any file, once the backoff has passed.
    static func needsProbe(_ p: Person, now: Date) -> Bool {
        if let tried = p.lastProbeAttempt, now.timeIntervalSince(tried) < probeRetryGap { return false }
        guard let at = p.probedAt else { return true }
        let age = now.timeIntervalSince(at)
        return age > reprobeAfter || (p.files.isEmpty && age > reprobeEmptyAfter(misses: p.probeMisses))
    }

    /// Fills in name, files, feed and probedAt for everyone not yet probed, six at a time.
    func probeUnprobed() async {
        let now = Date()
        let todo = follows.people.filter { Self.needsProbe($0, now: now) }.map { ($0.id, $0.site, $0.feed) }
        guard !todo.isEmpty else { return }
        follows.batch {
            for (key, _, _) in todo { follows.update(key) { $0.lastProbeAttempt = now } }
        }
        let loader = self.loader
        var pending: [PersonProfile] = []
        func flush() {
            guard !pending.isEmpty else { return }
            follows.batch { for p in pending { record(p) } }
            pending.removeAll()
        }
        await withTaskGroup(of: PersonProfile.self) { group in
            var next = 0
            func addNext() {
                guard next < todo.count, !Task.isCancelled else { return }
                let (key, site, feed) = todo[next]; next += 1
                group.addTask { await loader.load(key, site: site, knownFeed: feed) }
            }
            for _ in 0..<Self.probeConcurrency { addNext() }
            while let profile = await group.next() {
                pending.append(profile)
                if pending.count >= 12 { flush() }
                addNext()
            }
        }
        flush()
        await refreshAll(force: false)
    }

    /// Writes what a probe learned into the follow list. An unreachable probe changes nothing, so it is retried.
    /// A profile name (about.md or contact card) replaces an unprobed person's name, or an empty or host-only one;
    /// a feed title or host never overwrites a real name.
    func record(_ profile: PersonProfile) {
        guard !profile.unreachable else { return }
        let host = profile.site.host(percentEncoded: false) ?? profile.key.raw
        follows.update(profile.key) { p in
            let placeholder = p.name.isEmpty || p.name == host
            if profile.nameFromProfile {
                if p.probedAt == nil || placeholder { p.name = profile.name }
            } else if p.probedAt == nil && placeholder {
                p.name = profile.name
            }
            if profile.files.isEmpty && p.files.isEmpty {
                p.probeMisses = (p.probeMisses ?? 0) + 1
            } else if !profile.files.isEmpty {
                p.probeMisses = nil
            }
            if let s = profile.summary { p.summary = s }
            p.files.formUnion(profile.files)
            p.feed = profile.feed ?? p.feed
            p.probedAt = Date()
        }
    }

    // MARK: Refreshing

    /// Refreshes every followed feed (stale ones, or all with `force`) within 25 s, then updates newest-post dates.
    /// A call that arrives while a refresh is running joins it and asks for one more pass (forced if any caller forced),
    /// so nothing is dropped.
    func refreshAll(force: Bool) async {
        // Nothing is stale: don't start a pass, and don't ask a running one for another.
        if !force && !hasStaleFeed() { return }
        if let running = refreshTask {
            needsRerun = true
            rerunForce = rerunForce || force
            // A joiner never waits longer than the deadline, however many passes the loop makes.
            _ = await Deadline.run(refreshDeadline) { await running.value }
            return
        }
        let task = Task { [self] in
            var force = force
            isRefreshing = true
            while true {
                force = force || rerunForce          // take what joined before this pass started
                needsRerun = false; rerunForce = false
                let timedOut = await refreshOnce(force: force)
                guard needsRerun, !timedOut else { break }
                force = false
            }
            needsRerun = false; rerunForce = false
            isRefreshing = false
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    /// True when any followed feed has not been fetched in the last 30 minutes (or not yet this session).
    private func hasStaleFeed() -> Bool {
        let now = Date()
        for url in follows.people.compactMap(\.feed) {
            guard let f = feeds[url], now.timeIntervalSince(f.fetchedAt) < Refresher.staleAfter else { return true }
        }
        return false
    }

    /// Returns true when the pass hit the deadline.
    private func refreshOnce(force: Bool) async -> Bool {
        let urls = follows.people.compactMap(\.feed)
        guard !urls.isEmpty else { return false }
        let refresher = self.refresher
        var result = await Deadline.run(refreshDeadline) { await refresher.refresh(urls, force: force) }
        let timedOut = result == nil
        if result == nil {
            // Out of time: show whatever is cached.
            var cached: [URL: CachedFeed] = [:]
            for u in urls { if let c = await cache.get(u) { cached[u] = c } }
            result = cached
        }
        feeds = result ?? [:]
        feedsVersion += 1
        follows.batch {
            for p in follows.people {
                guard let u = p.feed, let newest = feeds[u]?.items.compactMap(\.date).max() else { continue }
                follows.update(p.id) { $0.newestPost = newest }
            }
        }
        return timedOut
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
