# SocialReader

Read the people of the independent web. An iOS and iPadOS app (iOS 26 and later); there is no Mac target.

## Layout

- `factory.yml` — the factory's manifest: slug, scheme, bundle id, icon.
- `project.yml` — the XcodeGen spec. The `.xcodeproj` and the target's `Info.plist` are generated from it (`xcodegen generate`, which every `factory build` and `factory release` runs first): change settings here, never in Xcode.
- `Package.swift`, `Sources/ReaderCore/`, `Tests/ReaderCoreTests/` — the app's logic as a Swift package, tested with `swift test`.
- `SocialReader/` — the iOS app target: the `@main` App, views, the display web view and `Assets.xcassets` (the app icon).
- `SocialReaderTests/` — app-target tests, run with `xcodebuild test` on an iPhone simulator.
- `docs/release.md` — how a release goes, and what to do when it doesn't.
- `build/` — factory output (archives, staged install pages); ignored.

## Commands

- `factory doctor` — toolchain, team and this app's release readiness; one fix per failing line.
- `factory build ios --run` — build and run in the simulator.
- `factory release ios [--skip-upload]` — build, sign and publish to dist; `--skip-upload` stages only.
- `factory testflight` — upload a build to TestFlight.
- `swift test` — the ReaderCore tests.

## Rules

- SF Symbols only for icons in the UI; no emoji anywhere in the UI or the code.
- Never print secrets: keys, passwords or tokens, in output, logs or commits.
- Never add release scripts here — shipping is the factory's. A release problem is fixed in `../factory`.
- `project.yml` is the source of truth for build settings and Info.plist keys.

## Shipping

Build, run and release through `factory` (`../factory`); see the `apple-factory` skill for the commands and the papercut ledger.
Releases are routine: after a feature lands, run `factory release ios` (it bumps the build number; add `--version X.Y.Z` for a new version) without asking.
Release notes come from `feat:` / `fix:` commit subjects since the last release, so write those for the person using the app; for more, write `RELEASE_NOTES.md` before releasing.
