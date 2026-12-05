import Foundation

/// One line of the Latest tab: a post with the person it belongs to and what to show for it.
public struct LatestRow: Identifiable, Sendable, Hashable {
    public static let excerptLimit = 200

    public var id: String
    public var person: PersonKey
    public var personName: String
    public var feedItemID: String
    /// Nil when the feed item has no link; the row shows but can't be opened.
    public var url: URL?
    public var date: Date?
    /// The title, else the start of the summary, else "Untitled post".
    public var headline: String
    /// About two lines of the summary; nil when there is none or it is already the headline.
    public var excerpt: String?
    /// True for a microblog post whose title just repeats its body: the body is shown once, at body weight.
    public var headlineIsBody: Bool = false
}

public struct LatestListing: Sendable {
    public var rows: [LatestRow]
    /// Hosts of followed feeds whose last fetch failed, in following-list order.
    public var unreachable: [String]

    public init(rows: [LatestRow], unreachable: [String]) { self.rows = rows; self.unreachable = unreachable }

    /// "Couldn't reach: a.example, b.example", or a count when there are more than three.
    public var unreachableLine: String? {
        switch unreachable.count {
        case 0: return nil
        case 1...3: return "Couldn't reach: " + unreachable.joined(separator: ", ")
        default: return "Couldn't reach \(unreachable.count) feeds"
        }
    }
}

/// Builds the Latest tab from the cached feeds: items merged newest first (see `latest`), plus the feeds that failed.
public func buildLatestListing(_ feeds: [URL: CachedFeed], people: [Person]) -> LatestListing {
    let names = Dictionary(people.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    let rows = latest(feeds, people: people).map { e -> LatestRow in
        let title = e.item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let summary = plainText(e.item.summary)
        let headline: String, excerpt: String?
        var isBody = false
        if !title.isEmpty && !summary.isEmpty && repeats(title, summary) {
            headline = summary; excerpt = nil; isBody = true
        } else if !title.isEmpty && summary.isEmpty && endsInEllipsis(title) {
            headline = title; excerpt = nil; isBody = true      // a microblog post cut short by the feed
        } else if !title.isEmpty {
            headline = title; excerpt = summary.isEmpty ? nil : truncated(summary)
        } else if !summary.isEmpty {
            headline = truncated(summary, limit: 100); excerpt = nil
        } else {
            headline = "Untitled post"; excerpt = nil
        }
        return LatestRow(id: e.id, person: e.person, personName: names[e.person] ?? e.person.raw,
                         feedItemID: e.item.id, url: e.item.url, date: e.item.date,
                         headline: headline, excerpt: excerpt, headlineIsBody: isBody)
    }
    var unreachable: [String] = []
    for p in people {
        guard let u = p.feed, feeds[u]?.lastError != nil else { continue }
        let host = u.host(percentEncoded: false) ?? p.site.host(percentEncoded: false) ?? u.absoluteString
        if !unreachable.contains(host) { unreachable.append(host) }
    }
    return LatestListing(rows: rows, unreachable: unreachable)
}

/// The feed parser has already turned summaries into plain text with entities decoded, so this only
/// guards against markup that survived: tags dropped (and the text of script and style), whitespace collapsed,
/// first 2000 characters only. A `<` starts a tag only before a letter, `/` or `!`, and only if a `>` follows;
/// otherwise it is ordinary text ("I <3 swift", "a < b").
private func plainText(_ s: String?) -> String {
    guard let s else { return "" }
    let chars = Array(s.prefix(2000))
    var out = ""
    var i = 0
    while i < chars.count {
        let c = chars[i]
        guard c == "<", i + 1 < chars.count, chars[i + 1].isLetter || chars[i + 1] == "/" || chars[i + 1] == "!",
              let close = chars[(i + 1)...].firstIndex(of: ">") else {
            out.append(c); i += 1; continue
        }
        let name = String(chars[(i + 1)..<close]).prefix { $0.isLetter }.lowercased()
        i = close + 1
        if name == "script" || name == "style" {
            // Skip to the matching close tag; with none, drop the rest.
            let rest = String(chars[i...]).lowercased()
            if let end = rest.range(of: "</\(name)"), let gt = rest[end.upperBound...].firstIndex(of: ">") {
                i += rest.distance(from: rest.startIndex, to: gt) + 1
            } else { i = chars.count }
        }
        out.append(" ")
    }
    return out.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

private func endsInEllipsis(_ t: String) -> Bool {
    t.hasSuffix("…") || t.hasSuffix("..")
}

/// Lower-cased, whitespace collapsed, without a trailing "…" or run of dots.
private func normalized(_ s: String) -> String {
    var t = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    while let last = t.last, last == "…" || last == "." { t.removeLast() }
    return t.trimmingCharacters(in: .whitespaces)
}

/// A title that is a truncated copy of the summary (or the other way round).
private func repeats(_ title: String, _ summary: String) -> Bool {
    let t = normalized(title), s = normalized(summary)
    guard t.count >= 3, s.count >= 3 else { return false }
    return s.hasPrefix(t) || t.hasPrefix(s)
}

private func truncated(_ s: String, limit: Int = LatestRow.excerptLimit) -> String {
    guard s.count > limit else { return s }
    let cut = s.prefix(limit)
    let atWord = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)
    return atWord + "…"
}
