"""The bed for the app without a server: Orion's cloud, one person's own side (or the whole bed when it is theirs).

The engine asks for a new temperature every time its curve moves by 0.1 °C. Here most of those need no request: the
plan is already at Orion (keeper.py) and the bed follows it. Only what the plan doesn't cover is sent at once."""

from __future__ import annotations

import logging

from ..drivers.base import CommandError
from ..drivers.orion_cloud import API, OrionCloud, _num, _RateLimited, _why
from .signin import SignInNeeded

log = logging.getLogger("embertide.solo")
ZONE_ID = {"left": "zone_a", "right": "zone_b"}      # zone_a: on your left when you lie in the bed
EVENT_LATE_S = 150          # a planned step gets this long to show up before it is sent by hand


class SoloBed(OrionCloud):
    id = "orion-solo"
    name = "Orion bed (this phone)"

    def __init__(self, token, *, sides: list[str] | None = None, serial: str | None = None, poll_s: float = 20,
                 api: str = API, transport=None, now=None, mono=None) -> None:
        super().__init__("", serial, poll_s=poll_s, token=token, api=api, transport=transport, now=now, mono=mono)
        self.sides = sides or []                    # empty until set up: nothing is ever set
        self.keeper = None
        self._asked: list[float] = []
        self.sent: list[tuple[float, str, bool, float | None]] = []      # what was set by hand (newest 200)
        self.seen: dict[str, tuple[bool, float | None]] = {}             # side -> what it should be at, by our doing
        self.pace = 0.0                                                  # seconds between readings right now (keeper.pace)
        self.relief_until = 0.0                                          # Orion's own max heat / cool runs until then

    @property
    def device_id(self) -> str | None:
        return self._device_id

    async def pause(self) -> None:
        """Another bed is looked after for now. The way to Orion stays open for coming back."""
        task, self._task, self._frame = self._task, None, None
        if task:
            task.cancel()

    async def poll_once(self) -> float:
        try:
            if self._token.how() is None:
                self._state = "sign-in ended" if self._token.ended() else "not signed in"
                return 2.0
            wait = await super().poll_once()
        except SignInNeeded:
            self._state = "sign-in ended" if self._token.ended() else "not signed in"
            return 2.0
        return max(wait, self.pace) if wait > self.poll_s else self.pace or wait

    def latest(self):
        f = self._frame
        if f and self._now() - f.ts >= 3 * max(self.poll_s, self.pace) + 10:
            f.online = False
        return f

    def _parse(self, live: dict):
        r = live.get("thermal_relief")
        end = r.get("end_time") if isinstance(r, dict) else None
        self.relief_until = float(end) / 1000 if _num(end) else 0.0
        return super()._parse(live)

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None) -> bool:
        if zone not in self.sides:
            raise CommandError("that side isn't yours to set from this phone")
        k = self.keeper
        want = (on, temp_c)
        if k is not None:
            v = k.want(zone, on, temp_c)
            if v == "leave":
                return True                          # someone set it elsewhere, or the plan's own step is on its way
            want = v
        now = self._now()
        f = self._frame
        if f is not None and _same(f.zones[zone], *want):
            self.seen[zone] = want
            return True
        try:
            ok = await super().set_zone(zone, on=want[0], temp_c=want[1])
        except SignInNeeded as e:
            raise CommandError(str(e)) from None
        if ok:
            self.seen[zone] = want
            self.sent = [*self.sent[-199:], (now, zone, want[0], want[1])]
        return ok

    async def _req(self, method: str, path: str, **kw) -> dict:
        now = self._now()
        self._asked = [t for t in self._asked if 0 <= now - t < 60]
        self._asked.append(now)
        return await super()._req(method, path, **kw)

    def busy(self) -> int:
        """Requests made in the last minute."""
        now = self._now()
        return sum(1 for t in self._asked if 0 <= now - t < 60)

    # ---------- Orion's schedule and timeline ----------
    async def call(self, method: str, path: str, **kw) -> dict:
        return await self._req(method, path, **kw)

    def zone_ids(self) -> list[str]:
        return [ZONE_ID[s] for s in self.sides]

    async def events(self) -> list[dict]:
        return (await self.call("GET", "/v1/timeline-events", params={"device_id": self._device_id})).get("events") or []

    async def add_event(self, at_iso: str, temp: float | None, label: str) -> str:
        lo, hi = self._range
        act = {"on": False} if temp is None else {"temp": round(min(hi, max(lo, temp)), 1), "on": True}
        r = await self.call("POST", "/v1/timeline-events", json={
            "device_id": self._device_id, "at": at_iso, "zones": [{"id": z, **act} for z in self.zone_ids()], "label": label})
        return str(r["id"])

    async def cancel_events(self, ids: list[str]) -> None:
        for i in range(0, len(ids), 200):
            await self.call("DELETE", "/v1/timeline-events", json={"device_id": self._device_id, "event_ids": ids[i:i + 200]})


def _same(z, on: bool, temp: float | None) -> bool:
    if bool(z.on) != on:
        return False
    return not on or temp is None or (_num(z.setpoint_c) and abs(z.setpoint_c - temp) < 0.05)


__all__ = ["SoloBed", "ZONE_ID", "EVENT_LATE_S", "_RateLimited", "_why", "_same"]
