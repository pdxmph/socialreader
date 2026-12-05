import Foundation
import Testing
import SocialSpecCore
@testable import ReaderCore

struct MarkdownCheckTests {
    let post = URL(string: "https://dave.example/p/1")!

    @Test func markdownServedIsTrue() async {
        let f = StubFetcher([post.absoluteString: StubResponse(body: "# Hi\n\ntext", contentType: "text/markdown; charset=utf-8")])
        #expect(await MarkdownCheck.check(postURL: post, fetcher: f))
        #expect(f.requestedHeaders[post]?["Accept"]?.hasPrefix("text/markdown") == true)
    }

    @Test func htmlIsFalse() async {
        let f = StubFetcher([post.absoluteString: StubResponse(body: "<html><body>x</body></html>", contentType: "text/html")])
        #expect(await MarkdownCheck.check(postURL: post, fetcher: f) == false)
    }

    @Test func htmlLabelledMarkdownIsFalse() async {
        let f = StubFetcher([post.absoluteString: StubResponse(body: "<!doctype html><html><body>x</body></html>", contentType: "text/markdown")])
        #expect(await MarkdownCheck.check(postURL: post, fetcher: f) == false)
    }

    @Test func errorsAreFalse() async {
        #expect(await MarkdownCheck.check(postURL: post, fetcher: StubFetcher([:])) == false)
        #expect(await MarkdownCheck.check(postURL: post, fetcher: StubFetcher([:], networkFailure: true)) == false)
    }

    @Test func newestPostIsChecked() async {
        let feed = URL(string: "https://dave.example/feed.xml")!
        let rss = """
        <?xml version="1.0"?><rss version="2.0"><channel><title>D</title>
        <item><title>Old</title><link>https://dave.example/old</link><pubDate>Mon, 01 Jan 2024 10:00:00 +0000</pubDate></item>
        <item><title>New</title><link>https://dave.example/new</link><pubDate>Tue, 01 Dec 2026 10:00:00 +0000</pubDate></item>
        </channel></rss>
        """
        let f = StubFetcher([
            feed.absoluteString: StubResponse(body: rss, contentType: "application/rss+xml"),
            "https://dave.example/new": StubResponse(body: "hello", contentType: "text/markdown"),
        ])
        #expect(await MarkdownCheck.run(feed: feed, fetcher: f) == .markdown)
        #expect(f.requested.contains(URL(string: "https://dave.example/new")!))
        #expect(!f.requested.contains(URL(string: "https://dave.example/old")!))
    }

    @Test func outcomes() async {
        let feed = URL(string: "https://dave.example/feed.xml")!
        let rss = """
        <?xml version="1.0"?><rss version="2.0"><channel><title>D</title>
        <item><title>New</title><link>https://dave.example/new</link></item></channel></rss>
        """
        let html = StubFetcher([feed.absoluteString: StubResponse(body: rss, contentType: "application/rss+xml"),
                                "https://dave.example/new": StubResponse(body: "<html></html>", contentType: "text/html")])
        #expect(await MarkdownCheck.run(feed: feed, fetcher: html) == .notMarkdown)
        #expect(await MarkdownCheck.run(feed: feed, fetcher: StubFetcher([:])) == .noPosts)
        #expect(MarkdownCheck.Outcome.markdown.message == "Your posts are served as Markdown ✓")
        #expect(MarkdownCheck.Outcome.notMarkdown.message
                == "Your posts aren't served as Markdown yet. They'll show in reader view.")
    }
}

struct ExportSupportTests {
    @Test func filenameAndCaption() {
        #expect(FollowSpecExport.filename == "following.opml")
        #expect(FollowSpecExport.caption == "Publish it at /.well-known/following.opml on your site.")
    }

    @Test func writesNamedFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let p = Person(id: PersonKey(site: URL(string: "https://dave.example")!)!, name: "Dave",
                       site: URL(string: "https://dave.example")!, feed: URL(string: "https://dave.example/feed.xml"),
                       files: [], probedAt: nil, summary: nil)
        let url = try FollowSpecExport.writeFile([p], title: "Following", in: dir)
        #expect(url.lastPathComponent == "following.opml")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("xmlUrl=\"https://dave.example/feed.xml\""))
    }
}

struct ThemeErrorMessageTests {
    @Test func plainWords() {
        #expect(ThemeError.tooLarge.message == "That theme is too big (over 100 KB).")
        #expect(ThemeError.importNotAllowed.message == "Themes can't load other stylesheets.")
        #expect(ThemeError.remoteURLNotAllowed.message
                == "Themes can't load files from the web. Images and fonts have to be inline (data: URLs).")
        #expect(ThemeError.fetchFailed.message == "Couldn't fetch that theme.")
        #expect(!ThemeError.invalidMarkup.message.isEmpty)
    }
}
