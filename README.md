# Investment Tracker for Mac

A private, local-only Mac app for tracking your household's net worth, month by month, across every bank, brokerage
and pension portal you use.

Once a month you record the balance of each account. The app keeps the full history and shows you where you stand: net
worth over time, what changed and why, whether you hit your yearly goals, and where your savings plan is taking you.
There is no cloud service, no account to create and no third-party code: your data is a single SQLite file on your Mac.

**[Download for Mac](https://github.com/ronbuchanan77/InvestmentTracker/releases/latest)** (macOS 26 or later): open the
DMG and drag the app onto Applications.

## Demo
[![Investment Tracker demo video](docs/media/screenshots/1-dashboard.png)](docs/media/demo.mp4)

[Watch the 97-second narrated demo](docs/media/demo.mp4) 

| | |
|---|---|
| ![Net worth by institution](docs/media/screenshots/2-by-institution.png) Net worth by institution | ![Month-over-month change](docs/media/screenshots/3-change.png) Month-over-month change |
| ![Projection](docs/media/screenshots/4-projection.png) Projection from the savings plan | ![Portal accounts page](docs/media/screenshots/5-portal.png) A portal's accounts page, read automatically |
| ![Enter balances](docs/media/screenshots/6-enter-balances.png) Enter balances, filled from the portals | ![Add an institution](docs/media/screenshots/7-add-institution.png) Adding an institution and its sign-in |
| ![Add an account](docs/media/screenshots/8-add-account.png) Adding an account and its "Find on portal page" text | ![Settings](docs/media/screenshots/9-settings.png) Settings: annual goals, savings plan, portal capture |

## What it does

- **Dashboard.** Total net worth with month-over-month change in dollars and percent, charted over 6 months, 1 year,
  3 years or all time. Break the total down by owner, institution or tax bucket (RRSP, TFSA, non-registered and so on),
  and hover for a per-account breakdown.
- **Change charts.** A waterfall of how net worth moved year over year or month by month.
- **Enter balances.** A monthly routine: pick the month, fill in each account's balance (blanks can be pre-filled from
  last month), and save. Each save is one audited transaction, and months with missing accounts are flagged as incomplete.
- **Portal capture.** Open your institution's website in a built-in browser window, sign in yourself (including any
  multi-factor step), and the app reads the account balances off the page and fills them in. Only your login ID is ever
  stored, never your password, and the browser keeps no cookies or sessions on disk.
- **Ledger.** Every month and every account, with the ability to correct a balance. Corrections keep the original value,
  are marked *Adjusted*, and have a full history.
- **Goals.** Set a target for each year and see whether you met it, missed it or are still on the way.
- **Projection.** A savings plan (growth rate, yearly contributions, lump sums, years to look ahead) projects your net
  worth forward.
- **Bulk load of past balances.** Export a CSV template laid out for your accounts (a row per month, a column per
  account), fill in your history, and load it back. A file with any problem is rejected with a list of what to fix,
  and nothing is saved until it is clean.
- **Backup and restore.** One-step backups to a file of your choosing, automatic safety copies, and restore from any
  backup.
- **Setup Assistant.** On first launch it walks you through owners, institutions (with portal addresses and sign-ins)
  and accounts. All of it can be edited later on the Accounts page.
- **Demo mode.** Try everything on a made-up household without touching your own data (see below).

The code is split into `InvestmentTrackerCore` (ledger logic, parsing, reporting, projection, backup: no UI, fully
unit tested) and `InvestmentTracker` (the SwiftUI app). The original design notes are in `docs/PLAN.md`.

## Build and run
```bash
scripts/install.sh            # builds and installs /Applications/Investment Tracker.app
scripts/build-app.sh          # or just build build/Investment Tracker.app
swift test                    # ledger logic and capture parser tests
scripts/make-icon.sh          # regenerates Resources/AppIcon.icns
scripts/demo.sh               # opens the app in demo mode (see below)
```
Requires Xcode (or the Swift 6.2 toolchain) on macOS 26. Xcode can also open `Package.swift` directly.

To try a build on a scratch copy of the ledger: `open -n --env INVESTMENT_TRACKER_DATA_DIR=/some/folder "build/Investment Tracker.app"`.

## Your data
The ledger is `~/Library/Application Support/InvestmentTracker/ledger-v2.db`, with safety copies in `backups-v2/` beside it.
A new ledger starts empty and opens the Setup Assistant (also File ▸ Setup Assistant…), which walks through owners,
institutions and accounts. These can be changed later on the Accounts page (tabs: Accounts · Institutions · Owners).
Balances typed or captured and not yet saved are kept in `enter-drafts.json` beside the ledger, and are not included in backups.
## Demo mode
Start the app with `-demo` (`scripts/demo.sh`, or `open -n "/Applications/Investment Tracker.app" --args -demo`) to
try it on a made-up household instead of your ledger. It has twenty years of monthly balances (ending last month) for
two people and a joint account across four invented institutions, with RRSP, spousal RRSP, TFSA, RESP, pension and
non-registered accounts, a closed account, typed, captured and adjusted balances with their history, one incomplete
month, annual goals (met, missed and under way) and a savings plan.

Yearly savings follow typical Canadian household savings, paid the usual way (RRSPs in February, TFSAs in January,
pension every month). Growth follows the market's real shape: each account holds its own mix of Canadian stocks, US
stocks (in Canadian dollars), bonds or savings, driven by approximate month-end TSX and S&P 500 levels, the exchange
rate, bond returns and savings rates through September 2025 (`DemoMarket.swift`), and by simulated ordinary markets
after that. The demo lives in `Demo/` inside the data folder, is rebuilt on every demo launch, and the real ledger is
never opened. A banner on every page says it's the demo.

To record the demo video again: `scripts/record-demo.sh build/demo.mp4 scripts/demo-timing.json` plays a scripted tour
of demo mode and records the window (the first run asks for Screen Recording permission for the Demo Recorder app).
The voiceover is Kokoro's `af_heart` voice, added afterwards with `ffmpeg` at the times in `docs/media/demo-narration.txt`.

The 33-second hero shot is a separate, shorter tour: `scripts/record-hero.sh` records it silently, the narration is
`scripts/hero-narration.txt`, and `scripts/voice-hero.py` adds the voice.

## License
MIT. See [LICENSE](LICENSE).
