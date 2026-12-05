import Foundation
import Testing
import ReaderCore
@testable import SocialReader

struct PersonActionTests {
    private func action(_ s: String) -> PersonAction? { PersonView.Model.action(for: URL(string: s)!) }
    private func key(_ s: String) -> PersonKey { PersonKey(site: URL(string: "https://" + s)!)! }

    @Test func followAndUnfollow() {
        #expect(action("socialreader-action:follow?key=bob.example") == .follow(key("bob.example")))
        #expect(action("socialreader-action:unfollow?key=medium.com%2F%40jan") == .unfollow(key("medium.com/@jan")))
    }

    @Test func readCarriesUrlAndOptionalKey() {
        let u = "https%3A%2F%2Fbob.example%2Fp%3Fa%3D1%26b%3D2"
        #expect(action("socialreader-action:read?url=\(u)&key=bob.example")
                == .read(url: URL(string: "https://bob.example/p?a=1&b=2")!, key: key("bob.example")))
        #expect(action("socialreader-action:read?url=\(u)")
                == .read(url: URL(string: "https://bob.example/p?a=1&b=2")!, key: nil))
    }

    @Test func safari() {
        #expect(action("socialreader-action:safari?url=https%3A%2F%2Fx.example") == .safari(URL(string: "https://x.example")!))
    }

    @Test func malformedIsNil() {
        for s in ["socialreader-action:follow", "socialreader-action:follow?key=", "socialreader-action:follow?key=not%20a%20key",
                  "socialreader-action:follow?key=BOB.example", "socialreader-action:bogus?key=bob.example",
                  "socialreader-action:read?url=javascript%3Aalert(1)", "socialreader-action:read?url=ftp%3A%2F%2Fx.example",
                  "socialreader-action:read", "socialreader-action:safari?url=file%3A%2F%2F%2Fetc", "https://bob.example/follow?key=bob.example",
                  "socialreader-action:medium.com"] {
            #expect(action(s) == nil, "\(s)")
        }
    }
}

struct ReadingRoutingTests {
    @Test func linksOnTheSameSiteKeepThePerson() {
        let key = PersonKey(site: URL(string: "https://dave.example")!)!
        #expect(ReadingView.key(for: URL(string: "https://dave.example/older")!, matching: key) == key)
        #expect(ReadingView.key(for: URL(string: "https://other.example/x")!, matching: key) == nil)
        #expect(ReadingView.key(for: URL(string: "https://dave.example/x")!, matching: nil) == nil)
    }
}
