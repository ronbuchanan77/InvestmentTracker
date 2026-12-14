#!/bin/zsh
# Packs "build/Investment Tracker.app" into build/Investment-Tracker-<version>.dmg, with the app beside a link to Applications (drag to install),
# plus an unversioned copy, build/InvestmentTracker.dmg, for the permanent download link.
# The version comes from Resources/Info.plist. Build the app first (scripts/build-app.sh).
set -euo pipefail
cd "${0:A:h}/.."
APP="build/Investment Tracker.app"
[[ -d "$APP" ]] || { echo "$APP not found: run scripts/build-app.sh first." >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
BUILT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[[ "$BUILT" == "$VERSION" ]] || { echo "$APP is version $BUILT, Info.plist says $VERSION: rebuild it." >&2; exit 1; }
DMG="build/Investment-Tracker-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Investment Tracker.app"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
cp dmg/background.tiff "$STAGE/.background/"
cp dmg/DS_Store "$STAGE/.DS_Store" # the saved window layout
rm -f "$DMG"
# hdiutil now and then fails with "Resource busy" on CI machines, so try a few times.
for attempt in 1 2 3; do
  hdiutil create -quiet -volname "Investment Tracker" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" && break
  [[ $attempt == 3 ]] && exit 1
  sleep 5
done
cp "$DMG" build/InvestmentTracker.dmg
echo "Built $DMG"
