#!/bin/zsh
# Releases the app with the shared script in the app-factory repo. Run it with no arguments for help.
# Settings: scripts/release.conf. Guide: docs/RELEASING.md.
set -euo pipefail
cd "${0:A:h}/.."
exec "${APP_FACTORY:-$HOME/Applications/app-factory}/skills/release-mac-app/scripts/release.sh" "$@"
