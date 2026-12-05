import ReaderCore
import SwiftUI
import Testing
@testable import SocialReader

@MainActor @Suite struct ThemeStyleTests {
    @Test func bundledThemesGiveColoursForBothSchemes() {
        for theme in Theme.bundled {
            let style = ThemeStyle(theme: theme)
            for scheme in [ColorScheme.light, .dark] {
                let p = style.palette(for: scheme)
                #expect(p.background != nil && p.foreground != nil && p.muted != nil && p.accent != nil, "\(theme.id)")
            }
        }
    }

    @Test func fontDesignFollowsTheTheme() {
        #expect(ThemeStyle(theme: Theme.bundled.first { $0.id == "mono" }!).bodyDesign == .monospaced)
        #expect(ThemeStyle(theme: Theme.bundled.first { $0.id == "paper" }!).headingDesign == .serif)
        #expect(ThemeStyle(theme: Theme.bundled.first { $0.id == "quiet" }!).bodyDesign == .default)
    }

    @Test func aHostileThemeFallsBackToTheSystem() {
        let style = ThemeStyle(theme: Theme(id: "x", name: "X", css: ":root{--bg:url(http://e/x);--font-body:Papyrus}",
                                            bundled: false, source: nil))
        #expect(style.palette(for: .light).background == nil)
        #expect(style.bodyDesign == nil)
        #expect(ThemeStyle.system.palette(for: .dark) == ThemePalette())
    }
}
