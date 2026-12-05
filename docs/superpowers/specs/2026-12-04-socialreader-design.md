# SocialReader: a people-first, themeable reading app for iPhone — design

Name **SocialReader** (Mike, 2026-12-04), slug `socialreader`, bundle id `com.mph.SocialReader`. Not "BonBon": that is Dave Winer's product, and this app must not look like his. Repo: `/Volumes/owc/code/bonbon` (folder name is Mike's; the app name is separate).

Background: Ref №788 "BonBon and the Markdown web: what you could build on it"; corpus `products/socialspec/README.md`, the SocialSpec Explorer idea (`products/socialspec/ideas/socialspec-explorer-a-river-reader-seeded.md`) and the SocialSpec Inspector design (`products/socialspec/socialspec-inspector-design.md`, corpus:01M8DDMVS0CF0C7BX49ZV2ASAV).

## Intent and why

Mike wants to help SocialSpec (socialspec.org) spread. SocialSpec is three small files a personal site publishes under `/.well-known/`: `about.md` (who I am), `following.opml` (whom I read) and `contact.vcf` (how to reach me).

This app makes those files the way you move around the independent web: a simple, clean, themeable iPhone browser in the spirit of BonBon (a reader for plain documents, with appearance set by the reader rather than the site). You browse **people**: each person's page is built from their SocialSpec files and recent posts, their following list links to more people, and posts open as clean, themed reading pages. Someone who uses it should come away wanting their own site to show up well in it, and knowing the three files to publish.

Mike's words: "helping socialspec spread, mostly, with a simple, clean, themeable ios browser." He picked the people-first shape (B) over a pure Markdown browser with a SocialSpec layer (A), because SocialSpec sites far outnumber sites that serve Markdown.

## Goals

- An iPhone app (iPad comes free from the same layout) whose home is a list of people, each with a person page: name and summary from `about.md`, recent posts from their feed, whom they follow, how to reach them.
- Following a person's following list to other people, and following them yourself, with no account.
- Posts open as reading pages in the current theme: Markdown when the site serves it, otherwise a reader view of the HTML, otherwise the feed's own content.
- Themes: a few bundled, all as CSS files; add one from a URL. One theme styles everything the app shows.
- A "Latest" view: everyone you follow, newest posts first.
- Your own following list can be exported as a FollowSpec `following.opml`, with "Publish your own" explaining all three files. This is the main way it spreads SocialSpec.
- Anyone can install it: public TestFlight first, App Store later.

## Non-goals (v1)

- A Mac app. Use SwiftUI and keep the platform code thin so one can follow, but don't build or ship it.
- A general web browser. Plain-web links get a themed reader view or a Safari view (see "Leaving the SocialSpec and Markdown web"); there's no tabs, history or address bar.
- Reading BonBon's site extras (`toc.opml`, `bonbon.json`, calendar, site search). Front matter `urlPrev`/`urlNext` arrows are in; the rest is later.
- Writing back: comments, likes, posting.
- Sync between devices, read/unread tracking beyond "new since last visit", notifications.
- Tying in to SocialSpec Inspector. Later, Inspector could get an "Open in SocialReader" button.
- A share extension. Later, "open this site as a person" from Safari would be cheap.

## Anti-goals (a failure even if it works)

- Collecting anything about the user: no accounts, analytics, crash-reporting service or server of ours. Same promise as Inspector.
- Sites' styles or scripts reaching the page. A site never controls how it looks here; the reader's theme does.
- Untrusted content (Markdown, HTML, feeds, OPML, vCards, theme CSS from a URL) being able to run script, phone home, or hang or crash the app.
- A newcomer with no site and no `following.opml` landing on an empty app with nothing to do.
- Anything specific to Mike or puddingtime baked into what the shipped app shows, beyond the publisher identity, and the starting suggestions if they're configurable.

## Constraints

- Built and shipped with the factory (`~/code/factory`): `factory new`, `project.yml`, `factory.yml`, `factory testflight`. No release scripts in the repo. iOS 26 minimum. Bundle prefix `com.mph`, published under Mike's name, privacy page and install page on dist.puddingtime.net, as Inspector does.
- **The engine is shared, in its own repo** (Mike, 2026-12-04). `SocialSpecCore` moves out of Inspector into a new public repo, `pdxmph/socialspec-core` (MIT, with its history and tests), tagged with versions. SocialReader depends on it by version. Inspector keeps its in-repo copy until it's moved over separately; this project doesn't change the Inspector repo. Extensions SocialReader needs, added in the core with tests: request headers on a fetch (`Accept`, `If-None-Match`, `If-Modified-Since`), response headers and 304s on the result, a User-Agent set by each app instead of Inspector's, and feed items with full HTML content and a stable id (guid, else link). What the core already gives: `URLSessionFetcher` (timeouts, byte caps), `Prober.probe` (well-known files plus feed discovery with HTML sniffing), `ParsedSite` / `AboutDocument` / `OPMLDocument` / `ContactCard`, `FeedParser`, `FrontMatter`, `Deadline`.
- iOS has no cross-site fetch limits for native code, so there is no server.
- Every fetch is capped (Inspector's limits are the default: 10 s, 2 MB per file, 15 feed items) and every load has a hard deadline.
- Public GitHub repo, MIT (my call), so anyone can see what it fetches.

## Approaches considered

- **A. A new native app on `SocialSpecCore`, with every page drawn in a web view and styled by CSS themes (picked).** Person pages, Markdown posts and reader views all go through one HTML template, so one theme file styles all of them. Themes as CSS match BonBon's model and can be shared. Cost: scrolling and text selection are a little less native than SwiftUI text.
- **B. Grow Inspector into the browser.** Gets its share sheet and TestFlight listing free, but muddies Inspector's simple pitch ("share a profile, see what their site says") and its name.
- **C. Native SwiftUI rendering with MarkdownUI, as Inspector does.** Most native, but themes become two systems (Markdown styling plus something else for HTML reader views), against "simple, clean, themeable".
- Wrapping SocialSpec Explorer (the web app) was dropped: it needs a server to get around browser cross-site limits, and it would feel less native.

Mike picked A on 2026-12-04.

## How it works

### Starting out

First launch asks for one thing: **"Your site, or someone's whose reading you trust."** Given a site, the app probes it.

- If it has a `following.opml`, those entries become your starting list. Each entry is probed in the background, and the people with SocialSpec files appear first.
- If it has no following list but is a SocialSpec person, you follow them, and their page is the first thing you see.
- A **"Just look around"** button starts from a small built-in list of starting points: the sites in mike.puddingtime.org's `following.opml` that publish all three SocialSpec files, checked at build time (Mike, 2026-12-04: "use following for now"). The list ships as a data file, not code, so it can be replaced later, for example from socialspec.org or a directory. Mike approves the list before TestFlight.

Your following list is yours from then on, stored on the device. You can re-import from a URL at any time, as a merge.

### What counts as one person (my call)

A person is keyed by their **site**: the following entry's `htmlUrl` (else the feed's `<link>`), normalized to scheme-less host plus path, with no trailing slash and no `www.`. On a whole-host site (`dave.example`, `x.substack.com`, `x.micro.blog`) the key is the host, and the SocialSpec probe runs against that origin. On a path-based shared host (`medium.com/@x`), the origin's `/.well-known/` files aren't this person's, so the app doesn't probe there. The person is listed as having no SocialSpec profile, and only their feed is used. Feed URLs are a secondary key, used to dedupe merge-imports when two entries share a feed. The routing rule "link to a known person's site" matches on this key.

### People (home)

One row per person you follow: name (from `about.md`'s front matter or heading, else the feed title, else the host), their summary line, the date of their newest post, and a dot if it's newer than your last visit. Sorted by newest post (my call). People whose sites have no SocialSpec files stay in the list but sit under a "No SocialSpec profile yet" heading at the bottom. This is honest, and it nudges.

### Person page

Built as one themed page:

- Header: name, summary, site link, and which of the three files they publish (shown as three small marks, filled or empty).
- **About**: their `about.md`, rendered.
- **Posts**: their recent feed items. Tap one to open the reading page.
- **Follows**: their `following.opml`, grouped by its folders. Each entry opens that person's page; you don't have to follow them first. A Follow button sits on each, and "already following" is shown.
- **Contact**: their `contact.vcf` as readable lines, with Add to Contacts (system sheet).

Sections the person doesn't publish are left out. A small "They could add about.md…" hint for missing files is my call; the builder can drop it if it reads as nagging.

### Reading a post

For a post URL, in order:

1. Ask for Markdown: `GET` with `Accept: text/markdown, text/html;q=0.9` (BonBon's convention). If the answer is `text/markdown`, render it. Front matter `title`, `author`, `pubDate` and `image` fill the page header. `urlPrev` and `urlNext` become previous/next arrows.
2. If it's HTML with `<link rel="alternate" type="text/markdown">`, fetch that and use it as in step 1.
3. Otherwise extract the article from the HTML with Mozilla Readability and render that.
4. If that fails, show the feed item's own content, with a "Read on the site" link.

A small mark in the reading page's footer says which of these it is ("Markdown from the site" / "Reader view"). This quietly rewards sites that serve Markdown. ### Leaving the SocialSpec and Markdown web

How a link opens depends on where it points:

- **A known person's site:** their person page.
- **A post from someone you follow:** a reading page.
- **Anything else (the plain web):** our own reading page, in the current theme. The pipeline is the same as for posts: Markdown if the site serves it, otherwise Readability. So an article from a site that isn't SocialSpec still looks like the rest of the app. The footer says "Reader view of a web page", with "Open in Safari".
- **When Readability finds no article (a home page, a shop, an app-like page):** open it in a Safari view (`SFSafariViewController`) with `entersReaderIfAvailable` on. Safari shows its own Reader if it can; otherwise it shows the real page. The app can't style Safari's Reader or read what it extracts; it's Safari's, with Safari's own appearance controls. That's acceptable for a fallback.
- **Every reading page has "Open in Safari"** for when the reader view gets it wrong.

(Decided 2026-12-04 after Mike asked whether iOS's reading mode could be the default. It can only be used through the Safari view, which can't take our theme, so it's the fallback rather than the default.)

### Latest

Every followed person's recent posts merged, newest first, with person name, title, date and a short excerpt. Pull to refresh. Feeds refresh on open when older than 30 minutes (my call), with a polite User-Agent naming the app, and conditional GET (ETag / Last-Modified).

### Themes

- A theme is one CSS file written against a small, documented set of HTML classes and CSS custom properties that the app's template uses (`--bg`, `--fg`, `--accent`, `--font-body`, `--measure` and so on, plus element styles). The contract is written up in the repo (`docs/themes.md`), so anyone can write one.
- Bundled: four or five themes of our own, in the BonBon spirit (a newsprint serif, a quiet sans reader, a mono, a book), each with light and dark via `prefers-color-scheme`. Don't copy BonBon's CSS files; their license wasn't checked.
- Add a theme by URL. The CSS is fetched once and stored. It may not load anything: no remote `url()`, no `@import`. Fonts come only from a data URI or the bundled set. Enforce this, not just document it (see Safety).
- A font-size control and the theme picker sit in one small sheet, reachable from every page.

### Safety (untrusted content everywhere)

- One HTML template. Everything rendered into it has been sanitized first: Markdown goes to HTML through a CommonMark renderer with raw HTML stripped or allow-listed; Readability output and feed HTML go through the same allow-list (no script, style, iframe, form, object, event attributes or inline styles).
- The display web view runs with JavaScript off and a content rule list that blocks every load except images from the page's own allowed list and the app's own resources. If Readability needs JavaScript, it runs in a separate, non-displayed, non-persistent web view with all network loads blocked, and only its text output crosses over.
- Links open only http(s), mailto and tel.
- Images: capped in count and size, as Inspector does. `PRIVACY.md` says images load from whatever hosts a page names.

### Your following list and "Publish your own"

- Settings → **Your following list**: export as `following.opml` (FollowSpec shape: OPML 2.0, `outline type="rss" text xmlUrl htmlUrl`) through the share sheet, with a line saying where it goes (`/.well-known/following.opml`).
- **Publish your own**: one screen explaining the three files, what each does in this app (with your page shown as it would look), and a link to socialspec.org. Also reachable from the empty-file hints and the starting screen.
- **Check my site**: enter your site and see your own person page exactly as others will. This is the "works with SocialReader" check, and it notes whether your posts serve Markdown.

### Storage

On-device only: the following list, per-person "last visited", per-feed cache with ETag/Last-Modified, stored themes, and settings. SwiftData or plain files (builder's call). Nothing leaves the device except the fetches themselves.

## Distribution

- Public TestFlight through `factory testflight`. Mike makes the App Store Connect app record and the external Public group, as he did for Inspector. Ad hoc `factory release ios` for Mike's own devices along the way.
- `PrivacyInfo.xcprivacy` in the bundle; privacy policy is `PRIVACY.md` in the public repo.
- Icon: a variant of the SocialSpec mark, like Inspector's (the mark is SocialSpec's and outside the MIT license). Mockups for Mike to pick from. The name drops "SocialSpec", so the app's first screen and its App Store text carry the word instead.

## Left to the builder

- Markdown renderer (swift-markdown / cmark-gfm or similar) and the HTML sanitizer, within the Safety rules.
- How Readability is run (bundled `Readability.js` in an isolated web view is the default assumption) and its license file.
- Navigation layout: a tab bar (People, Latest, Settings) is my suggestion. A `swiftui-pro` / `swiftui-ui-patterns` pass applies.
- Storage technology, refresh concurrency limits, and the exact theme CSS contract, as long as it's documented.
- Code layout: this app's own Swift package (`ReaderCore`: following-list store, negotiation and reader pipeline, sanitizer, theme handling) with unit tests on fixtures, on top of `SocialSpecCore`.

## Couldn't confirm

- How many SocialSpec sites serve `text/markdown` on request today. The reader pipeline doesn't depend on it.
- BonBon's bundled theme licenses (so we write our own).
- Whether socialspec.org publishes a list of SocialSpec sites usable as starting points. Ref №720 mentions sodir, a directory; I didn't check whether it has a machine-readable list.
