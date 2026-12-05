import Testing
import Foundation
import SocialSpecCore
@testable import ReaderCore

@MainActor
struct FollowStoreTests {
    static func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("follow-\(UUID().uuidString)")
    }

    static func fixture() throws -> String {
        let url = try #require(Bundle.module.url(forResource: "big-following", withExtension: "opml", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    // Fixture: 320 outlines = 200 unique sites + 30 exact dupes + 20 case/www dupes + 30 feed-only (unique)
    // + 20 medium (unique) + 10 medium same-user dupes + 5 shared-feed dupes + 5 invalid (ftp feed, no htmlUrl).
    @Test func importBigListDedupes() throws {
        let text = try Self.fixture()
        let store = FollowStore(directory: Self.tempDir())
        let t0 = ContinuousClock.now
        let r = store.importOPML(text)
        #expect(ContinuousClock.now - t0 < .milliseconds(500))
        #expect(r == ImportResult(added: 250, skippedDuplicates: 65, skippedInvalid: 5))
        #expect(store.people.count == 250)
        #expect(store.people.contains { $0.id.raw == "nohtml3.example" })
        #expect(store.people.filter { $0.id.raw.hasPrefix("medium.com/") }.count == 20)
        #expect(store.people.allSatisfy { $0.files.isEmpty && $0.probedAt == nil })
    }

    @Test func importIsMerge() throws {
        let text = try Self.fixture()
        let store = FollowStore(directory: Self.tempDir())
        _ = store.importOPML(text)
        let again = store.importOPML(text)
        #expect(again.added == 0)
        #expect(store.people.count == 250)
    }

    @Test func persistsAcrossInstances() throws {
        let dir = Self.tempDir()
        let a = FollowStore(directory: dir)
        _ = a.importOPML(try Self.fixture())
        let key = try #require(PersonKey(site: URL(string: "https://site1.example/")!))
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        a.markVisited(key, at: when)
        let b = FollowStore(directory: dir)
        #expect(b.people.count == 250)
        #expect(b.people.first { $0.id == key }?.lastVisited == when)
    }

    @Test func corruptFileStartsEmpty() throws {
        let dir = Self.tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: dir.appendingPathComponent("follows.json"))
        let store = FollowStore(directory: dir)
        #expect(store.people.isEmpty)
    }

    /// A file that won't decode is kept, so the next save can't overwrite the only copy of someone's list.
    @Test func corruptFileIsMovedAsideBeforeStartingEmpty() throws {
        let dir = Self.tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bad = Data("{not json".utf8)
        try bad.write(to: dir.appendingPathComponent("follows.json"))
        let store = FollowStore(directory: dir)
        #expect(store.people.isEmpty)
        #expect(try Data(contentsOf: dir.appendingPathComponent("follows.json.corrupt")) == bad)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("follows.json").path))

        // A second bad file doesn't replace the first copy; it gets a timestamped name.
        let worse = Data("[{]".utf8)
        try worse.write(to: dir.appendingPathComponent("follows.json"))
        _ = FollowStore(directory: dir)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(try Data(contentsOf: dir.appendingPathComponent("follows.json.corrupt")) == bad)
        let stamped = names.filter { $0.hasPrefix("follows.json.corrupt-") }
        #expect(stamped.count == 1)
        if let s = stamped.first { #expect(try Data(contentsOf: dir.appendingPathComponent(s)) == worse) }
    }

    @Test func missingFileMovesNothing() throws {
        let dir = Self.tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = FollowStore(directory: dir)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func followAndUnfollow() throws {
        let store = FollowStore(directory: Self.tempDir())
        let site = URL(string: "https://a.example/")!
        let key = try #require(PersonKey(site: site))
        store.follow(Person(id: key, name: "A", site: site))
        store.follow(Person(id: key, name: "A2", site: site))
        #expect(store.people.count == 1)
        store.unfollow(key)
        #expect(store.people.isEmpty)
    }

    @Test func exportRoundTrips() throws {
        let store = FollowStore(directory: Self.tempDir())
        _ = store.importOPML(try Self.fixture())
        let xml = FollowSpecExport.opml(store.people, title: "Mine")
        let doc = try #require(OPML.parse(xml))
        #expect(doc.title == "Mine")
        let entries = doc.groups.flatMap(\.entries)
        #expect(entries.count == store.people.count)
        for (e, p) in zip(entries, store.people) {
            #expect(e.name == p.name); #expect(e.site == p.site); #expect(e.feed == p.feed)
        }
        #expect(xml.components(separatedBy: "<outline ").count - 1 == entries.count)
        #expect(xml.components(separatedBy: "type=\"rss\"").count - 1 == entries.count)
    }

    @Test func exportEscapesXML() throws {
        let site = URL(string: "https://a.example/")!
        let p = Person(id: PersonKey(site: site)!, name: "Tom & \"Jerry\" <x> it's", site: site,
                       feed: URL(string: "https://a.example/feed?a=1&b=2"))
        let xml = FollowSpecExport.opml([p], title: "A & B")
        #expect(xml.contains("Tom &amp; &quot;Jerry&quot; &lt;x&gt; it&apos;s"))
        let doc = try #require(OPML.parse(xml))
        let e = try #require(doc.groups.first?.entries.first)
        #expect(e.name == p.name)
        #expect(e.feed == p.feed)
        #expect(doc.title == "A & B")
    }

    @Test func saveFailureIsSurfacedThenCleared() throws {
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("blocker-\(UUID().uuidString)")
        try Data("x".utf8).write(to: blocker)   // a file where the directory should be
        let store = FollowStore(directory: blocker)
        #expect(store.lastSaveError == nil)
        let site = URL(string: "https://a.example/")!
        store.follow(Person(id: PersonKey(site: site)!, name: "A", site: site))
        #expect(store.lastSaveError != nil)
        #expect(throws: (any Error).self) { try store.save() }
        let good = Self.tempDir()
        store.moveStorage(to: good)
        #expect(store.lastSaveError == nil)
        #expect(FollowStore(directory: good).people.count == 1)
    }
}

@MainActor
struct FollowStoreUpdateTests {
    @Test func updateChangesOnePersonAndPersists() throws {
        let dir = FollowStoreTests.tempDir()
        let store = FollowStore(directory: dir)
        let site = URL(string: "https://a.example")!
        let key = try #require(PersonKey(site: site))
        store.follow(Person(id: key, name: "A", site: site))
        store.update(key) { $0.name = "Alice"; $0.summary = "Hi" }
        #expect(FollowStore(directory: dir).people.first?.name == "Alice")
        #expect(FollowStore(directory: dir).people.first?.summary == "Hi")
        store.update(try #require(PersonKey(site: URL(string: "https://zzz.example")!))) { $0.name = "X" }
        #expect(store.people.count == 1)
    }
}

@MainActor
struct FollowStoreBatchTests {
    @Test func batchSavesOnce() throws {
        let store = FollowStore(directory: FollowStoreTests.tempDir())
        var keys: [PersonKey] = []
        for h in ["a", "b", "c"] {
            let site = URL(string: "https://\(h).example")!
            let k = try #require(PersonKey(site: site)); keys.append(k)
            store.follow(Person(id: k, name: h, site: site))
        }
        let before = store.saveCount
        store.batch { for k in keys { store.update(k) { $0.name = $0.name.uppercased() } } }
        #expect(store.saveCount == before + 1)
        #expect(store.people.map(\.name) == ["A", "B", "C"])
    }

    @Test func emptyBatchDoesNotSave() {
        let store = FollowStore(directory: FollowStoreTests.tempDir())
        let before = store.saveCount
        store.batch { }
        #expect(store.saveCount == before)
    }

    private static let localFeedOPML = """
    <?xml version="1.0"?><opml version="2.0"><body>
    <outline type="rss" text="Pub" xmlUrl="http://192.168.1.1/feed.xml" htmlUrl="https://pub.example"/>
    <outline type="rss" text="Cast" xmlUrl="https://224.0.0.251/feed" htmlUrl="https://cast.example"/>
    <outline type="rss" text="Loop" xmlUrl="https://localhost:8080/feed" htmlUrl="https://loop.example"/>
    <outline type="rss" text="Fine" xmlUrl="https://fine.example/feed.xml" htmlUrl="https://fine.example"/>
    </body></opml>
    """

    @Test func importDropsFeedURLsOnLocalHosts() throws {
        for viaDocument in [false, true] {
            let store = FollowStore(directory: FollowStoreTests.tempDir())
            let text = FollowStoreBatchTests.localFeedOPML
            let r = viaDocument ? store.importOPML(try #require(OPML.parse(text))) : store.importOPML(text)
            #expect(r.added == 4)
            func feed(_ raw: String) -> URL?? { store.people.first { $0.id.raw == raw }.map { $0.feed } }
            #expect(feed("pub.example") == .some(nil), "viaDocument \(viaDocument)")
            #expect(feed("cast.example") == .some(nil))
            #expect(feed("loop.example") == .some(nil))
            #expect(feed("fine.example") == .some(URL(string: "https://fine.example/feed.xml")))
        }
    }

    @Test func aDroppedLocalFeedDoesNotCountAsADuplicateFeed() {
        let store = FollowStore(directory: FollowStoreTests.tempDir())
        let text = """
        <?xml version="1.0"?><opml version="2.0"><body>
        <outline type="rss" text="A" xmlUrl="http://10.0.0.1/f" htmlUrl="https://a.example"/>
        <outline type="rss" text="B" xmlUrl="http://10.0.0.1/f" htmlUrl="https://b.example"/>
        </body></opml>
        """
        #expect(store.importOPML(text).added == 2)
    }

    @Test func importParsedDocumentMatchesImportingText() throws {
        let text = "<?xml version=\"1.0\"?><opml version=\"2.0\"><body><outline type=\"rss\" text=\"Bob\" xmlUrl=\"https://bob.example/feed.xml\" htmlUrl=\"https://bob.example\"/></body></opml>"
        let a = FollowStore(directory: FollowStoreTests.tempDir())
        let b = FollowStore(directory: FollowStoreTests.tempDir())
        let r1 = a.importOPML(text)
        let r2 = b.importOPML(try #require(OPML.parse(text)))
        #expect(r1 == r2)
        #expect(a.people.map(\.id) == b.people.map(\.id))
    }
}

struct PersonNewPostTests {
    static let t0 = Date(timeIntervalSince1970: 1_000_000)
    func p(newest: TimeInterval?, visited: TimeInterval? = nil) -> Person {
        let site = URL(string: "https://a.example")!
        return Person(id: PersonKey(site: site)!, name: "A", site: site,
                      lastVisited: visited.map { Self.t0.addingTimeInterval($0) },
                      newestPost: newest.map { Self.t0.addingTimeInterval($0) }, addedAt: Self.t0)
    }
    @Test func neverVisitedComparesAgainstWhenAdded() {
        #expect(p(newest: -100).hasUnseenPost == false)
        #expect(p(newest: 100).hasUnseenPost == true)
        #expect(p(newest: nil).hasUnseenPost == false)
    }
    @Test func lastVisitedWinsOverAddedAt() {
        #expect(p(newest: 100, visited: 200).hasUnseenPost == false)
        #expect(p(newest: 300, visited: 200).hasUnseenPost == true)
    }

    @Test @MainActor func importIsCapped() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cap-\(UUID().uuidString)")
        let store = FollowStore(directory: dir)
        var text = "<?xml version=\"1.0\"?><opml version=\"2.0\"><head><title>x</title></head><body>"
        for i in 0..<2000 { text += "<outline type=\"rss\" text=\"S\(i)\" xmlUrl=\"https://s\(i).example/feed\" htmlUrl=\"https://s\(i).example\"/>" }
        text += "</body></opml>"
        let r = store.importOPML(text)
        #expect(r.added == 500)
        #expect(r.skippedOverLimit == 1500)
        #expect(r.skipped == 1500)
        #expect(store.people.count == 500)
        let small = store.importOPML(text, limit: 10)
        #expect(small.added == 0 && small.skippedDuplicates == 10 && small.skippedOverLimit == 1990)
    }
}
