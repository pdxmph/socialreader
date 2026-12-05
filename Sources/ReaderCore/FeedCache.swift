import Foundation
import CryptoKit

public struct CachedItem: Codable, Sendable, Identifiable, Hashable {
    /// Scoped to its feed: compare ids only within one `CachedFeed`.
    public var id: String
    public var title: String?
    public var url: URL?
    public var date: Date?
    public var summary: String?
    public var contentHTML: String?

    public init(id: String, title: String?, url: URL?, date: Date?, summary: String?, contentHTML: String?) {
        self.id = id; self.title = title; self.url = url; self.date = date
        self.summary = summary; self.contentHTML = contentHTML
    }
}

public struct CachedFeed: Codable, Sendable, Hashable {
    public var url: URL
    public var etag: String?
    public var lastModified: String?
    public var fetchedAt: Date
    public var items: [CachedItem]
    public var lastError: String?

    public init(url: URL, etag: String?, lastModified: String?, fetchedAt: Date, items: [CachedItem], lastError: String?) {
        self.url = url; self.etag = etag; self.lastModified = lastModified
        self.fetchedAt = fetchedAt; self.items = items; self.lastError = lastError
    }
}

/// One JSON file per feed URL, named by the hex SHA-256 of the URL.
public actor FeedCache {
    private let directory: URL

    public init(directory: URL) { self.directory = directory }

    private func file(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return directory.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined() + ".json")
    }

    /// A missing or corrupt file reads as nil.
    public func get(_ url: URL) -> CachedFeed? {
        guard let data = try? Data(contentsOf: file(for: url)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CachedFeed.self, from: data)
    }

    public func put(_ f: CachedFeed) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(f) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(for: f.url), options: .atomic)
    }
}
