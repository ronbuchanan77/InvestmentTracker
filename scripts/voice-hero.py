#!/usr/bin/env python3
"""Puts the voice on the silent hero cut: build/hero/hero-demo.mp4.

Run scripts/record-hero.sh, then the record-demo skill's narrate.py on scripts/hero-narration.txt into build/hero/voice,
then this. Each line starts with its step of the tour.
"""
import json, pathlib, re, subprocess

root = pathlib.Path(__file__).resolve().parent.parent / "build/hero"
steps = ["hook", "enter", "captured", "goal", "private", "close"]  # one per narration line
marks = {m["name"]: m["t"] for m in json.loads((root / "hero-raw.json").read_text())["marks"]}
lines = json.loads((root / "voice/timings.json").read_text())
assert len(lines) == len(steps), "one narration line per step"

# record-hero.sh drops the dark frames, so later steps start that much sooner.
log = subprocess.run(["ffmpeg", "-v", "error", "-i", str(root / "hero-raw.mp4"), "-vf",
                      "fps=60,signalstats,metadata=print:key=lavfi.signalstats.YAVG:file=-", "-f", "null", "-"],
                     capture_output=True, text=True, check=True).stdout
dark = [float(t) for t, y in re.findall(r"pts_time:([\d.]+)\s*\nlavfi\.signalstats\.YAVG=([\d.]+)", log) if float(y) <= 60]
starts = [marks[s] + 0.1 - sum(t < marks[s] for t in dark) / 60 for s in steps]

for i, (start, line) in enumerate(zip(starts, lines)):
    end = starts[i + 1] if i + 1 < len(starts) else marks["end"] - len(dark) / 60
    print(f"{start:6.2f}  {line['duration']:.2f}s of {end - start:.2f}s  {line['text']}")
    assert start + line["duration"] <= end, f"line {i + 1} runs past its step"

inputs, graph = [], []
for i, (start, line) in enumerate(zip(starts, lines)):
    inputs += ["-i", str(root / "voice" / line["clip"])]
    graph.append(f"[{i + 1}]adelay={round(start * 1000)}:all=1[a{i}]")
graph.append("".join(f"[a{i}]" for i in range(len(lines))) + f"amix=inputs={len(lines)}:normalize=0,apad[out]")
subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(root / "hero-silent.mp4"), *inputs, "-filter_complex", ";".join(graph),
                "-map", "0:v", "-map", "[out]", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-shortest",
                "-movflags", "+faststart", str(root / "hero-demo.mp4")], check=True)
print("Wrote", root / "hero-demo.mp4")
