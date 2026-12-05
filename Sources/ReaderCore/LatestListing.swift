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

/// Tags dropped and whitespace collapsed; only the first 2000 characters are looked at.
private func plainText(_ s: String?) -> String {
    guard let s else { return "" }
    var out = ""
    var inTag = false
    for ch in s.prefix(2000) {
        if inTag { if ch == ">" { inTag = false; out.append(" ") } }
        else if ch == "<" { inTag = true }
        else { out.append(ch) }
    }
    return out.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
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
    guard !t.isEmpty, !s.isEmpty else { return false }
    return s.hasPrefix(t) || t.hasPrefix(s)
}

private func truncated(_ s: String, limit: Int = LatestRow.excerptLimit) -> String {
    guard s.count > limit else { return s }
    let cut = s.prefix(limit)
    let atWord = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)
    return atWord + "…"
}
