#!/bin/zsh
# Records the demo video: builds the app, builds Demo Recorder once (keep it: rebuilding it makes macOS ask for
# screen-recording permission again), then runs the scripted demo tour. Usage:
#   scripts/record-demo.sh <movie.mp4> [timings.json]
# DEMO_TOUR_SCRIPT=hero records the short marketing tour instead.
# The movie's timeline (each step's start, in seconds) is written beside it as .json. Don't touch the mouse while
# it records: the tour moves the pointer.
set -euo pipefail
cd "${0:A:h}/.."
OUT="${1:?usage: scripts/record-demo.sh <movie.mp4> [timings.json]}"
OUT="${OUT:A}"
REC="build/Demo Recorder.app"
if [[ ! -d "$REC" ]]; then
  mkdir -p "$REC/Contents/MacOS"
  swiftc -O -o "$REC/Contents/MacOS/DemoRecorder" scripts/demo-recorder/main.swift
  cat > "$REC/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.investmenttracker.demorecorder</string>
  <key>CFBundleName</key><string>Demo Recorder</string>
  <key>CFBundleExecutable</key><string>DemoRecorder</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
  codesign --force --sign - "$REC" >/dev/null
  echo "Built $REC: allow it in System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording."
fi
scripts/build-app.sh release
rm -f "${OUT:r}.json"
ENVS=(--env "DEMO_TOUR=$OUT" --env "DEMO_RECORDER=${REC:A}")
[[ -n "${2:-}" ]] && ENVS+=(--env "DEMO_TOUR_TIMING=${2:A}")
[[ -n "${DEMO_TOUR_SCRIPT:-}" ]] && ENVS+=(--env "DEMO_TOUR_SCRIPT=$DEMO_TOUR_SCRIPT")
# -demo must be the only argument: more arguments can stop the app opening its window.
open -n -W "${ENVS[@]}" "build/Investment Tracker.app" --args -demo
[[ -f "${OUT:r}.json" ]] && echo "Recorded $OUT" || { echo "No recording made" >&2; exit 1; }
