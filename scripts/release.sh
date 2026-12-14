#!/bin/zsh
# Builds the universal app and its DMG. Usage: scripts/release.sh
#
# For a DMG other people can open, set both of these:
#   DEVELOPER_ID_APP  the signing identity, e.g. "Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE    a keychain profile saved with `xcrun notarytool store-credentials`
#   NOTARY_KEYCHAIN   optional: the keychain holding that profile, if not the login keychain
# The app and the DMG are then signed, notarised, stapled and checked with Gatekeeper.
# With neither set, you get an ad-hoc signed build: fine locally, but other Macs block it until the user allows it.
set -euo pipefail
cd "${0:A:h}/.."

IDENTITY="${DEVELOPER_ID_APP:-}"
PROFILE="${NOTARY_PROFILE:-}"
if [[ -n "$IDENTITY" && -z "$PROFILE" ]] || [[ -z "$IDENTITY" && -n "$PROFILE" ]]; then
  echo "Set both DEVELOPER_ID_APP and NOTARY_PROFILE to release, or neither for a local build." >&2; exit 1
fi

UNIVERSAL=1 scripts/build-app.sh release
APP="build/Investment Tracker.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
DMG="build/Investment-Tracker-$VERSION.dmg"

if [[ -z "$IDENTITY" ]]; then
  scripts/make-dmg.sh
  echo "Ad-hoc signed and NOT notarised: other Macs will block it. macOS makes users allow it by hand."
  exit 0
fi

NOTARY=(--keychain-profile "$PROFILE")
if [[ -n "${NOTARY_KEYCHAIN:-}" ]]; then NOTARY+=(--keychain "$NOTARY_KEYCHAIN"); fi

# Submits a file to Apple and waits. notarytool can exit 0 on a rejected file, so the verdict is checked.
notarize() {
  local result verdict id
  result="$(xcrun notarytool submit "$1" "${NOTARY[@]}" --wait --output-format json)" || true
  verdict="$(print -r -- "$result" | plutil -extract status raw -o - - 2>/dev/null)" || verdict=""
  if [[ "$verdict" != Accepted ]]; then
    echo "Notarisation of $1 failed: $result" >&2
    if id="$(print -r -- "$result" | plutil -extract id raw -o - - 2>/dev/null)"; then
      xcrun notarytool log "$id" "${NOTARY[@]}" >&2 || true
    fi
    exit 1
  fi
}

# The app is notarised and stapled on its own, so the copy dragged out of the DMG opens even offline.
ZIP="build/notarize.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
notarize "$ZIP"
rm "$ZIP"
xcrun stapler staple "$APP"
spctl --assess --type execute -vv "$APP"

scripts/make-dmg.sh
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
cp "$DMG" build/InvestmentTracker.dmg # again, now signed and stapled
spctl --assess --type open --context context:primary-signature -vv "$DMG"
echo "Release ready: $DMG"
