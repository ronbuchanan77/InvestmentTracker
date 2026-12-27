#!/bin/zsh
# Builds "Investment Tracker.app" into ./build. Usage: scripts/build-app.sh [debug|release]
#   UNIVERSAL=1       build for both Apple silicon and Intel (scripts/release.sh sets this)
#   DEVELOPER_ID_APP  sign with this "Developer ID Application" identity and the hardened runtime;
#                     unset, the app is signed ad hoc and only meant for this Mac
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
if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" "$APP"
else
  codesign --force --sign - "$APP" >/dev/null   # ad-hoc signature: runs on this Mac
fi
echo "Built $APP"
