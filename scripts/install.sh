#!/bin/zsh
# Builds the release app and installs it as /Applications/Ledger Tracker.app (replacing an older copy).
# Your ledger is not inside the app: it stays in ~/Library/Application Support/LedgerTracker.
set -euo pipefail
cd "${0:A:h}/.."
scripts/build-app.sh release
DEST="/Applications/Ledger Tracker.app"
if pgrep -qf "$DEST/Contents/MacOS/LedgerTracker"; then
  echo "Quit Ledger Tracker first, then run this again." >&2; exit 1
fi
rm -rf "$DEST"
ditto "build/Ledger Tracker.app" "$DEST"
touch "$DEST"   # refreshes the icon in Finder and the Dock
echo "Installed $DEST"
