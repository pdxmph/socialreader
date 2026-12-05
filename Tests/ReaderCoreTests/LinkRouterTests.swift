import Foundation
import Testing
@testable import ReaderCore

struct LinkRouterTests {
    let dave = PersonKey(site: URL(string: "https://dave.example")!)!
    let medium = PersonKey(site: URL(string: "https://medium.com/@jan")!)!
    var router: LinkRouter { LinkRouter(known: [dave, medium]) }

    @Test func routerPersonRoot() {
        #expect(router.route(URL(string: "https://dave.example")!) == .person(dave))
        #expect(router.route(URL(string: "https://www.dave.example/")!) == .person(dave))
        #expect(router.route(URL(string: "https://medium.com/@jan")!) == .person(medium))
    }

    @Test func routerPostOnKnownSiteReads() {
        let post = URL(string: "https://dave.example/2026/hello")!
        #expect(router.route(post) == .read(post))
        let other = URL(string: "https://other.example/")!
        #expect(router.route(other) == .read(other))
    }

    @Test func routerMailtoExternal() {
        let m = URL(string: "mailto:a@b.example")!
        #expect(router.route(m) == .external(m))
        let t = URL(string: "tel:+15035550100")!
        #expect(router.route(t) == .external(t))
    }

    @Test func routerJavascriptDropped() {
        for s in ["javascript:alert(1)", "data:text/html,hi", "file:///etc/passwd", "ftp://x.example/a"] {
            #expect(router.route(URL(string: s)!) == .drop, "\(s)")
        }
    }

    @Test func routerPostOnPathBasedHostReads() {
        let post = URL(string: "https://medium.com/@jan/post")!
        #expect(router.route(post) == .read(post))
    }

    @Test func routerHostlessHTTPDropped() {
        #expect(router.route(URL(string: "http:///path")!) == .drop)
    }

    @Test func routerSchemeCaseInsensitive() {
        let m = URL(string: "MAILTO:a@b.example")!
        #expect(router.route(m) == .external(m))
    }
}
