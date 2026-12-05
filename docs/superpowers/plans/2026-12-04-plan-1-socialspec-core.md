# Plan 1/2: socialspec-core — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move `SocialSpecCore` out of SocialSpec Inspector into its own public repo, `pdxmph/socialspec-core`, and add what SocialReader needs: request headers, response headers, a User-Agent set by each app, and full feed content with stable ids.

**Architecture:** A Swift package extracted from `~/code/socialspec-inspector` with its history (`git filter-repo`), then extended in place, with tests. Tagged `0.1.0` for SocialReader to depend on. The Inspector repo is not touched.

**Tech Stack:** Swift 6.2 package, Swift Testing / XCTest as the existing tests use, iOS 26 / macOS 26.

**Spec:** `/Volumes/owc/code/bonbon/docs/superpowers/specs/2026-12-04-socialreader-design.md` (section "Constraints", the shared-engine bullet).

## Global Constraints

- Repo: `~/code/socialspec-core`, public at `https://github.com/pdxmph/socialspec-core`, MIT (carry Inspector's LICENSE).
- Platforms `.iOS(.v26), .macOS(.v26)`; swift-tools-version 6.2; product and module name stay `SocialSpecCore`.
- Don't modify `~/code/socialspec-inspector`. Clone it; never push to it.
- Keep every existing test passing; existing public API keeps working, except `FeedItem.id`, which changes from `UUID` to `String`.
- Defaults stay: 10 s timeout, 2 MB cap.

## Review Focus

1. A server answering `304 Not Modified`: the result has `status == 304`, an empty body, and doesn't count as a failure (test in Task 2).
2. A feed whose items have no guid, id or link: ids still stable across two parses of the same text (test in Task 3).
3. An Atom `<content type="html">` that's entity-escaped vs. `type="xhtml"` inline: both come back as HTML strings (test in Task 3).
4. A User-Agent passed to `URLSessionFetcher` really reaches the request, overriding the session default (test in Task 2, via `URLProtocol` stub).
5. JSON Feed with only `content_text`: `contentHTML` is the text HTML-escaped, with paragraphs on blank lines (test in Task 3).

---

### Task 1: Extract the repo with history and publish it

**Files:**
- Create: `~/code/socialspec-core/` (from filter-repo), `README.md`
- Keep: `Package.swift`, `Sources/SocialSpecCore/**`, `Tests/SocialSpecCoreTests/**`, `LICENSE`

- [ ] **Step 1:** `git clone ~/code/socialspec-inspector ~/code/socialspec-core && cd ~/code/socialspec-core && git filter-repo --path Package.swift --path Sources/SocialSpecCore --path Tests/SocialSpecCoreTests --path LICENSE --force`
- [ ] **Step 2:** Run `swift test`. Expected: all tests pass, 104 or more.
- [ ] **Step 3:** Write `README.md` covering: what SocialSpec is (link socialspec.org), what the package does (probe a site for the three well-known files and a feed, parse them, capped fetching), the apps that use it (SocialSpec Inspector, SocialReader), and "extracted from pdxmph/socialspec-inspector at 2dec9f9".
- [ ] **Step 4:** Commit, then `gh repo create pdxmph/socialspec-core --public --source . --push --description "Swift package for SocialSpec: probe and parse about.md, following.opml, contact.vcf and feeds"`.

### Task 2: Fetching gets request headers, response headers and a per-app User-Agent

**Files:**
- Modify: `Sources/SocialSpecCore/Fetching.swift`, `Sources/SocialSpecCore/SocialSpecCore.swift`
- Modify: `Tests/SocialSpecCoreTests/Support/StubFetcher.swift`
- Test: `Tests/SocialSpecCoreTests/FetchingTests.swift`

**Interfaces:**
- Produces:
  - `protocol Fetching { func get(_ url: URL, headers: [String: String]) async -> FetchResult }`, plus `extension Fetching { func get(_ url: URL) async -> FetchResult }`, which calls it with `[:]`.
  - `FetchResult.headers: [String: String]`, with lower-cased keys. `init(status:body:finalURL:contentType:headers: [String: String] = [:])`.
  - `FetchResult.isNotModified: Bool` (`status == 304`).
  - `URLSessionFetcher.init(timeout: TimeInterval = 10, maxBytes: Int = 2_000_000, userAgent: String = SocialSpecCore.userAgent, session: URLSession = .defaultSession)`.
  - `SocialSpecCore.userAgent` defaults to `"<CFBundleName or SocialSpecCore>/<CFBundleShortVersionString or dev> (+https://socialspec.org)"`.

- [ ] **Step 1: Write failing tests** in `FetchingTests.swift`, using a `URLProtocol` subclass registered on an ephemeral session config:
  - `sendsCustomHeaders`: `get(url, headers: ["Accept": "text/markdown"])` → the recorded request has `Accept == "text/markdown"`.
  - `userAgentOverridesSessionDefault`: a fetcher built with `userAgent: "SocialReader/1.0 (+https://socialspec.org)"` → the recorded `User-Agent` equals it.
  - `returnsLowercasedHeaders`: response header `ETag: "abc"` → `result.headers["etag"] == "\"abc\""`.
  - `notModifiedIsNotFailure`: a 304 with empty body → `status == 304`, `isNotModified`, `body?.isEmpty ?? true`.
- [ ] **Step 2:** `swift test --filter FetchingTests`. Expected: compile failure / FAIL.
- [ ] **Step 3:** Implement. Remove `User-Agent` from `defaultSession.httpAdditionalHeaders`, and set it per request from `self.userAgent`; then apply `headers`, which win over the UA except `User-Agent`. Collect `allHeaderFields` into lower-cased keys. Update `StubFetcher` to the new requirement, recording headers in `requestedHeaders: [URL: [String: String]]`.
- [ ] **Step 4:** `swift test`. Expected: all pass.
- [ ] **Step 5:** Commit `"Fetching: request headers, response headers, per-app User-Agent"`.

### Task 3: Feed items carry full HTML content and a stable id

**Files:**
- Modify: `Sources/SocialSpecCore/Feed.swift`
- Test: `Tests/SocialSpecCoreTests/FeedTests.swift` (reuses fixtures `rss.xml`, `atom.xml`, `feed.json`; add `atom-xhtml.xml`, `rss-noguid.xml`, `feed-text-only.json`)

**Interfaces:**
- Produces: `FeedItem.id: String` (stable), `FeedItem.contentHTML: String?` (the full item HTML: RSS `content:encoded` else `description`; Atom `content` else `summary`; JSON `content_html`, else `content_text` escaped, with blank lines becoming `<p>`). `summary` stays as it is (plain, ≤ 280).
- id rule: RSS `guid` / Atom `id` / JSON `id`, trimmed; else the item's absolute URL; else `"sha256:" + hex(sha256(title + "\n" + dateString))`, using CryptoKit.

- [ ] **Step 1: Write failing tests:**
  - `rssContentEncodedWins`: an `rss.xml` item with both fields → `contentHTML` contains the `content:encoded` markup.
  - `atomXhtmlContent`: `atom-xhtml.xml` → `contentHTML` contains `<p>` from the inline xhtml div.
  - `jsonTextOnlyBecomesParagraphs`: `"a & b\n\nc"` → `"<p>a &amp; b</p><p>c</p>"`.
  - `idsStableWithoutGuid`: parse `rss-noguid.xml` twice → same ids; items with links use the link.
  - `atomIdUsed`: the Atom `<id>` is the item id.
- [ ] **Step 2:** `swift test --filter FeedTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. Extend `Raw` with `id` and `contentHTML`; parse the Atom `id` element (entry-level only, not feed-level) and keep the RSS `guid`. For xhtml content, capture the inner XML of the `<div>`.
- [ ] **Step 4:** `swift test`. Expected: all pass.
- [ ] **Step 5:** Commit `"Feed: full content HTML and stable item ids"`.

### Task 4: Release 0.1.0

- [ ] **Step 1:** `swift test`. Expected: all pass. Add a `CHANGELOG.md` entry for 0.1.0 listing Tasks 2–3 and the `FeedItem.id` type change.
- [ ] **Step 2:** Commit, `git tag 0.1.0`, `git push --follow-tags`.
- [ ] **Step 3:** `gh release create 0.1.0 --notes-file CHANGELOG.md`. Expected: the release is visible at `https://github.com/pdxmph/socialspec-core/releases/tag/0.1.0`.
