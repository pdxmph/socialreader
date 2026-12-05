import ReaderCore
import SwiftUI

/// Applies the current theme to one native screen: background, primary and secondary text, tint and font design.
/// Lists stay lists; only their look changes, so Dynamic Type, swipe, pull to refresh and VoiceOver are untouched.
struct ThemedScreen: ViewModifier {
    @Environment(\.themeStyle) private var style
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let p = style.palette(for: scheme)
        content
            .scrollContentBackground(p.background == nil ? .automatic : .hidden)
            .background { if let bg = p.background { Color(bg).ignoresSafeArea() } }
            .foregroundStyle(
                p.foreground.map { AnyShapeStyle(Color($0)) } ?? AnyShapeStyle(.primary),
                p.muted.map { AnyShapeStyle(Color($0)) } ?? AnyShapeStyle(.secondary))
            .tint(p.accent.map { Color($0) })
            .fontDesign(style.bodyDesign)
    }
}

/// Row background and separator colour. `grouped` lifts the row a little off the page, as grouped lists do.
struct ThemedRow: ViewModifier {
    var grouped: Bool
    @Environment(\.themeStyle) private var style
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let p = style.palette(for: scheme)
        content
            .listRowBackground(rowBackground(p))
            .listRowSeparatorTint(p.rule.map { Color($0) })
    }

    @ViewBuilder private func rowBackground(_ p: ThemePalette) -> some View {
        if let bg = p.background {
            if grouped, let fg = p.foreground {
                ZStack { Color(bg); Color(fg).opacity(0.07) }
            } else {
                Color(bg)
            }
        } else {
            nil as Color?
        }
    }
}

/// The accent for chrome that sits outside a screen's own content, such as the tab bar.
private struct ThemedTint: ViewModifier {
    @Environment(\.themeStyle) private var style
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.tint(style.palette(for: scheme).accent.map { Color($0) })
    }
}

extension View {
    func themedTint() -> some View { modifier(ThemedTint()) }
    func themedScreen() -> some View { modifier(ThemedScreen()) }
    func themedRow(grouped: Bool = false) -> some View { modifier(ThemedRow(grouped: grouped)) }
    /// Headings (names, titles) take the theme's heading font design.
    func themedHeading() -> some View { modifier(ThemedHeading()) }
}

private struct ThemedHeading: ViewModifier {
    @Environment(\.themeStyle) private var style
    func body(content: Content) -> some View { content.fontDesign(style.headingDesign) }
}
