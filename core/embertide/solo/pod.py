"""An Eight Sleep Pod with free-sleep keeps a schedule of its own per side and weekday: when to turn on, temperatures at
clock times, when to turn off. Tonight and the coming week are written there, so the Pod carries on without the phone.

  GET/POST /api/schedules   {left: {monday: {power: {on, off, onTemperature, enabled}, temperatures: {"23:05": 66}, alarm}}}
  GET      /api/settings    {timeZone, left: {name, awayMode}, ...}

Clock times earlier than the turn-on time belong to the morning after. The Pod's alarm settings are never touched."""

from __future__ import annotations

from datetime import datetime
from zoneinfo import ZoneInfo

import httpx

from ..drivers.base import CommandError
from ..drivers.free_sleep import _c_to_f
from .plan import DAYS, Step
from .planner import SETUP

OFF_DAY = {"temperatures": {}, "power": {"enabled": False}}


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


def still_ours(has: dict, ours: dict | None) -> bool:
    """Does this side still follow what we last wrote, or did someone change it since (in free-sleep)?"""
    return bool(ours) and all(v["power"].items() <= (has[d].get("power") or {}).items() and v.get("temperatures", {}) == (has[d].get("temperatures") or {})
                              for d, v in ours.items())


class PodPlan:
    def __init__(self, url: str, transport=None) -> None:
        self._http = httpx.AsyncClient(base_url=url.rstrip("/"), timeout=10.0, transport=transport)
        self.tz: ZoneInfo | None = None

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

    async def put(self, keeper, now: float) -> bool:
        setup = keeper.setup
        if self.tz is None:
            name = (await self._get("/api/settings")).get("timeZone")
            try:
                self.tz = ZoneInfo(name)
            except Exception:  # noqa: BLE001
                raise CommandError("The Pod has no time zone set, so it can't follow a schedule. Set it in free-sleep.") from None
        if "pod_schedule" not in setup or "ours" in setup:    # the person's own, from before our first change
            has = await self._get("/api/schedules")
            kept, ours = setup.get("pod_schedule") or {}, setup.pop("ours", None)
            setup["pod_schedule"] = {s: kept[s] if s in kept and still_ours(has[s], ours) else has[s] for s in setup["sides"]}
            keeper.store.put(SETUP, setup)
        week = self.week(keeper, now)
        change = {d: v for d, v in week.items() if not same_ahead(keeper.kept.get(d), v, now, self.tz)}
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
        own = keeper.setup.get("pod_schedule")
        if own:
            if off:
                own = {s: {d: {**v, "power": {**(v.get("power") or {}), "enabled": False}} for d, v in week.items()} for s, week in own.items()}
            r = await self._http.post("/api/schedules", json=own)
            r.raise_for_status()
            keeper.store.put(SETUP, {k: v for k, v in keeper.setup.items() if k != "pod_schedule"})
