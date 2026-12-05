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
        #expect(key("https://[2001:db8::1]/")?.raw == "[2001:db8::1]")
        #expect(key("https://[2001:db8::1]:8080/blog")?.raw == "[2001:db8::1]:8080/blog")
    }

    /// A followed site must not point the app at the phone's own network.
    @Test func localAndPrivateHostsAreNil() {
        for s in ["https://localhost/", "https://LOCALHOST:8080/x", "https://printer.local/", "https://nas.local./",
                  "https://127.0.0.1/", "https://127.8.9.10/", "https://10.0.0.1/", "https://10.255.255.255/",
                  "https://172.16.0.1/", "https://172.31.255.1/", "https://192.168.1.1/", "https://169.254.169.254/",
                  "http://[::1]:8080/blog", "https://[fe80::1]/", "https://[febf::1]/", "https://0.0.0.0/",
                  "https://[::ffff:192.168.1.1]/", "https://[::ffff:127.0.0.1]/", "https://[fd12:3456::1]/",
                  "https://2130706433/"] {
            #expect(key(s) == nil, "\(s)")
        }
    }

    @Test func publicAddressesAndLookalikesAreKept() {
        for s in ["https://172.15.0.1/", "https://172.32.0.1/", "https://11.0.0.1/", "https://192.169.1.1/",
                  "https://8.8.8.8/", "https://[2001:db8::1]/", "https://localhost.example/", "https://local.example/",
                  "https://10.example/", "https://[fec0::1]/"] {
            #expect(key(s) != nil, "\(s)")
        }
    }

    @Test func localHostCheckIsExposedForTheImageLoader() {
        #expect(PersonKey.isLocalHost("localhost"))
        #expect(PersonKey.isLocalHost("192.168.0.4"))
        #expect(PersonKey.isLocalHost("::1"))
        #expect(PersonKey.isLocalHost("[fe80::1]"))
        #expect(!PersonKey.isLocalHost("cdn.example"))
    }

    @Test func multicastAndBroadcastAreLocal() {
        for h in ["224.0.0.1", "224.0.0.251", "239.255.255.250", "232.1.2.3", "255.255.255.255", "::ffff:224.0.0.1",
                  "[::ffff:255.255.255.255]"] {
            #expect(PersonKey.isLocalHost(h), "\(h)")
        }
        for h in ["223.255.255.255", "240.0.0.1", "8.8.8.8", "93.184.216.34", "255.255.255.254"] {
            #expect(!PersonKey.isLocalHost(h), "\(h)")
        }
        #expect(PersonKey(site: URL(string: "https://224.0.0.251/")!) == nil)
        #expect(PersonKey(site: URL(string: "http://255.255.255.255/")!) == nil)
    }

    @Test func codableRoundTrip() throws {
        let k = try #require(key("https://medium.com/@jan"))
        let back = try JSONDecoder().decode(PersonKey.self, from: JSONEncoder().encode(k))
        #expect(back == k)
        #expect(back.isPathBased)
    }
}
