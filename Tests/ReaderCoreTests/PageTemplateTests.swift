import Foundation
import Testing
import SocialSpecCore
@testable import ReaderCore

@Suite struct PageTemplateTests {
    let theme = Theme.bundled[1]
    let site = URL(string: "https://jan.example")!

    func readingPage(source: PageSource = .markdown) -> ReadingPage {
        ReadingPage(source: source, url: URL(string: "https://jan.example/p/1")!, title: "Hello <b>world</b>",
                    byline: "Jan \"J\" & Co", date: Date(timeIntervalSince1970: 1_700_000_000),
                    image: URL(string: "https://jan.example/hero.jpg"), bodyHTML: "<p>Body</p>",
                    images: [URL(string: "https://jan.example/hero.jpg")!],
                    prev: URL(string: "https://jan.example/p/0"), next: nil,
                    person: PersonKey(site: URL(string: "https://jan.example")!))
    }

    func profile(files: SocialFiles = [], about: String? = nil, opml: String? = nil, vcf: String? = nil,
                 name: String = "Jan", unreachable: Bool = false) -> PersonProfile {
        PersonProfile(key: PersonKey(site: site)!, name: name, summary: "Writes things", site: site, files: files,
                      about: about.map { AboutDocument(about: $0, fileURL: site.appendingPathComponent(".well-known/about.md")) }, aboutBase: site.appendingPathComponent(".well-known/about.md"),
                      following: opml.flatMap(OPML.parse), contact: vcf.map { ContactCard(vcard: $0) }, feed: nil,
                      unreachable: unreachable)
    }

    static let opml = """
    <?xml version="1.0"?><opml version="2.0"><head><title>F</title></head><body>
    <outline text="Friends"><outline type="rss" text="Ann &lt;script&gt;" xmlUrl="https://ann.example/feed" htmlUrl="https://ann.example"/>
    <outline type="rss" text="Bob" xmlUrl="https://bob.example/feed" htmlUrl="https://bob.example"/></outline></body></opml>
    """

    @Test func documentHasNoScript() {
        let doc = PageTemplate.document(theme: theme, fontScale: 1.2, body: "<p>x</p>", title: "T <i>")
        #expect(!doc.lowercased().contains("<script"))
        #expect(doc.contains("<title>T &lt;i&gt;</title>"))
        #expect(doc.contains("name=\"viewport\""))
        #expect(doc.contains("Content-Security-Policy"))
        #expect(doc.contains("default-src 'none'"))
        #expect(doc.contains("base-uri 'none'"))
        #expect(doc.contains("form-action 'none'"))
        #expect(doc.contains("<meta http-equiv=\"x-dns-prefetch-control\" content=\"off\">"))
        #expect(doc.contains("calc(100% * var(--zoom, 1.20))"))
        // base before theme
        let b = doc.range(of: "SocialReader base layout")!.lowerBound
        let t = doc.range(of: "Quiet: ")!.lowerBound
        #expect(b < t)
        for t in Theme.bundled {
            #expect(!PageTemplate.document(theme: t, fontScale: 1, body: "", title: "x").lowercased().contains("<script"))
        }
    }

    @Test func documentNeutralisesStyleBreakout() {
        let evil = Theme(id: "e", name: "E", css: "a{}</style><script>alert(1)</script>", bundled: false, source: nil)
        let doc = PageTemplate.document(theme: evil, fontScale: 1, body: "", title: "x")
        #expect(doc.components(separatedBy: "</style>").count == 2)  // only our own closing tag
    }

    @Test func fontScaleIsClampedInDocument() {
        let doc = PageTemplate.document(theme: theme, fontScale: 9, body: "", title: "x")
        #expect(doc.contains("calc(100% * var(--zoom, 1.60))"))
    }

    @Test func readingFooterNamesSource() {
        #expect(PageTemplate.reading(readingPage(source: .markdown)).contains("Markdown from the site"))
        #expect(PageTemplate.reading(readingPage(source: .reader)).contains("Reader view of a web page"))
        #expect(PageTemplate.reading(readingPage(source: .feedContent)).contains("From the feed"))
    }

    @Test func readingEscapesFieldsAndRendersBody() {
        var page = readingPage(); page.images = []
        let html = PageTemplate.reading(page)
        #expect(html.contains("Hello &lt;b&gt;world&lt;/b&gt;"))
        #expect(html.contains("Jan &quot;J&quot; &amp; Co"))
        #expect(html.contains("<p>Body</p>"))
        #expect(html.contains("class=\"footer-source\""))
        #expect(html.contains("href=\"https://jan.example/p/0\""))
        #expect(html.contains("socialreader-img:https%3A%2F%2Fjan%2Eexample%2Fhero%2Ejpg"))
        #expect(!html.lowercased().contains("<script"))
    }

    @Test func heroComesFromFrontMatterAndJoinsTheAllowList() {
        var p = readingPage(); p.images = [URL(string: "https://jan.example/body.png")!]
        #expect(PageTemplate.reading(p).contains("class=\"hero\""))
        #expect(PageTemplate.allowedImages(for: p).map(\.absoluteString) == ["https://jan.example/hero.jpg", "https://jan.example/body.png"])
        p.image = nil
        #expect(!PageTemplate.reading(p).contains("class=\"hero\""))
        // Already in the body: not shown twice.
        p.image = p.images[0]
        #expect(!PageTemplate.reading(p).contains("class=\"hero\""))
        #expect(PageTemplate.allowedImages(for: p).count == 1)
    }

    @Test func personPageMarksMissingFiles() {
        let r = PageTemplate.person(profile(files: [.about]), posts: [], following: [])
        #expect(r.html.contains("file on\">") || r.html.contains("class=\"file on\""))
        #expect(r.html.contains("class=\"file off\""))
        #expect(r.html.components(separatedBy: "class=\"file off\"").count - 1 == 2)
        #expect(r.html.contains("They haven&#39;t published following.opml."))
        #expect(r.html.contains("class=\"hints\""))
        // The hints lead to Publish your own, once.
        #expect(r.html.components(separatedBy: "href=\"socialreader-action:publish\"").count - 1 == 1)
    }

    @Test func personPageOmitsAbsentSections() {
        let h = PageTemplate.person(profile(), posts: [], following: []).html
        for c in ["section about", "section posts", "section follows", "section contact"] {
            #expect(!h.contains(c), "\(c)")
        }
    }

    @Test func personPageRendersSectionsAndEscapes() {
        let p = profile(files: [.about, .following, .contact],
                        about: "# Jan\n\nHi <script>alert(1)</script> there ![x](https://jan.example/a.png)",
                        opml: Self.opml,
                        vcf: "BEGIN:VCARD\nVERSION:3.0\nFN:Jan <b>\nEMAIL:jan@example.com\nEND:VCARD",
                        name: "Jan <i>")
        let item = CachedItem(id: "1", title: "A <b>post</b>", url: URL(string: "https://jan.example/p/1")!, date: nil,
                              summary: "Sum & <mary>", contentHTML: nil)
        let annKey = PersonKey(site: URL(string: "https://ann.example")!)!
        let r = PageTemplate.person(p, posts: [item], following: [annKey])
        let h = r.html
        #expect(!h.lowercased().contains("<script"))
        #expect(h.contains("Jan &lt;i&gt;"))
        #expect(h.contains("A &lt;b&gt;post&lt;/b&gt;"))
        #expect(h.contains("Sum &amp; &lt;mary&gt;"))
        #expect(h.contains("Ann &lt;script&gt;"))
        #expect(h.contains("Jan &lt;b&gt;"))
        #expect(h.contains("href=\"mailto:jan@example.com\""))
        #expect(h.contains("socialreader-action:read?url=https%3A%2F%2Fjan.example%2Fp%2F1&amp;key=jan.example"))
        #expect(h.contains("socialreader-action:unfollow?key=ann.example"))
        #expect(h.contains("socialreader-action:follow?key=bob.example"))
        #expect(h.contains("class=\"follow-button\""))
        #expect(h.contains("href=\"https://ann.example\""))
        #expect(!h.contains("Add to Contacts"))
        #expect(!h.contains("class=\"hints\""))
        #expect(r.images == [URL(string: "https://jan.example/a.png")!])
        #expect(h.contains("Friends"))
    }

    @Test func followKeyIsPercentEncoded() {
        let key = PersonKey(site: URL(string: "https://medium.com/@jan")!)!
        let opml = """
        <opml version="2.0"><body><outline type="rss" text="Jan" xmlUrl="https://medium.com/feed/@jan" htmlUrl="https://medium.com/@jan"/></body></opml>
        """
        let h = PageTemplate.person(profile(files: [.following], opml: opml), posts: [], following: []).html
        #expect(h.contains("socialreader-action:follow?key=medium.com%2F%40jan"))
        _ = key
    }

    @Test func unreachableSiteSaysSo() {
        let h = PageTemplate.person(profile(unreachable: true), posts: [], following: []).html
        #expect(h.contains("class=\"notice\""))
        #expect(!h.contains("class=\"hints\""))
    }

    @Test func escapesSpecialsFollowedByCombiningMarks() {
        let mark = "\u{301}"
        #expect(PageTemplate.esc("\"" + mark) == "&quot;" + mark)
        #expect(PageTemplate.esc("<" + mark) == "&lt;" + mark)
        #expect(PageTemplate.esc("&" + mark + "'" + mark + ">" + mark) == "&amp;" + mark + "&#39;" + mark + "&gt;" + mark)
        // Text context, through the templates.
        var p = readingPage(); p.title = "<" + mark + "script>"; p.byline = "\"" + mark
        let r = PageTemplate.reading(p)
        #expect(r.contains("&lt;" + mark + "script&gt;"))
        #expect(r.contains("&quot;" + mark))
        let doc = PageTemplate.document(theme: theme, fontScale: 1, body: "", title: "<" + mark + "b")
        #expect(doc.contains("<title>&lt;" + mark + "b</title>"))
        let h = PageTemplate.person(profile(name: "\"" + mark), posts: [], following: []).html
        #expect(h.contains("&quot;" + mark))
        #expect(!h.contains("<h1>\"" + mark))
        // Attribute context: the escaper is the same one that builds href values.
        #expect(PageTemplate.esc("x\"" + mark + " onmouseover=\"y") == "x&quot;" + mark + " onmouseover=&quot;y")
    }
}
