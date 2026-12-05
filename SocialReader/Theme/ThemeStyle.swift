import ReaderCore
import SwiftUI

/// The current theme's colours and font design, for the native screens. Built from `ThemeTokens`, so it can only
/// carry what that type reads: five colours per scheme and a font design. Any missing token falls back to the system.
struct ThemeStyle: Equatable {
    var tokens = ThemeTokens()

    /// No theme: everything is the system's.
    static let system = ThemeStyle()

    init(tokens: ThemeTokens = ThemeTokens()) { self.tokens = tokens }
    init(theme: Theme) { tokens = ThemeTokens.parse(css: theme.css) }

    func palette(for scheme: ColorScheme) -> ThemePalette { scheme == .dark ? tokens.dark : tokens.light }

    var bodyDesign: Font.Design? { Self.design(tokens.bodyFont) }
    var headingDesign: Font.Design? { Self.design(tokens.headingFont ?? tokens.bodyFont) }

    private static func design(_ f: ThemeFontDesign?) -> Font.Design? {
        switch f {
        case .serif: .serif
        case .monospaced: .monospaced
        case .sansSerif: .default
        case nil: nil
        }
    }
}

extension Color {
    init(_ c: ThemeColor) { self.init(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha) }
}

private struct ThemeStyleKey: EnvironmentKey {
    static let defaultValue = ThemeStyle.system
}

extension EnvironmentValues {
    var themeStyle: ThemeStyle {
        get { self[ThemeStyleKey.self] }
        set { self[ThemeStyleKey.self] = newValue }
    }
}
