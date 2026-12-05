import Foundation

/// A colour read from a theme: components 0...1. `alpha` is kept but the contrast maths ignores it.
public struct ThemeColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    /// WCAG 2.x relative luminance.
    public var relativeLuminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue)
    }

    /// WCAG contrast ratio, 1...21.
    public func contrastRatio(with other: ThemeColor) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The font design a theme's font stack asks for. `nil` elsewhere means the system font.
public enum ThemeFontDesign: Equatable, Sendable {
    case serif, sansSerif, monospaced
}

/// One colour scheme's worth of theme colours. A `nil` token means the theme didn't give a usable value.
public struct ThemePalette: Equatable, Sendable {
    public var background: ThemeColor?
    public var foreground: ThemeColor?
    public var muted: ThemeColor?
    public var accent: ThemeColor?
    public var rule: ThemeColor?

    public init(background: ThemeColor? = nil, foreground: ThemeColor? = nil, muted: ThemeColor? = nil,
                accent: ThemeColor? = nil, rule: ThemeColor? = nil) {
        self.background = background; self.foreground = foreground; self.muted = muted
        self.accent = accent; self.rule = rule
    }
}

/// What the native screens borrow from a theme: five colours per scheme and the font design. Nothing else.
///
/// Read from the first `:root` block (light) and the `:root` block inside `@media (prefers-color-scheme: dark)` (dark):
/// `--bg --fg --muted --accent --rule --font-body --font-heading`. Colours are `#rgb`, `#rrggbb` or `rgb()`/`rgba()`
/// with plain numbers (comma or space separated, 0...255, alpha 0...1); anything else is nil. A font stack maps by its
/// first family; fonts don't change between schemes, so the light block's wins and the dark block's fills a gap.
/// Every other property, rule and value is ignored, so a theme can choose colours and a font design and nothing more.
/// The text read is the validator's normalised copy (comments gone, escapes decoded, lower-cased).
public struct ThemeTokens: Equatable, Sendable {
    public var light: ThemePalette
    public var dark: ThemePalette
    public var bodyFont: ThemeFontDesign?
    public var headingFont: ThemeFontDesign?

    public init(light: ThemePalette = .init(), dark: ThemePalette = .init(),
                bodyFont: ThemeFontDesign? = nil, headingFont: ThemeFontDesign? = nil) {
        self.light = light; self.dark = dark; self.bodyFont = bodyFont; self.headingFont = headingFont
    }

    public static func parse(css: String) -> ThemeTokens {
        let top = Self.blocks(Array(ThemeValidator.normalise(css).utf8))
        let lightDecls = top.first { $0.prelude == ":root" }.map { Self.declarations($0.body) } ?? [:]
        var darkDecls: [String: String] = [:]
        for rule in top where rule.prelude.hasPrefix("@media") && Self.isDarkQuery(rule.prelude) {
            if let root = Self.blocks(Array(rule.body.utf8)).first(where: { $0.prelude == ":root" }) {
                darkDecls = Self.declarations(root.body)
                break
            }
        }
        func palette(_ d: [String: String]) -> ThemePalette {
            ThemePalette(background: d["--bg"].flatMap(Self.color), foreground: d["--fg"].flatMap(Self.color),
                         muted: d["--muted"].flatMap(Self.color), accent: d["--accent"].flatMap(Self.color),
                         rule: d["--rule"].flatMap(Self.color))
        }
        func font(_ name: String) -> ThemeFontDesign? {
            lightDecls[name].flatMap(Self.fontDesign) ?? darkDecls[name].flatMap(Self.fontDesign)
        }
        return ThemeTokens(light: palette(lightDecls), dark: palette(darkDecls),
                           bodyFont: font("--font-body"), headingFont: font("--font-heading"))
    }

    // MARK: - Lexing (bytes; the structural characters are all ASCII)

    private static let quotes: Set<UInt8> = [UInt8(ascii: "\""), UInt8(ascii: "'")]

    /// The `prelude { body }` rules at the top level of `s`. Statements ending in `;` are dropped, and so is a block
    /// that never closes.
    private static func blocks(_ s: [UInt8]) -> [(prelude: String, body: String)] {
        var out: [(String, String)] = []
        var i = 0, start = 0
        while i < s.count {
            let c = s[i]
            if quotes.contains(c) { i = endOfString(s, from: i); continue }
            if c == UInt8(ascii: ";") { i += 1; start = i; continue }
            if c == UInt8(ascii: "{") {
                guard let close = matchingBrace(s, open: i) else { break }
                out.append((text(s[start..<i]).trimmed, text(s[(i + 1)..<close])))
                i = close + 1; start = i
                continue
            }
            i += 1
        }
        return out
    }

    /// Index of the `}` closing the `{` at `open`, skipping strings; nil if it never closes.
    private static func matchingBrace(_ s: [UInt8], open: Int) -> Int? {
        var depth = 0, i = open
        while i < s.count {
            let c = s[i]
            if quotes.contains(c) { i = endOfString(s, from: i); continue }
            if c == UInt8(ascii: "{") { depth += 1 } else if c == UInt8(ascii: "}") {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return nil
    }

    /// Index just past the string starting at `from`. A string ends at its quote or an unescaped newline, or the end.
    private static func endOfString(_ s: [UInt8], from: Int) -> Int {
        let q = s[from]
        var i = from + 1
        while i < s.count {
            if s[i] == q { return i + 1 }
            if s[i] == UInt8(ascii: "\n") { return i }
            i += 1
        }
        return i
    }

    /// `--name: value` pairs of a block at its own level (nested blocks and anything else are skipped). Later wins.
    private static func declarations(_ body: String) -> [String: String] {
        let s = Array(body.utf8)
        var out: [String: String] = [:]
        var i = 0, start = 0, parens = 0
        func take(_ end: Int) {
            let piece = text(s[start..<end])
            guard let colon = piece.firstIndex(of: ":") else { return }
            let name = piece[..<colon].trimmed
            var value = piece[piece.index(after: colon)...].trimmed
            if let bang = value.range(of: "!important") { value = String(value[..<bang.lowerBound]).trimmed }
            if name.hasPrefix("--") { out[name] = value }
        }
        while i < s.count {
            let c = s[i]
            if quotes.contains(c) { i = endOfString(s, from: i); continue }
            switch c {
            case UInt8(ascii: "("): parens += 1
            case UInt8(ascii: ")"): parens = max(0, parens - 1)
            case UInt8(ascii: ";") where parens == 0:
                take(i); start = i + 1
            case UInt8(ascii: "{"):
                // A nested rule: leave it out, along with the selector in front of it.
                guard let close = matchingBrace(s, open: i) else { return out }
                i = close; start = close + 1
            default: break
            }
            i += 1
        }
        if start < s.count { take(s.count) }
        return out
    }

    private static func text(_ bytes: ArraySlice<UInt8>) -> String { String(decoding: bytes, as: UTF8.self) }

    private static func isDarkQuery(_ prelude: String) -> Bool {
        let q = prelude.dropFirst("@media".count).filter { !$0.isWhitespace }
        return q == "(prefers-color-scheme:dark)"
    }

    // MARK: - Values

    static func color(_ raw: String) -> ThemeColor? {
        let v = raw.trimmed
        if v.hasPrefix("#") { return hexColor(v.dropFirst()) }
        guard v.hasPrefix("rgb"), v.hasSuffix(")") else { return nil }
        var inner = v.dropFirst(3)
        if inner.hasPrefix("a") { inner = inner.dropFirst() }
        guard inner.hasPrefix("("), !inner.dropFirst().contains("(") else { return nil }
        let parts = inner.dropFirst().dropLast().split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" || $0 == "\n" })
        guard parts.count == 3 || parts.count == 4 else { return nil }
        var nums: [Double] = []
        for p in parts {
            guard p.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-" || $0 == "+") }),
                  let d = Double(p), d.isFinite else { return nil }
            nums.append(d)
        }
        guard nums[0...2].allSatisfy({ (0...255).contains($0) }) else { return nil }
        let alpha = nums.count == 4 ? nums[3] : 1
        guard (0...1).contains(alpha) else { return nil }
        return ThemeColor(red: nums[0] / 255, green: nums[1] / 255, blue: nums[2] / 255, alpha: alpha)
    }

    private static func hexColor(_ digits: Substring) -> ThemeColor? {
        guard digits.count == 3 || digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var h = Array(digits)
        if h.count == 3 { h = h.flatMap { [$0, $0] } }
        func byte(_ i: Int) -> Double { Double(Int(String(h[i...(i + 1)]), radix: 16) ?? 0) / 255 }
        return ThemeColor(red: byte(0), green: byte(2), blue: byte(4))
    }

    /// Maps the stack's first family to a design; unknown families are nil (the system font).
    static func fontDesign(_ raw: String) -> ThemeFontDesign? {
        var first = Substring(raw)
        var quote: Character?
        var depth = 0
        for (i, ch) in raw.enumerated() {
            if let q = quote { if ch == q { quote = nil }; continue }
            if ch == "\"" || ch == "'" { quote = ch } else if ch == "(" { depth += 1 } else if ch == ")" { depth -= 1 }
            else if ch == ",", depth == 0 { first = raw.prefix(i); break }
        }
        var family = String(first).trimmed
        if family.count >= 2, let q = family.first, q == "\"" || q == "'", family.last == q { family = String(family.dropFirst().dropLast()) }
        family = family.trimmed
        guard !family.isEmpty, !family.contains("("), !family.contains("{") else { return nil }
        func has(_ words: [String]) -> Bool { words.contains { family.contains($0) } }
        if has(["mono", "menlo", "courier", "consolas", "monaco", "typewriter"]) { return .monospaced }
        if has(["sans", "system-ui", "-apple-system", "blinkmacsystemfont", "sf pro", "helvetica", "arial", "segoe", "roboto", "inter"]),
           family != "serif" { return .sansSerif }
        if has(["serif", "georgia", "iowan", "charter", "palatino", "times", "bodoni", "didot", "garamond", "baskerville",
                "book antiqua", "cambria", "playfair"]) { return .serif }
        return nil
    }
}

private extension StringProtocol {
    var trimmed: String { String(self).trimmingCharacters(in: .whitespacesAndNewlines) }
}
