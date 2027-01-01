#!/usr/bin/env python3
"""Prints the id of an iPhone simulator on this Mac: the newest iOS, and a regular-size phone when there is one.
`--store iPhone` and `--store iPad`: the largest one instead, whose pictures the App Store asks for.
Reads `xcrun simctl list devices available -j` on standard input."""
import json
import re
import sys

devices = json.load(sys.stdin)["devices"]
store = sys.argv[sys.argv.index("--store") + 1] if "--store" in sys.argv else None
best = None
for runtime, items in devices.items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in items:
        name = d.get("name", "")
        if not name.startswith(store or "iPhone") or not d.get("isAvailable", True):
            continue
        plain = bool(re.fullmatch(r"iPhone \d+", name))          # not Pro, Plus, mini, SE, e
        if store:
            plain = "Pro Max" in name if store == "iPhone" else "iPad Pro 13" in name
        number = int(re.search(r"\d+", name).group()) if re.search(r"\d+", name) else 0
        key = (version, plain, number)
        if best is None or key > best[0]:
            best = (key, d["udid"], name, runtime)
if best is None:
    sys.exit(f"no {store or 'iPhone'} simulator on this machine")
print(best[1])
print(f"{best[2]} on {best[3]}", file=sys.stderr)
