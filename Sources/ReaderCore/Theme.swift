import Foundation

public struct Theme: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var css: String
    public var bundled: Bool
    /// Where a theme added by URL came from.
    public var source: URL?

    public init(id: String, name: String, css: String, bundled: Bool, source: URL?) {
        self.id = id; self.name = name; self.css = css; self.bundled = bundled; self.source = source
    }
}

public enum ThemeError: Error, Equatable, Sendable {
    case tooLarge
    case importNotAllowed
    case remoteURLNotAllowed
    /// Markup that could end the `<style>` element early.
    case invalidMarkup
    /// The theme URL could not be fetched, or did not answer with text.
    case fetchFailed
}

/// Enforces the rule that a theme may not load anything: no `@import`, no `url(` except `url(data:`, at most 100 KB.
/// The check runs on a normalised copy (comments removed, CSS escapes decoded, lower-cased), so `\75rl(` and
/// `u/**/rl(` don't get past it. The CSP on the page is the second wall; this is the first.
public enum ThemeValidator {
    public static let maxBytes = 100 * 1024

    public static func validate(_ css: String) -> Result<String, ThemeError> {
        if css.utf8.count > maxBytes { return .failure(.tooLarge) }
        let n = normalise(css)
        if n.contains("</") || n.contains("<!--") { return .failure(.invalidMarkup) }
        if n.contains("@import") { return .failure(.importNotAllowed) }
        // Functions that can name a resource without `url(`.
        if n.contains("image-set(") || n.contains("src(") || n.contains("element(") { return .failure(.remoteURLNotAllowed) }
        var rest = Substring(n)
        while let r = rest.range(of: "url(") {
            var after = rest[r.upperBound...].drop(while: { $0.isWhitespace })
            if let q = after.first, q == "\"" || q == "'" { after = after.dropFirst().drop(while: { $0.isWhitespace }) }
            if !after.hasPrefix("data:") { return .failure(.remoteURLNotAllowed) }
            rest = rest[r.upperBound...]
        }
        return .success(css)
    }

    static func normalise(_ css: String) -> String {
        var out = ""
        var chars = Array(css)
        var i = 0
        // Drop comments first, then decode escapes.
        var noComments: [Character] = []
        while i < chars.count {
            if chars[i] == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                i += 2
                while i < chars.count, !(chars[i] == "*" && i + 1 < chars.count && chars[i + 1] == "/") { i += 1 }
                i += 2
            } else { noComments.append(chars[i]); i += 1 }
        }
        chars = noComments
        i = 0
        while i < chars.count {
            let c = chars[i]
            guard c == "\\", i + 1 < chars.count else { out.append(c); i += 1; continue }
            i += 1
            var hex = ""
            while i < chars.count, hex.count < 6, chars[i].isHexDigit { hex.append(chars[i]); i += 1 }
            if hex.isEmpty {
                if chars[i] != "\n" { out.append(chars[i]) }
                i += 1
            } else {
                if let v = UInt32(hex, radix: 16), let s = Unicode.Scalar(v) { out.unicodeScalars.append(s) }
                if i < chars.count, chars[i].isWhitespace { i += 1 }
            }
        }
        return out.lowercased()
    }
}

public extension Theme {
    static let defaultID = "quiet"
    static let scaleRange: ClosedRange<Double> = 0.8...1.6
    static func clampScale(_ s: Double) -> Double { min(max(s, scaleRange.lowerBound), scaleRange.upperBound) }

    /// Paper, Quiet, Mono and Book, from the bundled resources.
    static let bundled: [Theme] = [
        ("paper", "Paper"), ("quiet", "Quiet"), ("mono", "Mono"), ("book", "Book"),
    ].map { id, name in
        Theme(id: id, name: name, css: resource(id, in: "themes"), bundled: true, source: nil)
    }

    /// Layout only; the theme loads after it.
    static let baseCSS: String = resource("base", in: nil)

    private static func resource(_ name: String, in dir: String?) -> String {
        let bundle = Bundle.module
        let url = bundle.url(forResource: name, withExtension: "css", subdirectory: dir)
            ?? bundle.url(forResource: name, withExtension: "css")
        return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
