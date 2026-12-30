# Releasing

`scripts/release.sh` runs on the owner's Mac and does the whole release: tests, universal build, Developer ID signing,
notarisation, tag, GitHub Release, product page and a check of the live download. It is the shared script from the
`app-factory` repo, set up by `scripts/release.conf`.

## Each release
1. Merge everything to `main`.
2. Write short notes for users in a Markdown file outside the repo, starting with `## Changes`.
3. Run `scripts/release.sh publish X.Y.Z <notes file>`. It lists the changes and asks before it starts. It sets the version
   in `Resources/Info.plist` and commits that itself.

If it stops, fix what it names and run the same command again. Nothing is public until it prints "Pushed main".

- `scripts/release.sh check`: is everything ready? Runs the tests and changes nothing.
- `scripts/release.sh build`: a signed, notarised DMG in `build/dist`, without publishing.
- `scripts/release.sh verify X.Y.Z`: checks the live download and product page again.

## One-time setup on a Mac
1. Xcode ▸ Settings ▸ Accounts ▸ your team ▸ Manage Certificates ▸ **+** ▸ **Developer ID Application**.
2. At account.apple.com ▸ Sign-In and Security ▸ App-Specific Passwords, create one.
3. Save it with `xcrun notarytool store-credentials mac-release --team-id <TEAM ID>`.
4. Clone `app-factory` to `~/Applications/app-factory`, or set `APP_FACTORY` to where it is.

## Product page
`site/index.html` is a template. `scripts/build-site.sh` fills in the version, size and download link and writes
`build/site/`. The page says "notarised" only when the release notes hold the exact line "Notarised by Apple.", which the
release script adds after checking Apple's ticket. Keep that line if you edit the notes.
