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

public extension ThemeError {
    /// What to tell the person, in plain words.
    var message: String {
        switch self {
        case .tooLarge: return "That theme is too big (over 100 KB)."
        case .importNotAllowed: return "Themes can't load other stylesheets."
        case .remoteURLNotAllowed:
            return "Themes can't load files from the web. Images and fonts have to be inline (data: URLs)."
        case .invalidMarkup: return "That theme has markup in it that a stylesheet can't have."
        case .fetchFailed: return "Couldn't fetch that theme."
        }
    }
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

    /// One pass over the scalars, so a comment marker inside a string can't hide a rule (and vice versa).
    /// - Strings (`"…"`, `'…'`) are kept, with `\"`, `\'` and backslash-newline handled; an unescaped newline ends
    ///   an unterminated string, as in a browser, and one that runs to the end of the text just ends there.
    /// - Comments are removed only outside strings.
    /// - Escapes are decoded everywhere; decoded text is never re-lexed, so it can't open or close a comment or string.
    /// The result is lower-cased and is what the rule checks read. Text inside strings stays visible to those checks,
    /// which can only make them stricter.
    static func normalise(_ css: String) -> String {
        // CSS preprocessing: CRLF, CR and FF all become one LF before anything is lexed.
        var chars: [Unicode.Scalar] = []
        var afterCR = false
        for c in css.unicodeScalars {
            defer { afterCR = (c == "\r") }
            if c == "\n", afterCR { continue }  // the LF of a CRLF; the CR already became LF
            chars.append(c == "\r" || c == "\u{0C}" ? "\n" : c)
        }
        var out = String.UnicodeScalarView()
        var i = 0
        var quote: Unicode.Scalar?
        func isHex(_ c: Unicode.Scalar) -> Bool { c.properties.isASCIIHexDigit }
        func isNewline(_ c: Unicode.Scalar) -> Bool { c == "\n" || c == "\r" || c == "\u{0C}" }
        while i < chars.count {
            let c = chars[i]
            if c == "\\" {
                i += 1
                guard i < chars.count else { break }
                var hex = ""
                while i < chars.count, hex.count < 6, isHex(chars[i]) { hex.unicodeScalars.append(chars[i]); i += 1 }
                if hex.isEmpty {
                    // Backslash-newline continues a string (and is nothing elsewhere); otherwise the next scalar, literally.
                    if !isNewline(chars[i]) { out.append(chars[i]) }
                    i += 1
                } else {
                    if let v = UInt32(hex, radix: 16), let sc = Unicode.Scalar(v) { out.append(sc) }
                    if i < chars.count, chars[i].properties.isWhitespace { i += 1 }
                }
                continue
            }
            if let q = quote {
                if c == q { quote = nil } else if isNewline(c) { quote = nil }
                out.append(c); i += 1
                continue
            }
            if c == "\"" || c == "'" { quote = c; out.append(c); i += 1; continue }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                i += 2
                while i < chars.count, !(chars[i] == "*" && i + 1 < chars.count && chars[i + 1] == "/") { i += 1 }
                i += 2
                continue
            }
            out.append(c); i += 1
        }
        return String(out).lowercased()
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
