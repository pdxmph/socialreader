# Releasing SocialReader

SocialReader ships through the factory (`../factory`) to https://dist.puddingtime.net/socialreader/. The routine is the same for every app, and it is routine: release after a feature lands. The `apple-factory` skill holds the details and the papercut ledger.

## The routine

**Check.** Run `factory doctor` from anywhere in this repo. It checks the toolchain, the team's signing keychain and secrets, and this app's manifest and profiles, one line each. Fix every `FAIL` line before going on; each one names its fix.

**Build.** Run `factory build ios --run` to build and launch the app in the simulator. This is the quick look that the feature works before anything is signed.

**Stage.** Run `factory release ios --skip-upload`. It bumps the build number, archives, signs and exports the app and stages the install page under `build/`, but uploads nothing. Do this first when signing or the project settings changed.

**Publish.** Run `factory release ios`. It does everything the staging run did, then uploads to the dist bucket, refreshes the dist front page and commits the version bump. Add `--version X.Y.Z` to start a new marketing version.

**Install.** Open https://dist.puddingtime.net/socialreader/ on the iPhone or iPad and install from the page. Installed ad hoc copies update themselves from then on, by offering each new build when the app comes to the foreground (the `FactoryUpdates` package; **Update** installs in place, **Later** waits a day).

## What to do when

**The iOS install fails with "unable to install" (device not registered).** The device's UDID is not in the team's ad-hoc profile. Register the device in the developer portal, then release again so the IPA is signed with the refreshed profile. See the papercut ledger in the `apple-factory` skill.

**The release says the build is "already published".** That version and build number are already on dist. Release again without `--no-bump` (the default bumps the build), or with `--version X.Y.Z`.

**A keychain prompt appears, or signing fails with errSecInternalComponent.** The signing keychain needs its one-time "Always Allow" step, or it is locked. Run `factory keychain` in Terminal (it is attended) and see the ledger in the `apple-factory` skill for the three causes of errSecInternalComponent.
