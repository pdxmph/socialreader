import ReaderCore
import SocialSpecCore
import SwiftUI

/// The theme picker, text size and "add a theme" in one sheet. Shared by the reading page, the person page and Settings.
struct ThemeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var addressText = ""
    @State private var addError: String?
    @State private var adding = false

    var body: some View {
        @Bindable var themes = app.themes
        NavigationStack {
            List {
                Section("Theme") {
                    ForEach(themes.themes) { theme in
                        Button { themes.current = theme } label: {
                            ThemeRow(theme: theme, isCurrent: theme.id == themes.current.id)
                        }
                        .buttonStyle(.plain)
                        .deleteDisabled(theme.bundled)
                    }
                    .onDelete { offsets in
                        let list = themes.themes
                        for i in offsets where !list[i].bundled { themes.remove(list[i].id) }
                    }
                }
                Section("Text size") {
                    HStack {
                        Image(systemName: "textformat.size.smaller").accessibilityHidden(true)
                        Slider(value: $themes.fontScale, in: Theme.scaleRange) { editing in
                            if !editing { themes.commitFontScale() }
                        }
                        .accessibilityLabel("Text size")
                        Image(systemName: "textformat.size.larger").accessibilityHidden(true)
                    }
                }
                Section {
                    TextField("https://example.com/my-theme.css", text: $addressText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { Task { await addTheme() } }
                    Button { Task { await addTheme() } } label: {
                        if adding { ProgressView() } else { Text("Add theme from URL") }
                    }
                    .disabled(adding || addressText.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let addError {
                        Text(addError).font(.footnote).foregroundStyle(.red)
                    }
                    NavigationLink("Write your own theme") { ThemeDocsView() }
                } header: {
                    Text("Add your own")
                } footer: {
                    Text("A theme is one CSS file. It's fetched once and kept on this device.")
                }
                if let e = themes.lastSaveError {
                    Text(e).font(.footnote).foregroundStyle(.red)
                }
            }
            .navigationTitle("Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    /// Adds the theme at `url` and switches to it; returns the message to show, or nil on success.
    /// The download keeps running if the deadline passes, so it may still add the theme to the list later,
    /// but only an attempt that finished in time switches to it: the token is spent when the deadline fires.
    static func add(from url: URL, themes: ThemeStore, fetcher: any Fetching, deadline: Duration) async -> String? {
        let token = AddToken()
        let outcome = await Deadline.run(deadline) { () -> String in
            do {
                let theme = try await themes.add(from: url, using: fetcher)
                await token.select(theme, in: themes)
                return ""
            } catch let e as ThemeError {
                return e.message
            } catch {
                return ThemeError.fetchFailed.message
            }
        }
        guard let outcome else {
            token.expire()
            return ThemeError.fetchFailed.message
        }
        return outcome.isEmpty ? nil : outcome
    }

    /// One add attempt. After `expire()`, a late completion can't change the current theme.
    @MainActor private final class AddToken: Sendable {
        private var expired = false
        func expire() { expired = true }
        func select(_ theme: Theme, in themes: ThemeStore) {
            // Deadline cancels the attempt the moment it fires, before `expire()` can run on the main actor.
            guard !expired, !Task.isCancelled else { return }
            themes.current = theme
        }
    }

    private func addTheme() async {
        let t = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !adding else { return }
        guard let url = URL(string: t.contains("://") ? t : "https://" + t),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            addError = ThemeError.fetchFailed.message
            return
        }
        adding = true
        addError = nil
        defer { adding = false }
        if let message = await Self.add(from: url, themes: app.themes, fetcher: app.fetcher, deadline: .seconds(25)) {
            addError = message
        } else {
            addressText = ""
        }
    }
}

/// A theme's name beside a small live preview of it.
struct ThemeRow: View {
    let theme: Theme
    let isCurrent: Bool

    static let sample = """
    <p style="margin:0">The kettle was still warm when the first post of the day arrived. <a href="#">Read it slowly.</a></p>
    """

    var body: some View {
        HStack(spacing: 12) {
            ReadingWebView(html: PageTemplate.document(theme: theme, fontScale: 0.8, body: Self.sample, title: theme.name),
                           baseURL: nil, allowedImages: [], router: LinkRouter(known: []),
                           onRoute: { _ in }, onAction: { _ in }, zoom: 0.8)
                .frame(width: 150, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(theme.name).font(.headline)
                if !theme.bundled { Text("Added by you").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if isCurrent { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Selected") }
        }
        .contentShape(Rectangle())
    }
}

/// docs/themes.md, rendered with the app's own page template.
struct ThemeDocsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL

    var body: some View {
        let doc = Self.document(theme: app.themes.current)
        ReadingWebView(html: doc, baseURL: nil, allowedImages: [], router: LinkRouter(known: []),
                       onRoute: { route in
                           if case .external(let u) = route { openURL(u) }
                           if case .safari(let u) = route { openURL(u) }
                           if case .read(let u) = route { openURL(u) }
                       },
                       onAction: { _ in }, zoom: app.themes.fontScale)
            .navigationTitle("Write your own theme")
            .navigationBarTitleDisplayMode(.inline)
    }

    static func document(theme: Theme) -> String {
        let md = Bundle.main.url(forResource: "themes", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "The theme guide isn't available."
        let clean = Sanitizer().markdown(md, base: URL(string: "https://socialspec.org")!)
        return PageTemplate.document(theme: theme, fontScale: 1, body: "<article>\(clean.html)</article>",
                                     title: "Write your own theme")
    }
}
