import Testing
import Foundation
@testable import ReaderCore

@Suite struct SanitizerTests {
    let base = URL(string: "https://example.com/blog/post/")!
    let s = Sanitizer()

    @Test func stripsScriptStyleIframeAndHandlers() {
        let html = """
        <p onclick="x()" style="color:red">Hi</p><script>alert(1)</script><style>p{}</style>
        <iframe src="https://evil.example/"></iframe><object data="x"></object><embed src="x">
        <form action="/x"><input name="q">formtext</form><svg><circle/></svg>
        <img src="https://example.com/a.png" onerror="alert(1)">
        <a href="javascript:alert(1)">bad</a> <a href="https://ok.example/" target="_blank">ok</a>
        """
        let out = s.clean(html: html, base: base).html
        for bad in ["script", "alert", "style", "iframe", "object", "embed", "<form", "<input", "formtext", "svg", "circle", "onerror", "onclick", "javascript:", "target"] {
            #expect(!out.contains(bad), "found \(bad) in \(out)")
        }
        #expect(out.contains("Hi"))
        #expect(out.contains("href=\"https://ok.example/\""))
        #expect(out.contains("rel=\"noopener\""))
    }

    @Test func resolvesRelativeLinksAgainstBase() {
        let final = URL(string: "https://final.example/a/b/")!
        let r = s.clean(html: "<a href=\"../c\">c</a><a href=\"/d\">d</a><img src=\"i.png\">", base: final)
        #expect(r.html.contains("href=\"https://final.example/a/c\""))
        #expect(r.html.contains("href=\"https://final.example/d\""))
        #expect(r.images == [URL(string: "https://final.example/a/b/i.png")!])
    }

    @Test func imagesRewrittenAndCapped() {
        let imgs = (0..<15).map { "<img src=\"https://img.example/\($0).png?a=b&c=d\" alt=\"\($0)\">" }.joined()
        let dup = "<img src=\"https://img.example/0.png?a=b&c=d\">"
        let r = s.clean(html: dup + imgs, base: base)
        #expect(r.images.count == 12)
        #expect(r.images.first == URL(string: "https://img.example/0.png?a=b&c=d"))
        #expect(r.html.components(separatedBy: "<img").count - 1 <= 13)
        #expect(!r.html.contains("https://img.example"))
        let enc = "https://img.example/0.png?a=b&c=d".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        #expect(r.html.contains("socialreader-img:" + enc))
        #expect(!r.html.contains("14.png"))
    }

    @Test func markdownRawHTMLStripped() {
        let r = s.markdown("Hello <script>alert(1)</script> **bold**\n\n<iframe src=\"x\"></iframe>\n\n[x](javascript:alert(1))", base: base)
        #expect(!r.html.contains("script"))
        #expect(!r.html.contains("alert"))
        #expect(!r.html.contains("iframe"))
        #expect(!r.html.contains("javascript:"))
        #expect(r.html.contains("<strong>bold</strong>"))
    }

    @Test func markdownTableRendered() {
        let r = s.markdown("| a | b |\n|---|---|\n| 1 | 2 |\n", base: base)
        #expect(r.html.contains("<table"))
        #expect(r.html.contains("<th"))
        #expect(r.html.contains("<td"))
    }

    @Test func oversizedInputIsTruncated() {
        let big = String(repeating: "a", count: 3_000_000)
        let r = s.clean(html: "<p>" + big + "</p>", base: base)
        #expect(r.html.count <= 2_000_100)
    }
}
