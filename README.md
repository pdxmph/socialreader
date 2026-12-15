# SocialReader

A people-first reader for the [SocialSpec](https://socialspec.org) web, for iPhone and iPad.

SocialSpec is three small files a personal site publishes under `/.well-known/`: `about.md` (who I am),
`following.opml` (whom I read) and `contact.vcf` (how to reach me). SocialReader uses them as the way around
the independent web. You browse people, not feeds.

## What it does

- **People.** Add a site and get a page built from its SocialSpec files and recent posts: who they are, whom they
  follow, how to reach them. Their following list links on to more people.
- **Latest.** The recent posts of everyone you follow, merged and newest first. Feeds refresh when they are
  older than 30 minutes, with conditional requests.
- **Reading pages.** Posts and plain web pages open as clean pages in your theme. If a site serves Markdown, the
  app uses that; otherwise it extracts the article. A footer says which it was and offers Open in Safari.
- **Themes.** Four bundled, each with light and dark, plus your own from a URL. A font-size control sits beside
  the theme picker.
- **Your following list.** Export it as `following.opml`, ready for `/.well-known/following.opml`. Publish your own
  explains the three files, and Check my site shows your page as others will see it.

## How it treats untrusted pages

Everything it shows came from someone else's server, so the display is locked down:

- Markdown, feed HTML and extracted articles all go through one sanitizer; no script, style, iframe, form,
  object, event attribute or inline style survives.
- The page view runs with JavaScript off and a content rule list that blocks every http(s) subresource. Images
  arrive only through the app's own scheme handler: at most 12 per page, each up to 2 MB and 1600 px.
- Article extraction runs in a separate hidden web view with the network blocked; only its text comes back.
- Fetches time out after 10 seconds and stop at 2 MB; every screen load has a 25-second deadline.
- Links open only as http(s), mailto and tel.

Nothing leaves the device except those fetches and, on ad hoc test builds only (not TestFlight or the App Store),
a check with dist.puddingtime.net for a newer build. See [PRIVACY.md](PRIVACY.md).

## Themes

A theme is one CSS file written against a small set of custom properties and classes. It can't load anything:
no `@import`, no remote `url()`, at most 100 KB, and the app enforces that when you add it. The contract and a
starter are in [docs/themes.md](docs/themes.md).

## Building

The app is built and released with the author's `factory` tooling; `project.yml` is an
[XcodeGen](https://github.com/yonaskolb/XcodeGen) spec and `factory.yml` is the manifest.

```
factory doctor           # check toolchain, signing and manifest
factory build ios --run  # build and launch in the simulator
swift test               # core tests
```

Releasing is in [docs/release.md](docs/release.md). It needs iOS 26 and a recent Xcode.

The app links the factory's `FactoryUpdates` package through `.factory` (`.factory/swift/FactoryUpdates` in
`project.yml`), a gitignored link to the factory checkout that every `factory` command makes before it runs
xcodegen. The package offers newer ad hoc builds. To build without the factory,
remove the `.adHocUpdates` modifier (and its `import FactoryUpdates`) from `SocialReader/SocialReaderApp.swift`,
and the `FactoryUpdates` package and dependency from `project.yml`.

## License

MIT. See [LICENSE](LICENSE).

Article extraction uses [Mozilla Readability](https://github.com/mozilla/readability), licensed under Apache-2.0
(see `SocialReader/Resources/LICENSE-Readability.txt`).

The app icon builds on the SocialSpec mark from [socialspec.org](https://socialspec.org) (sources in `design/`).
The mark belongs to SocialSpec and isn't covered by the MIT license.
