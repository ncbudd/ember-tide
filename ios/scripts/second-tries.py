"""Name every test that failed at first and passed when it was run once more, as a warning on the GitHub run.

    python3 second-tries.py build/log.txt [more logs]
"""
import re
import sys
from pathlib import Path

CASE = re.compile(r"Test Case '-\[(?:\w+\.)?(\w+) (\w+)\]' (passed|failed) \(")
ERROR = re.compile(r"error: -\[(?:\w+\.)?(\w+) (\w+)\] : (.*)")


def second_tries(log: str) -> list[tuple[str, str]]:
    """(test, what went wrong the first time) for each test that only passed the second time."""
    results: dict[str, list[str]] = {}
    wrong: dict[str, str] = {}
    for line in log.splitlines():
        if m := CASE.search(line):
            results.setdefault(f"{m[1]}/{m[2]}", []).append(m[3])
        elif m := ERROR.search(line):
            wrong.setdefault(f"{m[1]}/{m[2]}", m[3].strip())
    return [(t, wrong.get(t, "")) for t, r in results.items() if r[0] == "failed" and r[-1] == "passed"]


if __name__ == "__main__":
    found = 0
    for name in sys.argv[1:]:
        where = Path(name)
        if not where.exists():
            continue
        for test, why in second_tries(where.read_text(encoding="utf-8", errors="replace")):
            found += 1
            print(f"::warning title=Passed only the second time::{where.stem}: {test}: {why[:300]}")
    print(f"{found} test(s) passed only the second time")
