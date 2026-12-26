"""The bed maker's own sleep staging for a night (Orion scores each night in its cloud; any driver with `fetch_stages`).

It used to be read only when someone opened that night on the Sleep screen. Now it is also read by itself once a
night is over, so the stages are there in the morning. Either way a night is read until what came back is complete:
empty (still being scored) or still being recorded means "ask again later".
"""

from __future__ import annotations

import asyncio
import logging
import time
from datetime import timedelta

from .engine.rhythm import night_date
from .engine.summary import night_window

log = logging.getLogger(__name__)

RETRY_S = 15 * 60            # a night someone is looking at: not more often than this
AUTO_WAITS_S = (15 * 60, 30 * 60, 3600, 2 * 3600, 4 * 3600, 6 * 3600)   # by itself: slower each time it comes back empty
FIRST_S = 90                 # after the server starts
SWEEP_S = 10 * 60
LABEL = "Orion · cloud sleep staging"


class BedSleep:
    def __init__(self, controller) -> None:
        self.c = controller
        self.done: set[str] = set()              # nights whose staging is complete
        self.last: dict[str, float] = {}         # when each other night was last asked for
        self.tries: dict[str, int] = {}          # how often the automatic read came back without a complete night
        self.asking: dict[str, asyncio.Future] = {}   # nights being read right now

    def forget(self) -> None:
        """Another bed or another account from here on: nothing read so far says anything about it."""
        for seen in (self.done, self.last, self.tries):
            seen.clear()

    def _fetcher(self):
        return getattr(self.c.driver, "fetch_stages", None)

    async def fetch(self, p, d, win, auto: bool = False) -> bool:
        """Read that night's staging if it is due. True when a complete night was stored."""
        fetch = self._fetcher()
        key = f"{p.id}:{d.isoformat()}"
        if fetch is None or key in self.done:
            return False
        if key in self.asking:                    # being read this moment (the loop, or someone else looking): wait
            return await asyncio.shield(self.asking[key])    # for it, so what is shown next has it
        mono = time.monotonic()
        wait = AUTO_WAITS_S[min(self.tries.get(key, 0), len(AUTO_WAITS_S) - 1)] if auto else RETRY_S
        if mono - self.last.get(key, -1e9) < wait:
            return False
        self.last[key] = mono
        mine = self.asking[key] = asyncio.get_running_loop().create_future()
        try:
            got = await self._read(fetch, key, p, d, win, auto)
        except BaseException:
            got = False
            raise
        finally:
            del self.asking[key]
            mine.set_result(got)
        return got

    async def _read(self, fetch, key: str, p, d, win, auto: bool) -> bool:
        try:
            segs = await fetch(d.isoformat(), p.zone, win)
        except Exception as e:  # noqa: BLE001
            log.debug("the bed maker's sleep staging for %s could not be read: %s", key, e)
            segs = None
        if segs:
            # a session may begin before the night's window: it is replaced too when the night is read again
            self.c.store.put_stages(p.id, "orion", LABEL, segs,
                                    min(win[0], segs[0]["start"]), max(win[1], segs[-1]["end"]))
            # still being recorded, or the night isn't over (after a time out of bed Orion starts another
            # session): read it again later
            if not getattr(segs, "in_progress", False) and self.c.clock.now_ts() - win[1] > 60:
                self.done.add(key)
                self.tries.pop(key, None)
                return True
        if auto:
            self.tries[key] = self.tries.get(key, 0) + 1
        return False

    def over(self, p, d) -> bool:
        """Is that night finished for this person? An earlier night always is; last night once the engine is done with
        it (they got up) or has moved on to the next one."""
        e = self.c.engine_for(p.id)
        if e.s.key is None or e.s.key != d.isoformat():
            return d < night_date(self.c.clock.now())
        return e.s.state == "done" or (not e.s.started and self.c.clock.now_ts() > (e.night.end if e.night else 0))

    def due(self) -> list[tuple]:
        """Last night and the one before, for everyone, where they are over and not complete yet."""
        if self._fetcher() is None:
            return []
        now, tz = self.c.clock.now_ts(), self.c.clock.tz
        d0 = night_date(self.c.clock.now())
        old = (d0 - timedelta(days=3)).isoformat()
        for seen in (self.last, self.tries):                  # nights no longer asked for
            for k in [k for k in seen if k.rsplit(":", 1)[-1] < old]:
                del seen[k]
        out = []
        for p in self.c.household.people:
            # a side lent to a guest, left alone, or not slept on (one person has the whole bed): whoever lay there,
            # it wasn't this person's night
            if p.zone in self.c.household.guest or self.c.hands_off(p.id) or self.c.engine_for(p.id).s.state == "whole_bed":
                continue
            for d in (d0, d0 - timedelta(days=1)):
                if f"{p.id}:{d.isoformat()}" in self.done or not self.over(p, d):
                    continue
                win = night_window(p, d, tz, now)
                if win and win[1] > win[0]:
                    out.append((p, d, win))
        return out

    async def sweep(self) -> int:
        got = 0
        for p, d, win in self.due():
            got += bool(await self.fetch(p, d, win, auto=True))
        return got

    async def run(self) -> None:
        await asyncio.sleep(FIRST_S)
        while True:
            try:
                await self.sweep()
            except Exception:  # noqa: BLE001
                log.exception("reading the bed maker's sleep staging failed")
            await asyncio.sleep(SWEEP_S)
