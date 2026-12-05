import Foundation
import Testing
import SocialSpecCore
@testable import ReaderCore

struct StubExtractor: ArticleExtracting {
    var result: ExtractedArticle?
    var calls = Counter()
    final class Counter: @unchecked Sendable {
        private let l = NSLock(); private var n = 0
        var count: Int { l.withLock { n } }
        private var _urls: [URL] = []
        var urls: [URL] { l.withLock { _urls } }
        func bump(_ u: URL) { l.withLock { n += 1; _urls.append(u) } }
    }
    func extract(html: String, url: URL) async -> ExtractedArticle? { calls.bump(url); return result }
}

struct ReaderPipelineTests {
    let url = URL(string: "https://dave.example/post")!

    func pipeline(_ routes: [String: StubResponse], extractor: StubExtractor = StubExtractor(result: nil)) -> (ReaderPipeline, StubFetcher) {
        let f = StubFetcher(routes)
        return (ReaderPipeline(fetcher: f, extractor: extractor, sanitizer: Sanitizer()), f)
    }

    @Test func markdownWhenServed() async {
        let md = """
        ---
        title: Hello
        author: Dave
        pubDate: 2026-12-01T10:00:00Z
        image: /cover.png
        urlPrev: /older
        urlNext: https://dave.example/newer
        ---
        # Body

        Some **text** and [a link](/rel).
        """
        let (p, f) = pipeline([url.absoluteString: StubResponse(body: md, contentType: "text/markdown")])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.source == .markdown)
        #expect(page.title == "Hello")
        #expect(page.byline == "Dave")
        #expect(page.date == ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z"))
        #expect(page.image == URL(string: "https://dave.example/cover.png"))
        #expect(page.prev == URL(string: "https://dave.example/older"))
        #expect(page.next == URL(string: "https://dave.example/newer"))
        #expect(page.bodyHTML.contains("<strong>text</strong>"))
        #expect(page.bodyHTML.contains("https://dave.example/rel"))
        #expect(!page.bodyHTML.contains("title: Hello"))
        #expect(f.requestedHeaders[url]?["Accept"] == "text/markdown, text/html;q=0.9")
    }

    @Test func markdownBaseIsFinalURL() async {
        let r = StubResponse(body: "[x](rel)", contentType: "text/markdown", finalURL: "https://other.example/dir/page")
        let (p, _) = pipeline([url.absoluteString: r])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.bodyHTML.contains("https://other.example/dir/rel"))
        #expect(page.url == URL(string: "https://other.example/dir/page"))
    }

    @Test func badFrontMatterValuesAreDropped() async {
        let md = "---\ntitle: T\npubDate: nonsense\nurlNext: javascript:alert(1)\nurlPrev: mailto:a@b.c\n---\nhi"
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: md, contentType: "text/markdown")])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.date == nil)
        #expect(page.next == nil)
        #expect(page.prev == nil)
    }

    @Test func rfc822DateParses() async {
        let md = "---\npubDate: Tue, 01 Dec 2026 10:00:00 +0000\n---\nhi"
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: md, contentType: "text/markdown")])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.date == ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z"))
    }

    @Test func markdownLabelledButHTMLIsSniffed() async {
        let html = "<!DOCTYPE html><html><head><title>Hi</title></head><body><p>Real page</p></body></html>"
        let ex = StubExtractor(result: ExtractedArticle(title: "Extracted", byline: nil, html: "<p>Extracted body</p>"))
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: html, contentType: "text/markdown")], extractor: ex)
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.source == .reader)
        #expect(page.title == "Extracted")
        #expect(ex.calls.count == 1)
    }

    @Test func alternateLinkFollowed() async {
        let html = "<html><head><link rel=\"alternate\" type=\"text/markdown\" href=\"/post.md\"></head><body>x</body></html>"
        let ex = StubExtractor(result: ExtractedArticle(title: "No", byline: nil, html: "<p>no</p>"))
        let (p, f) = pipeline([
            url.absoluteString: StubResponse(body: html, contentType: "text/html"),
            "https://dave.example/post.md": StubResponse(body: "---\ntitle: Alt\n---\nAlt body", contentType: "text/markdown"),
        ], extractor: ex)
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.source == .markdown)
        #expect(page.title == "Alt")
        #expect(page.bodyHTML.contains("Alt body"))
        #expect(ex.calls.count == 0)
        #expect(f.requested.count == 2)
    }

    @Test func readerWhenNoMarkdown() async {
        let ex = StubExtractor(result: ExtractedArticle(title: "T", byline: "B", html: "<p>Hello <script>x</script>world</p>"))
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: "<html><body>x</body></html>", contentType: "text/html")], extractor: ex)
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.source == .reader)
        #expect(page.title == "T")
        #expect(page.byline == "B")
        #expect(page.bodyHTML.contains("Hello"))
        #expect(!page.bodyHTML.contains("script"))
    }

    @Test func feedContentWhenExtractorFails() async {
        let item = CachedItem(id: "1", title: "Feed title", url: url, date: nil, summary: nil, contentHTML: "<p>From feed</p>")
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: "<html><body>x</body></html>", contentType: "text/html")])
        let page = await p.read(url, feedItem: item, person: nil)
        #expect(page.source == .feedContent)
        #expect(page.title == "Feed title")
        #expect(page.bodyHTML.contains("From feed"))
    }

    @Test func failedFetchFallsToFeedThenSafari() async {
        let item = CachedItem(id: "1", title: "F", url: url, date: nil, summary: nil, contentHTML: "<p>From feed</p>")
        let (p, _) = pipeline([:])  // 404
        #expect(await p.read(url, feedItem: item, person: nil).source == .feedContent)
        #expect(await p.read(url, feedItem: nil, person: nil).source == .safari)
        let down = ReaderPipeline(fetcher: StubFetcher([:], networkFailure: true), extractor: StubExtractor(result: nil), sanitizer: Sanitizer())
        #expect(await down.read(url, feedItem: item, person: nil).source == .feedContent)
        #expect(await down.read(url, feedItem: nil, person: nil).source == .safari)
    }

    @Test func noFeedContentAndNoArticleIsSafari() async {
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: "<html></html>", contentType: "text/html")])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.source == .safari)
        #expect(page.url == url)
    }

    @Test func pdfGoesToSafari() async {
        let ex = StubExtractor(result: ExtractedArticle(title: nil, byline: nil, html: "<p>x</p>"))
        let item = CachedItem(id: "1", title: "F", url: url, date: nil, summary: nil, contentHTML: "<p>feed</p>")
        for type in ["application/pdf", "image/png", "video/mp4", "audio/mpeg", "application/octet-stream", "application/zip"] {
            let (p, _) = pipeline([url.absoluteString: StubResponse(body: "%PDF", contentType: type)], extractor: ex)
            let page = await p.read(url, feedItem: item, person: nil)
            #expect(page.source == .safari, "\(type)")
        }
        #expect(ex.calls.count == 0)
    }

    @Test func imagesCarriedFromSanitizer() async {
        let md = "![a](https://dave.example/a.png)"
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: md, contentType: "text/markdown")])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.images == [URL(string: "https://dave.example/a.png")!])
    }

    // MARK: redirects

    @Test func redirectedAlternateResolvesAgainstFinalURL() async {
        let html = "<html><head><link rel=alternate type=text/markdown href=\"post.md\"></head><body>x</body></html>"
        let (p, f) = pipeline([
            url.absoluteString: StubResponse(body: html, contentType: "text/html", finalURL: "https://other.example/dir/page"),
            "https://other.example/dir/post.md": StubResponse(body: "[l](rel)", contentType: "text/markdown",
                                                              finalURL: "https://third.example/a/post.md"),
        ])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(f.requested.contains(URL(string: "https://other.example/dir/post.md")!))
        #expect(page.source == .markdown)
        #expect(page.bodyHTML.contains("https://third.example/a/rel"))
    }

    @Test func redirectedExtractorGetsFinalURL() async {
        let final = URL(string: "https://other.example/dir/page")!
        let ex = StubExtractor(result: ExtractedArticle(title: "T", byline: nil, html: "<p><a href=\"rel\">x</a></p>"))
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: "<html><body>x</body></html>", contentType: "text/html",
                                                                finalURL: final.absoluteString)], extractor: ex)
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(ex.calls.urls == [final])
        #expect(page.bodyHTML.contains("https://other.example/dir/rel"))
        #expect(page.url == final)
    }

    @Test func redirectedMarkdownResolvesNextAndImage() async {
        let md = "---\nurlNext: next\nimage: img.png\nurlPrev: ../prev\n---\nhi"
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: md, contentType: "text/markdown",
                                                                finalURL: "https://other.example/dir/page")])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.next == URL(string: "https://other.example/dir/next"))
        #expect(page.image == URL(string: "https://other.example/dir/img.png"))
        #expect(page.prev == URL(string: "https://other.example/prev"))
    }

    @Test func nonHTTPImageDropped() async {
        let md = "---\nimage: javascript:alert(1)\n---\nhi"
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: md, contentType: "text/markdown")])
        #expect(await p.read(url, feedItem: nil, person: nil).image == nil)
    }

    // MARK: sniffing

    @Test(arguments: [
        "<!DOCTYPE html><p>x</p>",
        "<html lang=en><p>x</p>",
        "   \n\t <HTML><p>x</p>",
        "Some words first <head><title>t</title></head>",
        "Some words first <body>x</body>",
    ]) func sniffedAsHTML(_ body: String) async {
        let ex = StubExtractor(result: ExtractedArticle(title: "E", byline: nil, html: "<p>e</p>"))
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: body, contentType: "text/markdown")], extractor: ex)
        #expect(await p.read(url, feedItem: nil, person: nil).source == .reader)
    }

    @Test func plainMarkdownNotSniffed() async {
        let body = "# Title\n\nA paragraph about a column.\n" + String(repeating: "x", count: 600) + " <body>"
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: body, contentType: "text/markdown")])
        #expect(await p.read(url, feedItem: nil, person: nil).source == .markdown)
    }

    // MARK: alternates

    @Test func textPlainAlternateAccepted() async {
        let html = "<html><head><link rel=\"alternate\" type=\"text/plain\" href=\"/p.txt\"></head></html>"
        let (p, _) = pipeline([
            url.absoluteString: StubResponse(body: html, contentType: "text/html"),
            "https://dave.example/p.txt": StubResponse(body: "plain *md*", contentType: "text/plain"),
        ])
        #expect(await p.read(url, feedItem: nil, person: nil).source == .markdown)
    }

    @Test(arguments: ["html", "404"]) func badAlternateFallsToExtractor(_ kind: String) async {
        let html = "<html><head><link rel=\"alternate\" type=\"text/markdown\" href=\"/p.md\"></head></html>"
        var routes = [url.absoluteString: StubResponse(body: html, contentType: "text/html")]
        if kind == "html" {
            routes["https://dave.example/p.md"] = StubResponse(body: "<html><body>no</body></html>", contentType: "text/markdown")
        }
        let ex = StubExtractor(result: ExtractedArticle(title: "E", byline: nil, html: "<p>e</p>"))
        let (p, _) = pipeline(routes, extractor: ex)
        #expect(await p.read(url, feedItem: nil, person: nil).source == .reader)
        #expect(ex.calls.count == 1)
    }

    @Test func wideAlternateSelectorMatches() async {
        let html = "<html><head><link rel=\"alternate nofollow\" type=\"text/markdown; charset=utf-8\" href=\"/p.md\"></head></html>"
        let (p, _) = pipeline([
            url.absoluteString: StubResponse(body: html, contentType: "text/html"),
            "https://dave.example/p.md": StubResponse(body: "md", contentType: "text/markdown"),
        ])
        #expect(await p.read(url, feedItem: nil, person: nil).source == .markdown)
    }

    @Test func alternateEqualToFinalURLSkipped() async {
        let html = "<html><head><link rel=\"alternate\" type=\"text/markdown\" href=\"/post\"></head></html>"
        let ex = StubExtractor(result: ExtractedArticle(title: "E", byline: nil, html: "<p>e</p>"))
        let (p, f) = pipeline([url.absoluteString: StubResponse(body: html, contentType: "text/html")], extractor: ex)
        _ = await p.read(url, feedItem: nil, person: nil)
        #expect(f.requested.count == 1)
    }

    // MARK: sanitizeFailed

    func failing(_ routes: [String: StubResponse], extractor: StubExtractor = StubExtractor(result: nil)) -> ReaderPipeline {
        var s = Sanitizer(); s.failWhen = { _ in true }
        return ReaderPipeline(fetcher: StubFetcher(routes), extractor: extractor, sanitizer: s)
    }

    @Test func sanitizeFailureIsReportedForMarkdown() async {
        let p = failing([url.absoluteString: StubResponse(body: "# Hi", contentType: "text/markdown")])
        let page = await p.read(url, feedItem: nil, person: nil)
        #expect(page.source == .markdown)
        #expect(page.sanitizeFailed)
        #expect(page.bodyHTML.isEmpty)
    }

    @Test func sanitizeFailureIsReportedForReaderAndFeedContent() async {
        let ex = StubExtractor(result: ExtractedArticle(title: "E", byline: nil, html: "<p>e</p>"))
        let html = StubResponse(body: "<html><body>x</body></html>", contentType: "text/html")
        let reader = await failing([url.absoluteString: html], extractor: ex).read(url, feedItem: nil, person: nil)
        #expect(reader.source == .safari && !reader.sanitizeFailed)

        let item = CachedItem(id: "1", title: "T", url: url, date: nil, summary: nil, contentHTML: "<p>feed</p>")
        let feed = await failing([:]).read(url, feedItem: item, person: nil)
        #expect(feed.source == .feedContent && feed.sanitizeFailed)
    }

    @Test func sanitizeFailureIsFalseOnSuccess() async {
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: "# Hi", contentType: "text/markdown")])
        #expect(await p.read(url, feedItem: nil, person: nil).sanitizeFailed == false)
    }

    // MARK: duplicate title and date

    func md(title: String?, date: String? = "2026-12-02T14:53:09Z", body: String) -> String {
        var fm = "---\n"
        if let title { fm += "title: \(title)\n" }
        if let date { fm += "pubDate: \(date)\n" }
        return fm + "---\n" + body
    }

    func page(_ text: String) async -> ReadingPage {
        let (p, _) = pipeline([url.absoluteString: StubResponse(body: text, contentType: "text/markdown")])
        return await p.read(url, feedItem: nil, person: nil)
    }

    @Test func matchingH1AndDateLineAreDropped() async {
        let pg = await page(md(title: "The Creed", body: "# The Creed\n\n*December 2, 2026*\n\nFirst paragraph."))
        #expect(!pg.bodyHTML.contains("<h1"))
        #expect(!pg.bodyHTML.contains("December 2, 2026"))
        #expect(pg.bodyHTML.contains("First paragraph."))
    }

    @Test func differentH1IsKept() async {
        let pg = await page(md(title: "The Creed", body: "# Something else\n\n*December 2, 2026*\n\nText."))
        #expect(pg.bodyHTML.contains("<h1"))
        #expect(pg.bodyHTML.contains("December 2, 2026"))
    }

    @Test func nonDateParagraphAfterH1IsKept() async {
        let pg = await page(md(title: "The Creed", body: "# The Creed\n\nIn all affection, rename that.\n"))
        #expect(!pg.bodyHTML.contains("<h1"))
        #expect(pg.bodyHTML.contains("In all affection"))
    }

    @Test func differentDayParagraphIsKept() async {
        let pg = await page(md(title: "The Creed", body: "# The Creed\n\n*December 9, 2026*\n\nText."))
        #expect(!pg.bodyHTML.contains("<h1"))
        #expect(pg.bodyHTML.contains("December 9, 2026"))
    }

    @Test(arguments: ["December 2, 2026", "2 December 2026", "2026-12-02", "Dec 2, 2026"])
    func dateFormatsAreRecognised(_ text: String) async {
        let pg = await page(md(title: "T", body: "# T\n\n**\(text)**\n\nBody."))
        #expect(!pg.bodyHTML.contains(text))
        #expect(pg.bodyHTML.contains("Body."))
    }

    @Test func curlyAndStraightQuotesMatch() async {
        let pg = await page(md(title: "The Vibecoder's Creed — \"Now\"...", body: "# The Vibecoder\u{2019}s  Creed \u{2013} \u{201C}Now\u{201D}\u{2026}\n\nText."))
        #expect(!pg.bodyHTML.contains("<h1"))
    }

    @Test func noTitleDropsNothing() async {
        let pg = await page(md(title: nil, body: "# Heading\n\n*December 2, 2026*\n\nText."))
        #expect(pg.bodyHTML.contains("<h1"))
        #expect(pg.bodyHTML.contains("December 2, 2026"))
    }

    @Test func h1NotFirstIsKept() async {
        let pg = await page(md(title: "T", body: "Intro.\n\n# T\n\nText."))
        #expect(pg.bodyHTML.contains("<h1"))
    }

    // MARK: sanitizer failure fall-through

    @Test func readerSanitizeFailureFallsToFeedContentThatSanitizes() async {
        let ex = StubExtractor(result: ExtractedArticle(title: "E", byline: nil, html: "<p>from-reader</p>"))
        let item = CachedItem(id: "1", title: "T", url: url, date: nil, summary: nil, contentHTML: "<p>from-feed</p>")
        let html = StubResponse(body: "<html><body>x</body></html>", contentType: "text/html")
        var s = Sanitizer(); s.failWhen = { $0.contains("from-reader") }
        let p = ReaderPipeline(fetcher: StubFetcher([url.absoluteString: html]), extractor: ex, sanitizer: s)
        let page = await p.read(url, feedItem: item, person: nil)
        #expect(page.source == .feedContent)
        #expect(!page.sanitizeFailed)
        #expect(page.bodyHTML.contains("from-feed"))
    }

    @Test func nilPubDateKeepsParagraphAfterMatchingH1() async {
        let pg = await page(md(title: "The Creed", date: nil, body: "# The Creed\n\n*December 2, 2026*\n\nText."))
        #expect(!pg.bodyHTML.contains("<h1"))
        #expect(pg.bodyHTML.contains("December 2, 2026"))
    }

    @Test func bothSanitizeCallsFailingReportsFinalFallback() async {
        let ex = StubExtractor(result: ExtractedArticle(title: "E", byline: nil, html: "<p>e</p>"))
        let item = CachedItem(id: "1", title: "T", url: url, date: nil, summary: nil, contentHTML: "<p>feed</p>")
        let html = StubResponse(body: "<html><body>x</body></html>", contentType: "text/html")
        // Simulated failure hits every sanitize call, so the feed content fails too: final fallback reports it.
        let page = await failing([url.absoluteString: html], extractor: ex).read(url, feedItem: item, person: nil)
        #expect(page.source == .feedContent)
        #expect(page.sanitizeFailed)
        // With no feed item the reader failure falls to Safari, not a failure page.
        let noItem = await failing([url.absoluteString: html], extractor: ex).read(url, feedItem: nil, person: nil)
        #expect(noItem.source == .safari)
        #expect(!noItem.sanitizeFailed)
    }
}
