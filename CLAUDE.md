# Investment Tracker: agent instructions

`README.md` has the features, layout and data location. Read `docs/RELEASING.md` before a release. `docs/PLAN.md` is the original design; where it differs from the code, the code is right.

This repo is public. Everything committed or written on an issue uses invented people, accounts and balances.

## Build, test, run
- Tests: `swift test`. One suite: `swift test --filter EnterMonthTests`.
- Build only: `scripts/build-app.sh`.
- "Install" and "deploy" mean `scripts/install.sh`, which replaces the copy in `/Applications`. The app must be quit first; ask the owner to quit it.
- Try a build on a scratch ledger: `open -n --env INVESTMENT_TRACKER_DATA_DIR=<scratch folder> "build/Investment Tracker.app"`. For made-up data, use `scripts/demo.sh`.

The ledger in `~/Library/Application Support/InvestmentTracker` is the owner's real financial history. Every test, trial run and screenshot uses a scratch ledger or demo mode.

## Release facts
For the `release-mac-app` skill:
- Version: `CFBundleShortVersionString` in `Resources/Info.plist`.
- Publish: `scripts/release.sh publish X.Y.Z <notes file>`. It sets the version, signs, notarises, tags and publishes. Don't tag or create the release by hand.
- Test DMG: `scripts/release.sh build` writes a signed, notarised `build/dist/InvestmentTracker.dmg` and publishes nothing.
- The product page fills in its own version and size.

## Rules
- Ledger logic, parsing and reporting go in `InvestmentTrackerCore`, with a test. `InvestmentTracker` holds views and view state.
- Money is integer cents (`Int64`) and is formatted only for display.
- Use only Apple frameworks and the system SQLite. The only network access is the portal pages the user opens.
- Portal capture stores the login ID only. Passwords, cookies and sessions are never saved.
- A correction keeps the original value and its history.
- Window tests use `QuietWindow`, so nothing appears over the owner's work.

## MapleNest depends on this repo
MapleNest reads this ledger through `InvestmentTrackerCore`, pinned to this repo's release tags. Before changing the schema, `SCHEMA_VERSION` or Core's public API, tell the owner what MapleNest will need. MapleNest sees the change only after a new release here.

## Decisions
- The Dashboard opens on "All time".
- Accounts are created from what a portal shows. Adding one by hand is optional.
- Tax bucket is the only account classification; a separate "type" was removed as redundant.
- Demo narration is Kokoro's `af_heart` voice. Use the `record-demo` skill.

Record a new lasting decision here in one line. If it needs its reasons, write `docs/adr/NNNN-<slug>.md` and link it.
