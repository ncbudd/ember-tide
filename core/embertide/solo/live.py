"""Beds this phone moves itself: every change goes straight to the bed (a dock's own service, the home Wi-Fi, Bluetooth),
so the phone has to be on through the night.

Some of them can also keep a plan themselves (`shelf`: an Eight Sleep Pod with free-sleep, an OOLER). Then the rest of the
night and the coming week are written there too, and the night goes on when the phone is off, away or broken."""

from __future__ import annotations

import asyncio
import json
import logging
from typing import Protocol

import httpx

from ..drivers.base import BedFrame, Cap, CommandError
from .plan import TOL_C, Step, value_at
from .planner import OWN, SETUP, Planner

log = logging.getLogger("embertide.solo")
KEY = "solo_live"
CALM_S = 300.0
LET_GO_S = 3.0                                           # how long someone waits for the old bed's connection to end
CHARGER_EARLY_S, CHARGER_LATE_S = 5400, 3 * 3600      # the phone goes on the charger this near bedtime: getting into bed


class Shelf(Protocol):
    """Where a bed keeps the plan itself."""
    async def put(self, keeper: "LiveKeeper", now: float) -> bool: ...      # True when something had to be written
    async def give_back(self, keeper: "LiveKeeper") -> None: ...            # the person's own schedule, as it was


class PhoneBed:
    """The bed this phone looks after, whichever kind it is. The rest of the core only ever sees this one, so the kind can
    change without starting again."""

    def __init__(self, inner) -> None:
        self.inner = inner
        self.keeper: LiveKeeper | None = None            # only for beds the phone moves itself
        self.running = False
        self.parked = False                              # a server moves this bed now (leave.py)
        self.calm = False                                # nothing goes on and nobody looks: ask the bed only now and then
        self.hurry = False                               # just opened: the last reading holds until the bed has been asked again
        self._normal: float | None = None
        self._nap = asyncio.Event()
        self._task: asyncio.Task | None = None

    def __getattr__(self, name: str):
        return getattr(self.__dict__["inner"], name)

    async def start(self) -> None:
        self.running = True
        await self._begin()

    async def stop(self) -> None:
        self.running = False
        self._end()
        await self.inner.stop()

    async def _begin(self) -> None:
        if hasattr(self.inner, "pause"):                 # Orion's has its own pace (keeper.pace)
            await self.inner.start()
        else:
            self._task = asyncio.create_task(self._run())

    def _end(self) -> None:
        task, self._task = self._task, None
        if task:
            task.cancel()

    async def _run(self) -> None:
        f = self.inner.latest()
        if f is not None and f.online:                   # read a moment ago, while it was set up
            await self._wait()
        while True:
            await self.look_once()
            await self._wait()

    async def _wait(self) -> None:
        """Until the next look, or until someone opens the app."""
        try:
            await asyncio.wait_for(self._nap.wait(), self.inner.poll_s)
        except asyncio.TimeoutError:
            pass
        self._nap.clear()

    async def look_once(self) -> None:
        await self.inner._poll_once()
        if self.hurry:
            self.hurry, self.inner.poll_s = False, self._normal
        if self.calm and hasattr(self.inner, "let_be"):
            await self.inner.let_be()                    # by day its own app may want to talk to it

    def set_calm(self, calm: bool) -> None:
        if calm == self.calm or hasattr(self.inner, "pause"):
            return
        self.calm = calm
        if calm:
            self._normal = self._normal if self.hurry else self.inner.poll_s
            self.hurry, self.inner.poll_s = False, max(self._normal, CALM_S)
        else:
            self.hurry = True
            self._nap.set()

    async def use(self, inner) -> None:
        if inner is self.inner:
            return
        old, self.inner, self.keeper = self.inner, inner, None
        self.calm = self.hurry = False
        if self.running:
            self._end()
            # a Bluetooth bed out of reach is let go of when its last question has run out; nobody has to wait for that
            ending = asyncio.ensure_future(old.pause() if hasattr(old, "pause") else old.stop())
            ending.add_done_callback(lambda t: t.cancelled() or t.exception())
            await asyncio.wait({ending}, timeout=LET_GO_S)
            await self._begin()

    def latest(self) -> BedFrame | None:
        return self.inner.latest()

    def status(self) -> dict:
        return self.inner.status()

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None, fan_pct: int | None = None) -> bool:
        if self.parked:
            raise CommandError("your server moves the bed now")
        # the fan's speed goes on only to a bed that lists FAN_SPEED (this one lists what the bed inside does)
        fan = {"fan_pct": fan_pct} if Cap.FAN_SPEED in getattr(self.inner, "capabilities", ()) else {}
        if self.keeper is None:
            return await self.inner.set_zone(zone, on=on, temp_c=temp_c, **fan)
        if not self.keeper.on() or zone not in self.keeper.setup.get("sides", []):
            raise CommandError("that side isn't this phone's to set")
        on, temp_c = self.keeper.want(on, temp_c)
        f = self.inner.latest()
        z = f.zones.get(zone) if f is not None and f.online else None
        if self.keeper.shelf is not None and z is not None and z.on == on and (not on or temp_c is None or (
                z.setpoint_c is not None and abs(z.setpoint_c - temp_c) < self.keeper.near_c)):
            return True                                  # the bed's own plan has done it
        if not on and z is not None and z.on and getattr(self.keeper.shelf, "write_first", False):
            try:
                await self.keeper.sync(self.keeper.clock.now_ts())   # while it is still on (Off tonight changed the plan)
            except Exception:  # noqa: BLE001  (a plan that can't be written must never keep the bed from turning off)
                log.info("the plan wasn't written before turning off", exc_info=True)
        return await self.inner.set_zone(zone, on=on, temp_c=temp_c, **fan)


class LiveKeeper(Planner):
    near_c = 0.35                                        # half a °F step: the bed can't be set any closer

    def __init__(self, controller, bed: PhoneBed, shelf: Shelf | None = None) -> None:
        super().__init__(controller, bed)
        self.shelf = shelf
        d = self.store.get(KEY) or {}
        self.steps = [Step(int(a), t) for a, t in d.get("steps", [])]
        self.key, self.sig, self.later = d.get("key"), d.get("sig"), d.get("later", {})
        self.kept: dict = d.get("kept", {})              # what the bed keeps by our doing (the shelf's own form)
        self.kept_ok = bool(d.get("kept_ok"))
        self.saved: dict | None = None
        self.retry_at, self.fails, self.uploads = 0.0, 0, 0
        self.charging: bool | None = None
        self.charged_night: str | None = d.get("charged_night")
        bed.keeper = self

    def on(self) -> bool:
        return bool(self.setup.get("on"))

    def want(self, on: bool, temp: float | None) -> tuple[bool, float | None]:
        """The plan's own value when the bed keeps it and it is close enough, so the two never pull at each other."""
        cur = value_at(self.steps, self.clock.now_ts()) if self.shelf is not None else None
        if on and isinstance(cur, float) and temp is not None and abs(cur - temp) <= TOL_C + 0.15:
            return True, cur
        return on, temp

    async def sync(self, now: float) -> None:
        async with self.turn:
            if not self.on():
                return
            self.plan(now)
            self.timer(now)
            self.bed.set_calm(self.open_until <= now and not self.phone_view(now)["awake"])
            if self.shelf is not None and now >= self.retry_at:
                f = self.bed.latest()
                if f is not None and f.online:
                    try:
                        if await self.shelf.put(self, now):
                            self.uploads += 1
                        self.kept_ok, self.error, self.fails, self.retry_at = True, None, 0, 0.0
                    except (httpx.HTTPError, CommandError, ValueError, KeyError, TypeError, asyncio.TimeoutError) as ex:
                        self.fails += 1
                        self.kept_ok = False
                        why = getattr(self.shelf, "blocked", None)
                        self.error = why or "Couldn't save tonight's plan on the bed"
                        self.retry_at = now + min(600, 15 * 2 ** min(self.fails, 6))
                        log.warning("the plan was not saved on the bed: %s", type(ex).__name__)
            self.persist()

    def timer(self, now: float) -> None:
        """When the bed may turn itself off, for one with a timer of its own (BedJet)."""
        if hasattr(self.bed.inner, "off_at"):
            self.bed.inner.off_at = next((float(s.at) for s in self.steps if s.at > now and s.temp is None), None)

    def charger(self, on: bool, now: float) -> bool:
        """The phone went on or off its charger. Around bedtime, going on starts the night (when chosen in the setup), once
        a night. True when it did."""
        was, self.charging = self.charging, on
        if not on or was is not False or not self.on() or self.setup.get("start_by") != "charger":
            return False
        e = self.c.engines[self.person().id]
        n, s = e.night, e.s
        if n is None or s.skip or s.ended or self.charged_night == s.key or not n.bedtime - CHARGER_EARLY_S <= now <= min(n.bedtime + CHARGER_LATE_S, n.wake - 7200):
            return False
        self.charged_night = s.key
        e.tonight(now, "start_now", source="charger")
        return True

    def unsent(self, now: float) -> bool:
        return self.shelf is not None and not self.kept_ok and self.fails < 6

    def trouble(self, now: float) -> str | None:
        f = self.bed.latest()
        if f is None or not f.online:
            return "Can't reach your bed. Trying again"
        if blocked := getattr(self.shelf, "blocked", None):
            return blocked
        n = self.c.engines[self.person().id].night
        if self.shelf is None and self.charging is False and n is not None and n.bedtime - 1800 <= now < n.wake - 1800:
            return "Put this phone on its charger: it moves your bed tonight"
        return None

    def persist(self) -> None:
        d = {"steps": [[s.at, s.temp] for s in self.steps], "key": self.key, "sig": self.sig, "later": self.later, "kept": self.kept,
             "kept_ok": self.kept_ok, "charged_night": self.charged_night}
        if d != self.saved:
            self.store.put(KEY, d)
            self.saved = json.loads(json.dumps(d))

    async def let_go(self, for_server: bool = False) -> None:
        """Give the bed back: its own schedule as it was. Raises when the bed can't be reached. Called with `turn` held.
        `for_server`: a server moves the bed from now on, so its own schedule must not run next to that."""
        if self.shelf is not None:
            await self.shelf.give_back(self, **({"off": True} if for_server and hasattr(self.shelf, "quiet") else {}))
        self.forget()

    def forget(self) -> None:
        s = {**self.setup, "on": False}
        if self.kept and any(k in s for k in OWN):             # not given back: how to tell later that it still has our plan
            s["ours"] = self.kept
        self.steps, self.later, self.kept, self.kept_ok, self.sig = [], {}, {}, False, None
        self.persist()
        self.store.put(SETUP, s)

    def view(self, now: float) -> dict:
        ahead = [s for s in self.steps if s.at > now + 45]
        return {"on": self.on(), "waiting": len(ahead), "missing": 0 if self.shelf is None or self.kept_ok else len(ahead),
                "tonight": [{"at": s.at, "temp_c": s.temp, "sent": self.shelf is not None and self.kept_ok} for s in self.coming(now)],
                "nights": sorted(self.later), "away_in_orion": False, "other_phone": False, "error": self.error, "now_c": self.now_c(now),
                "note": getattr(self.shelf, "note", None)}
