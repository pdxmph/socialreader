# SocialReader starter list

Generated: 2026-12-04
Source: https://mike.puddingtime.org/.well-known/following.opml (32 entries, plus the seed site)

Command to regenerate:

    swift run make-starters https://mike.puddingtime.org/.well-known/following.opml > SocialReader/Resources/starters.json

Rule: the tool probes each entry's site origin (skipping path-based hosts) and keeps every site that publishes at least one SocialSpec file (`about.md`, `following.opml`, `contact.vcf`), plus the seed site (the origin of the OPML URL) when it qualifies. Each entry records which files were found. The list is sorted by number of files, most first, then by name.

## Sites (1)

- mike.puddingtime.org: https://mike.puddingtime.org (about, following, contact)

None of the other 32 sites in the following list publish any of the three files.

Mike approves this list before TestFlight.
