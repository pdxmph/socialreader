# Plan 2/2: SocialReader app — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A people-first, themeable iPhone reader for the SocialSpec web. Its home is the people you follow; person pages are built from their SocialSpec files and feed; posts and plain-web pages open as themed reading pages.

**Architecture:** A factory-scaffolded iOS app (`SocialReader`) plus a root Swift package, `ReaderCore`, which holds all logic that can be tested without UI: person keys, the follow store, feed refresh, person loading, the reader pipeline, sanitizing, themes and HTML templates. Both sit on `SocialSpecCore` 0.1.0. Every page is HTML from one template, shown in a JS-off `WKWebView` with a theme CSS. Readability runs in a separate hidden, network-blocked web view in the app target, behind a ReaderCore protocol.

**Tech Stack:** Swift 6.2, SwiftUI, WebKit, iOS 26. Packages: `socialspec-core` from 0.1.0, `swift-markdown` (swiftlang) from 0.5.0, `SwiftSoup` from 2.7.0. Mozilla Readability.js 0.6.0 (Apache-2.0) bundled. Factory for build and release.

**Spec:** `/Volumes/owc/code/bonbon/docs/superpowers/specs/2026-12-04-socialreader-design.md`

## Global Constraints

- Name `SocialReader`, slug `socialreader`, bundle id `com.mph.SocialReader`, iOS 26 minimum, iPhone and iPad (`TARGETED_DEVICE_FAMILY: "1,2"`), portrait and landscape orientations set (TestFlight requires them).
- Built and shipped only through `factory` (`factory build ios`, `factory release ios`, `factory testflight`); no release scripts in the repo.
- Every fetch goes through `URLSessionFetcher(userAgent: "SocialReader/<version> (+https://socialspec.org)")` with 10 s / 2 MB caps; every screen load has a hard deadline (25 s) and never spins forever.
- No analytics, accounts or servers. Everything is stored on the device (`Application Support/SocialReader/`).
- The display web view: JavaScript off; every http(s) subresource load is blocked by a content rule list; images load only through the `socialreader-img:` scheme handler, from the page's allow-list, at most 12 per page, each ≤ 2 MB, decoded ≤ 1600 px.
- Links open only http(s), mailto and tel.
- Theme CSS: no `@import`, no `url(` except `url(data:`, ≤ 100 KB.
- Feed staleness 30 min; conditional GET; refresh concurrency 6.
- FollowSpec export shape: OPML 2.0, `<outline type="rss" text="…" xmlUrl="…" htmlUrl="…"/>`.
- Never call the app "BonBon"; don't copy BonBon's CSS.

## Review Focus

1. A server that answers `Accept: text/markdown` with HTML labelled `text/markdown` (SPA catch-alls): sniff it, and treat a body starting `<!doctype` or `<html` as HTML (test in Task 6).
2. Offline, or a person's site unreachable: People, Latest and person pages show cached content with a "Couldn't reach x" line and no endless spinner (tests in Tasks 4 and 5).
3. A following.opml with 300+ entries, duplicates, entries with no `htmlUrl` and path-based hosts: import is immediate, deduped, and usable before probing finishes (test in Task 3).
4. A link to a PDF, image or other non-HTML: goes to the Safari view, never through Readability (test in Task 6).
5. Markdown or reader HTML with relative links and images: resolved against the final URL after redirects (test in Task 7).

---

### Task 1: Scaffold the app and the ReaderCore package

**Files:**
- Create (factory): `factory.yml`, `project.yml`, `CLAUDE.md`, `docs/release.md`, `SocialReader/**`
- Create: `Package.swift` (library `ReaderCore`; executable `make-starters`), `Sources/ReaderCore/ReaderCore.swift`, `Tests/ReaderCoreTests/SmokeTests.swift`, `LICENSE` (MIT), `.claude/TASKS.md` gitignored

- [ ] **Step 1:** `factory new socialreader --name "SocialReader" --platforms ios --blurb "Read the people of the independent web" --dir /Volumes/owc/code/bonbon`. Expected: files written, the `.xcodeproj` generated.
- [ ] **Step 2:** Write `Package.swift` with deps `.package(url: "https://github.com/pdxmph/socialspec-core", from: "0.1.0")`, `.package(url: "https://github.com/swiftlang/swift-markdown", from: "0.5.0")`, `.package(url: "https://github.com/scinfu/SwiftSoup", from: "2.7.0")`; add `ReaderCore` to `project.yml` as a local package and a dependency of the app target, as Inspector's `project.yml` does.
- [ ] **Step 3:** Smoke test `readerCoreLinksCore`: `ReaderCore.userAgent(version: "1.2")` returns `"SocialReader/1.2 (+https://socialspec.org)"`, and `ReaderCore.makeFetcher()` returns a `URLSessionFetcher`.
- [ ] **Step 4:** `swift test` passes; `factory build ios` succeeds.
- [ ] **Step 5:** Commit `"Scaffold SocialReader and ReaderCore"`.

### Task 2: Person keys

**Files:** `Sources/ReaderCore/PersonKey.swift`, `Tests/ReaderCoreTests/PersonKeyTests.swift`

**Interfaces:**
- Produces: `struct PersonKey: Hashable, Codable, Sendable { let raw: String; init?(site: URL); var probeOrigin: URL?; var isPathBased: Bool }`, `enum SharedHosts { static let pathBased: Set<String> }` (`medium.com`, `github.com`, `tumblr.com` paths, `wordpress.com` paths, `blogspot.com` paths). These are hosts where a person lives under a path rather than at the host root.

- [ ] **Step 1: Failing tests:** `https://www.Dave.example/` → `raw == "dave.example"`; `http://x.substack.com/feed` with `htmlUrl` `https://x.substack.com` → `"x.substack.com"`; `https://medium.com/@jan/` → `"medium.com/@jan"`, `isPathBased`, `probeOrigin == nil`; `https://dave.example/blog/` → `"dave.example/blog"`, `probeOrigin == https://dave.example`; `mailto:` → nil.
- [ ] **Step 2:** Run; FAIL. **Step 3:** Implement. **Step 4:** Run; PASS. **Step 5:** Commit.

### Task 3: Follow store, OPML import and export

**Files:** `Sources/ReaderCore/Person.swift`, `Sources/ReaderCore/FollowStore.swift`, `Sources/ReaderCore/FollowSpecExport.swift`, tests `FollowStoreTests.swift` (fixture `big-following.opml`: 320 entries including duplicates, missing `htmlUrl` and medium paths)

**Interfaces:**
- Consumes: `PersonKey`; `SocialSpecCore.OPML.parse`, `OPMLEntry`.
- Produces:
  - `struct Person: Codable, Sendable, Identifiable { var id: PersonKey; var name: String; var site: URL; var feed: URL?; var files: SocialFiles; var lastVisited: Date?; var newestPost: Date?; var addedAt: Date }`
  - `struct SocialFiles: OptionSet, Codable { about, following, contact }` (empty = no profile yet; `probed: Bool` lives on `Person` as `probedAt: Date?`)
  - `@MainActor @Observable final class FollowStore { init(directory: URL); var people: [Person]; func follow(_ p: Person); func unfollow(_ key: PersonKey); func importOPML(_ text: String) -> ImportResult; func markVisited(_ key: PersonKey, at: Date); func save() throws }`, persisted as `follows.json`
  - `struct ImportResult { let added: Int; let skippedDuplicates: Int; let skippedInvalid: Int }`
  - `enum FollowSpecExport { static func opml(_ people: [Person], title: String) -> String }`
- Import key: `htmlUrl`, else the feed URL's origin. Dedupe by key, then by feed URL. Name from the outline `text`.

- [ ] **Step 1: Failing tests:** `importBigListDedupes` (exact added/duplicate/invalid counts for the fixture, and it finishes in < 0.5 s); `importIsMerge` (importing twice adds 0); `persistsAcrossInstances`; `exportRoundTrips` (`OPML.parse(export)` gives the same names, sites and feeds, and every outline has `type="rss"`); `exportEscapesXML` (`&` and `"` in names).
- [ ] **Steps 2–5:** run/FAIL, implement, run/PASS, commit.

### Task 4: Feed cache and refresher

**Files:** `Sources/ReaderCore/FeedCache.swift`, `Sources/ReaderCore/Refresher.swift`, tests `RefresherTests.swift` (uses a stub `Fetching` copied from socialspec-core's test support)

**Interfaces:**
- Produces:
  - `struct CachedFeed: Codable { var url: URL; var etag: String?; var lastModified: String?; var fetchedAt: Date; var items: [CachedItem]; var lastError: String? }`
  - `struct CachedItem: Codable, Identifiable { id: String; title: String?; url: URL?; date: Date?; summary: String?; contentHTML: String? }`
  - `actor FeedCache { init(directory: URL); func get(_ url: URL) -> CachedFeed?; func put(_ f: CachedFeed) }`, one file per feed (SHA-256 of the URL)
  - `struct Refresher { init(fetcher: Fetching, cache: FeedCache, now: @Sendable () -> Date = Date.init); func refresh(_ feeds: [URL], force: Bool) async -> [URL: CachedFeed] }`, concurrency 6, staleness 30 min
  - `func latest(_ feeds: [URL: CachedFeed], people: [Person]) -> [LatestEntry]`, newest first; `struct LatestEntry: Identifiable { person: PersonKey; item: CachedItem }`

- [ ] **Step 1: Failing tests:** `sendsConditionalHeaders` (the second refresh sends `If-None-Match`, and a 304 keeps the items); `freshFeedNotRefetched` (< 30 min → no request unless `force`); `unreachableKeepsCacheAndRecordsError` (status 0 → old items kept, `lastError == "Couldn't reach dave.example"`); `concurrencyCappedAtSix` (the stub with delays records max in-flight ≤ 6); `latestSortsNewestFirstUndatedLast`.
- [ ] **Steps 2–5.**

### Task 5: Person loader

**Files:** `Sources/ReaderCore/PersonLoader.swift`, tests `PersonLoaderTests.swift`

**Interfaces:**
- Consumes: `Prober.probe`, `ParsedSite`, `AboutDocument`, `ContactCard`, `OPMLDocument`, `FrontMatter`, `Deadline`.
- Produces: `struct PersonProfile: Sendable { key: PersonKey; name: String; summary: String?; site: URL; files: SocialFiles; about: AboutDocument?; aboutBase: URL?; following: OPMLDocument?; contact: ContactCard?; feed: URL?; unreachable: Bool }`, and `struct PersonLoader { init(fetcher: Fetching); func load(_ key: PersonKey, site: URL, knownFeed: URL?) async -> PersonProfile }`, with a 25 s hard deadline that returns `unreachable: true` profile on timeout.
- Name order: about.md front matter `title`/`name`, else first `# heading`, else contact `FN`, else feed title, else host. A path-based key skips probing entirely: `files == []`, and only the feed is used.

- [ ] **Step 1: Failing tests:** `nameFromAboutFrontMatter`; `nameFallsBackToHost`; `pathBasedNeverProbesWellKnown` (the stub records no `/.well-known/` request); `deadlineReturnsUnreachable` (stub delay 30 s, deadline injected as 0.2 s → `unreachable`).
- [ ] **Steps 2–5.**

### Task 6: Reader pipeline and link routing

**Files:** `Sources/ReaderCore/ReaderPipeline.swift`, `Sources/ReaderCore/LinkRouter.swift`, tests `ReaderPipelineTests.swift`, `LinkRouterTests.swift`

**Interfaces:**
- Produces:
  - `protocol ArticleExtracting: Sendable { func extract(html: String, url: URL) async -> ExtractedArticle? }`; `struct ExtractedArticle { title: String?; byline: String?; html: String }`
  - `enum PageSource { case markdown, reader, feedContent, safari }`
  - `struct ReadingPage { source: PageSource; url: URL; title: String?; byline: String?; date: Date?; image: URL?; bodyHTML: String /* sanitized */; prev: URL?; next: URL?; person: PersonKey? }`
  - `struct ReaderPipeline { init(fetcher: Fetching, extractor: ArticleExtracting, sanitizer: Sanitizer); func read(_ url: URL, feedItem: CachedItem?, person: PersonKey?) async -> ReadingPage }`
  - `enum Route: Equatable { case person(PersonKey), read(URL), safari(URL), external(URL) }`; `struct LinkRouter { init(known: Set<PersonKey>); func route(_ url: URL) -> Route }`
- Order (spec "Reading a post"): GET with `Accept: text/markdown, text/html;q=0.9` → markdown if the content-type is `text/markdown`/`text/x-markdown` and the body doesn't sniff as HTML → else HTML with `<link rel="alternate" type="text/markdown">` → fetch that → else extractor → else `feedItem.contentHTML` → else `.safari`. A non-HTML content-type (pdf, image, octet-stream) → `.safari` immediately. Front matter `title/author/pubDate/image/urlPrev/urlNext` fill the page.
- Router: `mailto`/`tel` → `.external`; other non-http(s) → dropped (returns `.external` only for those two); a URL whose `PersonKey` is in `known` and whose path is empty or `/` → `.person`; other http(s) → `.read`.

- [ ] **Step 1: Failing tests:** `markdownWhenServed` (+ the prev/next and title from front matter); `markdownLabelledButHTMLIsSniffed` (Review Focus 1); `alternateLinkFollowed`; `readerWhenNoMarkdown` (stub extractor); `feedContentWhenExtractorFails`; `pdfGoesToSafari` (Review Focus 4); `routerPersonRoot`, `routerPostOnKnownSiteReads`, `routerMailtoExternal`, `routerJavascriptDropped`.
- [ ] **Steps 2–5.**

### Task 7: Markdown rendering and sanitizing

**Files:** `Sources/ReaderCore/Sanitizer.swift`, `Sources/ReaderCore/MarkdownHTML.swift`, tests `SanitizerTests.swift`

**Interfaces:**
- Produces: `struct Sanitizer { func clean(html: String, base: URL) -> SanitizedHTML; func markdown(_ md: String, base: URL) -> SanitizedHTML }`; `struct SanitizedHTML { html: String; images: [URL] /* ≤ 12, absolute, http(s) */ }`.
- Markdown → HTML with swift-markdown's `HTMLFormatter`, then the same `clean`. Allow-list (SwiftSoup `Safelist`): `a[href] p br hr h1-h6 ul ol li blockquote pre code em strong b i del sup sub figure figcaption img[src alt] table thead tbody tr th td`; href protocols http https mailto tel; img src http https. Relative URLs are resolved against `base`. Kept `img src` are rewritten to `socialreader-img:<percent-encoded absolute URL>`; images past the 12th are removed.

- [ ] **Step 1: Failing tests:** `stripsScriptStyleIframeAndHandlers` (`<img onerror>`, `<a href="javascript:">`, `style=` removed); `resolvesRelativeLinksAgainstBase` (Review Focus 5, using a redirect-final base); `imagesRewrittenAndCapped` (15 images → 12, scheme `socialreader-img`); `markdownRawHTMLStripped`; `markdownTableRendered`.
- [ ] **Steps 2–5.**

### Task 8: Themes and the page template

**Files:** `Sources/ReaderCore/Theme.swift`, `Sources/ReaderCore/ThemeStore.swift`, `Sources/ReaderCore/PageTemplate.swift`, `Sources/ReaderCore/Resources/themes/{paper,quiet,mono,book}.css`, `Sources/ReaderCore/Resources/base.css`, `docs/themes.md`, tests `ThemeTests.swift`, `PageTemplateTests.swift`

**Interfaces:**
- Produces:
  - `struct Theme: Codable, Identifiable { id: String; name: String; css: String; bundled: Bool; source: URL? }`
  - `enum ThemeValidator { static func validate(_ css: String) -> Result<String, ThemeError> }`; `enum ThemeError: Error { tooLarge, importNotAllowed, remoteURLNotAllowed }`
  - `@MainActor @Observable final class ThemeStore { init(directory: URL); var themes: [Theme]; var current: Theme; var fontScale: Double /* 0.8–1.6 */; func add(from url: URL, using: Fetching) async throws -> Theme; func remove(_ id: String) }`
  - `enum PageTemplate { static func document(theme: Theme, fontScale: Double, body: String, title: String) -> String; static func reading(_ p: ReadingPage) -> String; static func person(_ p: PersonProfile, posts: [CachedItem], following: Set<PersonKey>) -> String }`
- The contract (in `docs/themes.md`): custom properties `--bg --fg --muted --accent --rule --font-body --font-heading --font-mono --measure --leading`; classes `.page .page-header .byline .footer-source .person-header .files .file.on .file.off .section .post-row .follow-row`. Each bundled theme has light and dark through `prefers-color-scheme`. The four are Paper (serif newsprint), Quiet (sans reader), Mono, and Book (wide-leading serif). `base.css` holds layout only, and the theme loads after it.
- The template emits no `<script>`. The footer line per `PageSource` reads: "Markdown from the site" / "Reader view of a web page" / "From the feed". Person page follow rows are links `socialreader-action:follow?key=<raw>`, intercepted by the web view.

- [ ] **Step 1: Failing tests:** `rejectsImport`, `rejectsRemoteURL`, `allowsDataURL`, `rejectsOver100KB`; `bundledThemesAllValidate`; `documentHasNoScript`; `readingFooterNamesSource`; `personPageMarksMissingFiles` (`.file.off` for absent files); `personPageOmitsAbsentSections`.
- [ ] **Steps 2–5.**

### Task 9: Reading web view and Readability (app target)

**Files:** `SocialReader/Web/ReadingWebView.swift`, `SocialReader/Web/ImageSchemeHandler.swift`, `SocialReader/Web/ReadabilityExtractor.swift`, `SocialReader/Resources/Readability.js`, `SocialReader/Resources/Readability-readerable.js`, `SocialReader/Resources/LICENSE-Readability.txt`, tests `SocialReaderTests/ReadabilityExtractorTests.swift`, `SocialReaderTests/WebViewConfigTests.swift`

**Interfaces:**
- Consumes: `ArticleExtracting`, `Route`, `LinkRouter`, `PageTemplate`.
- Produces: `struct ReadingWebView: UIViewRepresentable { let html: String; let baseURL: URL?; let allowedImages: Set<URL>; let onRoute: (Route) -> Void; let onAction: (URL) -> Void }`; `final class ReadabilityExtractor: ArticleExtracting`, `@MainActor`-isolated inside, one hidden `WKWebView` per call, non-persistent data store, a block-all content rule list, `isProbablyReaderable` first, and text under 400 characters counts as nil.
- Display config: `defaultWebpagePreferences.allowsContentJavaScript = false`; the content rule list `[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]`; `ImageSchemeHandler` serves only `allowedImages` through the capped fetcher, decoded ≤ 1600 px; link taps → `.cancel` plus `onRoute(router.route(url))`; `socialreader-action:` → `onAction`.

- [ ] **Step 1: Failing tests** (simulator): `extractsArticleFromFixture` (a news-article HTML fixture → title, and html contains its first paragraph); `returnsNilForHomepageFixture`; `extractorMakesNoNetworkRequests` (fixture with a remote `<img>` and `<script src>`; a `URLProtocol` stub sees no request); `displayConfigHasJavaScriptOff`; `imageHandlerRefusesUnlistedURL`.
- [ ] **Step 2:** `factory build ios`, then run the tests through `xcodebuild test -scheme SocialReader -destination 'platform=iOS Simulator,name=iPhone 17'`. Expected: FAIL.
- [ ] **Steps 3–5.**

### Task 10: Starter list

**Files:** `Sources/make-starters/main.swift`, `SocialReader/Resources/starters.json`, `docs/starters.md`

**Interfaces:**
- Produces: `starters.json`, `[{ "name": String, "site": URL, "feed": URL? }]`, and `ReaderCore.Starters.load(from: URL) -> [Person]`.
- `swift run make-starters https://mike.puddingtime.org/.well-known/following.opml > SocialReader/Resources/starters.json` probes each entry with `Prober` and keeps those with all three files. The test `startersDecode` decodes a sample.

- [ ] **Steps:** test, FAIL, implement, run the tool for real, commit the JSON. `docs/starters.md` lists the sites for Mike to approve before TestFlight.

### Task 11: App shell, onboarding and People

**Files:** `SocialReader/SocialReaderApp.swift`, `SocialReader/AppModel.swift`, `SocialReader/Views/OnboardingView.swift`, `SocialReader/Views/PeopleView.swift`, `SocialReader/Views/PersonRow.swift`

**Interfaces:**
- Consumes: `FollowStore`, `Refresher`, `PersonLoader`, `Starters`.
- Produces: `@MainActor @Observable final class AppModel { follows: FollowStore; themes: ThemeStore; refresher: Refresher; loader: PersonLoader; pipeline: ReaderPipeline; func start(from site: URL) async; func startWithStarters(); func refreshAll(force: Bool) async; func probeUnprobed() async }`. A `TabView` with People, Latest and Settings.
- Onboarding copy: title "Who do you read?"; field label "Your site, or someone's whose reading you trust"; button "Start"; secondary "Just look around". It probes per spec "Starting out". People rows: name, summary, newest-post date, a dot if `newestPost > lastVisited`. Sorted by `newestPost` descending, with people with no profile under the "No SocialSpec profile yet" header.

- [ ] **Step 1:** A unit test on `AppModel` with stubs: `startFromSiteWithFollowingImportsIt`, `startFromSiteWithoutFollowingFollowsThatPerson`, `peopleOrderingAndNoProfileSection` (a pure function `AppModel.sections(_ people:) -> [(title: String?, people: [Person])]`).
- [ ] **Steps 2–4:** FAIL → implement → PASS. **Step 5:** `factory build ios --run`, take a screenshot of onboarding and People with Mike's following list, and commit.

### Task 12: Person page

**Files:** `SocialReader/Views/PersonView.swift`

- Consumes: `PersonLoader`, `PageTemplate.person`, `ReadingWebView`, `FollowStore`.
- Behavior: loads `PersonProfile` and their cached feed; renders the template; `socialreader-action:follow` follows or unfollows and re-renders; tapping a following entry routes to `PersonView` for that key, whether or not you follow them; "Add to Contacts" is a native toolbar button when there's a contact card (`CNContactViewController` from the vCard); marks the person visited.
- [ ] **Steps:** a test that `PersonView.Model.actions(for:)` parses `socialreader-action:follow?key=…`; build, run, screenshot a real SocialSpec person, commit.

### Task 13: Reading page and Safari fallback

**Files:** `SocialReader/Views/ReadingView.swift`, `SocialReader/Views/SafariView.swift`

- Behavior: `pipeline.read` with a loading state that has a 25 s deadline; `.safari` presents `SFSafariViewController` with `entersReaderIfAvailable = true`; the toolbar has prev/next when present, "Open in Safari" always, and the theme sheet button; routing per `LinkRouter`.
- [ ] **Steps:** build, run against a Markdown-serving post, a plain-web article and a home page, screenshot each, commit.

### Task 14: Latest

**Files:** `SocialReader/Views/LatestView.swift`

- Behavior: `latest(...)` list, pull to refresh (`refreshAll(force: true)`), refresh on appear when stale, "Couldn't reach x" rows for feeds with `lastError`, tap opens `ReadingView` with `feedItem`.
- [ ] **Steps:** build, run, screenshot, commit.

### Task 15: Settings, themes, export, Publish your own, Check my site

**Files:** `SocialReader/Views/SettingsView.swift`, `SocialReader/Views/ThemeSheet.swift`, `SocialReader/Views/PublishYourOwnView.swift`, `SocialReader/Views/CheckMySiteView.swift`

- ThemeSheet: theme list with live preview, font-size slider bound to `fontScale`, "Add theme from URL" showing `ThemeError` messages in plain words. Settings also has: "Your following list" (count, Export → share sheet with `following.opml` file and the line "Publish it at /.well-known/following.opml"), "Import a following list" (URL), "Publish your own" (the three files explained, link to socialspec.org), and "Check my site" (enter a site → `PersonView` for it plus a line on whether a sample post served Markdown).
- [ ] **Steps:** build, run, screenshot each, commit.

### Task 16: Privacy, README, icon, first release

**Files:** `PRIVACY.md`, `README.md`, `SocialReader/PrivacyInfo.xcprivacy`, icon mockups at `~/code/mockups/socialreader-icon.html`

- [ ] **Step 1:** `PRIVACY.md` (requests go only to sites you read and to image hosts they name; everything is stored on the device; no analytics) and `PrivacyInfo.xcprivacy` (no tracking, no collected data; `NSPrivacyAccessedAPICategoryFileTimestamp` if used).
- [ ] **Step 2:** Three icon variants built on the SocialSpec mark, at the mockups URL, for Mike to pick from.
- [ ] **Step 3:** `factory doctor` is clean; `factory release ios` (ad hoc). Expected: an install page at `https://dist.puddingtime.net/socialreader/ios/install.html`.
- [ ] **Step 4:** Create a public GitHub repo, `gh repo create pdxmph/socialreader --public --source . --push`, after checking that no secrets or account ids are committed.
- [ ] **Step 5:** Update the corpus: `products/socialspec/README.md` (SocialReader exists, links), a new idea file `products/socialspec/ideas/socialreader-…md` in state `active`, and a pointer on Ref №788 via `journal_note`.
