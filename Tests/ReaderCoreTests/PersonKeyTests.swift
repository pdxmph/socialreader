import Testing
import Foundation
@testable import ReaderCore

@Suite struct PersonKeyTests {
    private func key(_ s: String) -> PersonKey? { PersonKey(site: URL(string: s)!) }

    @Test func lowercasesAndDropsWWW() {
        #expect(key("https://www.Dave.example/")?.raw == "dave.example")
    }

    @Test func wholeHostSubdomain() {
        let k = key("https://x.substack.com")
        #expect(k?.raw == "x.substack.com")
        #expect(k?.isPathBased == false)
        #expect(k?.probeOrigin == URL(string: "https://x.substack.com"))
    }

    @Test func mediumKeepsFirstSegmentAndIsNotProbed() {
        let k = key("https://medium.com/@jan/")
        #expect(k?.raw == "medium.com/@jan")
        #expect(k?.isPathBased == true)
        #expect(k?.probeOrigin == nil)
        #expect(key("https://medium.com/@jan/some-post-123")?.raw == "medium.com/@jan")
    }

    @Test func githubUsesUserSegment() {
        let k = key("https://github.com/pdxmph/repo")
        #expect(k?.raw == "github.com/pdxmph")
        #expect(k?.isPathBased == true)
    }

    @Test func bareBlogspotIsPathBasedButSubdomainIsNot() {
        #expect(key("https://blogspot.com/jan")?.isPathBased == true)
        let sub = key("https://jan.blogspot.com/")
        #expect(sub?.raw == "jan.blogspot.com")
        #expect(sub?.isPathBased == false)
        #expect(key("https://wordpress.com/jan")?.raw == "wordpress.com/jan")
        #expect(key("https://jan.wordpress.com/")?.probeOrigin == URL(string: "https://jan.wordpress.com"))
    }

    @Test func ordinaryHostKeepsItsPath() {
        let k = key("https://dave.example/blog/")
        #expect(k?.raw == "dave.example/blog")
        #expect(k?.isPathBased == false)
        #expect(k?.probeOrigin == URL(string: "https://dave.example"))
    }

    @Test func ignoresQueryFragmentAndScheme() {
        #expect(key("http://dave.example/blog?x=1#top") == key("https://dave.example/blog/"))
    }

    @Test func nonWebSchemesAreNil() {
        #expect(key("mailto:dave@dave.example") == nil)
        #expect(key("ftp://dave.example/") == nil)
    }

    @Test func defaultPortsAreDroppedOthersKept() {
        #expect(key("https://dave.example:443/")?.raw == "dave.example")
        #expect(key("http://dave.example:80/")?.raw == "dave.example")
        #expect(key("https://dave.example:8443/")?.raw == "dave.example:8443")
    }

    @Test func trailingDotOnHostIsStripped() {
        #expect(key("https://dave.example./blog")?.raw == "dave.example/blog")
    }

    @Test func emptyHostAfterWWWIsNil() {
        #expect(key("https://www./") == nil)
    }

    @Test func bareSharedHostIsNotAPerson() {
        #expect(key("https://medium.com") == nil)
        #expect(key("https://medium.com/") == nil)
        #expect(key("https://www.github.com/") == nil)
    }

    @Test func ipv6HostsAreBracketed() {
        #expect(key("http://[::1]:8080/blog")?.raw == "[::1]:8080/blog")
        #expect(key("https://[2001:db8::1]/")?.raw == "[2001:db8::1]")
    }

    @Test func codableRoundTrip() throws {
        let k = try #require(key("https://medium.com/@jan"))
        let back = try JSONDecoder().decode(PersonKey.self, from: JSONEncoder().encode(k))
        #expect(back == k)
        #expect(back.isPathBased)
    }
}
