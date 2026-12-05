import Testing
import Foundation
import SocialSpecCore
@testable import ReaderCore

struct PersonLoaderTests {
    static let site = URL(string: "https://dave.example/")!
    static let key = PersonKey(site: site)!
    static let rss = "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title>Dave's Feed</title><item><guid>a</guid><title>A</title></item></channel></rss>"

    @Test func nameFromAboutFrontMatter() async {
        let stub = StubFetcher([
            "https://dave.example/.well-known/about.md": StubResponse(body: "---\ntitle: Dave Winer\ndescription: Old hand\n---\n# Other\nHi"),
        ])
        let p = await PersonLoader(fetcher: stub).load(Self.key, site: Self.site, knownFeed: nil)
        #expect(p.name == "Dave Winer")
        #expect(p.summary == "Old hand")
        #expect(p.files == [.about])
        #expect(p.about != nil)
        #expect(!p.unreachable)
    }

    @Test func nameFromHeadingThenContactThenFeedThenHost() async {
        let about = "https://dave.example/.well-known/about.md"
        let vcf = "https://dave.example/.well-known/contact.vcf"
        let card = "BEGIN:VCARD\nVERSION:3.0\nFN:Dave Contact\nEND:VCARD"
        let p1 = await PersonLoader(fetcher: StubFetcher([about: StubResponse(body: "Intro\n\n# Heading Dave\n")]))
            .load(Self.key, site: Self.site, knownFeed: nil)
        #expect(p1.name == "Heading Dave")
        let p2 = await PersonLoader(fetcher: StubFetcher([vcf: StubResponse(body: card)]))
            .load(Self.key, site: Self.site, knownFeed: nil)
        #expect(p2.name == "Dave Contact")
        #expect(p2.files == [.contact])
        let p3 = await PersonLoader(fetcher: StubFetcher(["https://dave.example/feed.xml": StubResponse(body: Self.rss)]))
            .load(Self.key, site: Self.site, knownFeed: nil)
        #expect(p3.name == "Dave's Feed")
        #expect(p3.feed?.absoluteString == "https://dave.example/feed.xml")
    }

    @Test func nameFallsBackToHost() async {
        let p = await PersonLoader(fetcher: StubFetcher([:])).load(Self.key, site: Self.site, knownFeed: nil)
        #expect(p.name == "dave.example")
        #expect(p.files == [])
        #expect(!p.unreachable)
    }

    @Test func pathBasedNeverProbesWellKnown() async throws {
        let site = URL(string: "https://medium.com/@dave")!
        let key = try #require(PersonKey(site: site))
        #expect(key.isPathBased)
        let feed = URL(string: "https://medium.com/feed/@dave")!
        let stub = StubFetcher([feed.absoluteString: StubResponse(body: Self.rss)])
        let p = await PersonLoader(fetcher: stub).load(key, site: site, knownFeed: feed)
        #expect(!stub.requested.contains { $0.path.contains("/.well-known/") })
        #expect(p.files == [])
        #expect(p.name == "Dave's Feed")
        #expect(p.feed == feed)
    }

    @Test func networkDownIsUnreachable() async {
        let p = await PersonLoader(fetcher: StubFetcher([:], networkFailure: true)).load(Self.key, site: Self.site, knownFeed: nil)
        #expect(p.unreachable)
    }

    @Test func deadlineReturnsUnreachable() async {
        let stub = StubFetcher(["https://dave.example/.well-known/about.md": StubResponse(body: "# Slow", delay: .seconds(30))])
        let start = ContinuousClock.now
        let p = await PersonLoader(fetcher: stub, deadline: .milliseconds(200)).load(Self.key, site: Self.site, knownFeed: nil)
        #expect(p.unreachable)
        #expect(p.name == "dave.example")
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
