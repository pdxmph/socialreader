# SocialReader privacy policy

SocialReader collects nothing about you.

- **What it sends, and to whom.** The app requests the sites you read: the SocialSpec files they publish
  (`/.well-known/about.md`, `/.well-known/following.opml`, `/.well-known/contact.vcf`), their feeds, and the pages
  you open. It also loads the images a page names, from whatever hosts the page names them. If you add a theme
  by URL, it fetches that one CSS file. These requests go straight from your device to those servers, and each
  names the app in its User-Agent, as `SocialReader/<version>`.
- **Update checks on test builds.** Ad hoc test builds, installed from dist.puddingtime.net, ask that site
  whether a newer build exists when the app comes to the foreground. They download one small file that names
  the latest build and compare it on the device; nothing about you goes with the request. Copies from TestFlight
  or the App Store never make it. Apart from this check and the requests above, nothing leaves the device.
- **What it keeps.** Everything is stored on your device, in the app's own storage: your following list, each
  feed's cached posts, your themes and your settings. The app doesn't sync any of it or send it anywhere.
  Deleting the app deletes it. You can export your following list as `following.opml` through the share sheet;
  that goes wherever you send it.
- **How pages are shown.** Pages are displayed with their scripts turned off, and the app blocks every load
  except the images it fetches itself, so a page can't phone home from inside the app. Links open in your
  browser or mail and phone apps when you tap them.
- **What it doesn't do.** No accounts, no sign-in, no analytics, no advertising, no tracking and no crash
  reporting service. There is no server of ours.

Questions: open an issue at https://github.com/pdxmph/socialreader/issues.

Last updated 2026-12-04.
