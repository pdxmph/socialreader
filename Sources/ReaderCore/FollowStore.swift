import Foundation
import Observation
import SocialSpecCore

public struct ImportResult: Sendable, Equatable {
    public let added: Int
    public let skippedDuplicates: Int
    public let skippedInvalid: Int
    /// Entries past the import limit; not looked at.
    public let skippedOverLimit: Int
    /// Everything that wasn't added.
    public var skipped: Int { skippedDuplicates + skippedInvalid + skippedOverLimit }

    public init(added: Int, skippedDuplicates: Int, skippedInvalid: Int, skippedOverLimit: Int = 0) {
        self.added = added; self.skippedDuplicates = skippedDuplicates
        self.skippedInvalid = skippedInvalid; self.skippedOverLimit = skippedOverLimit
    }
}

/// The device-local following list, persisted as `follows.json` under `directory`.
@MainActor @Observable
public final class FollowStore {
    /// The most entries one import looks at.
    public static let importLimit = 500
    public private(set) var people: [Person] = []
    /// A plain message when the last save failed; nil after a successful save.
    public private(set) var lastSaveError: String?
    private var fileURL: URL
    /// Counts successful writes (tests use it to check batching).
    private(set) var saveCount = 0
    private var batchDepth = 0
    private var batchDirty = false

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("follows.json")
        // A missing file starts empty. So does a corrupt one, after it is moved aside: the next save would
        // otherwise overwrite the only copy of the list.
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let loaded = try? Self.decoder.decode([Person].self, from: data) {
            people = loaded
        } else {
            Self.moveAside(fileURL)
        }
    }

    /// `follows.json` → `follows.json.corrupt`, or `follows.json.corrupt-<timestamp>` when that is taken.
    private static func moveAside(_ file: URL) {
        let fm = FileManager.default
        var target = file.appendingPathExtension("corrupt")
        if fm.fileExists(atPath: target.path) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = f.string(from: Date())
            var n = 0
            repeat {
                n += 1
                let suffix = n == 1 ? stamp : "\(stamp)-\(n)"
                target = file.deletingLastPathComponent().appendingPathComponent(file.lastPathComponent + ".corrupt-" + suffix)
            } while fm.fileExists(atPath: target.path)
        }
        try? fm.moveItem(at: file, to: target)
    }

    public func follow(_ p: Person) {
        guard !people.contains(where: { $0.id == p.id }) else { return }
        people.append(p)
        commit()
    }

    public func unfollow(_ key: PersonKey) {
        people.removeAll { $0.id == key }
        commit()
    }

    /// Changes one person in place and saves. Does nothing when the key isn't followed or nothing changed.
    public func update(_ key: PersonKey, _ change: (inout Person) -> Void) {
        guard let i = people.firstIndex(where: { $0.id == key }) else { return }
        var p = people[i]
        change(&p)
        guard p != people[i] else { return }
        people[i] = p
        commit()
    }

    public func markVisited(_ key: PersonKey, at date: Date) {
        guard let i = people.firstIndex(where: { $0.id == key }) else { return }
        people[i].lastVisited = date
        commit()
    }

    /// Merge an OPML list into the store. Key: `htmlUrl`, else the feed's origin; dedupe by key, then feed URL.
    /// At most `limit` entries are looked at; the rest count as skipped.
    public func importOPML(_ text: String, limit: Int = FollowStore.importLimit) -> ImportResult {
        guard let doc = OPML.parse(text) else { return ImportResult(added: 0, skippedDuplicates: 0, skippedInvalid: 0) }
        return importOPML(doc, limit: limit)
    }

    /// Same merge for a list that is already parsed.
    public func importOPML(_ doc: OPMLDocument, limit: Int = FollowStore.importLimit) -> ImportResult {
        var keys = Set(people.map(\.id))
        var feeds = Set(people.compactMap { $0.feed?.absoluteString })
        var added = 0, dupes = 0, invalid = 0
        let now = Date()
        let entries = doc.groups.flatMap(\.entries)
        let over = max(0, entries.count - limit)
        for entry in entries.prefix(limit) {
            guard let site = entry.site, let key = PersonKey(site: site) else { invalid += 1; continue }
            // A public site may still name a feed on the local network; that feed is dropped, the site kept.
            let feed = entry.feed.flatMap { f in
                f.host(percentEncoded: false).map { PersonKey.isLocalHost($0) } == false ? f : nil
            }
            if keys.contains(key) || (feed.map { feeds.contains($0.absoluteString) } ?? false) { dupes += 1; continue }
            keys.insert(key)
            if let f = feed { feeds.insert(f.absoluteString) }
            people.append(Person(id: key, name: entry.name, site: site, feed: feed, addedAt: now))
            added += 1
        }
        if added > 0 { commit() }
        return ImportResult(added: added, skippedDuplicates: dupes, skippedInvalid: invalid, skippedOverLimit: over)
    }

    /// Runs `body` and saves once at the end, if anything changed inside it.
    public func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        if batchDepth == 0, batchDirty { batchDirty = false; try? save() }
    }

    private func commit() {
        if batchDepth > 0 { batchDirty = true } else { try? save() }
    }

    /// Writes `follows.json`. Records `lastSaveError` on failure, clears it on success, and rethrows.
    public func save() throws {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try Self.encoder.encode(people)
            try data.write(to: fileURL, options: .atomic)
            lastSaveError = nil
            saveCount += 1
        } catch {
            lastSaveError = "Couldn't save your following list: \(error.localizedDescription)"
            throw error
        }
    }

    /// For tests only: repoints the store at another directory and overwrites its follows.json without loading it.
    func moveStorage(to directory: URL) {
        fileURL = directory.appendingPathComponent("follows.json")
        try? save()
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
