import Testing
import Foundation
@testable import ReaderCore

/// Regression probes for the sanitizer, the app's main security boundary.
@Suite struct SanitizerAdversarialTests {
    let base = URL(string: "https://example.com/blog/post/")!
    let s = Sanitizer()
    func out(_ html: String) -> SanitizedHTML { s.clean(html: html, base: base) }

    @Test(arguments: [
        "JaVaScRiPt:alert(1)",
        "&#106;avascript&#58;alert(1)",
        "jav&#x09;ascript:alert(1)",
        "java&#10;script:alert(1)",
        "&#1;javascript:alert(1)",
        "   javascript:alert(1)",
        "vbscript:msgbox(1)",
        "data:text/html,<script>alert(1)</script>",
        "sms:1",
        "intent://x",
        "https:javascript:alert(1)",
        "https:/\\evil.example",
    ])
    func dangerousHrefDropped(_ href: String) {
        let r = out("<a href=\"\(href)\">x</a>")
        #expect(!r.html.lowercased().contains("javascript"), "\(r.html)")
        #expect(!r.html.contains("href="), "\(r.html)")
        #expect(!r.html.contains("evil.example"), "\(r.html)")
        #expect(!r.html.contains("data:"), "\(r.html)")
        #expect(r.html.contains("x"))
    }

    @Test func allowedProtocolsKept() {
        let r = out("<a href=\"mailto:a@b.c\">m</a><a href=\"tel:+1\">t</a><a href=\"https://ok.example/\">h</a>")
        #expect(r.html.contains("mailto:a@b.c"))
        #expect(r.html.contains("tel:+1"))
        #expect(r.html.contains("https://ok.example/"))
    }

    @Test(arguments: [
        "data:image/png;base64,AAAA",
        "ftp://x.example/a.png",
        "file:///etc/passwd",
        "javascript:alert(1)",
        "https:///x.png",
    ])
    func nonHttpImageRemoved(_ src: String) {
        let r = out("<img src=\"\(src)\">")
        #expect(!r.html.contains("<img"), "\(r.html)")
        #expect(r.images.isEmpty)
    }

    @Test func srcsetAndOtherLoadersRemoved() {
        let r = out("""
        <img src="https://a.example/1.png" srcset="https://tracker.example/x.png 2x">
        <picture><source srcset="https://evil.example/x.png"><img src="https://ok.example/y.png"></picture>
        <video src="https://evil.example/x.mp4" poster="https://evil.example/p.png"></video><audio src="https://evil.example/a"></audio>
        <table background="https://evil.example/bg.png"><tr><td background="https://evil.example/x">x</td></tr></table>
        <p style="background:url(https://evil.example/t.png)">t</p>
        <link rel="stylesheet" href="https://evil.example/s.css"><meta http-equiv="refresh" content="0;url=https://evil.example">
        <base href="https://evil.example/"><a href="x">x</a>
        """)
        for bad in ["srcset", "tracker.example", "evil.example", "<source", "<video", "<audio", "background", "<link", "<meta", "<base", "style"] {
            #expect(!r.html.contains(bad), "found \(bad) in \(r.html)")
        }
        // relative link resolves against the real base, not the injected <base>
        #expect(r.html.contains("https://example.com/blog/post/x"))
    }

    @Test func scriptingContainersRemoved() {
        let inputs = [
            "<svg><a xlink:href=\"javascript:alert(1)\"><text>t</text></a><image href=\"https://evil.example/x\"/></svg>",
            "<SVG onload=alert(1)><p>t</p></SVG>",
            "<math><mtext><table><mglyph><style><img src=x onerror=alert(1)></style></mglyph></table></mtext></math>",
            "<math><maction actiontype=\"statusline\" xlink:href=\"javascript:alert(1)\">x</maction></math>",
            "<frameset><frame src=\"https://evil.example/\"></frameset>",
        ]
        for i in inputs {
            let r = out(i)
            #expect(!r.html.contains("onerror"), "\(i) -> \(r.html)")
            #expect(!r.html.contains("javascript"), "\(i) -> \(r.html)")
            #expect(!r.html.contains("<script"), "\(i) -> \(r.html)")
            #expect(!r.html.contains("evil.example"), "\(i) -> \(r.html)")
            #expect(!r.html.contains("<frame"), "\(i) -> \(r.html)")
            // nothing may survive as an image
            #expect(r.images.isEmpty, "\(i) -> \(r.images)")
        }
    }

    @Test func rawTextElementsComeOutEscapedNotAsTags() {
        for i in ["<xmp><img src=x onerror=alert(1)></xmp>", "<textarea><img src=x></textarea>", "<plaintext><img src=x>", "<![CDATA[<img src=x onerror=alert(1)>]]>"] {
            let r = out(i)
            #expect(!r.html.contains("<img"), "\(i) -> \(r.html)")
            #expect(r.images.isEmpty, "\(i)")
        }
    }

    @Test func emptyCommentTrickLeavesOnlyAPlainImage() {
        // `<!-->` is a complete empty comment, so the img is real; the handler must still go.
        let r = out("<!--><img src=x onerror=alert(1)>--><p>a</p>")
        #expect(!r.html.contains("onerror"))
        #expect(r.images == [URL(string: "https://example.com/blog/post/x")!])
    }

    @Test func protocolRelativeResolvesToHttps() {
        let r = out("<a href=\"//evil.example/p\">x</a><img src=\"//evil.example/i.png\">")
        #expect(r.html.contains("href=\"https://evil.example/p\""))
        #expect(r.images == [URL(string: "https://evil.example/i.png")!])
    }

    @Test func imageSchemeSpoofIsReencoded() {
        let r = out("<img src=\"socialreader-img:https%3A%2F%2Fevil.example%2Fx\"><img src=\"https://ok.example/socialreader-img:x\">")
        // the page-supplied scheme is not http(s), so that image is gone; the other is wrapped
        #expect(r.images == [URL(string: "https://ok.example/socialreader-img:x")!])
        #expect(r.html.components(separatedBy: "<img").count - 1 == 1)
        #expect(!r.html.contains("https%3A%2F%2Fevil"))
    }

    @Test func imageURLPercentAndUnicodePreserved() {
        let r = out("<img src=\"https://ok.example/a%20b.png?q=%2F&x=y#frag\"><img src=\"https://ok.example/caf\u{e9}/x.png\">")
        #expect(r.images.count == 2)
        #expect(r.images[0].absoluteString.hasPrefix("https://ok.example/a%20b.png?q=%2F&x=y"))
        // every payload is plain ASCII alphanumerics and %
        for m in r.html.components(separatedBy: "socialreader-img:").dropFirst() {
            let payload = m.prefix { $0 != "\"" }
            #expect(payload.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "%") }, "\(payload)")
        }
    }

    @Test func imageCaseDuplicateCollapsed() {
        let r = out("<img src=\"https://ok.example/a.png\"><img src=\"HTTPS://OK.EXAMPLE/a.png\">")
        #expect(r.images.count == 1)
    }

    @Test func nestedAnchorAndTargetHandling() {
        let r = out("<a href=\"https://a.example/\"><a href=\"javascript:x\">y</a></a><a target=\"_blank\" name=\"x\">n</a>")
        #expect(!r.html.contains("javascript"))
        #expect(!r.html.contains("target"))
        #expect(!r.html.contains("name="))
    }

    @Test func htmlDocumentWrapperAndTitleRemoved() {
        let r = out("<html><head><title>T</title><script>x</script></head><body><p>b</p></body></html>")
        #expect(!r.html.contains("<title"))
        #expect(!r.html.contains("script"))
        #expect(r.html.contains("<p>b</p>"))
    }

    @Test func markdownAutolinksAndRefs() {
        let js = s.markdown("<javascript:alert(1)>", base: base)
        #expect(!js.html.contains("href=\"javascript"))
        let ref = s.markdown("[a][r]\n\n[r]: data:text/html,x", base: base)
        #expect(!ref.html.contains("data:"))
        let img = s.markdown("![x](javascript:alert(1))", base: base)
        #expect(!img.html.contains("javascript:"))
        #expect(img.images.isEmpty)
        let ent = s.markdown("[x](&#106;avascript:alert(1))", base: base)
        #expect(!ent.html.contains("javascript:"))
    }

    @Test func markdownRawHTMLAttributesStripped() {
        let r = s.markdown("<div onclick=x><img src=\"/rel.png\" onerror=alert(1)></div>\n\n![alt](rel2.png \"t\")\n\n<style>body{background:url(https://evil.example)}</style>\n\ntext", base: base)
        #expect(!r.html.contains("onclick"))
        #expect(!r.html.contains("onerror"))
        #expect(!r.html.contains("evil.example"))
        #expect(r.images == [URL(string: "https://example.com/rel.png")!, URL(string: "https://example.com/blog/post/rel2.png")!])
        #expect(r.html.contains("text"))
    }

    @Test func truncationInsideTagCannotInjectAttributes() {
        let pad = String(repeating: "a", count: Sanitizer.maxInputBytes - 20)
        let r = out("<p>" + pad + "<a href=\"javascript:alert(1)\" onclick=\"x\">")
        #expect(!r.html.contains("javascript"))
        #expect(!r.html.contains("onclick"))
        let tail = out(String(repeating: "a", count: Sanitizer.maxInputBytes - 10) + "<img src=\"https://evil.example/t.png\">")
        #expect(tail.images.isEmpty)
    }

    @Test func markdownExpansionStaysBounded() {
        let md = String(repeating: "**a** ", count: 400_000)
        let r = s.markdown(md, base: base)
        #expect(!r.failed)
        #expect(r.html.utf8.count < 20_000_000)
    }
}
