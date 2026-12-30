"""Start the server for the iPhone app's tests with its clock already at a set time: `serve.py 2026-12-30T12:00`.

A server started after midnight is still inside "last night" (a night runs from noon to noon), so the minutes before
the tests set the clock would count as a night that nobody slept. The time is local to ET_TZ (New York's when that is
empty: a server that has yet to be told its zone); everything else is `python -m embertide` with the same environment.
"""
import os
import runpy
import sys
from datetime import datetime
from zoneinfo import ZoneInfo

from embertide import clock


def main(when: str) -> None:
    at = datetime.fromisoformat(when).replace(tzinfo=ZoneInfo(os.environ.get("ET_TZ") or "America/New_York")).timestamp()
    made = clock.Clock.__init__

    def at_that_time(self, *a, **k):
        made(self, *a, **k)
        if type(self) is clock.Clock:                      # the running clock, not a test's fixed one
            self.jump_to(at)
    clock.Clock.__init__ = at_that_time
    sys.argv = ["embertide"]
    runpy.run_module("embertide", run_name="__main__")


if __name__ == "__main__":
    main(sys.argv[1])
