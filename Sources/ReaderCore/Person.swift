import Foundation

/// Which SocialSpec files a person publishes. Empty means no profile (yet).
public struct SocialFiles: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let about = SocialFiles(rawValue: 1)
    public static let following = SocialFiles(rawValue: 2)
    public static let contact = SocialFiles(rawValue: 4)
}

public struct Person: Codable, Sendable, Identifiable, Hashable {
    public var id: PersonKey
    public var name: String
    /// One line from about.md, once probed.
    public var summary: String?
    public var site: URL
    public var feed: URL?
    public var files: SocialFiles
    public var lastVisited: Date?
    public var newestPost: Date?
    public var addedAt: Date
    /// When the SocialSpec probe last ran; nil if it never has.
    public var probedAt: Date?
    /// Probes in a row that found no SocialSpec file; nil (or 0) for old data and for people who have files.
    public var probeMisses: Int?
    /// When a probe last started (whether or not it reached the site); stops a failing site being retried at every foreground.
    public var lastProbeAttempt: Date?

    public init(id: PersonKey, name: String, site: URL, feed: URL? = nil, files: SocialFiles = [],
                lastVisited: Date? = nil, newestPost: Date? = nil, addedAt: Date = Date(), probedAt: Date? = nil,
                summary: String? = nil, probeMisses: Int? = nil) {
        self.probeMisses = probeMisses
        self.summary = summary
        self.id = id; self.name = name; self.site = site; self.feed = feed; self.files = files
        self.lastVisited = lastVisited; self.newestPost = newestPost; self.addedAt = addedAt; self.probedAt = probedAt
    }
}

extension Person {
    /// True when the newest post came after the last visit (or, for someone never opened, after you added them).
    public var hasUnseenPost: Bool {
        guard let newest = newestPost else { return false }
        return newest > (lastVisited ?? addedAt)
    }
}
