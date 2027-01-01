#!/usr/bin/env python3
"""Checks the texts in ios/STORE.md against App Store Connect's limits: `check-store.py`."""
import re
import sys
from pathlib import Path

LIMITS = {"Name": 30, "Subtitle": 30, "Promotional text": 170, "Description": 4000, "Keywords": 100,
          "What's New": 4000, "Review notes": 4000}

text = (Path(__file__).parent.parent / "STORE.md").read_text(encoding="utf-8")
parts = dict(re.findall(r"^## (.+?)\n\n(.+?)(?=\n## |\Z)", text, re.M | re.S))
bad = False
for name, limit in LIMITS.items():
    # App Store Connect counts bytes for the keywords and characters for the rest
    said = parts.get(name, "").strip()
    length = len(said.encode()) if name == "Keywords" else len(said)
    fine = 0 < length <= limit
    bad = bad or not fine
    print(f"{'ok   ' if fine else 'WRONG'} {name}: {length} of {limit}")
sys.exit(bad)
