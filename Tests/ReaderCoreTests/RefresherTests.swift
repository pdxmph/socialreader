import Testing
import Foundation
import SocialSpecCore
@testable import ReaderCore

struct RefresherTests {
    static func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)")
    }

    static func rss(_ items: [(String, String)]) -> String {
        let body = items.map { "<item><guid>\($0.0)</guid><title>T-\($0.0)</title><link>https://dave.example/\($0.0)</link><pubDate>\($0.1)</pubDate></item>" }.joined()
        return "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title>Dave</title>\(body)</channel></rss>"
    }

    static let feedURL = URL(string: "https://dave.example/feed.xml")!
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var t: Date
        init(_ t: Date) { self.t = t }
        var now: Date { lock.withLock { t } }
        func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
    }

    @Test func sendsConditionalHeaders() async throws {
        let stub = StubFetcher([Self.feedURL.absoluteString: StubResponse(
            body: Self.rss([("a", "Mon, 01 Dec 2025 10:00:00 GMT")]),
            headers: ["etag": "\"v1\"", "last-modified": "Mon, 01 Dec 2025 10:00:00 GMT"])])
        let clock = Clock(Self.t0)
        let r = Refresher(fetcher: stub, cache: FeedCache(directory: Self.tempDir()), now: { clock.now })
        let first = await r.refresh([Self.feedURL], force: false)
        #expect(first[Self.feedURL]?.items.count == 1)
        #expect(stub.requestedHeaders[Self.feedURL]?["If-None-Match"] == nil)

        let stub2 = StubFetcher([Self.feedURL.absoluteString: StubResponse(status: 304, body: "")])
        let cache = FeedCache(directory: Self.tempDir())
        let c0 = await Refresher(fetcher: stub, cache: cache, now: { clock.now }).refresh([Self.feedURL], force: false)
        #expect(c0[Self.feedURL]?.etag == "\"v1\"")
        clock.advance(31 * 60)
        let r2 = Refresher(fetcher: stub2, cache: cache, now: { clock.now })
        let second = await r2.refresh([Self.feedURL], force: false)
        #expect(stub2.requestedHeaders[Self.feedURL]?["If-None-Match"] == "\"v1\"")
        #expect(stub2.requestedHeaders[Self.feedURL]?["If-Modified-Since"] == "Mon, 01 Dec 2025 10:00:00 GMT")
        #expect(second[Self.feedURL]?.items.count == 1)
        #expect(second[Self.feedURL]?.fetchedAt == clock.now)
        #expect(second[Self.feedURL]?.lastError == nil)
    }

    @Test func freshFeedNotRefetched() async {
        let stub = StubFetcher([Self.feedURL.absoluteString: StubResponse(body: Self.rss([("a", "Mon, 01 Dec 2025 10:00:00 GMT")]))])
        let clock = Clock(Self.t0)
        let r = Refresher(fetcher: stub, cache: FeedCache(directory: Self.tempDir()), now: { clock.now })
        _ = await r.refresh([Self.feedURL], force: false)
        clock.advance(29 * 60)
        let again = await r.refresh([Self.feedURL], force: false)
        #expect(stub.requested.count == 1)
        #expect(again[Self.feedURL]?.items.count == 1)
        _ = await r.refresh([Self.feedURL], force: true)
        #expect(stub.requested.count == 2)
        clock.advance(31 * 60)
        _ = await r.refresh([Self.feedURL], force: false)
        #expect(stub.requested.count == 3)
    }

    @Test func unreachableKeepsCacheAndRecordsError() async throws {
        let cache = FeedCache(directory: Self.tempDir())
        let clock = Clock(Self.t0)
        let good = StubFetcher([Self.feedURL.absoluteString: StubResponse(body: Self.rss([("a", "Mon, 01 Dec 2025 10:00:00 GMT")]))])
        _ = await Refresher(fetcher: good, cache: cache, now: { clock.now }).refresh([Self.feedURL], force: false)
        clock.advance(3600)
        let down = StubFetcher([:], networkFailure: true)
        let out = await Refresher(fetcher: down, cache: cache, now: { clock.now }).refresh([Self.feedURL], force: false)
        #expect(out[Self.feedURL]?.items.count == 1)
        #expect(out[Self.feedURL]?.lastError == "Couldn't reach dave.example")
        #expect(out[Self.feedURL]?.fetchedAt == Self.t0)
        #expect(await cache.get(Self.feedURL)?.lastError == "Couldn't reach dave.example")

        let notFound = StubFetcher([:])
        let o2 = await Refresher(fetcher: notFound, cache: cache, now: { clock.now }).refresh([Self.feedURL], force: true)
        #expect(o2[Self.feedURL]?.lastError == "dave.example answered 404")

        let junk = StubFetcher([Self.feedURL.absoluteString: StubResponse(body: "<html>nope</html>")])
        let o3 = await Refresher(fetcher: junk, cache: cache, now: { clock.now }).refresh([Self.feedURL], force: true)
        #expect(o3[Self.feedURL]?.lastError == "dave.example's feed couldn't be read")
        #expect(o3[Self.feedURL]?.items.count == 1)

        let o4 = await Refresher(fetcher: good, cache: cache, now: { clock.now }).refresh([Self.feedURL], force: true)
        #expect(o4[Self.feedURL]?.lastError == nil)
    }

    @Test func failedFirstFetchIsRetriedNextTime() async {
        let down = StubFetcher([:], networkFailure: true)
        let clock = Clock(Self.t0)
        let r = Refresher(fetcher: down, cache: FeedCache(directory: Self.tempDir()), now: { clock.now })
        let first = await r.refresh([Self.feedURL], force: false)
        #expect(first[Self.feedURL]?.lastError == "Couldn't reach dave.example")
        _ = await r.refresh([Self.feedURL], force: false)
        #expect(down.requested.count == 2)
    }

    @Test func concurrencyCappedAtSix() async {
        var routes: [String: StubResponse] = [:]
        var urls: [URL] = []
        for i in 0..<20 {
            let u = URL(string: "https://h\(i).example/feed.xml")!
            urls.append(u)
            routes[u.absoluteString] = StubResponse(body: Self.rss([("a", "Mon, 01 Dec 2025 10:00:00 GMT")]), delay: .milliseconds(40))
        }
        let stub = StubFetcher(routes)
        let out = await Refresher(fetcher: stub, cache: FeedCache(directory: Self.tempDir())).refresh(urls, force: true)
        #expect(out.count == 20)
        #expect(stub.maxInFlight <= 6)
        #expect(stub.maxInFlight > 1)
    }

    /// An abandoned pass (the view went away) must not record its cancelled fetches as "Couldn't reach",
    /// and must not start fetches it hasn't started yet.
    @Test func cancelledPassWritesNothingAndStartsNoMore() async throws {
        let dir = Self.tempDir()
        let cache = FeedCache(directory: dir)
        var routes: [String: StubResponse] = [:]
        var urls: [URL] = []
        for i in 0..<12 {
            let u = URL(string: "https://h\(i).example/feed.xml")!
            urls.append(u)
            // A cancelled URLSession fetch comes back as status 0, after its delay.
            routes[u.absoluteString] = StubResponse(status: 0, body: "", delay: .milliseconds(200))
            await cache.put(CachedFeed(url: u, etag: nil, lastModified: nil, fetchedAt: Self.t0,
                                       items: [], lastError: nil))
        }
        let stub = StubFetcher(routes)
        let r = Refresher(fetcher: stub, cache: cache)
        let task = Task { await r.refresh(urls, force: true) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        _ = await task.value
        #expect(stub.requested.count == Refresher.maxConcurrent)
        for u in urls { #expect(await cache.get(u)?.lastError == nil, "\(u)") }
    }

    @Test func corruptCacheFileReadsAsNil() async throws {
        let dir = Self.tempDir()
        let cache = FeedCache(directory: dir)
        await cache.put(CachedFeed(url: Self.feedURL, etag: nil, lastModified: nil, fetchedAt: Self.t0, items: [], lastError: nil))
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        #expect(files[0].lastPathComponent.hasSuffix(".json"))
        try Data("{garbage".utf8).write(to: files[0])
        #expect(await FeedCache(directory: dir).get(Self.feedURL) == nil)
    }

    @Test func latestSortsNewestFirstUndatedLast() throws {
        let fa = URL(string: "https://a.example/feed")!, fb = URL(string: "https://b.example/feed")!
        func item(_ id: String, _ d: TimeInterval?) -> CachedItem {
            CachedItem(id: id, title: id, url: nil, date: d.map { Date(timeIntervalSince1970: $0) }, summary: nil, contentHTML: nil)
        }
        func feed(_ u: URL, _ items: [CachedItem]) -> CachedFeed {
            CachedFeed(url: u, etag: nil, lastModified: nil, fetchedAt: Self.t0, items: items, lastError: nil)
        }
        let pa = Person(id: try #require(PersonKey(site: URL(string: "https://a.example")!)), name: "A", site: URL(string: "https://a.example")!, feed: fa)
        let pb = Person(id: try #require(PersonKey(site: URL(string: "https://b.example")!)), name: "B", site: URL(string: "https://b.example")!, feed: fb)
        let feeds = [fa: feed(fa, [item("a-old", 100), item("a-undated-1", nil), item("a-new", 300)]),
                     fb: feed(fb, [item("b-mid", 200), item("b-undated", nil)])]
        let out = latest(feeds, people: [pa, pb])
        #expect(out.map(\.item.id) == ["a-new", "b-mid", "a-old", "a-undated-1", "b-undated"])
        #expect(out[1].person == pb.id)
        #expect(Set(out.map(\.id)).count == out.count)
    }
}
