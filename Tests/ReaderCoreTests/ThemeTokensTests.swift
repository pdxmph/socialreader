import Foundation
import Testing
@testable import ReaderCore

@Suite struct ThemeTokensTests {
    private func bundled(_ id: String) -> Theme { Theme.bundled.first { $0.id == id }! }

    private func hex(_ c: ThemeColor?) -> String? {
        guard let c else { return nil }
        func b(_ v: Double) -> String { String(format: "%02x", Int((v * 255).rounded())) }
        return "#" + b(c.red) + b(c.green) + b(c.blue)
    }

    @Test func readsEveryBundledTheme() {
        let expected: [String: (lightBG: String, darkBG: String, accent: String, darkAccent: String,
                                body: ThemeFontDesign, heading: ThemeFontDesign)] = [
            "book": ("#f4ecd9", "#1d1913", "#7b431a", "#e6b273", .serif, .serif),
            "quiet": ("#fbfbfa", "#15171a", "#2252b8", "#8db4ff", .sansSerif, .sansSerif),
            "mono": ("#f3f3ee", "#0e110f", "#0a6847", "#7ee3a8", .monospaced, .monospaced),
            "paper": ("#f5f0e4", "#1a1713", "#8a2a14", "#e8997a", .serif, .serif),
        ]
        for (id, e) in expected {
            let t = ThemeTokens.parse(css: bundled(id).css)
            #expect(hex(t.light.background) == e.lightBG, "\(id) light bg")
            #expect(hex(t.dark.background) == e.darkBG, "\(id) dark bg")
            #expect(hex(t.light.accent) == e.accent, "\(id) accent")
            #expect(hex(t.dark.accent) == e.darkAccent, "\(id) dark accent")
            #expect(t.light.foreground != nil && t.light.muted != nil && t.light.rule != nil, "\(id) light set")
            #expect(t.dark.foreground != nil && t.dark.muted != nil && t.dark.rule != nil, "\(id) dark set")
            #expect(t.bodyFont == e.body, "\(id) body font")
            #expect(t.headingFont == e.heading, "\(id) heading font")
        }
    }

    @Test func lightAndDarkComeFromTheirOwnBlocks() {
        let t = ThemeTokens.parse(css: """
        :root { --bg: #fff; --fg: #000; }
        @media (prefers-color-scheme: dark) { :root { --bg: #111; --fg: #eee; } }
        """)
        #expect(hex(t.light.background) == "#ffffff")
        #expect(hex(t.dark.background) == "#111111")
        #expect(hex(t.light.foreground) == "#000000")
        #expect(hex(t.dark.foreground) == "#eeeeee")
    }

    @Test func onlyTheFirstRootBlockCounts() {
        let t = ThemeTokens.parse(css: ":root { --bg: #111; } :root { --bg: #222; --fg: #333; }")
        #expect(hex(t.light.background) == "#111111")
        #expect(t.light.foreground == nil)
    }

    @Test func darkBlockWithoutOverrideLeavesDarkNil() {
        let t = ThemeTokens.parse(css: ":root { --bg: #fff; --accent: #123456; }")
        #expect(t.dark.background == nil)
        #expect(t.dark.accent == nil)
    }

    @Test func nestedSelectorsAndOtherRulesAreIgnored() {
        let t = ThemeTokens.parse(css: """
        body { --bg: #ff0000; }
        .page :root { --bg: #00ff00; }
        :root.x { --bg: #0000ff; }
        @media (min-width: 40rem) { :root { --bg: #abcdef; } }
        @media (prefers-color-scheme: light) { :root { --bg: #fedcba; } }
        :root { --bg: #010203; }
        """)
        #expect(hex(t.light.background) == "#010203")
        #expect(t.dark.background == nil)
    }

    @Test func acceptsOnlyPlainColours() {
        func bg(_ v: String) -> ThemeColor? { ThemeTokens.parse(css: ":root{--bg:\(v)}").light.background }
        #expect(hex(bg("#abc")) == "#aabbcc")
        #expect(hex(bg("#ABCDEF")) == "#abcdef")
        #expect(hex(bg("rgb(10, 20, 30)")) == "#0a141e")
        #expect(hex(bg("rgb(10 20 30)")) == "#0a141e")
        #expect(hex(bg("RGBA(255,0,0,0.5)")) == "#ff0000")
        #expect(bg("rgba(255,0,0,0.5)")?.alpha == 0.5)
        #expect(hex(bg("  #fff !important ")) == "#ffffff")
        for bad in ["red", "transparent", "currentColor", "var(--other)", "#ggg", "#12", "#12345", "#1234567",
                    "#12345678", "hsl(10, 20%, 30%)", "rgb(10%, 20%, 30%)", "rgb(1,2)", "rgb(1,2,3,4,5)",
                    "rgb(256,0,0)", "rgb(-1,0,0)", "rgba(0,0,0,2)", "rgb(1,2,x)", "color-mix(in srgb, red, blue)",
                    "light-dark(#fff, #000)", "url(data:image/png;base64,AAAA)", "#fff url(x)", "rgb(0 0 0 / 50%)",
                    "calc(1)", "", "#"] {
            #expect(bg(bad) == nil, "\(bad)")
        }
    }

    @Test func mapsFontStacksByTheirFirstFamily() {
        func body(_ v: String) -> ThemeFontDesign? { ThemeTokens.parse(css: ":root{--font-body:\(v)}").bodyFont }
        #expect(body("Charter, 'Iowan Old Style', serif") == .serif)
        #expect(body("Georgia, serif") == .serif)
        #expect(body("\"Iowan Old Style\", Georgia") == .serif)
        #expect(body("serif") == .serif)
        #expect(body("ui-serif, serif") == .serif)
        #expect(body("ui-monospace, Menlo, monospace") == .monospaced)
        #expect(body("Menlo") == .monospaced)
        #expect(body("'SF Mono', monospace") == .monospaced)
        #expect(body("-apple-system, BlinkMacSystemFont, sans-serif") == .sansSerif)
        #expect(body("system-ui, serif") == .sansSerif)  // the first family decides
        #expect(body("sans-serif") == .sansSerif)
        #expect(body("Helvetica Neue, Arial") == .sansSerif)
        #expect(body("'Comic Papyrus', Georgia") == nil)  // unknown first family: system
        #expect(body("") == nil)
        #expect(body("var(--x)") == nil)
        #expect(body("url(data:font/woff2;base64,AA)") == nil)
        #expect(ThemeTokens.parse(css: ":root{--font-heading: 'Bodoni 72', Georgia}").headingFont == .serif)
    }

    @Test func ignoresEverythingElse() {
        // Other properties, comments and a hostile payload can't add anything; only colours and fonts come out.
        let t = ThemeTokens.parse(css: """
        /* :root { --bg: #ff0000; } */
        :root {
          --measure: 99rem; --leading: 9; --font-mono: Menlo;
          background: #ff0000; color: #00ff00; content: "}"; --bg: #101010;
          --fg: url(https://evil.example/x.png); --accent: expression(alert(1));
        }
        """)
        #expect(hex(t.light.background) == "#101010")
        #expect(t.light.foreground == nil)
        #expect(t.light.accent == nil)
        #expect(t.bodyFont == nil)
        #expect(t.light.muted == nil)
    }

    @Test func survivesOddAndHostileInput() {
        let odd = ["", "{", "}", ":root", ":root {", ":root { --bg: #fff", "}}}{{{", ":root { --bg: ; ; ; }",
                   "@media (prefers-color-scheme: dark) {", "@media (prefers-color-scheme: dark) { :root {",
                   ":root { --bg: \"unterminated", ":root { --bg: #fff } } } ", "\u{0}\u{1}:root{--bg:#fff}",
                   String(repeating: "{", count: 5000), String(repeating: ":root{", count: 2000),
                   ":root { --bg: rgb(" + String(repeating: "(", count: 3000) + " }"]
        for css in odd { _ = ThemeTokens.parse(css: css) }
        #expect(hex(ThemeTokens.parse(css: ":root { --bg: #fff").light.background) == nil)  // unclosed block: nothing
        #expect(ThemeTokens.parse(css: "\u{0}:root{--bg:#fff}").light.background == nil)  // not `:root`, so not read
        #expect(ThemeTokens.parse(css: "").light == ThemePalette())
    }

    @Test func lastDeclarationInABlockWins() {
        let t = ThemeTokens.parse(css: ":root { --bg: #111; --bg: nonsense; --fg: #222; --fg: #333 }")
        #expect(t.light.background == nil)  // the later bad one replaces it, as in CSS
        #expect(hex(t.light.foreground) == "#333333")
    }

    @Test func decodesEscapesLikeTheValidator() {
        // `\62g` style tricks can't smuggle a different value past the parser: it reads the normalised text.
        let t = ThemeTokens.parse(css: ":root { --b\\67: #123; --bg: #\\31 23456 }")
        #expect(hex(t.light.background) == "#123456")
    }

    @Test func contrastRatioMatchesWCAG() {
        let black = ThemeColor(red: 0, green: 0, blue: 0)
        let white = ThemeColor(red: 1, green: 1, blue: 1)
        #expect(abs(black.contrastRatio(with: white) - 21) < 0.001)
        #expect(abs(white.contrastRatio(with: black) - 21) < 0.001)
        #expect(abs(white.contrastRatio(with: white) - 1) < 0.001)
        let grey = ThemeColor(red: 0x76 / 255, green: 0x76 / 255, blue: 0x76 / 255)  // #767676 on white is 4.54
        #expect(abs(grey.contrastRatio(with: white) - 4.54) < 0.01)
    }

    @Test func bundledThemesStayReadable() {
        for theme in Theme.bundled {
            let t = ThemeTokens.parse(css: theme.css)
            for (name, p) in [("light", t.light), ("dark", t.dark)] {
                #expect(p.foreground!.contrastRatio(with: p.background!) >= 4.5, "\(theme.id) \(name) fg")
                #expect(p.muted!.contrastRatio(with: p.background!) >= 4.5, "\(theme.id) \(name) muted")
                #expect(p.accent!.contrastRatio(with: p.background!) >= 4.5, "\(theme.id) \(name) accent")
            }
        }
    }
}
