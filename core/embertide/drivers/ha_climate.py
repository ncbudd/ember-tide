"""Home Assistant climate driver (BedJet via ESPHome/community integrations, Eight Sleep Pods and other HA climate beds)."""

from __future__ import annotations

import asyncio
import logging
import math
import time

import httpx

from . import profiles
from .base import BedFrame, Cap, CommandError, ZoneFrame

log = logging.getLogger(__name__)

_REMEMBERED_ATTRS = ("hvac_modes", "fan_modes", "min_temp", "max_temp", "target_temp_step", "preset_modes", "friendly_name")
# After we send a temperature, give Home Assistant this long to show it before a different value counts as the bed
# (or its own app or schedule) having changed it. Cloud integrations such as Eight Sleep refresh every 30-60 s.
DRIFT_GRACE_S = 90.0
# Only a difference this big (°C) counts as a change from outside: unit conversion, the bed's own rounding and clamping
# to an off-step limit can move the shown value by up to about a degree, and that must never loop as a resend.
DRIFT_MIN_C = 1.2
# What a BedJet can be asked for. Its climate entity only shows the limits of the mode it is in (cooling stops at about
# 25 °C) or fixed ones that go further than it does, so they can't be the bed's range. 16 °C and below is the fan on full.
BEDJET_RANGE_C = (16.0, 40.0)
BEDJET_HEAT = {"°C": (22.0, 40.0), "°F": (72.0, 104.0)}          # its heat, as its manual says, in Home Assistant's unit
BEDJET_FANS = {f"{i}%" for i in range(5, 101, 5)}


def looks_like_bedjet(entity_id: str, attrs: dict) -> bool:
    """By name, or (renamed) by shape: both BedJet integrations offer heat, cooling and 20 fan speeds from 5% to 100%."""
    if "bedjet" in entity_id.lower() or "bedjet" in str(attrs.get("friendly_name") or "").lower():
        return True
    modes = set(attrs.get("hvac_modes") or [])
    return "heat" in modes and bool(modes & {"cool", "fan_only"}) and BEDJET_FANS <= {str(f) for f in attrs.get("fan_modes") or []}


def _now() -> float:
    return time.time()


def _fan_number(mode) -> float | None:
    """A fan mode as a percentage ("5%", "100%", also a plain "50"), or None when it is a name."""
    try:
        v = float(str(mode).strip().rstrip("%").strip())
    except ValueError:
        return None
    return v if math.isfinite(v) else None


def fan_mode_near(pct: float, fan_modes: list) -> str | None:
    """The fan mode nearest to a percentage: by its number (between two, the higher), or by its place in the list when
    the modes are names (low, medium, high)."""
    if not fan_modes:
        return None
    nums = [(v, i) for i, m in enumerate(fan_modes) if (v := _fan_number(m)) is not None]
    if nums:
        return str(fan_modes[min(nums, key=lambda x: (abs(x[0] - pct), -x[0]))[1]])
    idx = round(pct / 100 * (len(fan_modes) - 1))
    return str(fan_modes[max(0, min(len(fan_modes) - 1, idx))])


def parse_entities(spec: str) -> dict[str, str]:
    """Parse 'left=climate.a,right=climate.b' or a single 'climate.a' (left only) into {side: entity_id}."""
    raw = (spec or "").strip()
    if not raw:
        raise ValueError("ET_BED_ENTITIES cannot be empty; use 'climate.a' or 'left=climate.a,right=climate.b'.")
    parts = [p.strip() for p in raw.split(",")]
    if any(not p for p in parts):
        raise ValueError("ET_BED_ENTITIES has an empty entry; use 'climate.a' or 'left=climate.a,right=climate.b'.")

    if len(parts) == 1 and "=" not in parts[0]:
        ent = parts[0]
        if not ent.startswith("climate.") or len(ent) <= len("climate."):
            raise ValueError(f"Bed entity {ent!r} must start with 'climate.'.")
        return {"left": ent}

    out: dict[str, str] = {}
    for part in parts:
        if "=" not in part:
            raise ValueError(f"Expected 'side=climate.entity' in {part!r}; use 'left=climate.a,right=climate.b'.")
        side, _, ent = part.partition("=")
        side, ent = side.strip(), ent.strip()
        if side not in ("left", "right"):
            raise ValueError(f"Bed side {side!r} must be 'left' or 'right'.")
        if side in out:
            raise ValueError(f"Duplicate bed side {side!r} in ET_BED_ENTITIES.")
        if not ent.startswith("climate.") or len(ent) <= len("climate."):
            raise ValueError(f"Bed entity {ent!r} for {side} must start with 'climate.'.")
        out[side] = ent
    return {s: out[s] for s in ("left", "right") if s in out}


class HaClimateBed:
    id = "ha-climate"
    name = "Bed through Home Assistant"
    capabilities = {Cap.ZONE_TEMP, Cap.ZONE_POWER, Cap.MEASURED_TEMP}
    untried = {Cap.ZONE_TEMP, Cap.ZONE_POWER}
    profile = profiles.AIR

    def __init__(
        self,
        url: str,
        token: str,
        entities: dict[str, str],
        kind: str = "auto",
        neutral_c: float = 26.0,
        poll_s: float = 10.0,
        confirm_s: float = 6.0,
        transport=None,
    ) -> None:
        self._url = url.rstrip("/")
        self._entities = {s: entities[s] for s in ("left", "right") if s in entities}
        if not self._entities:
            raise ValueError("At least one side ('left' or 'right') must be configured.")
        self.zones = list(self._entities.keys())
        kind_norm = (kind or "auto").strip().lower()
        if kind_norm not in ("auto", "bedjet", "thermostat"):
            raise ValueError(f"ET_BED_KIND must be 'auto', 'bedjet', or 'thermostat', got {kind!r}.")
        self._kind = kind_norm
        # per bed, not per class: a BedJet also takes a fan speed (Cap.FAN_SPEED), known once its fan modes are read
        self.capabilities = set(type(self).capabilities)
        self.untried = set(type(self).untried)
        self._neutral_c = float(neutral_c)
        self.poll_s = float(poll_s)
        self.confirm_s = float(confirm_s)      # how long set_zone waits for HA to show the new mode (Bluetooth is slow)
        self._http = httpx.AsyncClient(
            base_url=self._url,
            timeout=15.0,
            headers={"Authorization": f"Bearer {token}"},
            transport=transport,
        )
        self._frame: BedFrame | None = None
        self._task: asyncio.Task | None = None
        self._state = "starting"
        self._unit: str | None = None
        self._attrs: dict[str, dict] = {}
        self._last_state: dict[str, str] = {}
        self._want: dict[str, float] = {}       # the temperature the engine last asked for, per side, while on
        self._sent: dict[str, tuple[float, float]] = {}  # (value in HA's unit, when) of the last set_temperature, per side
        self._drift_logged: set[str] = set()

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
        """From the climate entities' own min_temp/max_temp (converted from °F when HA uses °F); both sides: the overlap.
        A BedJet has a fixed range instead (BEDJET_RANGE_C)."""
        if self._unit is None:
            return None
        lo = hi = None
        for side in self.zones:
            a = self._attrs.get(side) or {}
            if self._kind_for(side) == "bedjet":
                mn, mx = BEDJET_RANGE_C
            else:
                mn, mx = a.get("min_temp"), a.get("max_temp")
                if not all(isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) for v in (mn, mx)):
                    return None
                if self._unit == "°F":
                    mn, mx = (mn - 32) * 5 / 9, (mx - 32) * 5 / 9
            lo = mn if lo is None else max(lo, mn)
            hi = mx if hi is None else min(hi, mx)
        if lo is None or hi is None or hi <= lo:
            return None
        return (math.ceil(lo * 100) / 100, math.floor(hi * 100) / 100)

    def status(self) -> dict:
        f = self._frame
        now = _now()
        return {
            "driver": self.id,
            "name": self.name,
            "online": bool(f and f.online and now - f.ts < 3 * self.poll_s + 10),
            "detail": self._state,
            "entities": dict(self._entities),
            "unit": self._unit,
            "age_s": round(now - f.ts, 1) if f else None,
        }

    def _kind_for(self, side: str) -> str:
        if self._kind in ("bedjet", "thermostat"):
            return self._kind
        return "bedjet" if looks_like_bedjet(self._entities[side], self._attrs.get(side) or {}) else "thermostat"

    def _to_c(self, val) -> float | None:
        if val is None or isinstance(val, bool):
            return None
        try:
            v = float(val)
        except (TypeError, ValueError):
            return None
        if not math.isfinite(v):
            return None
        if self._unit == "°F":
            return (v - 32.0) * 5.0 / 9.0
        return v

    def _step(self, attrs: dict) -> float:
        """1 °F or 0.5 °C, or the entity's own step when it is coarser (Eight Sleep takes whole degrees, also in °C).
        A finer step is ignored: HA doesn't convert target_temp_step between units, so it can't be trusted for that."""
        base = 1.0 if self._unit == "°F" else 0.5
        s = attrs.get("target_temp_step")
        if isinstance(s, (int, float)) and not isinstance(s, bool) and math.isfinite(s) and base < s <= 5:
            return float(s)
        return base

    def _from_c(self, temp_c: float, attrs: dict) -> float:
        step = self._step(attrs)
        raw = temp_c * 9.0 / 5.0 + 32.0 if self._unit == "°F" else temp_c
        val = round(round(raw / step) * step, 2)
        lo, hi = attrs.get("min_temp"), attrs.get("max_temp")
        if isinstance(lo, (int, float)) and not isinstance(lo, bool) and math.isfinite(lo):
            val = max(float(lo), val)
        if isinstance(hi, (int, float)) and not isinstance(hi, bool) and math.isfinite(hi):
            val = min(float(hi), val)
        return val

    def _fan_mode_for(self, temp_c: float, fan_modes: list) -> str | None:
        if not fan_modes:
            return None
        if self._neutral_c <= 16.0:
            t = 1.0
        else:
            t = max(0.0, min(1.0, (self._neutral_c - temp_c) / (self._neutral_c - 16.0)))
        idx = round((0.3 + 0.7 * t) * (len(fan_modes) - 1))
        idx = max(0, min(len(fan_modes) - 1, idx))
        return str(fan_modes[idx])

    async def _ensure_unit(self) -> None:
        if self._unit is not None:
            return
        r = await self._http.get("/api/config")
        r.raise_for_status()
        temp_unit = str(((r.json() or {}).get("unit_system") or {}).get("temperature") or "°C").strip()
        self._unit = "°F" if "F" in temp_unit.upper() else "°C"

    async def _fetch_entity(self, side: str) -> tuple[str, dict, ZoneFrame]:
        eid = self._entities[side]
        r = await self._http.get(f"/api/states/{eid}")
        r.raise_for_status()
        data = r.json() or {}
        attrs = data.get("attributes") or {}
        if attrs.get("hvac_modes") or side not in self._attrs:        # an unavailable one says nothing about what it is
            self._attrs[side] = {k: attrs.get(k) for k in _REMEMBERED_ATTRS}
            if Cap.FAN_SPEED not in self.capabilities and self._attrs[side].get("fan_modes") and self._kind_for(side) == "bedjet":
                self.capabilities = self.capabilities | {Cap.FAN_SPEED}
                self.untried = self.untried | {Cap.FAN_SPEED}            # never tried on a real bed
        raw_state = str(data.get("state") or "").strip().lower()
        self._last_state[side] = raw_state
        return raw_state, attrs, self._build_zone_frame(side, raw_state, attrs)

    def _build_zone_frame(self, side: str, raw_state: str, attrs: dict) -> ZoneFrame:
        if raw_state in ("unavailable", "unknown", ""):
            return ZoneFrame(on=None)
        is_on = raw_state != "off"
        measured_c = self._to_c(attrs.get("current_temperature"))
        setpoint_c = self._want[side] if (is_on and side in self._want) else self._to_c(attrs.get("temperature"))
        if is_on and side in self._want and self._drifted(side, attrs.get("temperature")):
            # Something else moved the bed (its own schedule or Autopilot, its app, a remote): report what it is set to,
            # so the engine sees the difference and sends our temperature again.
            setpoint_c = self._to_c(attrs.get("temperature"))
            if side not in self._drift_logged:
                self._drift_logged.add(side)
                log.info("ha-climate: %s was changed outside Ember & Tide; setting it back", self._entities[side])
        return ZoneFrame(on=is_on, setpoint_c=setpoint_c, measured_c=measured_c)

    def _drifted(self, side: str, shown) -> bool:
        """True when Home Assistant shows a target other than the one we last sent, after the grace period."""
        sent = self._sent.get(side)
        if sent is None or isinstance(shown, bool) or not isinstance(shown, (int, float)) or not math.isfinite(shown):
            return False
        value, at = sent
        if _now() - at < DRIFT_GRACE_S:
            return False
        a, b = self._to_c(shown), self._to_c(value)
        return a is not None and b is not None and abs(a - b) >= DRIFT_MIN_C

    async def _set_temperature(self, side: str, temp_c: float, attrs: dict) -> None:
        value = self._from_c(temp_c, attrs)
        self._sent[side] = (value, _now())               # before the POST, so a poll during it isn't taken as a change
        try:
            await self._post_service("set_temperature", {"entity_id": self._entities[side], "temperature": value})
        except Exception:
            self._sent.pop(side, None)
            raise
        self._drift_logged.discard(side)

    async def _post_service(self, service: str, payload: dict) -> None:
        r = await self._http.post(f"/api/services/climate/{service}", json=payload)
        r.raise_for_status()

    async def _send_heat(self, side: str, temp_c: float, attrs: dict) -> None:
        eid = self._entities[side]
        await self._post_service("set_hvac_mode", {"entity_id": eid, "hvac_mode": "heat"})
        # Only once it says it is heating are its limits those of heat: until then it holds what is sent to the old ones.
        raw_state, now_attrs = await self._await_mode(side, "heat")
        lo, hi = BEDJET_HEAT[self._unit or "°C"]
        if raw_state == "heat":
            mn, mx = now_attrs.get("min_temp"), now_attrs.get("max_temp")
            lo = max(lo, mn) if isinstance(mn, (int, float)) else lo
            hi = min(hi, mx) if isinstance(mx, (int, float)) else hi
        await self._set_temperature(side, temp_c, {**now_attrs, "min_temp": lo, "max_temp": hi})

    async def _await_mode(self, side: str, mode: str) -> tuple[str, dict]:
        """Look until Home Assistant shows this mode, for as long as confirm_s: Bluetooth beds take a moment."""
        deadline = _now() + self.confirm_s
        while True:
            raw_state, attrs, _ = await self._fetch_entity(side)
            if raw_state == mode or _now() >= deadline:
                return raw_state, attrs
            await asyncio.sleep(1.0)

    async def _run(self) -> None:
        while True:
            await self._poll_once()
            await asyncio.sleep(self.poll_s)

    async def _poll_once(self) -> None:
        try:
            await self._ensure_unit()
            zones: dict[str, ZoneFrame] = {}
            for side in self.zones:
                # No re-arming here: if a BedJet ends heat by itself (its ~4 h timer), the engine sees the side off
                # while the plan wants it on and sends the command again, as it does for any bed.
                _, _, zf = await self._fetch_entity(side)
                zones[side] = zf
            self._frame = BedFrame(ts=_now(), zones=zones, online=all(z.on is not None for z in zones.values()))
            self._state = "connected"
        except asyncio.CancelledError:
            raise
        except httpx.HTTPStatusError as e:
            if e.response.status_code == 401:
                self._state = "Home Assistant refused the token"
                log.warning("ha-climate: Home Assistant refused the token")
            else:
                self._state = f"error ({type(e).__name__})"
                log.warning("ha-climate: %s (HTTP %s)", type(e).__name__, e.response.status_code)
        except Exception as e:  # noqa: BLE001
            self._state = f"error ({type(e).__name__})"
            log.warning("ha-climate: %s", type(e).__name__)

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None, fan_pct: int | None = None) -> bool:
        """`fan_pct`: a BedJet's fan speed, heating or cooling; None = left as it is in heat, from the temperature in
        cooling. Anything else (off, on without a temperature, a thermostat) ignores it."""
        if zone not in self._entities:
            raise CommandError(f"Unknown zone {zone!r}.")
        eid = self._entities[zone]
        try:
            await self._ensure_unit()
            if zone not in self._attrs:
                await self._fetch_entity(zone)
            attrs = self._attrs.get(zone) or {}
            hvac_modes = list(attrs.get("hvac_modes") or [])
            kind = self._kind_for(zone)

            if not on:
                mode = "off"
                await self._post_service("set_hvac_mode", {"entity_id": eid, "hvac_mode": "off"})
                self._want.pop(zone, None)
                self._sent.pop(zone, None)
            elif temp_c is None:
                cur = self._last_state.get(zone, "")
                if cur not in ("", "off", "unavailable", "unknown"):
                    mode = cur
                elif kind == "bedjet":
                    mode = "heat"
                else:
                    non_off = [m for m in hvac_modes if m != "off"]
                    mode = non_off[0] if non_off else "heat"
                await self._post_service("set_hvac_mode", {"entity_id": eid, "hvac_mode": mode})
                self._sent.pop(zone, None)              # on without a temperature: nothing of ours to compare against
            elif kind == "bedjet":
                fan_modes = list(attrs.get("fan_modes") or [])
                chosen = fan_mode_near(fan_pct, fan_modes) if fan_pct is not None else None
                if temp_c > self._neutral_c:
                    mode = "heat"
                    await self._send_heat(zone, temp_c, attrs)
                    if chosen is not None:
                        await self._post_service("set_fan_mode", {"entity_id": eid, "fan_mode": chosen})
                else:
                    # A BedJet's "cool" is its fan blowing room air; some setups call that fan_only.
                    mode = "cool" if ("cool" in hvac_modes or "fan_only" not in hvac_modes) else "fan_only"
                    await self._post_service("set_hvac_mode", {"entity_id": eid, "hvac_mode": mode})
                    self._sent.pop(zone, None)          # the fan speed is the setting here; HA's temperature isn't ours
                    fan_mode = chosen if chosen is not None else self._fan_mode_for(temp_c, fan_modes)
                    if fan_mode is not None:
                        await self._post_service("set_fan_mode", {"entity_id": eid, "fan_mode": fan_mode})
                self._want[zone] = float(temp_c)
            else:
                if "heat_cool" in hvac_modes:
                    mode = "heat_cool"
                elif "auto" in hvac_modes:
                    mode = "auto"
                else:
                    want_mode = "heat" if temp_c > self._neutral_c else "cool"
                    if want_mode in hvac_modes:
                        mode = want_mode
                    elif "heat" in hvac_modes:
                        mode = "heat"
                    elif "cool" in hvac_modes:
                        mode = "cool"
                    else:
                        non_off = [m for m in hvac_modes if m != "off"]
                        mode = non_off[0] if non_off else want_mode
                # Only when it isn't in that mode already: with Eight Sleep each mode command is a cloud write that turns
                # the side on again and puts its old target back.
                if self._last_state.get(zone) != mode:
                    await self._post_service("set_hvac_mode", {"entity_id": eid, "hvac_mode": mode})
                await self._set_temperature(zone, temp_c, attrs)
                self._want[zone] = float(temp_c)

            # Bluetooth beds take a moment to report the change: look a few times before calling it unconfirmed.
            deadline = _now() + self.confirm_s
            while True:
                raw_state, _, zf = await self._fetch_entity(zone)
                if raw_state == mode or _now() >= deadline:
                    break
                await asyncio.sleep(1.0)
            prev_zones = self._frame.zones if self._frame else {}
            zones = {s: (zf if s == zone else prev_zones.get(s, ZoneFrame())) for s in self.zones}
            polled_online = all(zones[s].on is not None for s in zones if s in self._last_state)
            self._frame = BedFrame(ts=_now(), zones=zones, online=polled_online)
            return raw_state == mode
        except httpx.HTTPStatusError as e:
            if e.response.status_code == 401:
                raise CommandError("Home Assistant refused the token.") from None
            raise CommandError(f"Home Assistant returned HTTP {e.response.status_code}.") from None
        except httpx.HTTPError as e:
            raise CommandError(f"Could not reach Home Assistant ({type(e).__name__}).") from None

    async def command(self, raw: str) -> str:
        raise CommandError("This bed has no raw console.")
