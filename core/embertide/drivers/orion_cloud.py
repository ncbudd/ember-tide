"""Orion topper through Orion's official cloud API with a personal API key (docs.orionsleep.com/api-keys).

The easy path for most people: no DNS changes. Needs internet. Follows the published API at
https://docs.orionsleep.com/api (base https://api.orionsleep.com, keys start with `os_`, 120 requests a minute per
account). Keys made for the older, unofficial API (api1.orionbed.com) still work through that API until Orion retires
it; the status then asks for a new key.
"""

from __future__ import annotations

import asyncio
import copy
import logging
import math
import time
from datetime import date, timedelta

import httpx

from . import profiles
from .base import BedFrame, Cap, CommandError, HubHealth, SensorFrame, ZoneFrame

log = logging.getLogger(__name__)
API = "https://api.orionsleep.com"
LEGACY_API = "https://api1.orionbed.com"       # the older, community-documented API (github.com/borski/orion-sleep-api)
UA = "okhttp/4.12.0 embertide"                 # the older API rejects requests without a User-Agent
NEW_KEY = "this key only works with Orion's older API, which is being retired: make a new key at docs.orionsleep.com/api-keys"


def _num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def _int(v) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


class OrionCloud:
    id = "orion-cloud"
    name = "Orion topper (cloud API key)"
    capabilities = {Cap.ZONE_TEMP, Cap.ZONE_POWER, Cap.MEASURED_TEMP, Cap.OCCUPANCY, Cap.BIO_HR, Cap.BIO_BR, Cap.LED_DIM, Cap.FAN_QUIET,
                    Cap.HUB_HEALTH, Cap.WATER_STATUS}
    untried = {Cap.WATER_STATUS}      # as the API's docs describe it; never seen on a bed that is low
    zones = ["left", "right"]
    profile = profiles.ORION      # care tasks and the hub light guide (drivers/profiles.py)

    def __init__(self, api_key: str, serial: str | None = None, zone_map: dict[str, str] | None = None, poll_s: float = 10,
                 *, token=None, api: str = API, transport: httpx.AsyncBaseTransport | None = None, now=None, mono=None) -> None:
        """`token`: instead of a key, an object with `await get(fresh: bool) -> str` (signed in with Orion,
        solo/signin.py). `api`, `transport`, `now` and `mono` are for the practice bed and the tests."""
        api_key = api_key.strip()
        self._token, self._api = token, api
        self._now, self._mono = now or time.time, mono or time.monotonic
        self.serial = serial.strip() if serial else None
        self.zone_map = zone_map or {"left": "zone_a", "right": "zone_b"}
        self.poll_s = poll_s
        self.legacy = False                 # True once the key turned out to work only with the older API
        self.in_bed_said: dict | None = None        # Orion's own "in bed" for the account, when last asked (maker_in_bed)
        self._in_bed_quiet_until = 0.0
        self._key = api_key
        self._device_id: str | None = None
        self._other_id: str | None = None   # the bed's other identifier, tried once if the first one is refused
        self._range = (10.0, 45.0)
        self._cool_until = 0.0              # after a 429, nothing is sent until then (polls and commands alike)
        self._echo: dict[str, tuple[float, float]] = {}   # side -> (temperature asked for, what the bed took)
        self._http = httpx.AsyncClient(timeout=20, transport=transport,
                                       headers={"User-Agent": UA, **({"Authorization": f"Bearer {api_key}"} if token is None else {})})
        self._frame: BedFrame | None = None
        self._task: asyncio.Task | None = None
        self._state = "starting"

    async def start(self) -> None:
        self._task = asyncio.create_task(self._run())

    async def stop(self) -> None:
        if self._task:
            self._task.cancel()
        await self._http.aclose()

    def latest(self) -> BedFrame | None:
        f = self._frame
        if f and self._now() - f.ts >= 3 * self.poll_s + 10:
            f.online = False
        return f

    def temp_range_c(self) -> tuple[float, float] | None:
        return self._range                      # the device's own temperature_range once read (10-45 °C until then)

    def status(self) -> dict:
        f = self._frame
        fresh = bool(f and self._now() - f.ts < 3 * self.poll_s + 10)
        return {"driver": self.id, "name": self.name, "online": fresh and bool(f and f.online),
                "detail": self._state, "serial": self.serial, "age_s": round(self._now() - f.ts, 1) if f else None}

    # -- talking to the API

    async def _req(self, method: str, path: str, *, legacy: bool | None = None, **kw) -> dict:
        legacy = self.legacy if legacy is None else legacy
        wait = self._cool_until - self._mono()
        if wait > 0:
            raise _RateLimited(wait)
        url = (LEGACY_API if legacy else self._api) + path
        if self._token is None:
            r = await self._http.request(method, url, **kw)
        else:
            r = await self._http.request(method, url, headers={"Authorization": f"Bearer {await self._token.get()}"}, **kw)
            if r.status_code == 401:                # the token was ended early: one try with a new one
                r = await self._http.request(method, url, headers={"Authorization": f"Bearer {await self._token.get(fresh=True)}"}, **kw)
        if r.status_code == 429:
            after = _retry_after(r.headers.get("Retry-After"))
            self._cool_until = self._mono() + after
            raise _RateLimited(after)
        r.raise_for_status()
        body = r.json() if r.content else {}
        if legacy and isinstance(body, dict) and isinstance(body.get("response"), dict):
            return body["response"]                 # the older API wraps every answer
        return body if isinstance(body, dict) else {}

    async def _find_device(self) -> None:
        legacy = False
        try:
            devices = (await self._req("GET", "/v1/devices", legacy=False)).get("devices") or []
        except httpx.HTTPStatusError as e:
            # a key from the older API: use that API while it lasts, and say so
            if e.response.status_code not in (401, 403) or self._key.startswith("os_") or self._token is not None:
                raise
            devices = (await self._req("GET", "/v1/devices", legacy=True)).get("devices") or []
            legacy = True
        devices = [d for d in devices if isinstance(d, dict) and (d.get("serial_number") or (not legacy and d.get("id")))]
        if not devices:
            raise CommandError("no devices on this account")
        if self.serial:
            dev = next((d for d in devices if d.get("serial_number") == self.serial), None)
            if dev is None:
                raise CommandError(f"no bed with serial number {self.serial} on this account")
        else:
            dev = devices[0]
        if legacy and not self.legacy:
            log.warning("orion cloud: %s", NEW_KEY)
        self.legacy = legacy
        self.serial = dev.get("serial_number") or self.serial
        # The official API takes the device `id` in the path and answers 400 "... is not a device id" to a serial
        # number (docs.orionsleep.com/api/errors, 2026-12-20). During its first days a real account answered 403 to
        # the id and took the serial instead (2026-12-05), so the serial is kept as a fallback. The older API takes
        # the serial.
        if legacy:
            self._device_id, self._other_id = dev.get("serial_number"), None
        else:
            self._device_id = dev.get("id") or dev.get("serial_number")
            other = dev.get("serial_number")
            self._other_id = other if other and other != self._device_id else None
        rng = dev.get("temperature_range") or {}
        if isinstance(rng, dict) and _num(rng.get("min")) and _num(rng.get("max")) and rng["min"] < rng["max"]:
            self._range = (float(rng["min"]), float(rng["max"]))

    def _state_path(self) -> str:
        return f"/v1/devices/{self._device_id}/live" if self.legacy else f"/v1/devices/{self._device_id}"

    async def _run(self) -> None:
        while True:
            await asyncio.sleep(await self.poll_once())

    async def poll_once(self) -> float:
        """Read the bed once; returns how long to wait before the next time."""
        wait = self.poll_s
        try:
            if not self._device_id:
                await self._find_device()
            self._frame = self._parse(await self._req("GET", self._state_path()))
            self._state = "connected (old API key: make a new one)" if self.legacy else "connected"
        except asyncio.CancelledError:
            raise
        except _RateLimited as e:
            self._state = "waiting (too many requests)"
            wait = max(self.poll_s, e.after)
        except Exception as e:  # noqa: BLE001
            if isinstance(e, httpx.HTTPStatusError) and e.response.status_code in (400, 403, 404):
                if self._other_id:                  # refused by one identifier: try the bed's other one
                    self._device_id, self._other_id = self._other_id, None
                else:
                    self._device_id = None          # refused (or gone, or re-paired): look the bed up again, never stay stuck
            self._state = f"error ({_why(e)})"
            log.warning("orion cloud: %s%s", e, _orion_says(e))
        return wait

    def _set_target(self, zf: ZoneFrame, side: str, z: dict) -> None:
        if "on" in z:
            zf.on = z["on"]
        if "temp" in z:
            t = z["temp"]
            # Orion moves an out-of-range or too-fine target to what the bed can do; report what was asked for while
            # the bed still holds that, so the controller doesn't send the same change again and again
            ask = self._echo.get(side)
            zf.setpoint_c = ask[0] if ask and _num(t) and abs(t - ask[1]) < 0.05 else t

    def _parse(self, live: dict) -> BedFrame:
        inv = {v: k for k, v in self.zone_map.items()}
        zones = {"left": ZoneFrame(), "right": ZoneFrame()}
        for z in live.get("zones", []) or []:
            side = inv.get(z.get("id")) if isinstance(z, dict) else None
            if side:
                self._set_target(zones[side], side, z)
        st = live.get("status", {}) or {}
        for z in st.get("zones", []) or []:
            side = inv.get(z.get("id")) if isinstance(z, dict) else None
            if side:
                zones[side].measured_c = z.get("temp")
        # Orion's sensor readings; the official docs don't list these fields yet, so both shapes are read when present
        sensors = st.get("sensors", {}) or live.get("sensors", {}) or {}
        if isinstance(sensors, dict):
            for side, key in (("left", "sensor1"), ("right", "sensor2")):
                s = sensors.get(key) or sensors.get(self.zone_map[side])
                if not isinstance(s, dict):
                    continue
                if s.get("is_working") is False:
                    continue                            # the sensor says it isn't working: no reading
                hr, br = s.get("heart_rate"), s.get("breath_rate")
                # the sensor's own timestamp and uptime: a reading that stops changing counts as stale
                own = tuple(s.get(k) for k in ("timestamp", "uptime") if _num(s.get(k)))
                zones[side].sensor = SensorFrame(status=s.get("status") if _int(s.get("status")) else None,
                                                 hr=hr if _int(hr) and 0 < hr < 255 else None,
                                                 br=br if _int(br) and 0 < br < 255 else None,
                                                 clock=own or (self._now(),))
                sf = zones[side].sensor
                if sf.status == 5 and (sf.hr or sf.br):
                    sf.faint = (sf.hr or 0, sf.br or 0)
        fw = live.get("firmware") or st.get("firmware")
        fw = (fw.get("version") or fw.get("cb")) if isinstance(fw, dict) else None   # official: status.firmware.cb
        online = st.get("online")
        # "Any value other than `unknown` means the bed is low on water or is being refilled." Nothing said: no opinion.
        water = live.get("water_fill")
        low = isinstance(water, str) and water.strip().lower() not in ("", "unknown")
        return BedFrame(ts=self._now(), zones=zones, firmware=fw if isinstance(fw, str) else None,
                        hub=HubHealth(water_ok=False) if low else None,
                        quiet_mode=live.get("quiet_mode"), brightness=live.get("led_brightness"),
                        online=online if isinstance(online, bool) else True)

    async def maker_in_bed(self) -> dict | None:
        """What Orion itself says about its account's owner being in bed right now: the app's own, unpublished
        `GET /v1/sleep-session` on the app's host (github.com/borski/orion-sleep-api). Kept in `in_bed_said` for the
        night trace and used to decide nothing: it is there to learn whether Orion still has someone the strip lost.
        None when Orion doesn't say; a host that doesn't take the key is left alone for a day.

        Asked past `_req` on purpose: nothing this call gets back may slow down or pause the commands to the bed."""
        if self._mono() < self._in_bed_quiet_until:
            return None
        try:
            hdr = {} if self._token is None else {"Authorization": f"Bearer {await self._token.get()}"}
            r = await self._http.get(LEGACY_API + "/v1/sleep-session", headers=hdr)
            body = r.json() if r.status_code == 200 and r.content else None
        except (httpx.HTTPError, ValueError, CommandError):
            return None
        if r.status_code != 200:
            self._in_bed_quiet_until = self._mono() + (86400 if r.status_code in (400, 401, 403, 404, 405) else 900)
            return None
        if isinstance(body, dict) and isinstance(body.get("response"), dict):
            body = body["response"]
        if not isinstance(body, dict) or not isinstance(body.get("is_in_bed"), bool):
            return None
        side = next((s for s, z in self.zone_map.items() if z and z == body.get("zone_id")), None)
        phase = body.get("current_phase")
        self.in_bed_said = {"in_bed": body["is_in_bed"], "side": side, "phase": phase if isinstance(phase, str) else None,
                            "at": self._now()}
        return self.in_bed_said

    # -- commands

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None) -> bool:
        if not self._device_id:
            raise CommandError("bed not found yet")
        lo, hi = self._range
        body: dict = {"on": on}
        if on and temp_c is not None:
            body["temp"] = round(min(hi, max(lo, temp_c)), 2)
        zid = self.zone_map[zone]
        try:
            if self.legacy:
                r = await self._req("PUT", self._state_path(), json={"zones": [{"id": zid, **body}]})
                zones = r.get("zones") or []
            else:
                r = await self._req("PUT", f"/v1/devices/{self._device_id}/zones/{zid}", json=body)
                if r.get("success") is False:
                    return False
                zones = r.get("zones") or []
        except _RateLimited as e:
            raise CommandError(f"Orion asked to slow down; try again in {math.ceil(e.after)} s") from None
        except httpx.HTTPError as e:
            raise CommandError(f"Orion's cloud didn't take the change ({_why(e)})") from None
        mine = next((z for z in zones if isinstance(z, dict) and z.get("id") == zid), None)
        if mine is None:
            return False
        if "temp" in body and _num(mine.get("temp")):
            self._echo[zone] = (float(temp_c), float(mine["temp"]))
        elif not on:
            self._echo.pop(zone, None)
        if self._frame is not None:
            f = copy.deepcopy(self._frame)        # only this side changes: the other may have its own change in flight
            self._set_target(f.zones[zone], zone, mine)
            self._frame = f
        return True

    async def _settings(self, body: dict) -> str:
        if not self._device_id:
            raise CommandError("bed not found yet")
        if self.legacy:
            raise CommandError(NEW_KEY)
        try:
            r = await self._req("PATCH", f"/v1/devices/{self._device_id}/settings", json=body)
        except _RateLimited as e:
            raise CommandError(f"Orion asked to slow down; try again in {math.ceil(e.after)} s") from None
        except httpx.HTTPError as e:
            raise CommandError(f"Orion's cloud didn't take the change ({_why(e)})") from None
        if self._frame is not None:
            f = copy.deepcopy(self._frame)
            if r.get("led_brightness") is not None:
                f.brightness = r["led_brightness"]
            if r.get("quiet_mode") is not None:
                f.quiet_mode = r["quiet_mode"]
            self._frame = f
        return "ok"

    async def set_light(self, *, brightness: int | None = None, rgb: tuple[int, int, int] | None = None) -> str:
        if rgb is not None:
            raise CommandError("Orion's cloud API can't change the light's colour")
        if brightness is None:
            raise CommandError("give a brightness")
        return await self._settings({"led_brightness": max(0, min(100, int(brightness)))})

    async def set_quiet_fan(self, on: bool) -> str:
        return await self._settings({"quiet_mode": bool(on)})

    async def command(self, raw: str) -> str:
        raise CommandError("the cloud driver has no raw console; use the local MQTT driver")

    async def end_sleep_session(self) -> bool:
        """End the sleep session Orion is recording for the account behind the key or sign-in, as stopping sleep
        tracking in Orion's app does. True when Orion took it.

        Not part of Orion's published API (it has no way to end a session): this is the call Orion's own app makes, on
        the app's host, as the community wrote it down (github.com/borski/orion-sleep-api: no body, it ends whatever
        session is open for that account). Tried on Orion's current host too when the app's host doesn't know the key."""
        if not self._device_id:
            raise CommandError("bed not found yet")
        for legacy in (True, False):
            try:
                await self._req("POST", "/v1/sleep-sessions/end", legacy=legacy)
                return True
            except _RateLimited as e:
                raise CommandError(f"Orion asked to slow down; try again in {math.ceil(e.after)} s") from None
            except httpx.HTTPStatusError as e:
                if e.response.status_code in (400, 401, 403, 404, 405, 409, 422):
                    log.info("orion cloud: ending the sleep session was not taken (%s)", _why(e))
                    continue                        # this host doesn't know the key or the call, or nothing is open
                raise CommandError(f"Orion's cloud didn't end the session ({_why(e)})") from None
            except httpx.HTTPError as e:
                raise CommandError(f"Orion's cloud didn't end the session ({_why(e)})") from None
        return False

    # -- Orion's own sleep staging, for the nights view

    async def fetch_stages(self, day: str, zone: str | None = None, window: tuple[float, float] | None = None) -> "Stages":
        """Orion's sleep stages for the night that starts on the evening of `day` (YYYY-MM-DD), for the key owner's own
        sessions. With `zone`, only sessions on that side. Empty while the night is still being scored.

        Orion files a night that starts in the evening under the next calendar day, and a nap or a bedtime after
        midnight under the day it started: with the night's `window` (start and end, epoch seconds) both days are read
        and only the sessions overlapping it are kept."""
        from ..engine.stages import parse_orion_hypnogram
        if not self._device_id:
            raise CommandError("bed not found yet")
        if self.legacy:
            data = (await self._req("GET", "/v2/insights", params={"from": day, "to": day})).get("data", {})
            sessions = [s for d in (data.values() if isinstance(data, dict) else []) if isinstance(d, dict)
                        for s in (d.get("sessions") or []) if isinstance(s, dict)]
            want = self.zone_map.get(zone) if zone else None
            if zone and want is None:
                return Stages()
            segs = Stages()
            for s in sessions:
                if want and s.get("zone_id") not in (None, want):
                    continue
                segs += parse_orion_hypnogram((s.get("sleep_summary") or {}).get("hypnogram") or s.get("hypnogram"))
            return segs
        after = (date.fromisoformat(day) + timedelta(days=1)).isoformat()
        body = await self._req("GET", "/v1/insights", params={"granularity": "day", "anchor": after, "count": 2 if window else 1,
                                                              "include_all_sessions": "true"})
        return official_stages(body, [day, after] if window else [after], self.zone_map.get(zone) if zone else None, bool(zone), window)


ORION_STAGE = {0: "awake", 1: "light", 2: "deep", 3: "rem"}   # hypnogram codes, matched to Orion's own stage totals
EPOCH_S = 30


def _iso(v) -> float | None:
    from datetime import datetime
    try:
        return datetime.fromisoformat(str(v).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


class Stages(list):
    """Stage segments; `in_progress` while Orion is still recording one of the sessions they come from."""
    in_progress = False


def official_stages(body: dict, days: list[str], want: str | None, by_zone: bool, window: tuple[float, float] | None = None) -> Stages:
    """Sleep stages from the official insights answer. The side of each session is in `data[day].sessions[]`
    (`zone_id`); the stages are in `data[day].metrics.sleep_duration.sessions[]`: `start_time` and a `hypnogram` of one
    code per epoch, usually 30 s (0 awake, 1 light, 2 deep, 3 REM, null no reading), checked against a real account."""
    data = ((body.get("granularities") or {}).get("day") or {}).get("data") or {}
    found = [d for d in (data.get(x) for x in days) if isinstance(d, dict)]
    info = {s.get("session_id"): s for d in found for s in d.get("sessions") or [] if isinstance(s, dict)}
    out = Stages()
    if by_zone and want is None:
        return out
    sessions: list[tuple[float, float, list, bool]] = []
    seen: set = set()
    for s in (s for d in found for s in ((d.get("metrics") or {}).get("sleep_duration") or {}).get("sessions") or []):
        if not isinstance(s, dict) or s.get("session_id") in seen:
            continue
        seen.add(s.get("session_id"))
        meta = info.get(s.get("session_id")) or {}
        if want and meta.get("zone_id") != want:
            continue                                    # another side, or a session whose side isn't known
        t0, hyp = _iso(s.get("start_time")), s.get("hypnogram")
        if t0 is None or not isinstance(hyp, list):
            continue
        step = next((v for v in (s.get("epoch_seconds"), meta.get("epoch_seconds")) if _num(v) and v > 0), EPOCH_S)
        if window and not (t0 < window[1] and t0 + len(hyp) * step > window[0]):
            continue                                    # another night, or a nap
        sessions.append((t0, step, hyp, meta.get("is_in_progress") is True))
    for t0, step, hyp, going in sorted(sessions, key=lambda x: x[0]):
        out.in_progress = out.in_progress or going
        for i, code in enumerate(hyp):
            st = ORION_STAGE.get(code) if _int(code) else None
            if st is None:
                continue
            a, b = t0 + i * step, t0 + (i + 1) * step
            if out and out[-1]["stage"] == st and abs(out[-1]["end"] - a) < 1:
                out[-1]["end"] = b
            else:
                out.append({"start": a, "end": b, "stage": st})
    return out


class _RateLimited(Exception):
    def __init__(self, after: float) -> None:
        super().__init__(f"rate limited for {after:.0f} s")
        self.after = after


def _retry_after(v: str | None) -> float:
    """Seconds to wait from a Retry-After header: a number, or an HTTP date; 60 when missing or unreadable."""
    try:
        s = float(v) if v is not None else 60.0
    except ValueError:
        from email.utils import parsedate_to_datetime
        try:
            s = parsedate_to_datetime(v).timestamp() - time.time()
        except (TypeError, ValueError, IndexError):
            s = 60.0
    if not math.isfinite(s):
        s = 60.0
    return min(300.0, max(1.0, s))


def _orion_says(e: Exception) -> str:
    """Orion's own error message (`{"error": {"code", "message"}}`), as ': message', or '' when there is none."""
    if not isinstance(e, httpx.HTTPStatusError):
        return ""
    try:
        err = e.response.json().get("error")
    except (ValueError, AttributeError):
        return ""
    msg = err.get("message") if isinstance(err, dict) else None
    return f": {' '.join(msg.split())[:160]}" if isinstance(msg, str) and msg.strip() else ""


def _why(e: Exception) -> str:
    if isinstance(e, httpx.HTTPStatusError):
        return f"HTTP {e.response.status_code}{_orion_says(e)}"
    if isinstance(e, CommandError):
        return str(e)
    return type(e).__name__
