import Foundation
import SwiftSoup

public struct SanitizedHTML: Sendable, Equatable {
    public var html: String
    /// Absolute http(s) URLs of kept images, deduplicated, in order, at most 12.
    public var images: [URL]
}

/// Allow-list HTML sanitizer: the app's main boundary against untrusted pages.
public struct Sanitizer: Sendable {
    public static let maxInputCharacters = 2_000_000
    public static let maxImages = 12
    public static let imageScheme = "socialreader-img:"

    public init() {}

    public func markdown(_ md: String, base: URL) -> SanitizedHTML {
        let capped = String(md.prefix(Self.maxInputCharacters))
        return clean(html: MarkdownHTML.render(capped), base: base)
    }

    public func clean(html: String, base: URL) -> SanitizedHTML {
        let capped = String(html.prefix(Self.maxInputCharacters))
        do {
            let doc = try SwiftSoup.parseBodyFragment(capped, base.absoluteString)
            try doc.select("script, style, iframe, object, embed, form, svg, noscript, template").remove()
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
                if !seen.contains(src) {
                    if seen.count >= Self.maxImages { try img.remove(); continue }
                    seen.insert(src)
                    images.append(url)
                }
                let enc = src.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                try img.attr("src", Self.imageScheme + enc)
            }
            return SanitizedHTML(html: try out.body()?.html() ?? "", images: images)
        } catch {
            return SanitizedHTML(html: "", images: [])
        }
    }

    private func absolutize(_ doc: Document, base: URL, tag: String, attr: String) throws {
        for el in try doc.select("\(tag)[\(attr)]") {
            let raw = try el.attr(attr).trimmingCharacters(in: .whitespacesAndNewlines)
            if let abs = URL(string: raw, relativeTo: base)?.absoluteURL {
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
