import Foundation
import SocialSpecCore

/// The one HTML template. Every string that came from a site is untrusted: text is HTML-escaped,
/// Markdown and HTML bodies arrive already sanitized, and URLs are limited to a few schemes.
/// The output has no `<script>`.
public enum PageTemplate {
    // `data:` for images and fonts: themes may embed data-URI fonts and backgrounds (the validator allows `url(data:`);
    // the sanitizer strips data: images from site content, so pages can't use it.
    public static let csp = "default-src 'none'; img-src socialreader-img: data:; font-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"
    /// The most posts a person page lists.
    public static let maxPosts = 30

    // MARK: - Document

    public static func document(theme: Theme, fontScale: Double, body: String, title: String) -> String {
        let scale = String(format: "%.2f", Theme.clampScale(fontScale.isFinite ? fontScale : 1))
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta http-equiv="x-dns-prefetch-control" content="off">
        <title>\(esc(title))</title>
        <style>
        \(styleSafe(Theme.baseCSS))
        \(styleSafe(theme.css))
        html { font-size: calc(100% * var(--zoom, \(scale))); }
        </style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }

    /// Nothing in a stylesheet may end the `<style>` element: `</` becomes `<\/`, which CSS reads the same.
    private static func styleSafe(_ css: String) -> String { css.replacingOccurrences(of: "</", with: "<\\/") }

    // MARK: - Reading page

    /// The image allow-list for a reading page: the header image (if any), then the body's images, at most 12.
    /// The header image comes from front matter, so it isn't among `ReadingPage.images`; pass this to the web view instead.
    public static func allowedImages(for p: ReadingPage) -> [URL] {
        var out: [URL] = []
        if let hero = heroURL(p) { out.append(hero) }
        for u in p.images where !out.contains(u) { out.append(u) }
        return Array(out.prefix(Sanitizer.maxImages))
    }

    private static func heroURL(_ p: ReadingPage) -> URL? {
        guard let image = p.image, isWeb(image), !p.images.contains(image) else { return nil }
        return image
    }

    public static func reading(_ p: ReadingPage) -> String {
        var h = "<article class=\"page reading\">\n<header class=\"page-header\">\n"
        h += "<h1>\(esc(p.title ?? p.url.host() ?? p.url.absoluteString))</h1>\n"
        var by: [String] = []
        if let b = p.byline, !b.isEmpty { by.append("<span class=\"author\">\(esc(b))</span>") }
        if let d = p.date { by.append("<time datetime=\"\(isoDate(d))\">\(esc(d.formatted(date: .long, time: .omitted)))</time>") }
        if !by.isEmpty { h += "<p class=\"byline\">\(by.joined(separator: " · "))</p>\n" }
        h += "</header>\n"
        if let hero = heroURL(p) {
            h += "<figure class=\"hero\"><img src=\"\(imageSource(hero))\" alt=\"\"></figure>\n"
        }
        h += "<div class=\"body\">\n\(p.bodyHTML)\n</div>\n"
        if p.prev != nil || p.next != nil {
            h += "<nav class=\"pager\">"
            h += p.prev.flatMap(webHref).map { "<a class=\"prev\" href=\"\($0)\" rel=\"prev\">&larr; Previous</a>" } ?? "<span></span>"
            h += p.next.flatMap(webHref).map { "<a class=\"next\" href=\"\($0)\" rel=\"next\">Next &rarr;</a>" } ?? "<span></span>"
            h += "</nav>\n"
        }
        let (label, linkText): (String, String) = switch p.source {
        case .markdown: ("Markdown from the site", "Open in Safari")
        case .reader: ("Reader view of a web page", "Open in Safari")
        case .feedContent: ("From the feed", "Read on the site")
        case .safari: ("Opened on the web", "Open in Safari")
        }
        h += "<footer class=\"footer-source\"><span class=\"source\">\(label)</span>"
        h += " · <a class=\"open-safari\" href=\"\(action("safari", ["url": p.url.absoluteString]))\">\(linkText)</a></footer>\n"
        h += "</article>"
        return h
    }

    // MARK: - Person page

    /// The page body and the image allow-list for the web view. The allow-list comes with it because the
    /// About Markdown is sanitized here, and only the sanitizer knows which images survived.
    public static func person(_ p: PersonProfile, posts: [CachedItem], following: Set<PersonKey>)
        -> (html: String, images: [URL]) {
        var images: [URL] = []
        var h = "<main class=\"page person\">\n<header class=\"person-header\">\n"
        h += "<h1>\(esc(p.name))</h1>\n"
        if let s = p.summary, !s.isEmpty { h += "<p class=\"summary\">\(esc(s))</p>\n" }
        if isWeb(p.site), let href = webHref(p.site) {
            h += "<p class=\"site-link\"><a href=\"\(href)\">\(esc(p.site.host(percentEncoded: false) ?? p.site.absoluteString))</a></p>\n"
        }
        let marks: [(SocialFiles, String)] = [(.about, "about.md"), (.following, "following.opml"), (.contact, "contact.vcf")]
        h += "<ul class=\"files\">\n"
        for (flag, name) in marks {
            let on = p.files.contains(flag)
            h += "<li class=\"file \(on ? "on" : "off")\"><span class=\"mark\" aria-hidden=\"true\">\(on ? "&#9679;" : "&#9675;")</span>"
            h += "<span class=\"label\">\(name)<span class=\"visually-hidden\"> (\(on ? "published" : "not published"))</span></span></li>\n"
        }
        h += "</ul>\n</header>\n"
        if p.unreachable { h += "<p class=\"notice\">Couldn&#39;t reach this site just now.</p>\n" }

        if let about = p.about {
            let clean = Sanitizer().markdown(about.markdown, base: p.aboutBase ?? p.site)
            images = clean.images
            h += "<section class=\"section about\">\n<h2>About</h2>\n<div class=\"body\">\n\(clean.html)\n</div>\n</section>\n"
        }

        let readable = posts.filter { $0.url.map(isWeb) ?? false }.prefix(maxPosts)
        if !readable.isEmpty {
            h += "<section class=\"section posts\">\n<h2>Posts</h2>\n<ul class=\"post-list\">\n"
            for item in readable {
                let href = action("read", ["url": item.url!.absoluteString, "key": p.key.raw])
                let title = item.title.flatMap { $0.isEmpty ? nil : $0 } ?? item.url!.absoluteString
                h += "<li class=\"post-row\"><a class=\"post-link\" href=\"\(href)\">"
                h += "<span class=\"post-title\">\(esc(title))</span>"
                if let d = item.date {
                    h += "<time class=\"post-date\" datetime=\"\(isoDate(d))\">\(esc(d.formatted(date: .abbreviated, time: .omitted)))</time>"
                }
                if let s = item.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    h += "<span class=\"post-summary\">\(esc(excerpt(s)))</span>"
                }
                h += "</a></li>\n"
            }
            h += "</ul>\n</section>\n"
        }

        if let opml = p.following {
            h += "<section class=\"section follows\">\n<h2>Follows</h2>\n"
            if opml.count == 0 { h += "<p class=\"empty\">Nobody listed yet.</p>\n" }
            for group in opml.groups where !group.entries.isEmpty {
                if let t = group.heading, !t.isEmpty { h += "<h3 class=\"group-heading\">\(esc(t))</h3>\n" }
                h += "<div class=\"follow-list\">\n"
                for e in group.entries {
                    h += "<div class=\"follow-row\">"
                    if let site = e.site, let href = webHref(site) {
                        h += "<a class=\"follow-name\" href=\"\(href)\">\(esc(e.name))</a>"
                    } else {
                        h += "<span class=\"follow-name\">\(esc(e.name))</span>"
                    }
                    if let key = e.site.flatMap(PersonKey.init(site:)) {
                        if following.contains(key) {
                            h += "<a class=\"follow-button following\" href=\"\(action("unfollow", ["key": key.raw]))\">Following</a>"
                        } else {
                            h += "<a class=\"follow-button\" href=\"\(action("follow", ["key": key.raw]))\">Follow</a>"
                        }
                    }
                    h += "</div>\n"
                }
                h += "</div>\n"
            }
            h += "</section>\n"
        }

        if let card = p.contact, !card.rows.isEmpty {
            h += "<section class=\"section contact\">\n<h2>Contact</h2>\n<div class=\"contact-list\">\n"
            for row in card.rows {
                h += "<div class=\"contact-row\"><span class=\"contact-label\">\(esc(row.label))</span><span class=\"contact-value\">"
                if let link = row.link, let href = safeHref(link) {
                    h += "<a href=\"\(href)\">\(esc(row.value))</a>"
                } else {
                    h += esc(row.value)
                }
                h += "</span></div>\n"
            }
            h += "</div>\n</section>\n"
        }

        if !p.unreachable {
            let missing = marks.filter { !p.files.contains($0.0) }
            if !missing.isEmpty {
                h += "<div class=\"hints\">\n"
                for (_, name) in missing { h += "<p class=\"hint\">They haven&#39;t published \(name).</p>\n" }
                h += "<p class=\"hint\"><a href=\"socialreader-action:publish\">How to publish your own</a></p>\n"
                h += "</div>\n"
            }
        }
        h += "</main>"
        return (h, images)
    }

    // MARK: - Helpers

    /// Works on unicode scalars, not Characters: `"` or `<` followed by a combining mark is one Character
    /// but must still be escaped.
    static func esc(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            switch c {
            case "&": out.append(contentsOf: "&amp;".unicodeScalars)
            case "<": out.append(contentsOf: "&lt;".unicodeScalars)
            case ">": out.append(contentsOf: "&gt;".unicodeScalars)
            case "\"": out.append(contentsOf: "&quot;".unicodeScalars)
            case "'": out.append(contentsOf: "&#39;".unicodeScalars)
            default: out.append(c)
            }
        }
        return String(out)
    }

    private static func excerpt(_ s: String) -> String {
        let flat = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > 200 ? String(flat.prefix(199)) + "…" : flat
    }

    private static func isWeb(_ u: URL) -> Bool {
        guard let s = u.scheme?.lowercased() else { return false }
        return s == "http" || s == "https"
    }

    /// An escaped attribute value for an http(s) link, or nil.
    private static func webHref(_ u: URL) -> String? { isWeb(u) ? esc(u.absoluteString) : nil }

    /// http, https, mailto and tel only.
    private static func safeHref(_ u: URL) -> String? {
        guard let s = u.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(s) else { return nil }
        return esc(u.absoluteString)
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func percent(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }

    /// `socialreader-action:<name>?k=v&k=v`, values percent-encoded, escaped for an attribute.
    /// Parameters keep the given order.
    private static func action(_ name: String, _ params: KeyValuePairs<String, String>) -> String {
        esc("socialreader-action:\(name)?" + params.map { "\($0.key)=\(percent($0.value))" }.joined(separator: "&"))
    }

    /// Same encoding the sanitizer uses for body images, so the scheme handler decodes both alike.
    private static func imageSource(_ u: URL) -> String {
        Sanitizer.imageScheme + (u.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
    }

    private static func isoDate(_ d: Date) -> String { d.formatted(.iso8601.year().month().day()) }
}
