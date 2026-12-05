import Foundation
import Testing
import ReaderCore
import SocialSpecCore
@testable import SocialReader

/// A `Fetching` that answers from a table keyed by absolute URL; anything else is a 404.
private final class TableFetcher: Fetching, @unchecked Sendable {
    let routes: [String: String]
    init(_ routes: [String: String]) { self.routes = routes }
    func get(_ url: URL, headers: [String: String]) async -> FetchResult {
        guard let body = routes[url.absoluteString] else {
            return FetchResult(status: 404, body: Data(), finalURL: url, contentType: "text/html")
        }
        return FetchResult(status: 200, body: Data(body.utf8), finalURL: url, contentType: "text/plain")
    }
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

    @Test func startFromSiteWithFollowingImportsIt() async throws {
        let m = model([
            "https://alice.example/.well-known/about.md": "---\ntitle: Alice\n---\nHi",
            "https://alice.example/.well-known/following.opml": opml,
        ])
        await m.start(from: URL(string: "https://alice.example")!)
        #expect(m.startError == nil)
        #expect(Set(m.follows.people.map(\.id.raw)) == ["bob.example", "cy.example"])
        await m.probeTask?.value
        #expect(m.follows.people.allSatisfy { $0.probedAt != nil || $0.files.isEmpty })
    }

    @Test func startFromSiteWithoutFollowingFollowsThatPerson() async throws {
        let m = model(["https://alice.example/.well-known/about.md": "---\ntitle: Alice\nsummary: Hello\n---\nHi"])
        await m.start(from: URL(string: "https://alice.example")!)
        let p = try #require(m.follows.people.first)
        #expect(m.follows.people.count == 1)
        #expect(p.id.raw == "alice.example")
        #expect(p.name == "Alice")
        #expect(p.files == [.about])
        #expect(p.probedAt != nil)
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
}
