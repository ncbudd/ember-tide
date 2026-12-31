#!/usr/bin/env python3
"""Prints the Apple Watch simulators the watch's UI tests run in, one to a line as `<id> <label>`: the smallest and the
largest watch of the newest watchOS on this Mac and, with `--oldest`, the smallest watch of the oldest watchOS as well
(when that is another one). Reads `xcrun simctl list devices available -j` on standard input."""
import json
import re
import sys

devices = json.load(sys.stdin)["devices"]
by_version = {}
for runtime, items in devices.items():
    m = re.search(r"watchOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in items:
        name = d.get("name", "")
        size = re.search(r"\((\d+)mm\)", name)
        if not name.startswith("Apple Watch") or not size or not d.get("isAvailable", True):
            continue
        # of two watches the same size, the newer model: no "(2nd generation)", then the higher number
        model = re.search(r"(?:Series|SE|Ultra) (\d+)", name)
        newer = ("generation" not in name, int(model.group(1)) if model else 0)
        by_version.setdefault(version, []).append((int(size.group(1)), newer, d["udid"], name))
if not by_version:
    sys.exit("no Apple Watch simulator on this machine")


def label(name: str, version: tuple) -> str:
    short = re.sub(r"[^a-z0-9]+", "-", name.lower().replace("apple watch", "").replace("generation", "gen")).strip("-")
    return f"{short}-watchos-{version[0]}-{version[1]}"


newest, oldest = max(by_version), min(by_version)
watches = by_version[newest]
small = min(watches, key=lambda w: (w[0], tuple(-x for x in map(int, w[1]))))
large = max(watches, key=lambda w: (w[0], w[1]))
picked = [(small, newest)] + ([(large, newest)] if large[2] != small[2] else [])
if "--oldest" in sys.argv and oldest != newest:
    picked.append((min(by_version[oldest], key=lambda w: (w[0], tuple(-x for x in map(int, w[1])))), oldest))
for watch, version in picked:
    print(watch[2], label(watch[3], version))
    print(f"{watch[3]} on watchOS {version[0]}.{version[1]}", file=sys.stderr)
