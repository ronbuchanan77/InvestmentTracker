#!/bin/zsh
# Records the silent hero shot to build/hero/hero-silent.mp4. Don't touch the mouse while it records.
# The portal window is dark for a moment before its page loads; those frames are dropped.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build/hero
DEMO_TOUR_SCRIPT=hero scripts/record-demo.sh build/hero/hero-raw.mp4
ffmpeg -v error -y -i build/hero/hero-raw.mp4 \
  -vf "fps=60,signalstats,metadata=select:key=lavfi.signalstats.YAVG:value=60:function=greater,setpts=N/(60*TB)" \
  -c:v libx264 -crf 18 -pix_fmt yuv420p -movflags +faststart build/hero/hero-silent.mp4
echo "Silent cut: build/hero/hero-silent.mp4"
