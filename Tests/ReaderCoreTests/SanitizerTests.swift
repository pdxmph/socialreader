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

    private func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"))!
    }

    @Test func imagesRewrittenAndCapped() {
        let urls = (0..<15).map { "https://img.example/\($0).png?a=b&c=d" }
        let imgs = urls.enumerated().map { "<img src=\"\($1)\" alt=\"\($0)\">" }.joined()
        let dup = "<img src=\"\(urls[0])\">"
        let r = s.clean(html: dup + imgs, base: base)
        #expect(r.images == urls.prefix(12).map { URL(string: $0)! })
        // the leading duplicate plus 12 distinct images
        #expect(r.html.components(separatedBy: "<img").count - 1 == 13)
        #expect(!r.html.contains("https://img.example"))
        for u in urls.prefix(12) { #expect(r.html.contains("socialreader-img:" + enc(u))) }
        for u in urls[12...] { #expect(!r.html.contains(enc(u))) }
        #expect(!r.failed)
    }

    @Test func duplicatesBelowCapAreNotRepeated() {
        let html = "<img src=\"https://a.example/1.png\"><img src=\"https://a.example/2.png\"><img src=\"https://a.example/1.png\"><img src=\"HTTPS://A.EXAMPLE/1.png\">"
        let r = s.clean(html: html, base: base)
        #expect(r.images.count == 2)
        #expect(Set(r.images.map { Sanitizer.normalizedKey($0) }).count == r.images.count)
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
        #expect(r.html.utf8.count <= 2_000_100)
    }

    @Test func byteCapSnapsToScalarBoundary() {
        // one grapheme, 3,000,000 combining marks (2 bytes each)
        let zalgo = "a" + String(repeating: "\u{0301}", count: 3_000_000)
        let c = Sanitizer.capped(zalgo)
        #expect(c.utf8.count <= Sanitizer.maxInputBytes)
        #expect(c.utf8.count >= Sanitizer.maxInputBytes - 3)
        #expect(!c.unicodeScalars.contains("\u{FFFD}"))
        let r = s.clean(html: "<p>" + zalgo + "</p>", base: base)
        #expect(r.html.utf8.count < 2_100_000)
        // multi-byte scalar straddling the cap is dropped whole
        let emoji = String(repeating: "a", count: Sanitizer.maxInputBytes - 2) + "\u{1F600}"
        #expect(Sanitizer.capped(emoji).utf8.count == Sanitizer.maxInputBytes - 2)
    }

    @Test func emptyHostHttpURLsDropped() {
        let r = s.clean(html: "<a href=\"https:javascript:alert(1)\">x</a><a href=\"https:/\\evil.example\">y</a><img src=\"https:///x.png\"><a href=\"HTTPS:javascript:alert(1)\">z</a><a href=\"HtTp:/\\evil.example\">w</a><img SRC=\"HTTPS:///x.png\">", base: base)
        #expect(!r.html.contains("href="))
        #expect(!r.html.lowercased().contains("javascript"))
        #expect(!r.html.contains("evil.example"))
        #expect(r.images.isEmpty)
    }

    @Test func titleElementRemoved() {
        let r = s.clean(html: "<title>secret</title><p>t</p>", base: base)
        #expect(!r.html.contains("secret"))
    }
}
