import Foundation
import ReaderCore
import SocialSpecCore
import SwiftUI
import Testing
import WebKit
@testable import SocialReader

@MainActor
struct ReloadBudgetTests {
    private func run(_ keys: [String], limit: Int = 2) -> [Bool] {
        var b = ReloadBudget(limit: limit)
        return keys.map { b.consume(for: $0) }
    }

    @Test func allowsTwoReloadsPerKeyThenRefuses() {
        #expect(run(["a", "a", "a", "a"]) == [true, true, false, false])
    }

    @Test func aDifferentKeyStartsAgain() {
        #expect(run(["a", "a", "a", "b", "b", "b"]) == [true, true, false, true, true, false])
    }

    @Test func aLimitOfZeroNeverReloads() {
        #expect(run(["a"], limit: 0) == [false])
    }

    /// Three crashes of the same page: two reloads, then `onContentFailed` once, and no further reload.
    @Test func coordinatorStopsReloadingAndReportsFailure() async throws {
        let finished = AsyncStream<Void>.makeStream()
        var failures = 0
        let view = ReadingWebView(html: "<html><body><p>hi</p></body></html>", baseURL: URL(string: "https://example.com/p"),
                                  allowedImages: [], router: LinkRouter(known: []),
                                  onRoute: { _ in }, onAction: { _ in },
                                  onLoadFinished: { finished.continuation.yield() },
                                  onContentFailed: { failures += 1 })
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let c = view.makeCoordinator()
        c.attach(to: host, parent: view)
        for await _ in finished.stream { break }
        let wv = try #require(c.currentWebView)

        c.webViewWebContentProcessDidTerminate(wv)
        #expect(failures == 0)
        c.webViewWebContentProcessDidTerminate(wv)
        #expect(failures == 0)
        c.webViewWebContentProcessDidTerminate(wv)
        #expect(failures == 1)
        c.webViewWebContentProcessDidTerminate(wv)
        #expect(failures == 2)  // still failing, still not reloading
        #expect(c.reloadsAttempted == 2)
    }
}
