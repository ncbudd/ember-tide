"""Eight Sleep Pod running free-sleep (github.com/throwaway31265/free-sleep), over its local HTTP API.

free-sleep replaces the Pod's own software (Pod 3, 4 and 5; installing it means opening the Pod, see its README) and
serves a small API on the home network, with no cloud and no sign-in:

  GET  /api/deviceStatus   -> {left: {currentTemperatureF, targetTemperatureF, isOn, secondsRemaining}, right: {...},
                               waterLevel, isPriming, freeSleep: {version}, ...}
  POST /api/deviceStatus   <- a partial of the same shape, e.g. {"left": {"targetTemperatureF": 68, "isOn": true}} -> 204
  GET  /api/settings       -> {timeZone, left: {name, awayMode}, right: {...}}

Temperatures are whole °F, 55-110. Turning a side on gives it 12 hours of run time, then the Pod turns it off; a
temperature change doesn't add to that. On a longer night the engine sees the side off and turns it on again. With
away mode on for either side, free-sleep applies every change to both sides, and runs no schedule or alarm for the side
that is away. Anyone who can reach the Pod can control it: keep it on a trusted network.
"""

from __future__ import annotations

import asyncio
import logging
import math
import time

import httpx

from . import profiles
from .base import BedFrame, Cap, CommandError, HubHealth, ZoneFrame

log = logging.getLogger(__name__)

MIN_F, MAX_F = 55, 110
SETTINGS_S = 300.0                     # away mode is looked at this often
# The first version that surely puts times after midnight on the right day (the fix came in during 3.0.1).
RIGHT_DAYS = (3, 0, 1)


def too_old(status: dict) -> bool:
    """Is this a free-sleep that puts after-midnight schedule times on the wrong day? False when it doesn't say."""
    try:
        return tuple(int(x) for x in str(status["freeSleep"]["version"]).split(".")) < RIGHT_DAYS
    except (KeyError, TypeError, ValueError):
        return False


def _now() -> float:
    return time.time()


def _f_to_c(v) -> float | None:
    if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v):
        return None
    return (float(v) - 32.0) * 5.0 / 9.0


def _c_to_f(temp_c: float) -> int:
    return int(min(MAX_F, max(MIN_F, round(float(temp_c) * 9.0 / 5.0 + 32.0))))


class FreeSleepBed:
    id = "free-sleep"
    name = "Eight Sleep Pod (free-sleep)"
    capabilities = {Cap.ZONE_TEMP, Cap.ZONE_POWER, Cap.MEASURED_TEMP, Cap.HUB_HEALTH}
    untried = {Cap.ZONE_TEMP, Cap.ZONE_POWER}
    zones = ["left", "right"]
    profile = profiles.WATER_POD

    def __init__(self, url: str, poll_s: float = 10.0, transport=None) -> None:
        if not url:
            raise ValueError("The Pod's address is needed, e.g. http://192.168.1.60:3000")
        self._url = url.rstrip("/")
        self.poll_s = max(3.0, float(poll_s))
        self._http = httpx.AsyncClient(base_url=self._url, timeout=10.0, transport=transport)
        self._frame: BedFrame | None = None
        self._task: asyncio.Task | None = None
        self._state = "starting"
        self.old = False                              # free-sleep needs an update (too_old)
        self.away: dict[str, bool] = {}               # side -> away mode in free-sleep; empty until read
        self._away_at = float("-inf")

    async def start(self) -> None:
        self._task = asyncio.create_task(self._run())

    async def stop(self) -> None:
        if self._task:
            self._task.cancel()
        await self._http.aclose()

    def latest(self) -> BedFrame | None:
        f = self._frame
        if f and _now() - f.ts >= 3 * self.poll_s + 10:
            f.online = False
        return f

    def temp_range_c(self) -> tuple[float, float] | None:
        # whole °F on the Pod: the inside of MIN_F..MAX_F in °C (so a value at the edge never rounds past it)
        return (math.ceil((MIN_F - 32) * 5 / 9 * 100) / 100, math.floor((MAX_F - 32) * 5 / 9 * 100) / 100)

    def status(self) -> dict:
        f = self._frame
        now = _now()
        detail = self._state
        if detail == "connected" and self.away_note():
            detail += f". {self.away_note()}"
        return {"driver": self.id, "name": self.name, "detail": detail,
                "online": bool(f and f.online and now - f.ts < 3 * self.poll_s + 10),
                "age_s": round(now - f.ts, 1) if f else None}

    def away_note(self) -> str | None:
        sides = [s for s in self.zones if self.away.get(s)]
        if not sides:
            return None
        which = "both sides" if len(sides) == 2 else f"the {sides[0]} side"
        return f"In free-sleep, away mode is on for {which}: no schedule runs there, and a change to one side moves both"

    async def _look_at_settings(self) -> None:
        """Away mode, now and then. Never switched off from here: that is the person's choice."""
        if _now() - self._away_at < SETTINGS_S:
            return
        self._away_at, before = _now(), self.away_note()
        try:
            r = await self._http.get("/api/settings")
            r.raise_for_status()
            d = r.json()
            self.away = {s: bool((d.get(s) or {}).get("awayMode")) for s in self.zones}
        except (httpx.HTTPError, ValueError, AttributeError):
            return
        if (note := self.away_note()) and note != before:
            log.warning("free-sleep: %s", note)

    def _frame_from(self, d: dict) -> BedFrame:
        zones: dict[str, ZoneFrame] = {}
        for side in self.zones:
            z = d.get(side)
            if not isinstance(z, dict) or not isinstance(z.get("isOn"), bool):
                zones[side] = ZoneFrame(on=None)
                continue
            zones[side] = ZoneFrame(on=z["isOn"], setpoint_c=_f_to_c(z.get("targetTemperatureF")),
                                    measured_c=_f_to_c(z.get("currentTemperatureF")))
        water = str(d.get("waterLevel") or "").strip().lower()
        water_ok = True if water in ("true", "ok", "good", "full") else False if water in ("false", "low", "empty") else None
        hub = HubHealth(water_ok=water_ok, water_raw={})
        return BedFrame(ts=_now(), zones=zones, online=all(z.on is not None for z in zones.values()), hub=hub,
                        system_state="priming" if d.get("isPriming") is True else None)

    async def _read(self) -> BedFrame:
        r = await self._http.get("/api/deviceStatus")
        r.raise_for_status()
        d = r.json() or {}
        f = self._frame_from(d)
        if too_old(d) and not self.old:
            log.warning("free-sleep: Update free-sleep on the Pod. This version can put times after midnight on the wrong day.")
        self.old = too_old(d)
        self._frame = f
        return f

    async def _poll_once(self) -> None:
        try:
            await self._read()
            await self._look_at_settings()
            self._state = "connected"
        except asyncio.CancelledError:
            raise
        except httpx.HTTPStatusError as e:
            self._state = f"the Pod answered {e.response.status_code}"
            log.warning("free-sleep: HTTP %s", e.response.status_code)
        except Exception as e:  # noqa: BLE001
            self._state = f"can't reach the Pod ({type(e).__name__})"
            log.warning("free-sleep: %s", type(e).__name__)

    async def _run(self) -> None:
        while True:
            await self._poll_once()
            await asyncio.sleep(self.poll_s)

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None) -> bool:
        if zone not in self.zones:
            raise CommandError(f"Unknown zone {zone!r}.")
        side: dict = {"isOn": bool(on)}
        if on and temp_c is not None:
            side["targetTemperatureF"] = _c_to_f(temp_c)
        try:
            r = await self._http.post("/api/deviceStatus", json={zone: side})
            if r.status_code == 400:
                raise CommandError("The Pod refused that setting.")
            r.raise_for_status()
            f = await self._read()                  # local and fast: read back to confirm
        except httpx.HTTPStatusError as e:
            raise CommandError(f"The Pod answered {e.response.status_code}.") from None
        except httpx.HTTPError as e:
            raise CommandError(f"Can't reach the Pod ({type(e).__name__}).") from None
        z = f.zones.get(zone) or ZoneFrame()
        if z.on is None or z.on != on:
            return False
        if "targetTemperatureF" in side and z.setpoint_c is not None:
            return abs(_c_to_f(z.setpoint_c) - side["targetTemperatureF"]) <= 1
        return True

    async def command(self, raw: str) -> str:
        raise CommandError("This bed has no raw console.")
