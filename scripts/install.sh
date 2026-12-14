#!/bin/zsh
# Builds the release app and installs it as /Applications/Investment Tracker.app (replacing an older copy).
# Your ledger is not inside the app: it stays in ~/Library/Application Support/InvestmentTracker.
set -euo pipefail
cd "${0:A:h}/.."
scripts/build-app.sh release
DEST="/Applications/Investment Tracker.app"
if pgrep -qf "$DEST/Contents/MacOS/InvestmentTracker"; then
  echo "Quit Investment Tracker first, then run this again." >&2; exit 1
fi
# The app used to be called Ledger Tracker. Its data folder moves over on first launch; the old app is removed here.
OLD="/Applications/Ledger Tracker.app"
if pgrep -qf "$OLD/Contents/MacOS/LedgerTracker"; then
  echo "Quit Ledger Tracker first, then run this again." >&2; exit 1
fi
rm -rf "$OLD"
rm -rf "$DEST"
ditto "build/Investment Tracker.app" "$DEST"
touch "$DEST"   # refreshes the icon in Finder and the Dock
echo "Installed $DEST"
