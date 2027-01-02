"""Start the server for the iPhone app's tests with its clock already at a set time: `serve.py 2026-12-30T12:00`.

A server started after midnight is still inside "last night" (a night runs from noon to noon), so the minutes before
the tests set the clock would count as a night that nobody slept. The time is local to ET_TZ (New York's when that is
empty: a server that has yet to be told its zone); everything else is `python -m embertide` with the same environment.

It also takes a message to send to a person's phones, so that a test need not wait for a night to bring one about:
`POST /api/notify/me/push/say?person=p1 {"kind", "title", "body", "actions": [{"label", "act"}], …}`. From there on it is
the server's own notifier. `expires_in` (seconds from now) stands in for the end of the night.

Without a time the clock is left alone: that is how the public demo (ET_DEMO=on) is started. The demo undoes what its
visitors changed every hour, and a run of these tests takes longer than that, so here it waits a day.
"""
import functools
import os
import runpy
import sys
import time
from datetime import datetime
from zoneinfo import ZoneInfo

from embertide import clock, demo, notify_api
from embertide.notify import Action, Message


def say_router(make):
    def build(state):
        r = make(state)

        @r.post("/me/push/say")
        async def say(b: dict, person: str = "p1"):
            n, ends = state.notifier, b.pop("expires_in", None)
            m = Message(**{"person": person, **b, "actions": [Action(**a) for a in b.get("actions", [])]})
            if ends is not None:
                n._expires = lambda _m: int(time.time() + ends)
            try:
                return {"sent": [await n.push(person, d, m) for d in n.devices(person)]}
            finally:
                n.__dict__.pop("_expires", None)
        return r
    return build


def set_clock(when: str) -> None:
    at = datetime.fromisoformat(when).replace(tzinfo=ZoneInfo(os.environ.get("ET_TZ") or "America/New_York")).timestamp()
    made = clock.Clock.__init__

    def at_that_time(self, *a, **k):
        made(self, *a, **k)
        if type(self) is clock.Clock:                      # the running clock, not a test's fixed one
            self.jump_to(at)
    clock.Clock.__init__ = at_that_time


def main(when: str = "") -> None:
    if when:
        set_clock(when)
    demo.demo_reset_loop = functools.partial(demo.demo_reset_loop, every_s=24 * 3600)
    notify_api.build_notify_router = say_router(notify_api.build_notify_router)
    sys.argv = ["embertide"]
    runpy.run_module("embertide", run_name="__main__")


if __name__ == "__main__":
    main(*sys.argv[1:2])
