"""OOLER (ChiliPad) over Bluetooth, without its app. Never tried on a real one.

The protocol was worked out by the authors of github.com/PostLogical/ooler_ble_client (Apache-2.0). Everything is a value to
read or write: power, temperature (always whole °F: 45 = as cold as it goes, 55-115, 120 = as warm), and a week's schedule it
follows by itself with its own clock. It ignores a new temperature while it is off."""

from __future__ import annotations

import struct
from datetime import datetime

from . import profiles
from .base import BedFrame, Cap, CommandError, HubHealth, ZoneFrame
from .ble import BleBed, BleError, _now

POWER = "7a2623ff-bd92-4c13-be9f-7023aa4ecb85"
SET_F = "6aa46711-a29d-4f8a-88e2-044ca1fd03ff"
WATER_TEMP = "e8ebded3-9dca-45c2-a2d8-ceffb901474d"          # in the unit its screen shows
WATER_LEVEL = "8db5b9db-dbf6-47e6-a9dd-0612a1349a5b"         # 1, 50 or 100
UNIT = "2c988613-fe15-4067-85bc-8e59d5e0b1e3"                # 0 = °F, 1 = °C
PLAN_NO = "8cb4ec90-cd94-4f69-b963-5473fbd94ec8"             # goes up by one with every new schedule
PLAN_TIMES = "8cb4ec90-cd94-4f69-b963-5473fbd94ea9"          # 70 x minute of the week (Monday 00:00 = 0)
PLAN_TEMPS = "fa242bc0-bf85-41f7-8dbb-53ba2e8b0895"          # 70 x °F, 0 = off, 255 = not used
CLOCK = "00002a2b-0000-1000-8000-00805f9b34fb"               # the standard Bluetooth clock
ZONE = "00002a0f-0000-1000-8000-00805f9b34fb"
CLEAN = "e9bf509a-b1c5-4243-9514-352ad2d851f6"               # 1 while it cleans itself (it holds 75 °F then)
SLOTS, UNUSED, MIN_F, MAX_F = 70, 255, 55, 115
CLOCK_OFF_S = 180                                            # its clock, read back, may differ this much


def to_f(c: float) -> int:
    return min(MAX_F, max(MIN_F, round(c * 9 / 5 + 32)))


def to_c(f: float) -> float:
    return (f - 32) * 5 / 9


def swapped(b: bytes) -> bytes:
    """It turns the two bytes of each number around when they are written (not when they are read)."""
    return b"".join(b[i + 1:i + 2] + b[i:i + 1] for i in range(0, len(b), 2))


def pack(events: list[tuple[int, int]]) -> tuple[bytes, bytes]:
    if len(events) > SLOTS:
        raise ValueError("too many steps for an OOLER")
    ev = sorted(events)
    return (struct.pack(f"<{SLOTS}H", *[m for m, _ in ev], *[0] * (SLOTS - len(ev))),
            bytes([f for _, f in ev] + [UNUSED] * (SLOTS - len(ev))))


def unpack(times: bytes, temps: bytes) -> list[tuple[int, int]]:
    if len(times) != 2 * SLOTS or len(temps) != SLOTS:
        raise BleError("The OOLER's schedule can't be read")
    out = []
    for m, f in zip(struct.unpack(f"<{SLOTS}H", times), temps, strict=True):
        if f == UNUSED:
            break
        out.append((m, f))
    while len(out) > 1 and out[-1] == (0, 0):                # an older way of leaving slots empty
        out.pop()
    return [] if out == [(0, 0)] else out


class _NotTaken(BleError):
    """It was written, and reading it back shows something else."""


class OolerBle(BleBed):
    id = "ooler"
    name = "OOLER"
    capabilities = {Cap.ZONE_TEMP, Cap.ZONE_POWER, Cap.MEASURED_TEMP, Cap.HUB_HEALTH, Cap.WATER_STATUS}
    untried = {Cap.ZONE_TEMP, Cap.ZONE_POWER}
    profile = profiles.WATER_DOCK
    poll_s = 20.0

    def __init__(self, units, radio, poll_s: float | None = None) -> None:
        super().__init__(units, radio, poll_s)
        self._refused: set[str] = set()                      # addresses that took no plan even when switched on
        self._cleaning: set[str] = set()                     # sides that are cleaning themselves: left alone
        self._asked_on: dict[str, bool] = {}                 # side -> on or off, as last asked

    def temp_range_c(self) -> tuple[float, float]:
        return (round(to_c(MIN_F), 2), round(to_c(MAX_F), 2))

    async def _byte(self, address: str, char: str) -> int:
        b = await self.radio.read(address, char)
        if not b:
            raise BleError("The OOLER gave an empty answer")
        return int.from_bytes(b, "little")

    def _held(self, side: str, measured_c: float | None) -> ZoneFrame:
        """While it cleans itself it shows what was last asked, so nothing is sent and no change is seen."""
        sent = self._sent.get(side)
        return ZoneFrame(on=self._asked_on.get(side, False), setpoint_c=sent[0] if sent else None, measured_c=measured_c)

    async def _read(self, side: str, address: str) -> ZoneFrame:
        if await self._byte(address, CLEAN):
            self._cleaning.add(side)
        else:
            self._cleaning.discard(side)
        on = bool(await self._byte(address, POWER))
        f = await self._byte(address, SET_F)
        water = await self._byte(address, WATER_TEMP)
        if await self._byte(address, UNIT) != 1:
            water = to_c(water)
        self._level = await self._byte(address, WATER_LEVEL)
        if side in self._cleaning:
            return self._held(side, round(water, 1))
        shown = to_c(f)
        return ZoneFrame(on=on, setpoint_c=self._asked(side, shown, 0.3) if on else shown, measured_c=round(water, 1))

    async def _poll_once(self) -> None:
        await super()._poll_once()
        if self._frame is not None and self._state == "connected":
            self._frame.hub = HubHealth(water_ok=self._level > 1)
        if self._cleaning and self._state == "connected":
            self._state = "Cleaning"

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None) -> bool:
        address = self._units.get(zone)
        if address is None:
            raise CommandError(f"Unknown zone {zone!r}.")
        async with self._one:
            self._asked_on[zone] = on
            if await self._byte(address, CLEAN):             # a clean cycle: it is left to finish
                self._cleaning.add(zone)
                if temp_c is not None:
                    self._sent[zone] = (float(temp_c), _now())
                old = self._zones.get(zone) or ZoneFrame()
                self._zones[zone] = self._held(zone, old.measured_c)
                return True
            self._cleaning.discard(zone)
            await self.radio.write(address, POWER, bytes([int(on)]))
            if not on:
                self._sent.pop(zone, None)
            elif temp_c is not None:
                await self.radio.write(address, SET_F, bytes([to_f(temp_c)]))
                self._sent[zone] = (float(temp_c), _now())
            is_on, f = bool(await self._byte(address, POWER)), await self._byte(address, SET_F)
            old = self._zones.get(zone) or ZoneFrame()
            self._zones[zone] = ZoneFrame(on=is_on, setpoint_c=self._asked(zone, to_c(f), 0.3) if is_on else to_c(f), measured_c=old.measured_c)
            hub = self._frame.hub if self._frame else None
            self._frame = BedFrame(ts=_now(), zones={**{x: ZoneFrame() for x in self.zones}, **self._zones}, online=True, hub=hub)
            return is_on == on and (not on or temp_c is None or f == to_f(temp_c))

    async def meet(self, side: str, now: datetime) -> None:
        """The first contact, while its Bluetooth sign blinks: it lets a new phone in for about a minute only, and Android asks
        to pair at the first write. Setting its clock changes nothing else."""
        async with self._one:
            await self._byte(self._units[side], POWER)
            await self._set_clock(self._units[side], now)

    # ---------- its own schedule ----------
    async def read_plan(self, side: str) -> list[tuple[int, int]]:
        async with self._one:
            a = self._units[side]
            return unpack(await self.radio.read(a, PLAN_TIMES), await self.radio.read(a, PLAN_TEMPS))

    async def write_plan(self, side: str, events: list[tuple[int, int]], now: datetime) -> None:
        """Set its clock, write the schedule and read all of it back: it drops what it doesn't like without a word. Some say
        it ignores everything but its power button while off, so one that is off and didn't take it is switched on for a
        moment."""
        async with self._one:
            a = self._units[side]
            try:
                await self._put_plan(a, events, now)
            except _NotTaken:
                if a in self._refused or await self._byte(a, POWER):
                    raise
                await self.radio.write(a, POWER, b"\x01")
                try:
                    await self._put_plan(a, events, now)
                except _NotTaken:
                    self._refused.add(a)                     # not that either: don't switch it on for this again
                    raise
                finally:
                    await self.radio.write(a, POWER, b"\x00")
            self._refused.discard(a)

    async def _put_plan(self, address: str, events: list[tuple[int, int]], now: datetime) -> None:
        zone = await self._set_clock(address, now)
        times, temps = pack(events)
        no = (await self._byte(address, PLAN_NO) + 1) & 0xFFFF
        await self.radio.write(address, PLAN_TIMES, swapped(times))
        await self.radio.write(address, PLAN_TEMPS, temps)
        await self.radio.write(address, PLAN_NO, swapped(no.to_bytes(2, "little")))
        if unpack(await self.radio.read(address, PLAN_TIMES), await self.radio.read(address, PLAN_TEMPS)) != sorted(events):
            raise _NotTaken("The OOLER didn't take the schedule")
        clock = await self.radio.read(address, CLOCK)        # the schedule goes by its day of the week and time of day
        want = now.weekday() * 86400 + now.hour * 3600 + now.minute * 60 + now.second
        has = (clock[7] - 1) * 86400 + clock[4] * 3600 + clock[5] * 60 + clock[6] if len(clock) > 7 else None
        if has is None or min((has - want) % 604800, (want - has) % 604800) > CLOCK_OFF_S:
            raise _NotTaken("The OOLER didn't take the time")
        if await self.radio.read(address, ZONE) != zone:
            raise _NotTaken("The OOLER didn't take the time zone")

    async def _set_clock(self, address: str, now: datetime) -> bytes:
        """Returns the time zone as written."""
        off, dst = now.utcoffset(), now.dst()
        summer = int(dst.total_seconds() // 60) if dst is not None else 0
        base = int(off.total_seconds() // 60) - summer
        await self.radio.write(address, CLOCK, struct.pack("<HBBBBBBBB", now.year, now.month, now.day, now.hour, now.minute, now.second,
                                                           now.isoweekday(), 0, 1))
        zone = struct.pack("<bB", base // 15, {0: 0, 30: 2, 60: 4, 120: 8}.get(summer, 255))
        await self.radio.write(address, ZONE, zone)
        return zone
