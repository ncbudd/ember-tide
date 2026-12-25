"""An Eight Sleep Pod with free-sleep keeps a schedule of its own per side and weekday: when to turn on, temperatures at
clock times, when to turn off. Tonight and the coming week are written there, so the Pod carries on without the phone.

  GET/POST /api/schedules   {left: {monday: {power: {on, off, onTemperature, enabled}, temperatures: {"23:05": 66}, alarm}}}
  GET      /api/settings    {timeZone, left: {name, awayMode}, ...}

Clock times earlier than the turn-on time belong to the morning after. The Pod's alarm settings are never sent back to it.
With a side away, free-sleep runs no schedule for it; with either side away, it applies every change to both sides.
A side the Pod turns on stays on for 12 hours at most, unless something turns it on again."""

from __future__ import annotations

import logging
from datetime import datetime
from zoneinfo import ZoneInfo

import httpx

from ..drivers.base import CommandError
from ..drivers.free_sleep import _c_to_f
from .plan import DAYS, Step
from .planner import SETUP

log = logging.getLogger("embertide.solo")
OFF_DAY = {"temperatures": {}, "power": {"enabled": False}}
AWAY_CHECK_S = 300
AWAY_MINE = "Away mode is on for your side in free-sleep, so your Pod won't run the plan by itself. Turn it off in free-sleep."
AWAY_OTHER = "Away mode is on for one side in free-sleep. While it is, free-sleep moves both sides together."
LONG = "Your Pod turns a side off after 12 hours, so it can't run all of a longer night by itself."


class Tell(CommandError):
    """Why the Pod doesn't keep the plan, in words for the person."""


def _without_alarms(week: dict) -> dict:
    """Days as they are saved and sent back: never the alarm, which the person may change meanwhile."""
    return {d: {k: v for k, v in day.items() if k != "alarm"} for d, day in week.items()}


def pod_day(steps: list[Step], tz: ZoneInfo, now: float = 0.0) -> tuple[str, dict] | None:
    """One night's steps as (weekday, that day's schedule), or None when nothing turns on. A Pod's day turns on once and
    off once: with a break in between (off for an hour), it is the stretch after the break, or the one running now."""
    runs: list[list[Step]] = []
    for s in steps:
        if s.temp is not None and (not runs or runs[-1][-1].temp is None):
            runs.append([s])
        elif runs and runs[-1][-1].temp is not None:
            runs[-1].append(s)
    runs = [r for r in runs if r[-1].temp is not None or r[-1].at > now]
    if not runs:
        return None
    run = runs[0]
    on, off = run[0], run[-1]
    end = off.at if off.temp is None else run[-1].at + 3600
    if end - on.at >= 86400 - 600:
        return None

    def hm(t: float) -> str:
        return datetime.fromtimestamp(t, tz).strftime("%H:%M")
    temps = {hm(s.at): _c_to_f(s.temp) for s in run[1:] if s.temp is not None}
    day = DAYS[datetime.fromtimestamp(on.at, tz).weekday()]
    return day, {"temperatures": temps, "power": {"enabled": True, "on": hm(on.at), "off": hm(end), "onTemperature": _c_to_f(on.temp)}}


def same_ahead(old: dict | None, new: dict, now: float, tz: ZoneInfo) -> bool:
    """Does a day already on the Pod still say the right thing from now on? What has passed doesn't matter, so a running
    night isn't written again at every step."""
    if old == new:
        return True
    a, b = (old or {}).get("power") or {}, new["power"]
    if not (a.get("enabled") and b["enabled"]) or (a["on"], a["off"]) != (b["on"], b["off"]):
        return False

    def ahead(d: dict) -> dict:
        def m(hm: str) -> int:
            return (int(hm[:2]) * 60 + int(hm[3:]) - int(b["on"][:2]) * 60 - int(b["on"][3:])) % 1440
        at = m(datetime.fromtimestamp(now, tz).strftime("%H:%M"))
        if at > m(b["off"]):
            return {"on": d["power"]["onTemperature"], **d["temperatures"]}      # it hasn't begun
        return {k: v for k, v in d["temperatures"].items() if m(k) > at}
    return ahead(old) == ahead(new)


def _min(hm: str) -> int:
    return int(hm[:2]) * 60 + int(hm[3:])


def still_ours(has: dict, ours: dict | None) -> bool:
    """Does this side still follow what we last wrote, or did someone change it since (in free-sleep)?"""
    return bool(ours) and all(v["power"].items() <= (has[d].get("power") or {}).items() and v.get("temperatures", {}) == (has[d].get("temperatures") or {})
                              for d, v in ours.items())


class PodPlan:
    def __init__(self, url: str, transport=None) -> None:
        self._http = httpx.AsyncClient(base_url=url.rstrip("/"), timeout=10.0, transport=transport)
        self.tz: ZoneInfo | None = None
        self.blocked: str | None = None                # why the Pod doesn't run the plan (away mode)
        self.note: str | None = None                   # something about this Pod the person should know
        self._away: str | None = None
        self._looked = float("-inf")

    async def _get(self, path: str) -> dict:
        r = await self._http.get(path)
        r.raise_for_status()
        d = r.json()
        if not isinstance(d, dict):
            raise CommandError("The Pod gave an answer this app doesn't know.")
        return d

    async def names(self) -> dict[str, str]:
        """What the two sides are called on the Pod."""
        s = await self._get("/api/settings")
        return {k: str((s.get(k) or {}).get("name") or "") for k in ("left", "right")}

    async def _look(self, sides: list[str], now: float) -> None:
        """The Pod's time zone and away mode."""
        s = await self._get("/api/settings")
        try:
            self.tz = ZoneInfo(s.get("timeZone"))
        except Exception:  # noqa: BLE001
            raise CommandError("The Pod has no time zone set, so it can't follow a schedule. Set it in free-sleep.") from None
        away = [k for k in ("left", "right") if (s.get(k) or {}).get("awayMode")]
        blocked = AWAY_MINE if all(x in away for x in sides) else None
        other = AWAY_OTHER if away and not blocked else None
        if other and other != self._away:
            log.warning("%s", other)
        self.blocked, self._away, self._looked = blocked, other, now

    async def put(self, keeper, now: float) -> bool:
        setup = keeper.setup
        looked = self.tz is None or self.blocked is not None or now - self._looked >= AWAY_CHECK_S
        if looked:
            await self._look(setup["sides"], now)
        if self.blocked:
            self.note = self.blocked
            raise Tell(self.blocked)
        week = self.week(keeper, now)
        change = {d: v for d, v in week.items() if not same_ahead(keeper.kept.get(d), v, now, self.tz)}
        if change and not looked:                             # (before writing, whether the Pod will run it)
            await self._look(setup["sides"], now)
            if self.blocked:
                self.note = self.blocked
                raise Tell(self.blocked)
        long = any(v["power"]["enabled"] and (_min(v["power"]["off"]) - _min(v["power"]["on"])) % 1440 > 720 for v in week.values())
        self.note = " ".join(x for x in (self._away, LONG if long else None) if x) or None
        if "pod_schedule" not in setup or "ours" in setup:    # the person's own, from before our first change
            has = await self._get("/api/schedules")
            kept, ours = setup.get("pod_schedule") or {}, setup.pop("ours", None)
            setup["pod_schedule"] = {s: kept[s] if s in kept and still_ours(has[s], ours) else _without_alarms(has[s]) for s in setup["sides"]}
            keeper.store.put(SETUP, setup)
        if not change:
            return False
        r = await self._http.post("/api/schedules", json={s: change for s in setup["sides"]})
        r.raise_for_status()
        keeper.kept = {**keeper.kept, **change}
        return True

    def week(self, keeper, now: float) -> dict[str, dict]:
        """Every weekday's schedule: tonight as it is now, the coming nights as planned, nothing on the days between."""
        out: dict[str, dict] = {}
        tonight = [*self._began(keeper, now), *[s for s in keeper.steps if s.at > now]]
        n = keeper.c.engines[keeper.person().id].night
        if n is not None and now < n.end and pod_day(tonight, self.tz, now) is None:
            out[DAYS[n.date.weekday()]] = OFF_DAY               # off tonight: next week's plan for this weekday must wait
        for steps in [tonight, *[[Step(int(a), t) for a, t in keeper.later[d]["steps"]] for d in sorted(keeper.later)]]:
            got = pod_day(steps, self.tz, now)
            if got and got[0] not in out:
                out[got[0]] = got[1]
        return {d: out.get(d, OFF_DAY) for d in DAYS}

    def _began(self, keeper, now: float) -> list[Step]:
        """The night that is running: the Pod's day has to keep the moment it turned on (times before it mean tomorrow)."""
        cur = [s for s in keeper.steps if s.at <= now]
        if not cur or cur[-1].temp is None:
            return []
        n = keeper.c.engines[keeper.person().id].night
        first = min(cur[-1].at, int(min(n.precool, n.phases[0].start))) if n is not None else cur[-1].at
        return [Step(first // 60 * 60, cur[-1].temp)]

    quiet = True                                          # the person's own schedule can come back switched off

    async def give_back(self, keeper, off: bool = False) -> None:
        """The person's own days as they were. `off`: a server moves the Pod from now on, so nothing of its own may run:
        free-sleep's temperature jobs don't look at `enabled`, so they are cleared too, and the saved copy is kept for
        when the Pod really is given back."""
        own = keeper.setup.get("pod_schedule")
        if off and not own:                                   # nothing was written yet
            has = await self._get("/api/schedules")
            own = {s: _without_alarms(has[s]) for s in keeper.setup["sides"]}
            keeper.store.put(SETUP, {**keeper.setup, "pod_schedule": own})
        if not own:
            return
        send = {s: _without_alarms(week) for s, week in own.items()}       # (a copy saved by an older version has them)
        if off:
            send = {s: {d: {**v, "temperatures": {}, "power": {**(v.get("power") or {}), "enabled": False}} for d, v in week.items()}
                    for s, week in send.items()}
        r = await self._http.post("/api/schedules", json=send)
        r.raise_for_status()
        if off:
            keeper.kept = {d: OFF_DAY for d in DAYS}          # what the Pod holds now is our doing (live.forget)
        else:
            keeper.store.put(SETUP, {k: v for k, v in keeper.setup.items() if k != "pod_schedule"})
