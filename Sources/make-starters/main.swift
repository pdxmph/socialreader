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
struct Candidate: Sendable { let name: String; let site: URL?; let feed: URL? }
var entries = doc.groups.flatMap { $0.entries }.map { Candidate(name: $0.name, site: $0.site, feed: $0.feed) }
// The seed site (the OPML's own origin) joins the candidates when it isn't already listed.
if let seed = URL(string: "/", relativeTo: opmlURL)?.absoluteURL, let seedKey = PersonKey(site: seed),
   !entries.contains(where: { $0.site.flatMap(PersonKey.init(site:)) == seedKey }) {
    entries.insert(Candidate(name: seed.host() ?? "seed", site: seed, feed: nil), at: 0)
}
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
            var files: [String] = []
            if p.about != nil { files.append("about") }
            if p.following != nil { files.append("following") }
            if p.contact != nil { files.append("contact") }
            log("\(files.isEmpty ? "drop" : "keep") \(origin.host() ?? origin.absoluteString) (\(e.name)) \(files)")
            guard !files.isEmpty else { return nil }
            var name = e.name
            if let about = p.about {
                let meta = FrontMatter.split(about).meta
                if let t = (meta["title"] ?? meta["name"])?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { name = t }
            }
            return Starters.Entry(name: name, site: origin, feed: p.feedURL ?? e.feed, files: files)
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
let kept = Starters.sorted(all.filter { seen.insert($0.site.absoluteString).inserted })

let enc = JSONEncoder()
enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
FileHandle.standardOutput.write(try enc.encode(kept))
FileHandle.standardOutput.write(Data("\n".utf8))
log("kept \(kept.count) of \(entries.count)")
