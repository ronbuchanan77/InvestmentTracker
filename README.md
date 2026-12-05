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
The app's ledger is `~/Library/Application Support/InvestmentTracker/ledger.db`. On first launch, if that file doesn't exist,
the web app's `data/ledger.db` is copied there (opened read-only, never written) and every month's total is checked.
To pick up months entered in the web app since then, use File ▸ Copy Again from Web App… (it saves a safety copy of
the current ledger first, and checks every month's total against the web app).

## Parity check against the running web app
```bash
curl -s http://127.0.0.1:3001/api/series -o /tmp/web-series.json
INVESTMENT_TRACKER_PARITY_SOURCE=~/Applications/ledger-tracker/data/ledger.db INVESTMENT_TRACKER_PARITY_EXPECTED=/tmp/web-series.json swift test
```
