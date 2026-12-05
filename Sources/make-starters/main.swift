import Foundation
import ReaderCore
import SocialSpecCore

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

guard CommandLine.arguments.count == 2, let opmlURL = URL(string: CommandLine.arguments[1]) else {
    log("usage: make-starters <following.opml URL> > starters.json")
    exit(2)
}

let fetcher = ReaderCore.makeFetcher()
let fetched = await fetcher.get(opmlURL)
guard let body = fetched.body, let text = String(data: body, encoding: .utf8), let doc = OPML.parse(text) else {
    log("could not read or parse \(opmlURL)")
    exit(1)
}
let entries = doc.groups.flatMap { $0.entries }
log("\(entries.count) entries in \(opmlURL)")

let all: [Starters.Entry] = await withTaskGroup(of: Starters.Entry?.self) { group in
    var pending = entries.makeIterator()
    var results: [Starters.Entry] = []
    func add() -> Bool {
        guard let e = pending.next() else { return false }
        group.addTask {
            guard let site = e.site, let key = PersonKey(site: site), let origin = key.probeOrigin else {
                log("skip (path-based or no site): \(e.name)")
                return nil
            }
            let p = await Prober.probe(origin, using: fetcher)
            let ok = p.about != nil && p.following != nil && p.contact != nil
            log("\(ok ? "keep" : "drop") \(origin.host() ?? origin.absoluteString) (\(e.name))")
            guard ok else { return nil }
            return Starters.Entry(name: e.name, site: origin, feed: p.feedURL ?? e.feed)
        }
        return true
    }
    for _ in 0..<6 { _ = add() }
    for await r in group {
        if let r { results.append(r) }
        _ = add()
    }
    return results
}
var seen = Set<String>()
let kept = all.filter { seen.insert($0.site.absoluteString).inserted }
    .sorted { ($0.name.lowercased(), $0.site.absoluteString) < ($1.name.lowercased(), $1.site.absoluteString) }

let enc = JSONEncoder()
enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
FileHandle.standardOutput.write(try enc.encode(kept))
FileHandle.standardOutput.write(Data("\n".utf8))
log("kept \(kept.count) of \(entries.count)")
