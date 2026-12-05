import ContactsUI
import Observation
import ReaderCore
import SafariServices
import SocialSpecCore
import SwiftUI

/// What a `socialreader-action:` link in the person page asks for.
enum PersonAction: Equatable {
    case follow(PersonKey)
    case unfollow(PersonKey)
    case read(url: URL, key: PersonKey?)
    case safari(URL)
}

struct PersonView: View {
    let key: PersonKey
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var model = Model()
    @State private var pushedPerson: PersonKey?
    @State private var pushedReading: ReadingDestination?
    @State private var safariURL: SafariItem?
    @State private var contact: ContactItem?

    var body: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(item: $pushedPerson) { PersonView(key: $0) }
            .navigationDestination(item: $pushedReading) { ReadingView(destination: $0) }
            .sheet(item: $safariURL) { SafariView(url: $0.url).ignoresSafeArea() }
            .sheet(item: $contact) { ContactSheet(contact: $0.contact).ignoresSafeArea() }
            .task(id: key) {
                app.follows.markVisited(key, at: .now)
                await model.load(key: key, app: app)
            }
    }

    private var title: String {
        if case .loaded(let p, _) = model.state { return p.name }
        return app.follows.people.first { $0.id == key }?.name ?? key.raw
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unreachable(let host):
            ContentUnavailableView {
                Label("Couldn't reach \(host)", systemImage: "wifi.slash")
            } actions: {
                Button("Retry") { Task { await model.load(key: key, app: app) } }
                    .buttonStyle(.borderedProminent)
            }
        case .loaded(let profile, let posts):
            page(profile, posts)
        }
    }

    private func page(_ profile: PersonProfile, _ posts: [CachedItem]) -> some View {
        let following = Set(app.follows.people.map(\.id))
        let rendered = PageTemplate.person(profile, posts: posts, following: following)
        let doc = PageTemplate.document(theme: app.themes.current, fontScale: app.themes.fontScale,
                                        body: rendered.html, title: profile.name)
        // Everyone you follow, plus the people this page lists, so tapping a name opens their page.
        var known = following
        for g in profile.following?.groups ?? [] {
            for e in g.entries { if let k = e.site.flatMap(PersonKey.init(site:)) { known.insert(k) } }
        }
        return ReadingWebView(html: doc, baseURL: profile.aboutBase ?? profile.site, allowedImages: Set(rendered.images),
                              router: LinkRouter(known: known),
                              onRoute: { handle($0) }, onAction: { url in
            if let action = Model.action(for: url) { perform(action, profile: profile) }
        })
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if case .loaded(let profile, _) = model.state {
            if profile.contact != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add to Contacts", systemImage: "person.crop.circle.badge.plus") {
                        Task { contact = await model.contactCard(for: profile).map(ContactItem.init) }
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if app.follows.people.contains(where: { $0.id == key }) {
                    Button("Unfollow", systemImage: "person.fill.checkmark") { app.follows.unfollow(key) }
                } else {
                    Button("Follow", systemImage: "person.badge.plus") { model.follow(profile.key, profile: profile, app: app) }
                }
            }
        }
    }

    private func handle(_ route: Route) {
        switch route {
        case .person(let k): pushedPerson = k
        case .read(let url): pushedReading = ReadingDestination(url: url, key: nil)
        case .safari(let url): safariURL = SafariItem(url: url)
        case .external(let url): openURL(url)
        case .drop: break
        }
    }

    private func perform(_ action: PersonAction, profile: PersonProfile) {
        switch action {
        case .follow(let k): model.follow(k, profile: profile, app: app)
        case .unfollow(let k): app.follows.unfollow(k)
        case .read(let url, let k): pushedReading = ReadingDestination(url: url, key: k)
        case .safari(let url): safariURL = SafariItem(url: url)
        }
    }
}

extension PersonView {
    @MainActor @Observable
    final class Model {
        static let deadline: Duration = .seconds(25)

        enum State {
            case loading
            case unreachable(host: String)
            case loaded(PersonProfile, [CachedItem])
        }

        private(set) var state: State = .loading

        /// Probes the person and reads their cached posts; fetches the feed once if nothing is cached.
        func load(key: PersonKey, app: AppModel) async {
            state = .loading
            let known = app.follows.people.first { $0.id == key }
            let site = known?.site ?? URL(string: "https://" + key.raw)!
            let host = site.host(percentEncoded: false) ?? key.raw
            let loader = app.loader, cache = app.cache, refresher = app.refresher
            let knownFeed = known?.feed
            let result = await Deadline.run(Self.deadline) { () -> (PersonProfile, [CachedItem]) in
                let profile = await loader.load(key, site: site, knownFeed: knownFeed)
                guard !profile.unreachable else { return (profile, []) }
                var items: [CachedItem] = []
                if let feed = profile.feed {
                    if let cached = await cache.get(feed) {
                        items = cached.items
                    } else {
                        items = await refresher.refresh([feed], force: false)[feed]?.items ?? []
                    }
                }
                return (profile, items)
            }
            guard !Task.isCancelled else { return }
            guard let (profile, items) = result, !profile.unreachable else {
                state = .unreachable(host: host)
                return
            }
            state = .loaded(profile, items)
        }

        /// Follows `target`: from the profile when it is this person, else from the entry in their following list.
        func follow(_ target: PersonKey, profile: PersonProfile, app: AppModel) {
            if target == profile.key {
                app.follows.follow(Person(id: target, name: profile.name, site: profile.site, feed: profile.feed,
                                          files: profile.files, probedAt: Date(), summary: profile.summary))
                return
            }
            for g in profile.following?.groups ?? [] {
                for e in g.entries {
                    guard let site = e.site, PersonKey(site: site) == target else { continue }
                    app.follows.follow(Person(id: target, name: e.name, site: site, feed: e.feed))
                    Task { await app.probeUnprobed() }
                    return
                }
            }
        }

        /// contact.vcf, fetched again (the profile keeps only the parsed rows), as a contact.
        func contactCard(for profile: PersonProfile) async -> CNContact? {
            guard let origin = profile.key.probeOrigin else { return nil }
            let r = await ReaderCore.makeFetcher().get(origin.appending(path: ".well-known/contact.vcf"))
            guard r.status == 200, let body = r.body else { return nil }
            return (try? CNContactVCardSerialization.contacts(with: body))?.first
        }

        /// Parses `socialreader-action:<name>?k=v`; nil for anything malformed or unknown.
        nonisolated static func action(for url: URL) -> PersonAction? {
            guard url.scheme?.lowercased() == "socialreader-action",
                  let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            func param(_ name: String) -> String? {
                c.queryItems?.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
            }
            func key(_ raw: String?) -> PersonKey? {
                guard let raw, let u = URL(string: "https://" + raw), let k = PersonKey(site: u), k.raw == raw else { return nil }
                return k
            }
            func web(_ raw: String?) -> URL? {
                guard let raw, let u = URL(string: raw), ["http", "https"].contains(u.scheme?.lowercased()),
                      u.host(percentEncoded: false)?.isEmpty == false else { return nil }
                return u
            }
            switch c.path {
            case "follow": return key(param("key")).map(PersonAction.follow)
            case "unfollow": return key(param("key")).map(PersonAction.unfollow)
            case "read": return web(param("url")).map { .read(url: $0, key: key(param("key"))) }
            case "safari": return web(param("url")).map(PersonAction.safari)
            default: return nil
            }
        }
    }
}

private struct SafariItem: Identifiable { let url: URL; var id: URL { url } }
private struct ContactItem: Identifiable { let contact: CNContact; var id: String { contact.identifier } }

private struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

/// "Add to Contacts": the system's unknown-contact card, which needs no Contacts permission.
private struct ContactSheet: UIViewControllerRepresentable {
    let contact: CNContact
    func makeUIViewController(context: Context) -> UINavigationController {
        let vc = CNContactViewController(forUnknownContact: contact)
        vc.allowsActions = false
        return UINavigationController(rootViewController: vc)
    }
    func updateUIViewController(_ vc: UINavigationController, context: Context) {}
}
