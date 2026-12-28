# Releasing

Pushing a tag such as `v1.0.0` runs `.github/workflows/release.yml`: tests, universal build, Developer ID signing,
notarisation and a GitHub Release with the DMG. It then redeploys the landing page.

With none of the five secrets below set, the release is published anyway, ad-hoc signed and marked as not notarised;
users have to allow it under System Settings ▸ Privacy & Security. With only some of them set, the run fails.

## One-time setup

### Apple
1. Join the Apple Developer Program.
2. Xcode ▸ Settings ▸ Accounts ▸ your team ▸ Manage Certificates ▸ **+** ▸ **Developer ID Application**.
3. Keychain Access ▸ login ▸ My Certificates ▸ right-click "Developer ID Application: …" ▸ Export. Save it as a `.p12`
   **outside this repo** and give it a password.
4. At account.apple.com ▸ Sign-In and Security ▸ App-Specific Passwords, create one.
5. Find your Team ID at developer.apple.com/account ▸ Membership details.

### GitHub secrets
Set these under Settings ▸ Secrets and variables ▸ Actions, or from Terminal as below. All but the first prompt for
the value, so nothing lands in your shell history.

```bash
base64 -i ~/Desktop/DeveloperID.p12 | gh secret set DEVELOPER_ID_P12_BASE64
gh secret set DEVELOPER_ID_P12_PASSWORD
gh secret set APPLE_ID
gh secret set APPLE_APP_SPECIFIC_PASSWORD
gh secret set APPLE_TEAM_ID
```

Then delete the `.p12`, or move it somewhere safe.

### GitHub Pages
Settings ▸ Pages ▸ Build and deployment ▸ Source: **GitHub Actions**. Do this before merging to `main`, or the first
Pages run fails (re-run it afterwards). The page will be at https://ronbuchanan77.github.io/InvestmentTracker/.

## Each release
1. Bump `CFBundleShortVersionString` in `Resources/Info.plist`, and merge to `main`. The build script stamps the build
   number and date.
2. Optional dry run: Actions ▸ Release ▸ Run workflow. It signs and notarises but publishes nothing; download the DMG
   from the run's artifacts and try it. Do this before the first release.
3. Tag and push. The tag must be `v` followed by the version in Info.plist.

```bash
git switch main && git pull
git tag v1.0.0
git push origin v1.0.0
```

## Releasing from your own Mac
Save the notary credentials once (it prompts for them):

```bash
xcrun notarytool store-credentials investment-tracker
```

Then, with your own identity name from `security find-identity -v -p codesigning`:

```bash
DEVELOPER_ID_APP="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=investment-tracker scripts/release.sh
```

Without those two variables `scripts/release.sh` makes an ad-hoc DMG.

## Landing page
`site/index.html` is a template. `scripts/build-site.sh` fills in the version, size and download link and writes
`build/site/`. The page says "notarised" only when the DMG it links to carries Apple's notarisation ticket.
The Release workflow checks the ticket on a Mac and puts the line "Notarised by Apple." in the release notes. The Pages
workflow runs on Linux and looks for that exact line, so keep it if you edit the notes, and add it to a notarised release
you publish by hand.
