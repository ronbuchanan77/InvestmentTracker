#!/bin/zsh
# Builds "Investment Tracker.app" into ./build. Usage: scripts/build-app.sh [debug|release]
#   UNIVERSAL=1  build for both Apple silicon and Intel (scripts/release.conf sets this)
# The app is signed ad hoc, for this Mac only. scripts/release.sh signs it again for release.
set -euo pipefail
cd "${0:A:h}/.."
CONFIG="${1:-release}"
FLAGS=(-c "$CONFIG")
if [[ "${UNIVERSAL:-}" == 1 ]]; then FLAGS+=(--arch arm64 --arch x86_64); fi
swift build "${FLAGS[@]}" --product InvestmentTracker
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/InvestmentTracker"
APP="build/Investment Tracker.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/InvestmentTracker"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# The build number is the commit count; the About window shows it with the build date.
BUILD="$(git rev-list --count HEAD)"
plutil -replace CFBundleVersion -string "$BUILD" "$APP/Contents/Info.plist"
plutil -replace BuildDate -string "$(LC_ALL=C date '+%-d %b %Y')" "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
