import Foundation
import Testing
import Observation
@testable import ReaderCore
import SocialSpecCore
@testable import SocialReader

/// A `Fetching` that answers from a table keyed by absolute URL (anything else is a 404),
/// with optional per-URL delays and a request log.
private final class TableFetcher: Fetching, @unchecked Sendable {
    let routes: [String: String]
    let delays: [String: Duration]
    private let lock = NSLock()
    private var log: [String] = []
    init(_ routes: [String: String], delays: [String: Duration] = [:]) { self.routes = routes; self.delays = delays }
    func count(_ url: String) -> Int { lock.withLock { log.filter { $0 == url }.count } }
    func get(_ url: URL, headers: [String: String]) async -> FetchResult {
        lock.withLock { log.append(url.absoluteString) }
        if let d = delays[url.absoluteString] { try? await Task.sleep(for: d) }
        guard let body = routes[url.absoluteString] else {
            return FetchResult(status: 404, body: Data(), finalURL: url, contentType: "text/html")
        }
        return FetchResult(status: 200, body: Data(body.utf8), finalURL: url, contentType: "text/plain")
    }
}

private func rss(_ title: String, date: String = "Mon, 01 Dec 2026 10:00:00 +0000") -> String {
    "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title>\(title)</title><item><guid>a</guid><title>A</title><pubDate>\(date)</pubDate></item></channel></rss>"
}

private struct NoExtractor: ArticleExtracting {
    func extract(html: String, url: URL) async -> ExtractedArticle? { nil }
}

private let opml = """
<?xml version="1.0"?><opml version="2.0"><head><title>f</title></head><body>
<outline type="rss" text="Bob" xmlUrl="https://bob.example/feed.xml" htmlUrl="https://bob.example"/>
<outline type="rss" text="Cy" xmlUrl="https://cy.example/feed.xml" htmlUrl="https://cy.example"/>
</body></opml>
"""

private func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("appmodel-\(UUID().uuidString)")
}

private func person(_ site: String, name: String, files: SocialFiles = [], newest: Double? = nil) -> Person {
    let url = URL(string: site)!
    return Person(id: PersonKey(site: url)!, name: name, site: url, files: files,
                  newestPost: newest.map { Date(timeIntervalSince1970: $0) })
}

@MainActor
struct AppModelTests {
    func model(_ routes: [String: String]) -> AppModel {
        AppModel(fetcher: TableFetcher(routes), directory: tempDir(), extractor: NoExtractor(), startersURL: nil)
    }

    fileprivate func model(_ fetcher: TableFetcher, startersURL: URL? = nil, deadline: Duration = .seconds(25)) -> AppModel {
        AppModel(fetcher: fetcher, directory: tempDir(), extractor: NoExtractor(), startersURL: startersURL,
                 refreshDeadline: deadline)
    }

    @Test func startFromSiteWithFollowingImportsIt() async throws {
        let m = model([
            "https://alice.example/.well-known/about.md": "---\ntitle: Alice\n---\nHi",
            "https://alice.example/.well-known/following.opml": opml,
        ])
        await m.start(from: URL(string: "https://alice.example")!)
        #expect(m.startError == nil)
        #expect(Set(m.follows.people.map(\.id.raw)) == ["bob.example", "cy.example"])
        await m.probeTask?.value
        // Bob and Cy have no files and no feed beyond the OPML's, so the probe finds nothing but still marks them probed.
        let bob = try #require(m.follows.people.first { $0.id.raw == "bob.example" })
        #expect(bob.name == "Bob")
        #expect(bob.probedAt != nil)
        #expect(bob.feed?.absoluteString == "https://bob.example/feed.xml")
    }

    @Test func startFromSiteWithoutFollowingFollowsThatPerson() async throws {
        let m = model(["https://alice.example/.well-known/about.md": "---\ntitle: Alice\nsummary: Hello\n---\nHi"])
        await m.start(from: URL(string: "https://alice.example")!)
        let p = try #require(m.follows.people.first)
        #expect(m.follows.people.count == 1)
        #expect(p.id.raw == "alice.example")
        #expect(p.name == "Alice")
        #expect(p.summary == "Hello")
        #expect(p.files == [.about])
        #expect(p.probedAt != nil)
    }

    /// Spec, Starting out: a SocialSpec person with no following list is followed, and their page is shown first.
    @Test func startFromASocialSpecPersonAsksToShowTheirPage() async throws {
        let m = model(["https://alice.example/.well-known/about.md": "---\ntitle: Alice\n---\nHi"])
        await m.start(from: URL(string: "https://alice.example")!)
        #expect(m.pendingPersonToShow?.raw == "alice.example")
    }

    @Test func startFromAFollowingListShowsNoOneInParticular() async throws {
        let m = model([
            "https://alice.example/.well-known/about.md": "---\ntitle: Alice\n---\nHi",
            "https://alice.example/.well-known/following.opml": opml,
        ])
        await m.start(from: URL(string: "https://alice.example")!)
        #expect(m.pendingPersonToShow == nil)
    }

    /// Following from a person page (the toolbar or the page's own button) fetches their posts for Latest right away.
    @Test func followingThePersonOnTheirPageRefreshesFeeds() async throws {
        let feed = "https://alice.example/feed.xml"
        let fetcher = TableFetcher([feed: rss("Alice")])
        let m = model(fetcher)
        let site = URL(string: "https://alice.example")!
        let key = try #require(PersonKey(site: site))
        let profile = PersonProfile(key: key, name: "Alice", summary: nil, site: site, files: [.about], about: nil,
                                    aboutBase: nil, following: nil, contact: nil, feed: URL(string: feed), unreachable: false)
        PersonView.Model().follow(key, profile: profile, app: m)
        #expect(m.follows.people.map(\.id) == [key])
        for _ in 0..<100 where m.feeds[URL(string: feed)!] == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(m.feeds[URL(string: feed)!]?.items.count == 1)
    }

    /// A late theme download must not switch the theme after the 25 s deadline has already reported a failure.
    @Test func aThemeThatArrivesAfterTheDeadlineIsNotSelected() async throws {
        let css = "https://late.example/t.css"
        let fetcher = TableFetcher([css: "/* Late: a theme */ body { color: #333 }"], delays: [css: .milliseconds(400)])
        let m = model(fetcher)
        let before = m.themes.current.id
        let message = await ThemeSheet.add(from: URL(string: css)!, themes: m.themes, fetcher: fetcher, deadline: .milliseconds(50))
        #expect(message != nil)
        try await Task.sleep(for: .milliseconds(700))
        #expect(m.themes.current.id == before)
    }

    @Test func aThemeThatArrivesInTimeIsSelected() async throws {
        let css = "https://ok.example/t.css"
        let fetcher = TableFetcher([css: "/* OK: a theme */ body { color: #333 }"])
        let m = model(fetcher)
        let message = await ThemeSheet.add(from: URL(string: css)!, themes: m.themes, fetcher: fetcher, deadline: .seconds(5))
        #expect(message == nil)
        #expect(m.themes.current.id != Theme.defaultID)
    }

    @Test func unreachableSiteShowsAPlainError() async {
        let m = model([:])
        await m.start(from: URL(string: "https://nowhere.example")!)
        #expect(m.follows.people.isEmpty)
        #expect(m.startError != nil)
    }

    @Test func notASiteShowsAPlainError() async {
        let m = model([:])
        await m.start(fromText: "not a site at all")
        #expect(m.startError != nil)
    }

    @Test func peopleOrderingAndNoProfileSection() {
        let a = person("https://a.example", name: "A", files: [.about], newest: 100)
        let b = person("https://b.example", name: "B", files: [.about], newest: 300)
        let c = person("https://c.example", name: "C", files: [.about])               // no posts, last in its section
        let d = person("https://d.example", name: "D", newest: 500)                   // no profile
        let e = person("https://e.example", name: "E")                                // no profile, no posts
        let s = AppModel.sections([a, b, c, d, e])
        #expect(s.count == 2)
        #expect(s[0].title == nil)
        #expect(s[0].people.map(\.name) == ["B", "A", "C"])
        #expect(s[1].title == "No SocialSpec profile yet")
        #expect(s[1].people.map(\.name) == ["D", "E"])
    }

    @Test func noProfileSectionOmittedWhenEmpty() {
        let s = AppModel.sections([person("https://a.example", name: "A", files: [.about])])
        #expect(s.count == 1)
        #expect(AppModel.sections([]).isEmpty)
    }

    // MARK: resume

    fileprivate func seed(_ m: AppModel, _ site: String, name: String, files: SocialFiles = [], probedAt: Date? = nil) -> PersonKey {
        let p = person(site, name: name, files: files)
        var q = p
        q.probedAt = probedAt
        m.follows.follow(q)
        return p.id
    }

    @Test func resumeProbesUnprobedPeopleAndFillsSummary() async throws {
        let m = model(["https://dave.example/.well-known/about.md": "---\nsummary: Hello there\n---\nHi"])
        let key = seed(m, "https://dave.example", name: "dave.example")
        m.resume()
        await m.probeTask?.value
        let p = try #require(m.follows.people.first { $0.id == key })
        #expect(p.summary == "Hello there")
        #expect(p.probedAt != nil)
        #expect(p.files == [.about])
    }

    @Test func resumeDoesNothingWhenEveryoneIsProbed() async {
        let f = TableFetcher([:])
        let m = model(f)
        _ = seed(m, "https://dave.example", name: "Dave", probedAt: Date())
        m.resume()
        #expect(m.probeTask == nil)
        #expect(f.count("https://dave.example/.well-known/about.md") == 0)
    }

    @Test func resumeIsSingleFlight() async {
        let about = "https://dave.example/.well-known/about.md"
        let f = TableFetcher([about: "---\nsummary: S\n---\n"], delays: [about: .milliseconds(300)])
        let m = model(f)
        _ = seed(m, "https://dave.example", name: "Dave")
        m.resume()
        m.resume()
        await m.probeTask?.value
        #expect(f.count(about) == 1)
    }

    // MARK: record's name and file rules

    @Test func probeKeepsListNameWhenOnlyAFeedTitleIsFound() async throws {
        let m = model(["https://bob.example/feed.xml": rss("Bob's Feed")])
        let key = seed(m, "https://bob.example", name: "Bob from the list")
        m.resume(); await m.probeTask?.value
        let p = try #require(m.follows.people.first { $0.id == key })
        #expect(p.name == "Bob from the list")
        #expect(p.probedAt != nil)
    }

    @Test func probeReplacesNameWithAboutTitle() async throws {
        let m = model(["https://bob.example/.well-known/about.md": "---\ntitle: Robert Real\n---\n"])
        let key = seed(m, "https://bob.example", name: "Bob from the list")
        m.resume(); await m.probeTask?.value
        #expect(m.follows.people.first { $0.id == key }?.name == "Robert Real")
    }

    @Test func probeReplacesAHostNameWithAFeedTitle() async throws {
        let m = model(["https://bob.example/feed.xml": rss("Bob's Feed")])
        let key = seed(m, "https://bob.example", name: "bob.example")
        m.resume(); await m.probeTask?.value
        #expect(m.follows.people.first { $0.id == key }?.name == "Bob's Feed")
    }

    private func profile(_ site: String, name: String, fromProfile: Bool, summary: String? = nil,
                         files: SocialFiles = [.about]) -> PersonProfile {
        let url = URL(string: site)!
        return PersonProfile(key: PersonKey(site: url)!, name: name, summary: summary, site: url, files: files,
                             about: nil, aboutBase: nil, following: nil, contact: nil, feed: nil,
                             unreachable: false, nameFromProfile: fromProfile)
    }

    @Test func recordNeverRenamesAnAlreadyProbedPerson() throws {
        let m = model([:])
        let key = seed(m, "https://bob.example", name: "Bob", files: [.contact], probedAt: Date())
        m.record(profile("https://bob.example", name: "Robert Real", fromProfile: true, summary: "New summary"))
        let p = try #require(m.follows.people.first { $0.id == key })
        #expect(p.name == "Bob")                       // name is locked once probed
        #expect(p.summary == "New summary")            // the rest still updates
        #expect(p.files == [.about, .contact])
    }

    @Test func recordRenamesAnUnprobedPersonFromAProfileName() throws {
        let m = model([:])
        let key = seed(m, "https://bob.example", name: "Bob")
        m.record(profile("https://bob.example", name: "Robert Real", fromProfile: true))
        #expect(m.follows.people.first { $0.id == key }?.name == "Robert Real")
    }

    @Test func recordDoesNothingForAnUnreachableProfile() throws {
        let m = model([:])
        let key = seed(m, "https://bob.example", name: "Bob")
        var pr = profile("https://bob.example", name: "bob.example", fromProfile: false)
        pr.unreachable = true
        m.record(pr)
        #expect(m.follows.people.first { $0.id == key }?.probedAt == nil)
    }

    @Test func probeUnionsFilesInsteadOfReplacing() async throws {
        let m = model(["https://bob.example/.well-known/about.md": "---\ntitle: Bob\n---\n"])
        let key = seed(m, "https://bob.example", name: "Bob", files: [.contact])
        m.resume(); await m.probeTask?.value
        #expect(m.follows.people.first { $0.id == key }?.files == [.about, .contact])
    }

    // MARK: refresh coalescing

    @Test func overlappingForcedRefreshRunsAgainAndIsAwaited() async throws {
        let feed = "https://bob.example/feed.xml"
        let f = TableFetcher([feed: rss("Bob")], delays: [feed: .milliseconds(200)])
        let m = model(f)
        var bob = person("https://bob.example", name: "Bob", files: [.about])
        bob.feed = URL(string: feed)
        bob.probedAt = Date()
        m.follows.follow(bob)
        async let first: Void = m.refreshAll(force: false)
        try await Task.sleep(for: .milliseconds(50))
        await m.refreshAll(force: true)          // arrives while the first is in flight
        await first
        #expect(f.count(feed) == 2)               // the forced call was not dropped
        #expect(m.follows.people.first?.newestPost != nil)
    }

    @Test func overlappingRefreshPicksUpFeedsAddedMeanwhile() async throws {
        let slow = "https://slow.example/feed.xml", late = "https://late.example/feed.xml"
        let f = TableFetcher([slow: rss("Slow"), late: rss("Late")], delays: [slow: .milliseconds(200)])
        let m = model(f)
        var a = person("https://slow.example", name: "Slow", files: [.about]); a.feed = URL(string: slow); a.probedAt = Date()
        m.follows.follow(a)
        async let first: Void = m.refreshAll(force: false)
        try await Task.sleep(for: .milliseconds(50))
        var b = person("https://late.example", name: "Late", files: [.about]); b.feed = URL(string: late); b.probedAt = Date()
        m.follows.follow(b)
        await m.refreshAll(force: false)
        await first
        #expect(f.count(late) == 1)
        #expect(m.follows.people.first { $0.name == "Late" }?.newestPost != nil)
    }

    // MARK: starters

    @Test func startWithStartersSetsIsStartingAndFollowsThem() async throws {
        let url = tempDir().appendingPathExtension("json")
        try Data("""
        [{"name":"Mike","site":"https://mike.example","files":["about"]}]
        """.utf8).write(to: url)
        let m = model(TableFetcher([:]), startersURL: url)
        m.startWithStarters()
        #expect(m.isStarting)
        #expect(m.follows.people.count == 1)
        await m.startTask?.value
        #expect(!m.isStarting)
    }

    // MARK: round 2

    @Test func forcedRefreshJoiningBeforeTheLoopStartsIsKept() async throws {
        let feed = "https://bob.example/feed.xml"
        let f = TableFetcher([feed: rss("Bob")])
        let m = model(f)
        var bob = person("https://bob.example", name: "Bob", files: [.about]); bob.feed = URL(string: feed); bob.probedAt = Date()
        m.follows.follow(bob)
        await m.refreshAll(force: false)          // warms the cache: the feed is now fresh
        #expect(f.count(feed) == 1)
        let first = Task { await m.refreshAll(force: false) }
        await Task.yield()                        // lets `first` start and create the loop task, which has not run yet
        await m.refreshAll(force: true)           // joins before the loop's first pass
        await first.value
        // One pass that honours the force (a plain pass would skip the fresh feed and fetch nothing).
        #expect(f.count(feed) == 2)
    }

    /// Waits until the first refresh has really started, so the next call is a joiner (a bare `yield` can lose that race).
    private func waitUntilRefreshing(_ m: AppModel) async {
        for _ in 0..<200 where !m.isRefreshing { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func joinerStopsWaitingAtTheDeadline() async throws {
        let feed = "https://bob.example/feed.xml"
        let f = TableFetcher([feed: rss("Bob")], delays: [feed: .seconds(1)])
        let m = model(f, deadline: .milliseconds(1500))
        var bob = person("https://bob.example", name: "Bob", files: [.about]); bob.feed = URL(string: feed); bob.probedAt = Date()
        m.follows.follow(bob)
        let clock = ContinuousClock()
        let start = clock.now
        let first = Task { await m.refreshAll(force: false); return clock.now - start }
        await waitUntilRefreshing(m)
        let joinerStart = clock.now
        await m.refreshAll(force: true)           // pass 1 (1 s) + forced pass 2 (1 s) = 2 s
        let joinerWaited = clock.now - joinerStart
        let firstTook = await first.value
        #expect(joinerWaited < firstTook)         // gave up at the 1.5 s deadline, before the loop finished
        #expect(joinerWaited < .milliseconds(1800))
    }

    @Test func noRerunAfterAPassThatTimedOut() async throws {
        let feed = "https://bob.example/feed.xml"
        let f = TableFetcher([feed: rss("Bob")], delays: [feed: .seconds(1)])
        let m = model(f, deadline: .milliseconds(400))
        var bob = person("https://bob.example", name: "Bob", files: [.about]); bob.feed = URL(string: feed); bob.probedAt = Date()
        m.follows.follow(bob)
        let first = Task { await m.refreshAll(force: false) }
        await waitUntilRefreshing(m)
        await m.refreshAll(force: true)
        await first.value
        #expect(f.count(feed) == 1)
    }

    @Test func startWithStartersShowsAnErrorWhenTheListIsEmpty() {
        let url = tempDir().appendingPathExtension("json")
        try? Data("[]".utf8).write(to: url)
        let m = model(TableFetcher([:]), startersURL: url)
        m.startWithStarters()
        #expect(m.startError == "Couldn't load the starter list")
        #expect(!m.isStarting)
        #expect(m.follows.people.isEmpty)
        let missing = model(TableFetcher([:]), startersURL: nil)
        missing.startWithStarters()
        #expect(missing.startError == "Couldn't load the starter list")
    }

    // MARK: re-probing

    private func days(_ n: Double) -> Date { Date().addingTimeInterval(-n * 86_400) }

    @Test func resumeReprobesAWeekOldProbe() async throws {
        let about = "https://bob.example/.well-known/about.md"
        let f = TableFetcher([about: "---\nsummary: Fresh\n---\n"])
        let m = model(f)
        let key = seed(m, "https://bob.example", name: "Bob", files: [.about], probedAt: days(8))
        m.resume(); await m.probeTask?.value
        #expect(f.count(about) == 1)
        let p = try #require(m.follows.people.first { $0.id == key })
        #expect(p.summary == "Fresh")
        #expect(p.probedAt! > days(1))
    }

    @Test func resumeReprobesProbedPeopleWithNoFilesAfterADay() async {
        let about = "https://bob.example/.well-known/about.md"
        let f = TableFetcher([about: "---\ntitle: Bob\n---\n"])
        let m = model(f)
        _ = seed(m, "https://bob.example", name: "Bob", probedAt: days(2))
        m.resume(); await m.probeTask?.value
        #expect(f.count(about) == 1)
        #expect(m.follows.people.first?.files == [.about])
    }

    @Test func resumeLeavesRecentProbesAlone() {
        let f = TableFetcher([:])
        let m = model(f)
        _ = seed(m, "https://a.example", name: "A", files: [.about], probedAt: days(6))
        _ = seed(m, "https://b.example", name: "B", probedAt: Date().addingTimeInterval(-3600))   // no files, but probed an hour ago
        m.resume()
        #expect(m.probeTask == nil)
    }

    // MARK: backoff and names

    @Test func noFilesBackoffIsOneThenThreeThenSevenDays() {
        func p(misses: Int?, ageDays: Double) -> Person {
            var q = person("https://bob.example", name: "Bob"); q.probedAt = days(ageDays); q.probeMisses = misses; return q
        }
        let now = Date()
        #expect(!AppModel.needsProbe(p(misses: 1, ageDays: 0.5), now: now))
        #expect(AppModel.needsProbe(p(misses: 1, ageDays: 1.5), now: now))
        #expect(AppModel.needsProbe(p(misses: nil, ageDays: 1.5), now: now))      // old data: one day
        #expect(!AppModel.needsProbe(p(misses: 2, ageDays: 2), now: now))
        #expect(AppModel.needsProbe(p(misses: 2, ageDays: 3.5), now: now))
        #expect(!AppModel.needsProbe(p(misses: 3, ageDays: 6), now: now))
        #expect(AppModel.needsProbe(p(misses: 3, ageDays: 7.5), now: now))
        #expect(!AppModel.needsProbe(p(misses: 9, ageDays: 6), now: now))        // stays at seven
    }

    @Test func recordCountsMissesAndResetsWhenFilesAreFound() throws {
        let m = model([:])
        let key = seed(m, "https://bob.example", name: "Bob")
        func misses() -> Int? { m.follows.people.first { $0.id == key }?.probeMisses }
        m.record(profile("https://bob.example", name: "bob.example", fromProfile: false, files: []))
        #expect(misses() == 1)
        m.record(profile("https://bob.example", name: "bob.example", fromProfile: false, files: []))
        #expect(misses() == 2)
        m.record(profile("https://bob.example", name: "Bob", fromProfile: true, files: [.about]))
        #expect(misses() == nil)
    }

    @Test func oldFollowDataWithoutProbeMissesStillDecodes() throws {
        let p = person("https://bob.example", name: "Bob")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String: Any]
        json["probeMisses"] = nil
        let back = try JSONDecoder().decode(Person.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(back.probeMisses == nil)
    }

    @Test func recordFixesAHostNameOnAProbedPersonFromAProfileName() throws {
        let m = model([:])
        let key = seed(m, "https://bob.example", name: "bob.example", files: [], probedAt: Date())
        m.record(profile("https://bob.example", name: "Robert Real", fromProfile: true))
        #expect(m.follows.people.first { $0.id == key }?.name == "Robert Real")
        let key2 = seed(m, "https://cy.example", name: "", files: [], probedAt: Date())
        m.record(profile("https://cy.example", name: "Cy Real", fromProfile: true))
        #expect(m.follows.people.first { $0.id == key2 }?.name == "Cy Real")
        // a feed title never replaces it
        let key3 = seed(m, "https://di.example", name: "di.example", files: [], probedAt: Date())
        m.record(profile("https://di.example", name: "Di's Feed", fromProfile: false))
        #expect(m.follows.people.first { $0.id == key3 }?.name == "di.example")
    }

    // MARK: fewer refreshes and probes

    @Test func aRecentProbeAttemptIsNotRepeatedWithinFifteenMinutes() {
        var p = person("https://bob.example", name: "Bob")
        let now = Date()
        #expect(AppModel.needsProbe(p, now: now))
        p.lastProbeAttempt = now.addingTimeInterval(-300)
        #expect(!AppModel.needsProbe(p, now: now))
        p.lastProbeAttempt = now.addingTimeInterval(-1200)
        #expect(AppModel.needsProbe(p, now: now))
    }

    @Test func probingStampsTheAttemptSoAnUnreachableSiteIsNotRetriedAtOnce() async throws {
        let f = TableFetcher([:])
        let m = model(f)
        let key = seed(m, "https://bob.example", name: "Bob")
        m.resume(); await m.probeTask?.value
        #expect(m.follows.people.first { $0.id == key }?.lastProbeAttempt != nil)
        let about = "https://bob.example/.well-known/about.md"
        let before = f.count(about)
        #expect(before == 1)
        let task = m.probeTask
        m.resume()                                   // inside the 15 minute gap: no new pass
        #expect(m.probeTask == task)
        await m.probeTask?.value
        #expect(f.count(about) == before)
        // After the gap it is tried again.
        m.follows.update(key) { $0.lastProbeAttempt = Date().addingTimeInterval(-1200); $0.probedAt = days(2) }
        m.resume(); await m.probeTask?.value
        #expect(f.count(about) == before + 1)
    }

    @Test func refreshAllWithNothingStaleDoesNoWork() async throws {
        let feed = "https://bob.example/feed.xml"
        let f = TableFetcher([feed: rss("Bob")])
        let m = model(f)
        var bob = person("https://bob.example", name: "Bob", files: [.about]); bob.feed = URL(string: feed); bob.probedAt = Date()
        m.follows.follow(bob)
        await m.refreshAll(force: false)
        #expect(f.count(feed) == 1)
        await m.refreshAll(force: false)
        #expect(f.count(feed) == 1)
        #expect(!m.needsRerun)
        await m.refreshAll(force: true)
        #expect(f.count(feed) == 2)
    }

    @Test func latestListingIsCachedAndFollowsNameChanges() async throws {
        let feed = "https://bob.example/feed.xml"
        let m = model(TableFetcher([feed: rss("Bob")]))
        var bob = person("https://bob.example", name: "Bob", files: [.about]); bob.feed = URL(string: feed); bob.probedAt = Date()
        m.follows.follow(bob)
        await m.refreshAll(force: false)
        #expect(m.latestListing.rows.first?.personName == "Bob")
        m.follows.update(bob.id) { $0.name = "Robert" }
        #expect(m.latestListing.rows.first?.personName == "Robert")
    }

    @Test func theCachedListingReRendersWhenFeedsChange() async throws {
        let m = model([:])
        var bob = person("https://bob.example", name: "Bob", files: [.about])
        bob.feed = URL(string: "https://bob.example/feed.xml")
        m.follows.follow(bob)
        _ = m.latestListing                          // primes the cache; the next read is a cache hit
        var fired = false
        withObservationTracking { _ = m.latestListing } onChange: { fired = true }
        #expect(!fired)
        m.setFeeds([:])
        #expect(fired)
    }
}

@MainActor
struct ImportFollowingTests {
    @Test func importsAndReportsAddedAndSkipped() async {
        let f = TableFetcher(["https://x.example/following.opml": opml])
        let model = AppModel(fetcher: f, directory: tempDir(), extractor: NoExtractor(), startersURL: nil)
        model.follows.follow(person("https://bob.example", name: "Bob"))
        let msg = await model.importFollowing(fromText: "x.example/following.opml")
        #expect(msg == "Added 1, skipped 1")
        #expect(model.follows.people.count == 2)
        #expect(SettingsView.peopleCount(1) == "1 person")
        #expect(SettingsView.peopleCount(2) == "2 people")
    }

    @Test func summaryCountsEntriesSkippedForBeingOverTheLimit() {
        let r = ImportResult(added: 2, skippedDuplicates: 1, skippedInvalid: 1, skippedOverLimit: 3)
        #expect(AppModel.importSummary(r) == "Added 2, skipped 5")
    }

    @Test func plainMessagesOnFailure() async {
        let f = TableFetcher([:])
        let model = AppModel(fetcher: f, directory: tempDir(), extractor: NoExtractor(), startersURL: nil)
        #expect(await model.importFollowing(fromText: "nope.example/x.opml") == "Couldn't fetch that list.")
        #expect(await model.importFollowing(fromText: "not a url") == "That doesn't look like a web address.")
    }
}
