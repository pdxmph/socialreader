import ReaderCore
import SocialSpecCore
import SwiftUI

/// Where a tap on a post goes: the article at `url`, read for the person `key` (nil when it isn't one you know).
/// `feedItemID` names the post in that person's cached feed, so its own content can stand in when the page can't be read.
struct ReadingDestination: Hashable {
    let url: URL
    let key: PersonKey?
    var feedItemID: String? = nil
}

/// The reading page: Markdown or a Reader view of the article, in the current theme, or Safari when there is no article.
struct ReadingView: View {
    static let deadline: Duration = .seconds(25)

    let destination: ReadingDestination
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var state: LoadState = .loading
    @State private var attempt = 0
    @State private var pushedReading: ReadingDestination?
    @State private var pushedPerson: PersonKey?
    @State private var safariSheet: SafariItem?
    @State private var safariCover: SafariItem?
    @State private var showTheme = false

    enum LoadState {
        case loading
        case loaded(ReadingPage)
        case timedOut
    }

    private struct TaskID: Hashable { let destination: ReadingDestination; let attempt: Int }

    var body: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(item: $pushedReading) { ReadingView(destination: $0) }
            .navigationDestination(item: $pushedPerson) { PersonView(key: $0) }
            .sheet(item: $safariSheet) { SafariView(url: $0.url).ignoresSafeArea() }
            .fullScreenCover(item: $safariCover, onDismiss: { dismiss() }) {
                SafariView(url: $0.url, entersReaderIfAvailable: true).ignoresSafeArea()
            }
            .sheet(isPresented: $showTheme) {
                ReadingThemeSheet().presentationDetents([.medium])
            }
            .task(id: TaskID(destination: destination, attempt: attempt)) { await load() }
    }

    private var title: String {
        if case .loaded(let p) = state, let t = p.title, !t.isEmpty { return t }
        return destination.url.host(percentEncoded: false) ?? "Article"
    }

    private var pageURL: URL {
        if case .loaded(let p) = state { return p.url }
        return destination.url
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .timedOut:
            ContentUnavailableView {
                Label("This page took too long", systemImage: "clock.badge.exclamationmark")
            } actions: {
                Button("Retry") { attempt += 1 }.buttonStyle(.borderedProminent)
                Button("Open in Safari") { safariSheet = SafariItem(url: destination.url) }
            }
        case .loaded(let page) where page.source == .safari:
            // Safari's own view takes over; the cover's dismissal pops this page.
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let page) where page.sanitizeFailed:
            ContentUnavailableView {
                Label("Couldn't display this page", systemImage: "exclamationmark.triangle")
            } actions: {
                Button("Open in Safari") { safariSheet = SafariItem(url: page.url) }.buttonStyle(.borderedProminent)
            }
        case .loaded(let page):
            reading(page)
        }
    }

    private func reading(_ page: ReadingPage) -> some View {
        let body = PageTemplate.reading(page)
        let doc = PageTemplate.document(theme: app.themes.current, fontScale: 1,
                                        body: body, title: page.title ?? page.url.host(percentEncoded: false) ?? "")
        let known = Set(app.follows.people.map(\.id))
        return ReadingWebView(html: doc, baseURL: page.url, allowedImages: Set(PageTemplate.allowedImages(for: page)),
                              router: LinkRouter(known: known),
                              onRoute: { handle($0) }, onAction: { url in
            if case .safari(let u)? = PersonView.Model.action(for: url) { safariSheet = SafariItem(url: u) }
        }, zoom: app.themes.fontScale)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("Theme and text size", systemImage: "textformat.size") { showTheme = true }
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Open in Safari", systemImage: "safari") { safariSheet = SafariItem(url: pageURL) }
        }
        if case .loaded(let page) = state, page.source != .safari, !page.sanitizeFailed,
           page.prev != nil || page.next != nil {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Previous", systemImage: "chevron.left") { page.prev.map(push) }
                    .disabled(page.prev == nil)
                Spacer()
                Button("Next", systemImage: "chevron.right") { page.next.map(push) }
                    .disabled(page.next == nil)
            }
        }
    }

    // MARK: Routing

    private func push(_ url: URL) {
        pushedReading = ReadingDestination(url: url, key: Self.key(for: url, matching: destination.key))
    }

    /// Links to the same person's site keep that person, so their feed content can stand in.
    nonisolated static func key(for url: URL, matching key: PersonKey?) -> PersonKey? {
        guard let key, let other = PersonKey(site: url) else { return nil }
        // Posts have paths, so compare the site part: the host, plus the first segment on path-based hosts.
        let site = key.isPathBased ? key.raw : String(key.raw.prefix { $0 != "/" })
        return other.raw == site || other.raw.hasPrefix(site + "/") ? key : nil
    }

    private func handle(_ route: Route) {
        switch route {
        case .person(let k): pushedPerson = k
        case .read(let url): push(url)
        case .safari(let url): safariSheet = SafariItem(url: url)
        case .external(let url): openURL(url)
        case .drop: break
        }
    }

    // MARK: Loading

    private func load() async {
        state = .loading
        let pipeline = app.pipeline
        let item = await feedItem()
        let key = destination.key, url = destination.url
        let page = await Deadline.run(Self.deadline) { await pipeline.read(url, feedItem: item, person: key) }
        guard !Task.isCancelled else { return }
        guard let page else { state = .timedOut; return }
        state = .loaded(page)
        if page.source == .safari, !page.sanitizeFailed { safariCover = SafariItem(url: page.url) }
    }

    /// The post in the person's cached feed: by id when the destination names one, else by its address.
    private func feedItem() async -> CachedItem? {
        guard let key = destination.key, let feed = app.follows.people.first(where: { $0.id == key })?.feed,
              let cached = await app.cache.get(feed) else { return nil }
        if let id = destination.feedItemID, let item = cached.items.first(where: { $0.id == id }) { return item }
        return cached.items.first { $0.url == destination.url }
    }
}

/// The theme picker and the text size, in one small sheet. (Task 15 grows this into the full sheet.)
struct ReadingThemeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var themes = app.themes
        NavigationStack {
            Form {
                Section("Theme") {
                    Picker("Theme", selection: Binding(get: { themes.current.id }, set: { id in
                        if let t = themes.themes.first(where: { $0.id == id }) { themes.current = t }
                    })) {
                        ForEach(themes.themes, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
                Section("Text size") {
                    HStack {
                        Image(systemName: "textformat.size.smaller")
                        Slider(value: $themes.fontScale, in: 0.8...1.6) { editing in
                            if !editing { themes.commitFontScale() }
                        }
                        Image(systemName: "textformat.size.larger")
                    }
                }
            }
            .navigationTitle("Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
