# Investment Tracker for Mac — build plan

A native macOS rewrite of the web app in `~/Applications/ledger-tracker`. The web app is left exactly as it is:
nothing in that folder is edited, and the Mac app never writes to its `data/ledger.db`.

## Decisions

| Question | Decision |
|---|---|
| Where | New project: `~/Applications/investment-tracker-mac` (sibling of the web app) |
| Data | Copy once. First launch copies `ledger-tracker/data/ledger.db` (via SQLite backup API, so WAL is included) into `~/Library/Application Support/InvestmentTracker/ledger.db`. The original is opened read-only for the copy and never touched again. |
| Capture | In-app browser: a WKWebView window replaces Playwright + Chrome. You sign in and do MFA yourself; the app reads balances from the page. |
| Scope | Full parity with the web app (v0.2) before you switch over, capture included. Built in phases below, each one usable. |
| Look | Standard Mac app: sidebar, toolbar, native tables, menus, keyboard shortcuts, light/dark following the system. |

## Technology
- **SwiftUI** app, macOS 26 target (your Mac runs 26.6, Xcode 27.2 is installed). Not sandboxed for the App Store; ad-hoc signed to run on this Mac.
- **Swift Package, no Xcode project file.** `Package.swift` holds the `InvestmentTrackerCore` library, the `InvestmentTracker` app and the tests; `scripts/build-app.sh` wraps the app into `build/Investment Tracker.app`. Xcode can open `Package.swift` directly.
- **SQLite that ships with macOS**, through a ~200-line wrapper shaped like the web app's `db.js` (run / get / all / tx). Chosen over GRDB during Phase 1: no third-party packages, and `ledger.js` ports across almost line for line. Same schema as the web app, unchanged, so a backup file from either app restores into the other.
- **Swift Charts** for the net worth chart (replaces Recharts).
- **WebKit (WKWebView)** for portal capture, with a non-persistent data store: no cookies or sessions saved to disk, same promise as today.
- Money stays **integer cents** (`Int64`) end to end; formatting only at display.
- No network access except the two portal pages you open yourself.

## Architecture
```
InvestmentTracker/
  App/            InvestmentTrackerApp, main window, menu commands
  Data/           Database (GRDB), Schema, first-run importer
  Ledger/         LedgerService: port of server/ledger.js (months, save, adjust, delete, audit, series)
  Capture/        Parsers (Sun Life, Aligned, sanitize), Staging (evaluate), PortalWindow (WKWebView), Watcher
  Views/          Dashboard, EnterBalances, Ledger, Accounts, Capture, BackupRestore, Settings
InvestmentTrackerTests/  ports of server/test/ledger.test.mjs and capture.test.mjs (34 tests)
```
The web app's logic lives in ~1,000 lines (`ledger.js`, `parsers.js`, `staging.js`, `runner.js`); each becomes one Swift
type with the same function names, so the two can be compared side by side. Its tests are ported first and must pass
against the Swift code, which is how we know the rewrite gives the same answers.

## Phases

### 1. Foundation
- **✅ Done 2026-12-04.** Swift package, SQLite wrapper, schema identical to `ledger.js` (`accounts`, `snapshots`, `balances`, `audit_log`, `settings`).
- First-run import of the copied ledger, with a check that totals per month match the source exactly.
- `LedgerService` port + ported ledger tests passing.
- **Done when:** tests pass and every month's total in the Mac copy equals the web app's.

### 2. Read views
- **✅ Done 2026-12-04.** Also includes the year/month change waterfall chart under the net worth chart, as in the web app.
- Sidebar: Dashboard, Enter balances, Ledger, Accounts, Capture, Backup & restore.
- Dashboard: net worth, month-over-month $ and %, owner / institution / tax-bucket rollups, incomplete-month warning.
- Chart: 6M / 1Y / 3Y / All, owner / institution / tax-bucket toggle, click legend to isolate, hover tooltip, pinned account breakdown.
- Ledger: month list and per-account table, Adjusted badges, History popover from the audit log.
- **Done when:** the Mac app shows the same numbers as the web app for any month.

### 3. Editing
- **✅ Built 2026-12-04.** Plus account reordering (up/down) and ⌘N for Enter balances. Run against a scratch copy with `open -n --env INVESTMENT_TRACKER_DATA_DIR=<folder> "build/Investment Tracker.app"`.
- Enter balances: month picker, fill blanks from last month, save (one transaction, audited).
- Ledger: inline adjust with confirmation (keeps original value), delete a balance.
- Accounts: alias, owner, tax bucket, active, sort order, add account.
- Settings page (sidebar, ⌘,): annual goals (add/edit/delete; drawn as a gold dash-dot line on 1Y+ Net worth and Projection charts), savings plan for the Projection tab (growth rate, standard yearly savings, per-year amounts and lump sums, years to look ahead; stored as JSON under `savings_plan`), checksum tolerance, holder names. One draft for the whole page with a single Save Changes / Revert bar (⌘S); unsaved edits survive switching pages and mark Settings in the sidebar.

### 4. Backup & restore
- **✅ Built 2026-12-04.** File names use the local date (the web app uses UTC). Also lists the pre-restore safety copies, and adds File ▸ Back Up… (⌘B). A web app backup restores cleanly (tested).
- Back up: save panel, `VACUUM INTO`, file named `ledger_YYYYMMDD.db`; records last backup date.
- Restore: open panel, header + `integrity_check` + required tables, automatic pre-restore safety copy, swap.
- 30-day reminder banner.

### 5. Portal capture
- **✅ Done 2026-12-04.** Real Sun Life, Aligned · Ron and Aligned · Mel captures all stage correctly; no parser changes needed. Capture lives at the top of Enter balances (as in the web app v0.2):
  captured balances fill the table, and one Save records typed and captured values together. Checked on test data: the
  page renders, Sun Life and Aligned windows open, the access ID is filled with the password left empty, and Capture Now
  on a sign-in page times out cleanly with a saved page copy and the diagnostics button. Parser tests pass (45 in all).
- Capture view with the three profiles (Sun Life, Aligned · Ron, Aligned · Mel) and the month picker.
- "Open portal" opens a browser window inside the app on the sign-in page. Access ID pre-filled into an empty
  username box only; never the password, never submits.
- Watcher reads page text and table rows from every frame every 1.5 s once signed in; stages when the same balances
  appear twice in a row, then closes the window. Manual "Capture" button too.
- Parsers and staging ported from `parsers.js` / `staging.js` with the capture tests; staging grid with New / Updated /
  Unchanged badges, flags, missing accounts, register or map unrecognized accounts, overwrite confirmation.
- Diagnostics export (digits → 0, names → NAME_RON / NAME_MEL) and local debug copies on failure.
- **Done when:** a real Sun Life and Aligned capture each stage correctly. This is the one phase that needs you
  at the keyboard to sign in; expect a parser tweak or two because WebKit renders pages slightly differently from Chrome.

### 6. Polish and switch-over
- **✅ Built 2026-12-04.** Edit ▸ Find Account (⌘F) searches the Accounts page; View ▸ ⌘1–⌘5 jump between pages; the
  last page and the window size are remembered; app icon (`scripts/make-icon.sh`); `scripts/install.sh` installs
  `/Applications/Investment Tracker.app` (v1.0.0). File ▸ Copy Again from Web App… replaces the ledger with a fresh, checked
  copy (safety copy first). Fixed: a read-only open of the web app's ledger failed while the web app was closed.
  Final check on 2026-12-04: the Mac ledger and the web app's match month for month (276 months, Dec 2026 included).
- Menus and shortcuts (⌘N enter month, ⌘B back up, ⌘F find account), app icon, window state restore.
- Build a `.app` into `/Applications`.
- Final check: re-copy the web app's latest `ledger.db` (it will have moved on since phase 1), compare totals, and
  from then on use the Mac app. The web app stays installed as a fallback.

### 7. Distributable (issue #2)
- **✅ Built 2026-12-05.** Owners, institutions and sign-ins are the user's own data instead of being built in.
- New ledger file `ledger-v2.db` (schema version 2: `owners`, `institutions`, `sign_ins`; accounts point at an
  institution and an owner and carry a "find on portal page" match text). The version 1 `ledger.db` is left in place,
  unread, for rollback. No migration: a new ledger starts empty. The web-app import and parity check are gone.
- First run opens a Setup Assistant (welcome → owners → institutions → accounts → ready); File ▸ Setup Assistant… reopens it The accounts
  step is optional: a Sun Life or Aligned capture offers each account it finds that isn't in the ledger yet, with its
  owner and tax bucket filled in. Other portals' accounts are added by hand with their match text.
- Accounts have a tax bucket but no separate account type (it duplicated the bucket); ledgers made before that change
  drop the column when opened.
- Accounts page tabs: Accounts · Institutions · Owners. Owners have an optional name on statements (used by the
  Aligned reader and redacted from diagnostics). Institutions have an optional portal address and any number of
  sign-ins, each with an optional login ID and owner. An owner or institution with accounts can't be deleted until
  they are moved; accounts are still deactivated, not deleted.
- Capture: Sun Life and Aligned keep their tuned readers (chosen by portal address); any other portal is read by each
  account's match text. Match texts must be unique per institution, and a number may not end another account's number.
- Owner colours follow each owner's ID, so they don't shift when an owner is deleted.
- Tested by hand on an empty ledger: setup, adding/editing accounts, a generic capture from a local test page, a year of
  history in every chart, owner rename/reassign/delete, backup, and refusal of a version 1 backup.

## Risks
- **Data drift.** After the one-time copy, months entered in the web app don't appear in the Mac app. Mitigation:
  File ▸ Copy Again from Web App… (with a safety copy) until you switch over.
- **Portal pages in WebKit.** Sun Life / Aligned may behave differently in WKWebView than in Chrome (MFA prompts,
  browser checks). Fallback if one refuses: open that portal in a separate window using Safari's user agent, or enter
  that institution's balances by hand.
- **Pre-2022 per-account history is estimated** (from the spreadsheet import). Totals are exact; the port must not
  "correct" that data.

## Not changing
- The web app folder, its database, its autostart script and its port 3001.
- The version 1 ledger (`ledger.db`). Phases 1–6 kept the web app's schema so backups were interchangeable; phase 7
  changed it, so version 2 backups and version 1 / web app backups don't mix.
