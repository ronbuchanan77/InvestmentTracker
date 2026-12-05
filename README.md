# Ledger Tracker for Mac

Native macOS rewrite of the web app in `~/Applications/ledger-tracker`, which stays untouched. Plan: `docs/PLAN.md`.

## Build and run
```bash
scripts/build-app.sh          # builds build/Ledger Tracker.app
open "build/Ledger Tracker.app"
swift test                    # ledger logic tests
```

## Data
The app's ledger is `~/Library/Application Support/LedgerTracker/ledger.db`. On first launch, if that file doesn't exist,
the web app's `data/ledger.db` is copied there (opened read-only, never written) and every month's total is checked.
To start over from the web app's latest data, quit the app, delete that folder, and launch again.

## Parity check against the running web app
```bash
curl -s http://127.0.0.1:3001/api/series -o /tmp/web-series.json
LEDGER_PARITY_SOURCE=~/Applications/ledger-tracker/data/ledger.db LEDGER_PARITY_EXPECTED=/tmp/web-series.json swift test
```
