import Foundation
import SocialSpecCore

/// "Check my site": does the newest post come back as Markdown when asked for it?
/// Uses the same request and the same sniffing as the reading pipeline, so the answer matches what the reader will do.
public enum MarkdownCheck {
    public enum Outcome: Sendable, Equatable {
        case markdown, notMarkdown, noPosts

        public var message: String {
            switch self {
            case .markdown: return "Your posts are served as Markdown ✓"
            case .notMarkdown: return "Your posts aren't served as Markdown yet. They'll show in reader view."
            case .noPosts: return "We couldn't find a post to check."
            }
        }
    }

    /// True when `postURL` answers a Markdown request with Markdown (not a web page labelled as Markdown).
    public static func check(postURL: URL, fetcher: Fetching) async -> Bool {
        let r = await fetcher.get(postURL, headers: ["Accept": ReaderPipeline.accept])
        guard (200..<300).contains(r.status), let text = r.text else { return false }
        let type = r.contentType.lowercased().split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return ReaderPipeline.markdownTypes.contains(type) && !ReaderPipeline.looksLikeHTML(text)
    }

    /// Reads the feed, takes its newest post and checks that.
    public static func run(feed feedURL: URL, fetcher: Fetching) async -> Outcome {
        let r = await fetcher.get(feedURL, headers: ["Accept": "application/rss+xml, application/atom+xml, application/feed+json, */*;q=0.5"])
        guard (200..<300).contains(r.status), let text = r.text,
              let feed = FeedParser.parse(text, baseURL: r.finalURL) else { return .noPosts }
        let withURL = feed.items.filter { $0.url != nil }
        // Newest by date; undated posts keep feed order (feeds list newest first).
        let newest = withURL.enumerated().min { a, b in
            switch (a.element.date, b.element.date) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.offset < b.offset
            }
        }?.element
        guard let url = newest?.url else { return .noPosts }
        return await check(postURL: url, fetcher: fetcher) ? .markdown : .notMarkdown
    }
}
