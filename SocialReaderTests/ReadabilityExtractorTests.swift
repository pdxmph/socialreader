import Foundation
import Network
import Testing
import ReaderCore
@testable import SocialReader

private final class BundleToken {}

private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "html"))
    return try String(contentsOf: url, encoding: .utf8)
}

@MainActor
struct ReadabilityExtractorTests {
    let pageURL = URL(string: "https://example.com/story")!

    @Test func extractsArticleFromFixture() async throws {
        let article = await ReadabilityExtractor().extract(html: try fixture("article"), url: pageURL)
        let a = try #require(article)
        #expect(a.title?.contains("Quiet Return of Long Reads") == true)
        #expect(a.html.contains("Readers have been drifting back to long articles"))
    }

    @Test func returnsNilForHomepageFixture() async throws {
        let article = await ReadabilityExtractor().extract(html: try fixture("homepage"), url: pageURL)
        #expect(article == nil)
    }

    @Test func shortTextIsNil() async {
        let html = "<html><body><article><h1>Hi</h1><p>" + String(repeating: "word ", count: 20) + "</p></article></body></html>"
        #expect(await ReadabilityExtractor().extract(html: html, url: pageURL) == nil)
    }

    /// The extractor's web view runs in another process, so a URLProtocol stub could not see its requests.
    /// A loopback listener can: the fixture points an image and a script at it, and nothing may connect.
    @Test func extractorMakesNoNetworkRequests() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let hits = Counter()
        listener.newConnectionHandler = { conn in hits.increment(); conn.cancel() }
        let ready = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { state in
            if case .ready = state, let port = listener.port?.rawValue { ready.continuation.yield(port) }
        }
        listener.start(queue: .global())
        var port: UInt16 = 0
        for await p in ready.stream { port = p; break }
        defer { listener.cancel() }

        let base = try fixture("article")
        let html = base.replacingOccurrences(of: "<body>", with:
            "<body><img src=\"http://127.0.0.1:\(port)/pixel.png\"><script src=\"http://127.0.0.1:\(port)/x.js\"></script>")
        let article = await ReadabilityExtractor().extract(html: html, url: URL(string: "http://127.0.0.1:\(port)/story")!)
        #expect(article != nil)
        try await Task.sleep(for: .milliseconds(500))
        #expect(hits.value == 0)
    }

    @Test func extractorConfigIsNonPersistentWithBlockAll() async throws {
        let config = try await ReadabilityExtractor.makeConfiguration()
        #expect(config.websiteDataStore.isPersistent == false)
        #expect(config.userContentController.userScripts.isEmpty)
        #expect(ContentRules.blockEverything.contains("\"url-filter\":\".*\""))
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func increment() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}
