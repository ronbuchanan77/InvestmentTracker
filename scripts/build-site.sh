#!/bin/zsh
# Fills in the landing page template (site/) and writes the result to build/site.
# Usage: scripts/build-site.sh [dmg [version]]
# The version defaults to Resources/Info.plist and the DMG to build/Investment-Tracker-<version>.dmg.
# With no DMG the page says there is no release yet. It only says "notarised" if the DMG carries Apple's ticket.
set -euo pipefail
INPUT="${1:+${1:A}}"
cd "${0:A:h}/.."
VERSION="${2:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)}"
DMG_NAME="Investment-Tracker-$VERSION.dmg"
DMG="${INPUT:-build/$DMG_NAME}"
[[ -z "$INPUT" || -f "$DMG" ]] || { echo "$DMG not found" >&2; exit 1; }

STATE=norelease SIGNING=none SIZE=""
if [[ -f "$DMG" ]]; then
  STATE=release
  SIZE="$(awk -v b="$(stat -f %z "$DMG")" 'BEGIN { printf "%.1f MB", b / 1000000 }')"
  if xcrun stapler validate "$DMG" >/dev/null 2>&1; then SIGNING=notarised; else SIGNING=unnotarised; fi
fi

OUT=build/site
rm -rf "$OUT"
mkdir -p "$OUT"
cp -R site/img "$OUT/img"
cp docs/media/demo.mp4 "$OUT/demo.mp4"
URL="https://github.com/ronbuchanan77/InvestmentTracker/releases/latest/download/InvestmentTracker.dmg"
# Keeps the <!-- if x --> ... <!-- end --> blocks that apply, then fills the {{...}} values.
awk -v state="$STATE" -v signing="$SIGNING" '
  /<!-- if [a-z]+ -->/ { match($0, /if [a-z]+/); want = substr($0, RSTART + 3, RLENGTH - 3)
                         skip = (want != state && want != signing); next }
  /<!-- end -->/       { skip = 0; next }
  !skip' site/index.html |
  sed -e "s|{{VERSION}}|$VERSION|g" -e "s|{{SIZE}}|$SIZE|g" \
      -e "s|{{DMG_NAME}}|InvestmentTracker.dmg|g" -e "s|{{DOWNLOAD_URL}}|$URL|g" > "$OUT/index.html"
echo "Built $OUT/index.html ($STATE${SIZE:+, version $VERSION, $SIZE, $SIGNING})"
