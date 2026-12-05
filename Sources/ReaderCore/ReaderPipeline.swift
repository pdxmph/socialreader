import Foundation
import SocialSpecCore
import SwiftSoup

public struct ExtractedArticle: Sendable, Equatable {
    public var title: String?
    public var byline: String?
    public var html: String
    public init(title: String?, byline: String?, html: String) {
        self.title = title; self.byline = byline; self.html = html
    }
}

public protocol ArticleExtracting: Sendable {
    func extract(html: String, url: URL) async -> ExtractedArticle?
}

public enum PageSource: Sendable, Equatable { case markdown, reader, feedContent, safari }

public struct ReadingPage: Sendable, Equatable {
    public var source: PageSource
    public var url: URL
    public var title: String?
    public var byline: String?
    public var date: Date?
    public var image: URL?
    /// Sanitized HTML.
    public var bodyHTML: String
    /// The web view's image allow-list, from the sanitizer.
    public var images: [URL]
    public var prev: URL?
    public var next: URL?
    public var person: PersonKey?
    /// True when sanitizing threw: `bodyHTML` is empty and the page should say it couldn't be displayed.
    public var sanitizeFailed: Bool = false
}

public struct ReaderPipeline: Sendable {
    let fetcher: Fetching
    let extractor: ArticleExtracting
    let sanitizer: Sanitizer

    public init(fetcher: Fetching, extractor: ArticleExtracting, sanitizer: Sanitizer) {
        self.fetcher = fetcher; self.extractor = extractor; self.sanitizer = sanitizer
    }

    static let accept = "text/markdown, text/html;q=0.9"
    static let markdownTypes: Set<String> = ["text/markdown", "text/x-markdown"]

    public func read(_ url: URL, feedItem: CachedItem?, person: PersonKey?) async -> ReadingPage {
        let r = await fetcher.get(url, headers: ["Accept": Self.accept])
        let ok = (200..<300).contains(r.status)
        let final = ok ? r.finalURL : url
        let type = r.contentType.lowercased()

        if ok, Self.isNonHTML(type) { return safari(url, person) }

        if ok, let text = r.text {
            if Self.markdownTypes.contains(type), !Self.looksLikeHTML(text) {
                return markdownPage(text, base: final, person: person)
            }
            // HTML (or Markdown mislabelled as HTML): try the declared alternate, then the extractor.
            if let alt = Self.alternateLink(in: text, base: final), alt != final {
                let ar = await fetcher.get(alt, headers: ["Accept": "text/markdown"])
                if (200..<300).contains(ar.status), let at = ar.text,
                   Self.markdownTypes.contains(ar.contentType.lowercased()) || ar.contentType.lowercased() == "text/plain",
                   !Self.looksLikeHTML(at) {
                    return markdownPage(at, base: ar.finalURL, person: person)
                }
            }
            if let art = await extractor.extract(html: text, url: final) {
                let clean = sanitizer.clean(html: art.html, base: final)
                // A failed sanitize falls through to feed content, then Safari.
                if !clean.failed, !clean.html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return ReadingPage(source: .reader, url: final, title: art.title, byline: art.byline,
                                       date: feedItem?.date, image: nil, bodyHTML: clean.html, images: clean.images,
                                       prev: nil, next: nil, person: person)
                }
            }
        }
        return feedOrSafari(url, feedItem, person)
    }

    // MARK: - Pieces

    private func feedOrSafari(_ url: URL, _ item: CachedItem?, _ person: PersonKey?) -> ReadingPage {
        if let item, let html = item.contentHTML, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clean = sanitizer.clean(html: html, base: item.url ?? url)
            if clean.failed {
                return ReadingPage(source: .feedContent, url: url, title: item.title, byline: nil, date: item.date,
                                   image: nil, bodyHTML: "", images: [], prev: nil, next: nil, person: person,
                                   sanitizeFailed: true)
            }
            if !clean.html.isEmpty {
                return ReadingPage(source: .feedContent, url: url, title: item.title, byline: nil, date: item.date,
                                   image: nil, bodyHTML: clean.html, images: clean.images,
                                   prev: nil, next: nil, person: person)
            }
        }
        return safari(url, person)
    }

    private func safari(_ url: URL, _ person: PersonKey?) -> ReadingPage {
        ReadingPage(source: .safari, url: url, title: nil, byline: nil, date: nil, image: nil,
                    bodyHTML: "", images: [], prev: nil, next: nil, person: person)
    }

    private func markdownPage(_ text: String, base: URL, person: PersonKey?) -> ReadingPage {
        let fm = FrontMatter.split(text)
        let clean = sanitizer.markdown(fm.body, base: base)
        func nonEmpty(_ k: String) -> String? {
            fm.meta[k].flatMap { $0.isEmpty ? nil : $0 }
        }
        let title = nonEmpty("title")
        let date = nonEmpty("pubDate").flatMap(Self.parseDate)
        return ReadingPage(
            source: .markdown, url: base,
            title: title, byline: nonEmpty("author"),
            date: date,
            image: nonEmpty("image").flatMap { Self.httpURL($0, base: base) },
            bodyHTML: clean.failed ? clean.html : Self.dropDuplicateHeader(clean.html, title: title, date: date),
            images: clean.images,
            prev: nonEmpty("urlPrev").flatMap { Self.httpURL($0, base: base) },
            next: nonEmpty("urlNext").flatMap { Self.httpURL($0, base: base) },
            person: person, sanitizeFailed: clean.failed)
    }

    // MARK: Duplicate header

    /// The page header already shows the title and date, so a leading `<h1>` equal to the title is dropped, and
    /// (only then) a following paragraph that is just the publication day.
    static func dropDuplicateHeader(_ html: String, title: String?, date: Date?) -> String {
        guard let title, !title.isEmpty, let doc = try? SwiftSoup.parseBodyFragment(html),
              let body = doc.body(), let first = body.children().first(), first.tagName() == "h1",
              normalized((try? first.text()) ?? "") == normalized(title) else { return html }
        doc.outputSettings().prettyPrint(pretty: false)
        let next = body.children().count > 1 ? body.children().get(1) : nil
        _ = try? first.remove()
        if let date, let p = next, p.tagName() == "p", let text = try? p.text(), sameDay(text, date) {
            _ = try? p.remove()
        }
        return (try? body.html()) ?? html
    }

    static func normalized(_ s: String) -> String {
        var t = s.lowercased()
        for (from, to) in [("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""),
                           ("\u{2013}", "-"), ("\u{2014}", "-"), ("\u{2212}", "-"), ("\u{2026}", "...")] {
            t = t.replacingOccurrences(of: from, with: to)
        }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let dayFormats = ["MMMM d, yyyy", "d MMMM yyyy", "yyyy-MM-dd", "MMM d, yyyy"]

    /// True when `text` is a date in one of the known formats on the same calendar day as `date`
    /// (in UTC or the device's time zone, since the site's own zone isn't known).
    static func sameDay(_ text: String, _ date: Date) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        for fmt in dayFormats {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = fmt
            guard let parsed = f.date(from: t) else { continue }
            let want = utc.dateComponents([.year, .month, .day], from: parsed)
            if utc.dateComponents([.year, .month, .day], from: date) == want { return true }
            if Calendar.current.dateComponents([.year, .month, .day], from: date) == want { return true }
        }
        return false
    }

    static func isNonHTML(_ type: String) -> Bool {
        type.hasPrefix("image/") || type.hasPrefix("video/") || type.hasPrefix("audio/")
            || type == "application/pdf" || type == "application/octet-stream" || type == "application/zip"
    }

    /// A body labelled Markdown that is really a web page.
    static func looksLikeHTML(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.hasPrefix("<!doctype") || t.hasPrefix("<html") { return true }
        let head = t.prefix(512)
        return head.contains("<head") || head.contains("<body")
    }

    static func alternateLink(in html: String, base: URL) -> URL? {
        guard let doc = try? SwiftSoup.parse(html, base.absoluteString),
              let link = try? doc.select("link[rel~=alternate][type^=text/markdown], link[rel~=alternate][type^=text/plain]").first(),
              let href = try? link.attr("href"), !href.isEmpty else { return nil }
        return httpURL(href, base: base)
    }

    static func httpURL(_ s: String, base: URL) -> URL? {
        guard let u = URL(string: s, relativeTo: base)?.absoluteURL,
              let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return u
    }

    static func parseDate(_ s: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withFullDate]
        if let d = iso.date(from: s) { return d }
        for fmt in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm Z", "dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
