#!/bin/zsh
# Builds "Ledger Tracker.app" into ./build. Usage: scripts/build-app.sh [debug|release]
set -euo pipefail
cd "${0:A:h}/.."
CONFIG="${1:-release}"
swift build -c "$CONFIG" --product LedgerTracker
BIN="$(swift build -c "$CONFIG" --show-bin-path)/LedgerTracker"
APP="build/Ledger Tracker.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LedgerTracker"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null   # ad-hoc signature: runs on this Mac
echo "Built $APP"
