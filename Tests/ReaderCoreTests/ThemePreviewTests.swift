import Foundation
import Testing
import SocialSpecCore
@testable import ReaderCore

/// Writes one sample reading page and one sample person page per bundled theme, plus an index, to
/// `$SOCIALREADER_PREVIEW_DIR`, or a `socialreader-themes` folder in the temporary directory when that isn't set.
/// Skipped unless asked for:
///
///     SOCIALREADER_PREVIEW=1 SOCIALREADER_PREVIEW_DIR=/some/folder swift test --filter ThemePreviewTests
@Suite struct ThemePreviewTests {
    static let enabled = ProcessInfo.processInfo.environment["SOCIALREADER_PREVIEW"] != nil

    static let article = """
    Opening paragraph of a sample post. It has *emphasis*, **strong text**, and a [link](https://example.com/somewhere) to read the colours. \
    Nothing here is real; the words are placeholder text so the page can show how a theme sets a paragraph, with enough length that it wraps across several lines and the measure and leading are easy to judge.

    A second paragraph follows, so the indent, spacing and justification (where a theme uses any) are visible. Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua.

    ## A section heading

    Text after a heading, then a list:

    - First item in a list
    - Second item, a little longer so it wraps onto another line when the screen is narrow enough to need it
    - Third item with `inline code`

    > A block quotation, set apart from the text around it. It is placeholder text too.

    ### A smaller heading

    1. Numbered one
    2. Numbered two

    ```
    let sample = "a code block"
    print(sample)
    ```

    | Name | Value |
    | ---- | ----- |
    | One  | 1     |
    | Two  | 2     |

    ---

    The last paragraph, after a rule.
    """

    static let about = """
    # Sample Person

    I write about **placeholder things**. This is the *about* section, rendered from `about.md`, with a [link](https://example.com/about).

    - Likes: lists
    - Dislikes: lorem ipsum
    """

    static let opml = """
    <opml version="2.0"><head><title>Following</title></head><body>
    <outline text="Friends"><outline type="rss" text="Ann Example" xmlUrl="https://ann.example/feed" htmlUrl="https://ann.example"/>
    <outline type="rss" text="Bob Sample" xmlUrl="https://bob.example/feed" htmlUrl="https://bob.example"/></outline>
    <outline text="Writers"><outline type="rss" text="Cy Placeholder" xmlUrl="https://cy.example/feed" htmlUrl="https://cy.example"/></outline>
    </body></opml>
    """

    @Test(.enabled(if: enabled)) func writePreviews() throws {
        let dir = ProcessInfo.processInfo.environment["SOCIALREADER_PREVIEW_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("socialreader-themes")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let site = URL(string: "https://sample.example")!
        let key = PersonKey(site: site)!
        let clean = Sanitizer().markdown(Self.article, base: site)
        let reading = ReadingPage(source: .markdown, url: site.appendingPathComponent("posts/a-sample-post"),
                                  title: "A sample post about nothing in particular", byline: "Sample Person",
                                  date: Date(timeIntervalSince1970: 1_764_000_000), image: nil, bodyHTML: clean.html,
                                  images: clean.images, prev: site.appendingPathComponent("posts/before"),
                                  next: site.appendingPathComponent("posts/after"), person: key)
        let probe = SiteProbe(origin: site, about: Self.about, aboutURL: site.appendingPathComponent(".well-known/about.md"),
                              following: Self.opml)
        let parsed = ParsedSite(probe)
        let profile = PersonProfile(key: key, name: "Sample Person", summary: "Writes about placeholder things", site: site,
                                    files: [.about, .following], about: parsed.about, aboutBase: probe.aboutURL,
                                    following: parsed.following, contact: nil, feed: nil, unreachable: false)
        let posts = (1...4).map { n in
            CachedItem(id: "\(n)", title: "Placeholder post number \(n)", url: site.appendingPathComponent("posts/\(n)"),
                       date: Date(timeIntervalSince1970: 1_764_000_000 - Double(n) * 86_400 * 9),
                       summary: "A short excerpt of placeholder text so the row shows a summary under its title, long enough to wrap.", contentHTML: nil)
        }
        let followingKeys: Set<PersonKey> = [PersonKey(site: URL(string: "https://ann.example")!)!]
        let personBody = PageTemplate.person(profile, posts: posts, following: followingKeys).html

        var index = "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width, initial-scale=1\"><title>SocialReader themes</title><body style=\"font-family:system-ui;margin:2rem\"><h1>SocialReader themes</h1><ul>"
        for t in Theme.bundled {
            let r = PageTemplate.document(theme: t, fontScale: 1, body: PageTemplate.reading(reading), title: "Reading, \(t.name)")
            let p = PageTemplate.document(theme: t, fontScale: 1, body: personBody, title: "Person, \(t.name)")
            try r.write(to: dir.appendingPathComponent("\(t.id)-reading.html"), atomically: true, encoding: .utf8)
            try p.write(to: dir.appendingPathComponent("\(t.id)-person.html"), atomically: true, encoding: .utf8)
            index += "<li>\(t.name): <a href=\"\(t.id)-reading.html\">reading</a>, <a href=\"\(t.id)-person.html\">person</a></li>"
        }
        index += "</ul>"
        try index.write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    }
}
