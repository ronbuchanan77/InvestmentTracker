# Investment Tracker for Mac

Native macOS rewrite of the web app in `~/Applications/ledger-tracker`, which stays untouched. Plan: `docs/PLAN.md`.

## Build and run
```bash
scripts/install.sh            # builds and installs /Applications/Investment Tracker.app
scripts/build-app.sh          # or just build build/Investment Tracker.app
swift test                    # ledger logic and capture parser tests
scripts/make-icon.sh          # regenerates Resources/AppIcon.icns
```
To try a build on a scratch copy of the ledger: `open -n --env INVESTMENT_TRACKER_DATA_DIR=/some/folder "build/Investment Tracker.app"`.

## Data
The ledger is `~/Library/Application Support/InvestmentTracker/ledger-v2.db`, with safety copies in `backups-v2/` beside it.
A new ledger starts empty and opens the Setup Assistant (also File ▸ Setup Assistant…), which walks through owners,
institutions (with portal addresses and sign-ins) and accounts. All of these can be changed later on the Accounts page
(tabs: Accounts · Institutions · Owners).

Version 1 kept its ledger in `ledger.db` in the same folder, with fixed owners and institutions. Version 2 never opens,
writes or migrates that file, so going back to version 1 is just reinstalling it. Version 1 backups can't be restored
into version 2.

## Portal capture
Each institution with a portal address gets a capture card on Enter balances, one per sign-in. Sun Life and Aligned
pages (recognized by address) use their own readers; any other portal is read generically: each account's
"Find on portal page" text (an account number, its last four digits, or a name) is looked for on the page and the
balance next to it is taken. That text is stored as typed and shown masked (····1234) for long numbers.
