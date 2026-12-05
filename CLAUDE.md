# SocialReader

Read the people of the independent web

## Layout

- `factory.yml` — the factory's manifest: slug, schemes, bundle ids, the Mac signing facts.
- `project.yml` — the XcodeGen spec. The `.xcodeproj` and each target's `Info.plist` and `.entitlements` are generated from it (`xcodegen generate`, which every `factory build` and `factory release` runs first): change settings here, never in Xcode.
- `SocialReader/` — the iOS app target: the `@main` App and `Assets.xcassets` (the app icon).
- `SocialReaderMac/` — the macOS app target, when `factory.yml` has `platforms.mac`: its `@main` App (with Sparkle's updater) and its own icon set.
- `Shared/` — code both targets compile (`ContentView.swift` to start).
- `docs/release.md` — how a release goes, and what to do when it doesn't.
- `build/` — factory output (archives, staged install pages); ignored.

## Commands

- `factory doctor` — toolchain, team and this app's release readiness; one fix per failing line.
- `factory build ios --run` — build and run in the simulator.
- `factory build mac` — build the Mac app (Mac apps only).
- `factory release all [--skip-upload]` — build, sign and publish every platform to dist; `--skip-upload` stages only.
- `factory profiles --check` — are the Mac Developer ID profiles present and current (Mac apps only).
- `swift test` — once the app has a `Package.swift` with its logic in a package.

## Rules

- SF Symbols only for icons in the UI; no emoji anywhere in the UI or the code.
- Never print secrets: keys, passwords, tokens or the Sparkle private key, in output, logs or commits.
- Never add release scripts here — shipping is the factory's. A release problem is fixed in `~/code/factory`.
- `project.yml` is the source of truth for build settings, Info.plist keys and entitlements.

## Shipping

Build, run and release through `factory` (`~/code/factory`); see the `apple-factory` skill for the commands and the papercut ledger.
Releases are routine: after a feature lands, run `factory release all` (it bumps the build number; add `--version X.Y.Z` for a new version) without asking.
Release notes come from `feat:` / `fix:` commit subjects since the last release, so write those for the person using the app; for more, write `RELEASE_NOTES.md` before releasing.
When the Mac target changed (entitlements, Sparkle, signing), run `factory release all --skip-upload` first and install the staged build before uploading.
Never add release scripts to this repo: shipping is the factory's job, and a fix belongs in `~/code/factory`.
