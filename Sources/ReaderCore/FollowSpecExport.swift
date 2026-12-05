import Foundation

public enum FollowSpecExport {
    /// OPML 2.0 in the FollowSpec shape: `<outline type="rss" text xmlUrl htmlUrl/>`.
    public static func opml(_ people: [Person], title: String) -> String {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<opml version=\"2.0\">\n  <head><title>\(escape(title))</title></head>\n  <body>\n"
        for p in people {
            var line = "    <outline type=\"rss\" text=\"\(escape(p.name))\""
            if let f = p.feed { line += " xmlUrl=\"\(escape(f.absoluteString))\"" }
            line += " htmlUrl=\"\(escape(p.site.absoluteString))\"/>\n"
            out += line
        }
        return out + "  </body>\n</opml>\n"
    }

    static func escape(_ s: String) -> String {
        var r = ""
        for c in s {
            switch c {
            case "&": r += "&amp;"
            case "<": r += "&lt;"
            case ">": r += "&gt;"
            case "\"": r += "&quot;"
            case "'": r += "&apos;"
            default: r.append(c)
            }
        }
        return r
    }
}
