import Testing
import Foundation
@testable import ReaderCore

struct LatestListingTests {
    static func person(_ host: String, name: String, feed: Bool = true) -> Person {
        let site = URL(string: "https://\(host)")!
        return Person(id: PersonKey(site: site)!, name: name, site: site,
                      feed: feed ? URL(string: "https://\(host)/feed.xml") : nil)
    }

    static func feed(_ p: Person, _ items: [CachedItem], error: String? = nil) -> (URL, CachedFeed) {
        (p.feed!, CachedFeed(url: p.feed!, etag: nil, lastModified: nil, fetchedAt: Date(), items: items, lastError: error))
    }

    static func item(_ id: String, title: String? = "T", summary: String? = nil, at t: Double? = nil, url: String? = "https://x.example/a") -> CachedItem {
        CachedItem(id: id, title: title, url: url.flatMap { URL(string: $0) },
                   date: t.map { Date(timeIntervalSince1970: $0) }, summary: summary, contentHTML: nil)
    }

    @Test func ordersNewestFirstAcrossPeopleWithUndatedLast() {
        let a = Self.person("a.example", name: "Ann"), b = Self.person("b.example", name: "Bo")
        let feeds = Dictionary(uniqueKeysWithValues: [
            Self.feed(a, [Self.item("1", title: "old", at: 100), Self.item("u", title: "undated")]),
            Self.feed(b, [Self.item("2", title: "new", at: 200)])])
        let l = buildLatestListing(feeds, people: [a, b])
        #expect(l.rows.map(\.headline) == ["new", "old", "undated"])
        #expect(l.rows.map(\.personName) == ["Bo", "Ann", "Ann"])
        #expect(l.rows[0].person == b.id)
        #expect(l.rows[0].feedItemID == "2")
    }

    @Test func titleFallsBackToTheSummaryAndThenToUntitled() {
        let a = Self.person("a.example", name: "Ann")
        let feeds = Dictionary(uniqueKeysWithValues: [Self.feed(a, [
            Self.item("1", title: "Real", summary: "Body text here", at: 3),
            Self.item("2", title: "  ", summary: "Just a short note\nwith more", at: 2),
            Self.item("3", title: nil, summary: nil, at: 1)])])
        let rows = buildLatestListing(feeds, people: [a]).rows
        #expect(rows[0].headline == "Real")
        #expect(rows[0].excerpt == "Body text here")
        #expect(rows[1].headline == "Just a short note with more")
        #expect(rows[1].excerpt == nil)            // the summary is already the headline
        #expect(rows[2].headline == "Untitled post")
    }

    @Test func excerptStripsTagsAndCollapsesWhitespaceAndTruncates() {
        let a = Self.person("a.example", name: "Ann")
        let long = String(repeating: "word ", count: 100)
        let feeds = Dictionary(uniqueKeysWithValues: [Self.feed(a, [
            Self.item("1", summary: "<p>Hello   <b>there</b>\n\nfriend</p>", at: 2),
            Self.item("2", summary: long, at: 1)])])
        let rows = buildLatestListing(feeds, people: [a]).rows
        #expect(rows[0].excerpt == "Hello there friend")
        #expect(rows[1].excerpt!.count <= LatestRow.excerptLimit + 1)
        #expect(rows[1].excerpt!.hasSuffix("…"))
    }

    @Test func itemsWithoutAURLStillListButCannotBeOpened() {
        let a = Self.person("a.example", name: "Ann")
        let feeds = Dictionary(uniqueKeysWithValues: [Self.feed(a, [Self.item("1", at: 1, url: nil)])])
        #expect(buildLatestListing(feeds, people: [a]).rows.first?.url == nil)
    }

    @Test func unreachableFeedsAreListedByHostInFollowOrder() {
        let a = Self.person("a.example", name: "Ann"), b = Self.person("b.example", name: "Bo")
        let c = Self.person("c.example", name: "Cy"), d = Self.person("d.example", name: "Di", feed: false)
        let feeds = Dictionary(uniqueKeysWithValues: [
            Self.feed(a, [Self.item("1", at: 1)], error: "Couldn't reach a.example"),   // stale items still show
            Self.feed(b, [Self.item("2", at: 2)]),
            Self.feed(c, [], error: "boom")])
        let l = buildLatestListing(feeds, people: [a, b, c, d])
        #expect(l.unreachable == ["a.example", "c.example"])
        #expect(l.rows.count == 2)
        #expect(l.unreachableLine == "Couldn't reach: a.example, c.example")
    }

    @Test func unreachableLineCollapsesToACountPastThree() {
        let ps = (1...4).map { Self.person("h\($0).example", name: "P\($0)") }
        let feeds = Dictionary(uniqueKeysWithValues: ps.map { Self.feed($0, [], error: "x") })
        let l = buildLatestListing(feeds, people: ps)
        #expect(l.unreachableLine == "Couldn't reach 4 feeds")
        let three = buildLatestListing(feeds, people: Array(ps.prefix(3)))
        #expect(three.unreachableLine == "Couldn't reach: h1.example, h2.example, h3.example")
        #expect(buildLatestListing([:], people: ps).unreachableLine == nil)
    }

    @Test func microblogTitleThatIsATruncatedCopyOfTheBodyShowsTheBodyOnce() {
        let a = Self.person("a.example", name: "Ann")
        let feeds = Dictionary(uniqueKeysWithValues: [Self.feed(a, [
            Self.item("1", title: "Foo bar....", summary: "Foo bar baz qux", at: 4),
            Self.item("2", title: "FOO  bar…", summary: "foo bar baz", at: 3),
            Self.item("3", title: "Foo bar baz qux and more words", summary: "Foo bar baz...", at: 2),
            Self.item("4", title: "Different", summary: "Foo bar baz qux", at: 1)])])
        let rows = buildLatestListing(feeds, people: [a]).rows
        #expect(rows[0].headline == "Foo bar baz qux")
        #expect(rows[0].headlineIsBody)
        #expect(rows[0].excerpt == nil)
        #expect(rows[1].headline == "foo bar baz")
        #expect(rows[1].headlineIsBody && rows[1].excerpt == nil)
        #expect(rows[2].headline == "Foo bar baz...")          // the summary, once
        #expect(rows[2].headlineIsBody && rows[2].excerpt == nil)
        #expect(!rows[3].headlineIsBody)                        // an unrelated title keeps title plus excerpt
        #expect(rows[3].excerpt == "Foo bar baz qux")
    }

    private func excerpt(_ summary: String) -> String? {
        let a = Self.person("a.example", name: "Ann")
        let feeds = Dictionary(uniqueKeysWithValues: [Self.feed(a, [Self.item("1", title: "Title", summary: summary, at: 1)])])
        return buildLatestListing(feeds, people: [a]).rows.first?.excerpt
    }

    @Test func aLoneAngleBracketIsKeptAsText() {
        #expect(excerpt("I <3 swift") == "I <3 swift")
        #expect(excerpt("a < b > c") == "a < b > c")
        #expect(excerpt("Hello <") == "Hello <")
        #expect(excerpt("Hello <b unfinished") == "Hello <b unfinished")
        #expect(excerpt("<p>Hi <b>there</b></p>") == "Hi there")
    }

    @Test func scriptAndStyleContentIsDropped() {
        #expect(excerpt("<script>alert(1)</script>Hello <style>p { color: red }</style>world") == "Hello world")
        #expect(excerpt("Hi <SCRIPT type=x>bad()</SCRIPT> there") == "Hi there")
    }

    @Test func aTitleEndingInAnEllipsisWithNoSummaryIsShownAtBodyWeight() {
        let a = Self.person("a.example", name: "Ann")
        let feeds = Dictionary(uniqueKeysWithValues: [Self.feed(a, [
            Self.item("1", title: "Foo bar....", summary: nil, at: 3),
            Self.item("2", title: "Foo bar…", summary: nil, at: 2),
            Self.item("3", title: "Plain title", summary: nil, at: 1)])])
        let rows = buildLatestListing(feeds, people: [a]).rows
        #expect(rows[0].headline == "Foo bar....")
        #expect(rows[0].headlineIsBody && rows[0].excerpt == nil)
        #expect(rows[1].headlineIsBody)
        #expect(!rows[2].headlineIsBody)
    }

    @Test func aVeryShortTitleDoesNotCountAsACopyOfTheSummary() {
        let a = Self.person("a.example", name: "Ann")
        let feeds = Dictionary(uniqueKeysWithValues: [Self.feed(a, [
            Self.item("1", title: "A...", summary: "Anything goes here", at: 2),
            Self.item("2", title: "Re", summary: "Really long reply text", at: 1)])])
        let rows = buildLatestListing(feeds, people: [a]).rows
        #expect(rows[0].headline == "A..." && rows[0].excerpt == "Anything goes here" && !rows[0].headlineIsBody)
        #expect(rows[1].headline == "Re" && !rows[1].headlineIsBody)
    }
}
