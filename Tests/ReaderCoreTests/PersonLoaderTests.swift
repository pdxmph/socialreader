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

    static let aboutURL = "https://dave.example/.well-known/about.md"
    static let vcfURL = "https://dave.example/.well-known/contact.vcf"
    static let opmlURL = "https://dave.example/.well-known/following.opml"
    static let feedURL = "https://dave.example/feed.xml"
    static let card = "BEGIN:VCARD\nVERSION:3.0\nFN:Dave Contact\nEND:VCARD"

    func load(_ routes: [String: StubResponse], knownFeed: URL? = nil, network: Bool = false) async -> (PersonProfile, StubFetcher) {
        let stub = StubFetcher(routes, networkFailure: network)
        return (await PersonLoader(fetcher: stub).load(Self.key, site: Self.site, knownFeed: knownFeed), stub)
    }

    @Test func headingBeatsContact() async {
        let (p, _) = await load([Self.aboutURL: StubResponse(body: "# Heading Dave"), Self.vcfURL: StubResponse(body: Self.card)])
        #expect(p.name == "Heading Dave")
    }

    @Test func contactBeatsFeedAndFeedIsNotFetched() async {
        let known = URL(string: "https://dave.example/known.xml")!
        let (p, stub) = await load([Self.vcfURL: StubResponse(body: Self.card),
                                    known.absoluteString: StubResponse(body: Self.rss)], knownFeed: known)
        #expect(p.name == "Dave Contact")
        #expect(!stub.requested.contains(known))
    }

    @Test func frontMatterNameWithoutTitle() async {
        let (p, _) = await load([Self.aboutURL: StubResponse(body: "---\nname: Just Name\n---\n# Heading")])
        #expect(p.name == "Just Name")
    }

    @Test func summaryBeatsDescription() async {
        let (p, _) = await load([Self.aboutURL: StubResponse(body: "---\nsummary: S\ndescription: D\n---\nHi")])
        #expect(p.summary == "S")
    }

    @Test func followingFile() async {
        let opml = "<?xml version=\"1.0\"?><opml version=\"2.0\"><head><title>f</title></head><body><outline type=\"rss\" text=\"A\" xmlUrl=\"https://a.example/feed\" htmlUrl=\"https://a.example/\"/></body></opml>"
        let (p, _) = await load([Self.opmlURL: StubResponse(body: opml)])
        #expect(p.files == [.following])
        #expect(p.following?.count == 1)
    }

    @Test func aboutBase() async {
        let (a, _) = await load([Self.aboutURL: StubResponse(body: "# X", finalURL: "https://dave.example/elsewhere/about.md")])
        #expect(a.aboutBase?.absoluteString == "https://dave.example/elsewhere/about.md")
        let (b, _) = await load([:])
        #expect(b.aboutBase?.absoluteString == "https://dave.example" || b.aboutBase?.absoluteString == "https://dave.example/")
        let (c, _) = await load([Self.aboutURL: StubResponse(body: "# X")])
        #expect(c.aboutBase?.absoluteString == Self.aboutURL)
    }

    @Test func pathBasedIsNotUnreachable() async throws {
        let site = URL(string: "https://medium.com/@dave")!
        let key = try #require(PersonKey(site: site))
        let p = await PersonLoader(fetcher: StubFetcher([:], networkFailure: true)).load(key, site: site, knownFeed: nil)
        #expect(!p.unreachable)
    }

    @Test func hostileFeedsFallToHost() async {
        let known = URL(string: "https://dave.example/known.xml")!
        for r in [StubResponse(status: 500, body: "boom"), StubResponse(body: "this is not a feed"),
                  StubResponse(body: "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title></title><item><guid>a</guid><title>A</title></item></channel></rss>")] {
            let (p, _) = await load([known.absoluteString: r], knownFeed: known)
            #expect(p.name == "dave.example")
        }
    }

    @Test func networkDownDetails() async {
        let known = URL(string: "https://dave.example/known.xml")!
        let (p, stub) = await load([known.absoluteString: StubResponse(body: Self.rss)], knownFeed: known, network: true)
        #expect(p.unreachable)
        #expect(p.name == "dave.example")
        #expect(p.files == [])
        #expect(!stub.requested.contains(known))
    }

    @Test func headingKeepsTrailingHash() async {
        let (a, _) = await load([Self.aboutURL: StubResponse(body: "# Learning C#")])
        #expect(a.name == "Learning C#")
        let (b, _) = await load([Self.aboutURL: StubResponse(body: "# F#")])
        #expect(b.name == "F#")
        let (c, _) = await load([Self.aboutURL: StubResponse(body: "# Closed ##")])
        #expect(c.name == "Closed")
    }

    @Test func crlfAbout() async {
        let (p, _) = await load([Self.aboutURL: StubResponse(body: "Intro\r\n\r\n# Heading Dave\r\nmore\r\n")])
        #expect(p.name == "Heading Dave")
    }

    @Test func namesAreCleanedAndCapped() async {
        let (a, _) = await load([Self.aboutURL: StubResponse(body: "---\ntitle: \"Dave\\n\\t  Winer\\u0007!\"\n---\nHi")])
        #expect(a.name == "Dave Winer !")
        let long = String(repeating: "x", count: 300)
        let (b, _) = await load([Self.aboutURL: StubResponse(body: "# \(long)")])
        #expect(b.name.count == 120)
        #expect(b.name.hasSuffix("…"))
    }

    @Test func controlOnlyTitleFallsThrough() async {
        let (p, _) = await load([Self.aboutURL: StubResponse(body: "---\ntitle: \"\\u0007\"\n---\nHi"), Self.vcfURL: StubResponse(body: Self.card)])
        #expect(p.name == "Dave Contact")
    }

    @Test func summaryCleanedAndCapped() async {
        let long = String(repeating: "y", count: 400)
        let (p, _) = await load([Self.aboutURL: StubResponse(body: "---\nsummary: \"a\\n  b\"\n---\nHi")])
        #expect(p.summary == "a b")
        let (q, _) = await load([Self.aboutURL: StubResponse(body: "---\nsummary: \(long)\n---\nHi")])
        #expect(q.summary?.count == 280)
        #expect(q.summary?.hasSuffix("…") == true)
        let (r, _) = await load([Self.aboutURL: StubResponse(body: "---\nsummary: \"\\u0007\"\ndescription: D\n---\nHi")])
        #expect(r.summary == "D")
    }
}
