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
RECORDING_RETRY_S = 2 * 60   # ... sooner while the maker is still recording it: it may be ended in the maker's app any moment
ENDED_RETRY_S = 60           # after we asked the maker to end its recording: look again this soon ...
ENDED_FOR_S = 15 * 60        # ... for this long; then back to the usual waits
END_WITHIN_S = 12 * 3600     # the maker's recording is ended only this soon after the night: never days later
END_SURE_S = 40 * 60         # a night that ended on an "empty" reading: its recording is ended this long after the side
#                              went empty, not before (most strips that lose a sleeper have them again by then)
SOON_S = 60                  # the loop looks again this soon while a night is over here and still being recorded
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
        self.recording: set[str] = set()         # nights the maker was still recording when last read
        self.ended: dict[str, float] = {}        # nights whose recording we asked the maker to end, and when

    def forget(self) -> None:
        """Another bed or another account from here on: nothing read so far says anything about it."""
        for seen in (self.done, self.last, self.tries, self.recording, self.ended):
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
        wait = (AUTO_WAITS_S[min(self.tries.get(key, 0), len(AUTO_WAITS_S) - 1)] if auto
                else RECORDING_RETRY_S if key in self.recording else RETRY_S)
        if auto and key in self.recording:
            wait = AUTO_WAITS_S[0]                   # being recorded, not "nothing yet": no growing waits
        if mono - self.ended.get(key, -1e9) < ENDED_FOR_S:
            wait = min(wait, ENDED_RETRY_S)          # we just asked the maker to close it: its stages are about to come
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
        was = self.c.erased.get(p.id)
        try:
            segs = await fetch(d.isoformat(), p.zone, win)
        except Exception as e:  # noqa: BLE001
            log.debug("the bed maker's sleep staging for %s could not be read: %s", key, e)
            segs = None
        if self.c.erased.get(p.id) != was:            # they deleted everything about themselves meanwhile (erase.py)
            return False
        if segs is not None:
            (self.recording.add if getattr(segs, "in_progress", False) else self.recording.discard)(key)
            if key in self.recording:
                await self._end_recording(key, p, d, win)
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

    async def _end_recording(self, key: str, p, d, win) -> None:
        """The night is over here and the maker still records it: end its recording too, if this person chose that
        (settings.end_maker_session) and the bed has a way. Once a night, and never under someone who is in bed."""
        end = getattr(self.c.driver, "end_sleep_session", None)
        now = self.c.clock.now_ts()
        if (end is None or key in self.ended or not getattr(p.settings, "end_maker_session", False) or not self.over(p, d)
                or now - win[1] > END_WITHIN_S):
            return
        e = self.c.engine_for(p.id)
        fused = (getattr(self.c, "fused", None) or {}).get(p.zone) or {}
        if fused.get("present") is not False or getattr(e.s, "back_on", None) is not None or e.s.override or e.s.flash:
            return                                # in bed (or nothing says they aren't), or the side is on again: not now
        up = getattr(e.s, "up_since", None)
        if up is not None and now - up < END_SURE_S:
            return                                # the night ended because the bed read empty, which a bed strip also
            #                                       does under a still sleeper (night.py): not until that is unlikely
        self.ended[key] = time.monotonic()        # before the call: one try a night, whatever comes of it
        try:
            ok = bool(await end())
        except Exception as ex:  # noqa: BLE001
            log.warning("the bed maker's sleep recording for %s could not be ended: %s", key, ex)
            ok = False
        self.c.store.event(now, "maker_session_ended", p.id, "system", ok=ok, night=d.isoformat())

    def still_recording(self, p, d) -> bool:
        """The night is over here, but the maker hasn't closed its own recording of it (Orion ends a session by itself
        some time after the bed is empty, or when it is ended in Orion's app; its API has no way to end one)."""
        return f"{p.id}:{d.isoformat()}" in self.recording and self.over(p, d)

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
        self.recording = {k for k in self.recording if k.rsplit(":", 1)[-1] >= old}
        self.ended = {k: v for k, v in self.ended.items() if k.rsplit(":", 1)[-1] >= old}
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
            key = f"{p.id}:{d.isoformat()}"
            if key in self.recording:             # known to be recording still, and they were in bed when last read:
                await self._end_recording(key, p, d, win)      # ended as soon as the side is empty, not at the next read
            got += bool(await self.fetch(p, d, win, auto=True))
        return got

    async def run(self) -> None:
        await asyncio.sleep(FIRST_S)
        while True:
            try:
                await self.sweep()
            except Exception:  # noqa: BLE001
                log.exception("reading the bed maker's sleep staging failed")
            await asyncio.sleep(self.next_sweep_s())

    def next_sweep_s(self) -> float:
        """Sooner while a night that is over here is still being recorded by the maker (or we just asked it to stop)."""
        mono = time.monotonic()
        soon = (self.recording or any(mono - t < ENDED_FOR_S for t in self.ended.values())
                or (getattr(self.c.driver, "end_sleep_session", None) is not None
                    and any(getattr(p.settings, "end_maker_session", False) for p in self.c.household.people)))
        return SOON_S if soon else SWEEP_S
