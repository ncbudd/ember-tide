"""BedJet 3 over Bluetooth, without its app or Home Assistant. Never tried on a real one.

The protocol was worked out by others: github.com/roycamp/bedjet-protocol and ESPHome's bedjet component.
A BedJet 3 tells its state by itself a few times a second while it runs (20 bytes, all this needs; off, it may say nothing)
and takes short commands:

  [1, button]   off 1, cool 2, heat 3, extended heat 6      [2, hours, minutes]   how long it goes on running
  [3, °C x 2]   temperature                                 [7, fan]              0-19 = 5-100 %

It has no cooling: "cool" is its fan with the air of the room, so colder means more air. Every mode ends by itself: heat
after a time that depends on the fan and temperature (under 4 hours), extended heat and cooling after longer. The core
sees that and starts it again. The older BedJet V2 speaks another protocol and isn't supported here."""

from __future__ import annotations

import asyncio

from . import profiles
from .base import BedFrame, Cap, CommandError, ZoneFrame
from .ble import BleBed, BleError, _now

SERVICE = "00001000-bed0-0080-aa55-4265644a6574"
STATUS = "00002000-bed0-0080-aa55-4265644a6574"
NAME = "00002001-bed0-0080-aa55-4265644a6574"
COMMAND = "00002004-bed0-0080-aa55-4265644a6574"
OFF, COOL, HEAT, LONG_HEAT = 1, 2, 3, 6                          # buttons
M_OFF, M_HEAT, M_TURBO, M_LONG_HEAT, M_COOL, M_DRY, M_WAIT = range(7)      # modes in its status
MODE = {COOL: M_COOL, HEAT: M_HEAT, LONG_HEAT: M_LONG_HEAT}
LONGEST_S = {COOL: 12 * 3600, HEAT: 4 * 3600, LONG_HEAT: 10 * 3600}
MIN_C, MAX_C, LONG_MAX_C = 19.0, 40.0, 33.0                    # heat stops at 104 °F; only its short Turbo goes higher
COLDEST_C = 16.0                                                 # the fan is on full from here down
STALE_S = 20.0                                                   # a status older than this says nothing any more
QUIET_S = 2.0                                                    # running, it tells its state several times a second
TIMER_AGAIN_S = 300.0                                            # its timer isn't set again sooner than this for the same end
RELINK_S = 300.0                                                 # a silent one gets a new link this often, in case ours died


class BedJetBle(BleBed):
    id = "bedjet"
    name = "BedJet"
    capabilities = {Cap.ZONE_TEMP, Cap.ZONE_POWER, Cap.MEASURED_TEMP, Cap.FAN_SPEED}
    untried = {Cap.ZONE_TEMP, Cap.ZONE_POWER, Cap.FAN_SPEED}
    profile = profiles.AIR
    poll_s = 10.0

    def __init__(self, units, radio, neutral_c: float = 26.0, poll_s: float | None = None, confirm_s: float = 6.0) -> None:
        super().__init__(units, radio, poll_s)
        self.neutral_c, self.confirm_s = neutral_c, confirm_s
        self._quiet: dict[str, float] = {}                   # address -> when a new link to it said nothing: it is off
        self._off_since: dict[str, float] = {}               # address -> when it went quiet after "off": older news is wrong
        self._timed: dict[str, tuple[tuple, float]] = {}     # address -> ((mode, end of the night), when its timer was set)
        self._fan_chosen: set[str] = set()                   # sides whose last command carried a fan speed of its own

    def temp_range_c(self) -> tuple[float, float]:
        return (COLDEST_C, MAX_C)

    def _fan(self, temp_c: float) -> int:
        """Colder = more air, from 30 % to 100 %."""
        t = min(1.0, max(0.0, (self.neutral_c - temp_c) / (self.neutral_c - COLDEST_C)))
        return round((0.3 + 0.7 * t) * 20) - 1

    def _fan_c(self, step: int) -> float:
        return self.neutral_c - min(1.0, max(0.0, ((step + 1) / 20 - 0.3) / 0.7)) * (self.neutral_c - COLDEST_C)

    def _plan(self, temp_c: float) -> tuple[int, int | None, int | None]:
        """(button, temperature step, fan step) for a temperature."""
        if temp_c <= self.neutral_c:
            return COOL, None, self._fan(temp_c)
        t = min(MAX_C, max(MIN_C, round(temp_c * 2) / 2))
        return (LONG_HEAT if t <= LONG_MAX_C else HEAT), int(t * 2), None

    async def _heard(self, address: str, within: float = STALE_S) -> bytes | None:
        """The last status it told, unless that is out of date."""
        got = await self.radio.heard(address, STATUS)
        if got is None or got[1] > min(within, _now() - self._off_since.get(address, 0)):
            return None
        b = got[0]
        if len(b) < 18 or b[3] != 1 or b[9] > M_WAIT:
            raise ValueError("not a status")
        return b

    async def _status(self, address: str) -> bytes | None:
        """None: connected, but it says nothing, as a BedJet that is off may do. Raises when it can't be reached."""
        b = await self._heard(address)
        if b is None and _now() - self._quiet.get(address, 0) >= RELINK_S:
            await self.radio.release(address)                # a link that looks open may be dead: ask over a new one
            b = await self._heard(address)
            if b is None:
                self._quiet[address] = _now()
        if b is not None:
            self._quiet.pop(address, None)
        return b

    def _zone(self, side: str, b: bytes | None) -> ZoneFrame:
        if b is None:
            return ZoneFrame(on=False)
        on = b[9] not in (M_OFF, M_WAIT)
        shown = None if not on else self._fan_c(b[10]) if b[9] in (M_COOL, M_DRY) else b[8] / 2
        if b[9] == M_COOL and side in self._fan_chosen and side in self._sent:
            # cooling shows its fan as a temperature, and a fan speed that was chosen says nothing about the temperature
            # asked for: without this the core would see a difference for ever and send the same command again and again
            return ZoneFrame(on=on, setpoint_c=self._sent[side][0], measured_c=b[7] / 2 if b[7] else None)
        return ZoneFrame(on=on, setpoint_c=self._asked(side, shown, 0.3) if on else shown, measured_c=b[7] / 2 if b[7] else None)

    async def _read(self, side: str, address: str) -> ZoneFrame:
        b = await self._status(address)
        z = self._zone(side, b)
        if b is not None and z.on and side in self._sent:
            await self._timer(side, address, b)
        return z

    async def _timer(self, side: str, address: str, b: bytes) -> None:
        """Its own timer ends the night even when this phone is gone: keep it at the end of the plan."""
        button = next((k for k, m in MODE.items() if m == b[9]), None)
        if button is None or self.off_at is None:
            return
        want = min(LONGEST_S[button], max(60.0, self.off_at + 300 - _now()))
        most = b[11] * 3600 + b[12] * 60                     # the longest this mode may run right now, as the unit says
        if most:
            want = min(want, most)
        have = b[4] * 3600 + b[5] * 60 + b[6]
        key, last = (button, self.off_at), self._timed.get(address)
        if abs(want - have) > 480 and not (last and last[0] == key and _now() - last[1] < TIMER_AGAIN_S):
            await self._send(address, 2, int(want // 3600), int(want % 3600 // 60))
            self._timed[address] = (key, _now())

    async def _send(self, address: str, *data: int) -> None:
        await self.radio.write(address, COMMAND, bytes(data))

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None, fan_pct: int | None = None) -> bool:
        """`fan_pct`: the fan's speed, heating or cooling; None = left as it is in heat, from the temperature in cooling."""
        address = self._units.get(zone)
        if address is None:
            raise CommandError(f"Unknown zone {zone!r}.")
        async with self._one:
            b = await self._status(address)
            if not on:
                self._sent.pop(zone, None)
                self._fan_chosen.discard(zone)
                await self._send(address, 1, OFF)

                def done(s: bytes) -> bool:
                    return s[9] in (M_OFF, M_WAIT)
            else:
                if temp_c is None:
                    temp_c = (self._sent.get(zone) or (self.neutral_c, 0))[0]
                button, heat, fan = self._plan(float(temp_c))
                if fan_pct is not None:
                    fan = min(19, max(0, round(fan_pct / 5) - 1))      # in heat too, and in place of the temperature's own
                if b is None or b[9] != MODE[button]:
                    await self._send(address, 1, button)
                    for _ in range(3 if b is None else 0):     # from silence: let it wake before the rest is said
                        if await self._heard(address) is not None:
                            break
                        await asyncio.sleep(0.5)
                if heat is not None:
                    await self._send(address, 3, heat)
                if fan is not None:
                    await self._send(address, 7, fan)
                self._sent[zone] = (float(temp_c), _now())
                if fan_pct is not None:
                    self._fan_chosen.add(zone)
                else:
                    self._fan_chosen.discard(zone)

                def done(s: bytes) -> bool:
                    return s[9] == MODE[button] and (heat is None or s[8] == heat) and (fan is None or s[10] == fan)
            end = asyncio.get_running_loop().time() + self.confirm_s
            for tries in range(int(self.confirm_s * 2), -1, -1):
                s = await self._heard(address, STALE_S if on else QUIET_S)
                ok = done(s) if s is not None else not on     # quiet after "off": it is off
                if ok or not tries or asyncio.get_running_loop().time() >= end:
                    break
                await asyncio.sleep(0.5)
            if s is None and ok:
                self._off_since[address] = self._quiet[address] = _now()
            self._zones[zone] = self._zone(zone, s)
            if on and s is not None:
                await self._timer(zone, address, s)
            self._frame = BedFrame(ts=_now(), zones={**{x: ZoneFrame() for x in self.zones}, **self._zones}, online=True)
            return ok
