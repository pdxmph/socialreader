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
        let html = base.replacingOccurrences(of: "<head>", with:
            "<head><link rel=\"preconnect\" href=\"http://127.0.0.1:\(port)\"><link rel=\"stylesheet\" href=\"http://127.0.0.1:\(port)/s.css\">")
            .replacingOccurrences(of: "<body>", with:
            "<body><img src=\"http://127.0.0.1:\(port)/pixel.png\"><script src=\"http://127.0.0.1:\(port)/x.js\"></script>")
        let article = await ReadabilityExtractor().extract(html: html, url: URL(string: "http://127.0.0.1:\(port)/story")!)
        #expect(article != nil)
        try await Task.sleep(for: .milliseconds(500))
        #expect(hits.value == 0)
    }

    @Test func hostileInlineLoopDoesNotHangAndNextExtractionWorks() async throws {
        let hostile = try fixture("article").replacingOccurrences(of: "<body>", with: "<body><script>while(1){}</script>")
        let extractor = ReadabilityExtractor()
        let start = ContinuousClock.now
        let first = await extractor.extract(html: hostile, url: pageURL)
        #expect(ContinuousClock.now - start < .seconds(8))
        #expect(first != nil)
        let second = await extractor.extract(html: try fixture("article"), url: pageURL)
        #expect(second != nil)
    }

    @Test func pageGlobalsCannotPoisonReadability() async throws {
        let poison = "<script>Object.defineProperty(window,'Readability',{value:function(){throw 1},writable:false});" +
            "Object.defineProperty(window,'isProbablyReaderable',{value:function(){return false},writable:false})</script>"
        let html = try fixture("article").replacingOccurrences(of: "<head>", with: "<head>" + poison)
        #expect(await ReadabilityExtractor().extract(html: html, url: pageURL) != nil)
    }

    @Test func scriptLinkMetaAreStrippedBeforeLoading() {
        let out = ReadabilityExtractor.stripped("<html><head><meta charset=utf-8><meta http-equiv=refresh content=\"0;url=http://x\"><link rel=stylesheet href=x></head><body><script>1</script><p>keep</p></body></html>")
        #expect(out != nil)
        #expect(out?.contains("<script") == false)
        #expect(out?.contains("<link") == false)
        #expect(out?.contains("<meta") == false)
        #expect(out?.contains("keep") == true)
    }

    @Test func namedMetaAndJSONLDSurviveStripping() {
        let out = ReadabilityExtractor.stripped("""
            <html><head><meta name="author" content="Jan"><meta property="og:title" content="T">\
            <script type="application/ld+json">{"@type":"Article"}</script><script>evil()</script></head><body></body></html>
            """)
        #expect(out?.contains("name=\"author\"") == true)
        #expect(out?.contains("og:title") == true)
        #expect(out?.contains("application/ld+json") == true)
        #expect(out?.contains("evil()") == false)
    }

    @Test func bylineFromMetaAuthorComesThrough() async throws {
        let html = try fixture("article")
            .replacingOccurrences(of: "<p class=\"byline\">By Jan Example</p>", with: "")
            .replacingOccurrences(of: "<head>", with: "<head><meta name=\"author\" content=\"Meta Author Name\">")
        let a = try #require(await ReadabilityExtractor().extract(html: html, url: pageURL))
        #expect(a.byline == "Meta Author Name")
    }

    @Test func imgOnerrorLoopDoesNotHangExtractor() async throws {
        let hostile = try fixture("article")
            .replacingOccurrences(of: "<body>", with: "<body><img src=x onerror=\"while(1){}\">")
        let start = ContinuousClock.now
        let a = await ReadabilityExtractor().extract(html: hostile, url: pageURL)
        #expect(ContinuousClock.now - start < .seconds(8))
        #expect(a != nil)
        #expect(await ReadabilityExtractor().extract(html: try fixture("article"), url: pageURL) != nil)
    }

    @Test func extractorConfigIsNonPersistentWithBlockAll() async throws {
        let config = try await ReadabilityExtractor.makeConfiguration()
        #expect(config.websiteDataStore.isPersistent == false)
        #expect(config.userContentController.userScripts.isEmpty)
        #expect(config.defaultWebpagePreferences.allowsContentJavaScript == false)
        #expect(ContentRules.blockEverything.contains("\"url-filter\":\".*\""))
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func increment() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}
