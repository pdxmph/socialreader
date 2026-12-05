import Foundation
import SwiftSoup
import os

public struct SanitizedHTML: Sendable, Equatable {
    public var html: String
    /// Absolute http(s) URLs of kept images, deduplicated, in order, at most 12.
    public var images: [URL]
    /// True when sanitizing threw; `html` is then empty and callers should show a fallback.
    public let failed: Bool

    public init(html: String, images: [URL], failed: Bool = false) {
        self.html = html
        self.images = images
        self.failed = failed
    }
}

/// Allow-list HTML sanitizer: the app's main boundary against untrusted pages.
public struct Sanitizer: Sendable {
    public static let maxInputBytes = 2_000_000
    public static let maxImages = 12
    public static let imageScheme = "socialreader-img:"

    private static let log = Logger(subsystem: "com.mph.SocialReader", category: "sanitizer")
    private static let encodeSet = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")

    #if DEBUG
    /// Tests only: `clean` reports a failure, as if parsing had thrown, for input this returns true for.
    var failWhen: (@Sendable (String) -> Bool)?
    #endif

    public init() {}

    /// Caps at `maxInputBytes` of UTF-8, snapped back to a scalar boundary.
    static func capped(_ s: String) -> String {
        let u = s.utf8
        guard u.count > maxInputBytes else { return s }
        var idx = u.index(u.startIndex, offsetBy: maxInputBytes)
        while idx > u.startIndex, idx.samePosition(in: s.unicodeScalars) == nil { idx = u.index(before: idx) }
        return String(s.unicodeScalars[..<idx.samePosition(in: s.unicodeScalars)!])
    }

    public func markdown(_ md: String, base: URL) -> SanitizedHTML {
        let capped = Self.capped(md)
        return clean(html: MarkdownHTML.render(capped), base: base)
    }

    public func clean(html: String, base: URL) -> SanitizedHTML {
        let capped = Self.capped(html)
        #if DEBUG
        if failWhen?(html) == true { return SanitizedHTML(html: "", images: [], failed: true) }
        #endif
        do {
            let doc = try SwiftSoup.parseBodyFragment(capped, base.absoluteString)
            try doc.select("script, style, iframe, object, embed, form, svg, noscript, template, title").remove()
            try absolutize(doc, base: base, tag: "a", attr: "href")
            try absolutize(doc, base: base, tag: "img", attr: "src")

            let cleaner = Cleaner(headWhitelist: nil, bodyWhitelist: Self.safelist())
            let out = try cleaner.clean(doc)

            for a in try out.select("a") {
                try a.removeAttr("target")
                try a.attr("rel", "noopener")
            }
            var images: [URL] = []
            var seen = Set<String>()
            for img in try out.select("img") {
                let src = (try? img.attr("src")) ?? ""
                guard !src.isEmpty, let url = URL(string: src),
                      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                    try img.remove(); continue
                }
                guard let host = url.host, !host.isEmpty else { try img.remove(); continue }
                let key = Self.normalizedKey(url)
                if !seen.contains(key) {
                    if seen.count >= Self.maxImages { try img.remove(); continue }
                    seen.insert(key)
                    images.append(url)
                }
                let enc = src.addingPercentEncoding(withAllowedCharacters: Self.encodeSet) ?? ""
                try img.attr("src", Self.imageScheme + enc)
            }
            return SanitizedHTML(html: try out.body()?.html() ?? "", images: images)
        } catch {
            Self.log.error("sanitize failed: \(String(describing: error), privacy: .public)")
            return SanitizedHTML(html: "", images: [], failed: true)
        }
    }

    static func normalizedKey(_ url: URL) -> String {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        c.scheme = c.scheme?.lowercased()
        c.host = c.host?.lowercased()
        return c.string ?? url.absoluteString
    }

    private func absolutize(_ doc: Document, base: URL, tag: String, attr: String) throws {
        for el in try doc.select("\(tag)[\(attr)]") {
            let raw = try el.attr(attr).trimmingCharacters(in: .whitespacesAndNewlines)
            if let abs = URL(string: raw, relativeTo: base)?.absoluteURL,
               !(["http", "https"].contains(abs.scheme?.lowercased() ?? "") && (abs.host ?? "").isEmpty) {
                try el.attr(attr, abs.absoluteString)
            } else {
                try el.removeAttr(attr)
            }
        }
    }

    private static func safelist() -> Whitelist {
        // SwiftSoup 2.14 names Safelist "Whitelist"; same semantics.
        let sl = Whitelist.none()
        _ = try? sl.addTags("a", "p", "br", "hr", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li",
                        "blockquote", "pre", "code", "em", "strong", "b", "i", "del", "sup", "sub",
                        "figure", "figcaption", "img", "table", "thead", "tbody", "tr", "th", "td")
        _ = try? sl.addAttributes("a", "href")
        _ = try? sl.addAttributes("img", "src", "alt")
        _ = try? sl.addProtocols("a", "href", "http", "https", "mailto", "tel")
        _ = try? sl.addProtocols("img", "src", "http", "https")
        return sl
    }
}
