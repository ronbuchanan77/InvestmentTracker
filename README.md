# Investment Tracker for Mac

Native macOS rewrite of the web app in `~/Applications/ledger-tracker`, which stays untouched. Plan: `docs/PLAN.md`.

## Demo
[![Investment Tracker demo video](docs/media/screenshots/1-dashboard.png)](docs/media/demo.mp4)

[Watch the 83-second narrated demo](docs/media/demo.mp4) (narration script: `docs/media/demo-narration.txt`). It runs
on demo mode's made-up household and fictional bank portals.

| | |
|---|---|
| ![Net worth by institution](docs/media/screenshots/2-by-institution.png) Net worth by institution | ![Month-over-month change](docs/media/screenshots/3-change.png) Month-over-month change |
| ![Projection](docs/media/screenshots/4-projection.png) Projection from the savings plan | ![Portal accounts page](docs/media/screenshots/5-portal.png) A portal's accounts page, read automatically |
| ![Enter balances](docs/media/screenshots/6-enter-balances.png) Enter balances, filled from the portals | ![Add an institution](docs/media/screenshots/7-add-institution.png) Adding an institution and its sign-in |
| ![Add an account](docs/media/screenshots/8-add-account.png) Adding an account and its "Find on portal page" text | ![Settings](docs/media/screenshots/9-settings.png) Settings: annual goals, savings plan, portal capture |

To record the video again: `scripts/record-demo.sh build/demo.mp4 scripts/demo-timing.json` plays a scripted tour of
demo mode and records the window (the first run asks for Screen Recording permission for the Demo Recorder app). The
voiceover is added afterwards with `say` and `ffmpeg`.

## Build and run
```bash
scripts/install.sh            # builds and installs /Applications/Investment Tracker.app
scripts/build-app.sh          # or just build build/Investment Tracker.app
swift test                    # ledger logic and capture parser tests
scripts/make-icon.sh          # regenerates Resources/AppIcon.icns
scripts/demo.sh               # opens the app in demo mode (see below)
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

## Demo mode
Start the app with `-demo` (`scripts/demo.sh`, or `open -n "/Applications/Investment Tracker.app" --args -demo`) to
try it on a made-up household instead of your ledger: twenty years of monthly balances (ending last month) for two
people and a joint account across four invented institutions, with RRSP, spousal RRSP, TFSA, RESP, pension and
non-registered accounts, a closed account, typed, captured and adjusted balances with their history, one incomplete
month, annual goals (met, missed and under way) and a savings plan. Yearly savings follow typical Canadian household
savings, paid the usual way (RRSPs in February, TFSAs in January, pension every month). Growth follows the market's
real shape: each account holds its own mix of Canadian stocks, US stocks (in Canadian dollars), bonds or savings,
driven by approximate month-end TSX and S&P 500 levels, the exchange rate, bond returns and savings rates through
September 2025 (`DemoMarket.swift`), and by simulated ordinary markets after that. The demo lives in `Demo/` inside the data folder, is rebuilt on every demo launch, and the real ledger is
never opened. A banner on every page says it's the demo.

## Portal capture
Each institution with a portal address gets a capture card on Enter balances, one per sign-in. Sun Life and Aligned
pages (recognized by address) use their own readers; any other portal is read generically: each account's
"Find on portal page" text (an account number, its last four digits, or a name) is looked for on the page and the
balance next to it is taken. That text is stored as typed and shown masked (····1234) for long numbers.
