import Foundation
import SocialSpecCore

public struct LatestEntry: Identifiable, Sendable {
    public var person: PersonKey
    public var item: CachedItem
    public var id: String { person.raw + "\n" + item.id }
}

public struct Refresher: Sendable {
    public static let staleAfter: TimeInterval = 30 * 60
    public static let maxConcurrent = 6

    let fetcher: Fetching
    let cache: FeedCache
    let now: @Sendable () -> Date

    public init(fetcher: Fetching, cache: FeedCache, now: @escaping @Sendable () -> Date = Date.init) {
        self.fetcher = fetcher; self.cache = cache; self.now = now
    }

    /// Returns the cached state of every requested feed, refreshing those older than 30 minutes (or all, with `force`).
    public func refresh(_ feeds: [URL], force: Bool) async -> [URL: CachedFeed] {
        var result: [URL: CachedFeed] = [:]
        var todo: [(URL, CachedFeed?)] = []
        var seen = Set<URL>()
        for url in feeds where seen.insert(url).inserted {
            let cached = await cache.get(url)
            if let cached, !force, now().timeIntervalSince(cached.fetchedAt) < Self.staleAfter {
                result[url] = cached
            } else {
                todo.append((url, cached))
            }
        }
        await withTaskGroup(of: (URL, CachedFeed).self) { group in
            var next = 0
            func addNext() {
                // An abandoned pass (the screen went away) starts nothing new.
                guard next < todo.count, !Task.isCancelled else { return }
                let (url, cached) = todo[next]; next += 1
                group.addTask { (url, await self.fetchOne(url, cached: cached)) }
            }
            for _ in 0..<Self.maxConcurrent { addNext() }
            while let (url, feed) = await group.next() {
                result[url] = feed
                addNext()
            }
        }
        return result
    }

    private func fetchOne(_ url: URL, cached: CachedFeed?) async -> CachedFeed {
        var headers: [String: String] = [:]
        if let etag = cached?.etag { headers["If-None-Match"] = etag }
        if let lm = cached?.lastModified { headers["If-Modified-Since"] = lm }
        let r = await fetcher.get(url, headers: headers)
        // A cancelled fetch says nothing about the feed: leave the cache as it was rather than record "Couldn't reach".
        if Task.isCancelled {
            return cached ?? CachedFeed(url: url, etag: nil, lastModified: nil, fetchedAt: .distantPast, items: [], lastError: nil)
        }
        let host = url.host(percentEncoded: false) ?? url.absoluteString
        var base = cached ?? CachedFeed(url: url, etag: nil, lastModified: nil, fetchedAt: .distantPast, items: [], lastError: nil)

        func fail(_ message: String) async -> CachedFeed {
            base.lastError = message
            await cache.put(base)
            return base
        }

        if r.isNotModified, cached != nil {
            base.fetchedAt = now(); base.lastError = nil
            await cache.put(base)
            return base
        }
        if r.status == 0 { return await fail("Couldn't reach \(host)") }
        guard (200..<300).contains(r.status) else { return await fail("\(host) answered \(r.status)") }
        guard let text = r.text, let feed = FeedParser.parse(text, baseURL: r.finalURL) else {
            return await fail("\(host)'s feed couldn't be read")
        }
        let fresh = CachedFeed(
            url: url, etag: r.headers["etag"], lastModified: r.headers["last-modified"], fetchedAt: now(),
            items: feed.items.map { CachedItem(id: $0.id, title: $0.title, url: $0.url, date: $0.date,
                                               summary: $0.summary, contentHTML: $0.contentHTML) },
            lastError: nil)
        await cache.put(fresh)
        return fresh
    }
}

/// Every person's cached items merged, newest first; undated items last, in feed order.
public func latest(_ feeds: [URL: CachedFeed], people: [Person]) -> [LatestEntry] {
    var rows: [(entry: LatestEntry, order: Int)] = []
    for person in people {
        guard let feedURL = person.feed, let feed = feeds[feedURL] else { continue }
        for item in feed.items { rows.append((LatestEntry(person: person.id, item: item), rows.count)) }
    }
    rows.sort { a, b in
        switch (a.entry.item.date, b.entry.item.date) {
        case let (x?, y?): return x != y ? x > y : a.order < b.order
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return a.order < b.order
        }
    }
    return rows.map(\.entry)
}
