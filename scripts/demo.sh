#!/bin/zsh
# Opens Investment Tracker in demo mode: a made-up household's ledger, rebuilt fresh on each launch. Your own ledger
# is never opened. Uses the installed app, or build/ if it isn't installed.
set -euo pipefail
cd "${0:A:h}/.."
APP="/Applications/Investment Tracker.app"
[[ -d "$APP" ]] || APP="build/Investment Tracker.app"
open -n "$APP" --args -demo
