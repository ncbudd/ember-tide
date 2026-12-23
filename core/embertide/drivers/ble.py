"""Beds reached over Bluetooth. The radio itself belongs to the device the core runs on: the phone app hands one in, so
nothing here knows about Android or iOS. It only ever answers questions; it never calls back."""

from __future__ import annotations

import asyncio
import logging
import time
from typing import Protocol

from .base import BedFrame, CommandError, ZoneFrame

log = logging.getLogger(__name__)


class BleError(CommandError):
    pass


class Radio(Protocol):
    """Each call connects first when needed and gives up by itself after a while (BleError)."""
    async def scan(self, prefixes: list[str], services: list[str], seconds: float) -> list[dict]: ...    # [{address, name}], nearest first; "paired" when the phone knows it already
    async def read(self, address: str, char: str) -> bytes: ...
    async def write(self, address: str, char: str, data: bytes) -> None: ...
    async def heard(self, address: str, char: str) -> tuple[bytes, float] | None: ...      # the last thing it told by itself, seconds ago
    async def release(self, address: str) -> None: ...


def _now() -> float:
    return time.time()


class BleBed:
    """What the Bluetooth beds have in common: one unit per side, asked every few seconds."""
    id = "ble"
    name = "Bluetooth bed"
    poll_s = 15.0
    sent_s = 20.0                                            # so long a new setting may take to show up

    def __init__(self, units: dict[str, str], radio: Radio, poll_s: float | None = None) -> None:
        self._units = {s: units[s] for s in ("left", "right") if units.get(s)}
        if not self._units:
            raise ValueError("Pick your bed first.")
        self.zones = list(self._units)
        self.radio = radio
        self.poll_s = poll_s or self.poll_s
        self.off_at: float | None = None                     # when the night is over (solo/live.py): the bed's own timer follows it
        self._frame: BedFrame | None = None
        self._zones: dict[str, ZoneFrame] = {}
        self._sent: dict[str, tuple[float, float]] = {}      # side -> (the temperature asked for, when)
        self._state = "starting"
        self._task: asyncio.Task | None = None
        self._one = asyncio.Lock()                           # one question at a time

    async def start(self) -> None:
        self._task = asyncio.create_task(self._run())

    async def stop(self) -> None:
        if self._task:
            self._task.cancel()
        await self.let_be()

    async def let_be(self) -> None:
        for a in self._units.values():
            try:
                await self.radio.release(a)
            except CommandError:
                pass

    async def _run(self) -> None:
        while True:
            await self._poll_once()
            await asyncio.sleep(self.poll_s)

    def latest(self) -> BedFrame | None:
        f = self._frame
        if f and _now() - f.ts >= 3 * self.poll_s + 30:
            f.online = False
        return f

    def status(self) -> dict:
        f, now = self._frame, _now()
        return {"driver": self.id, "name": self.name, "detail": self._state, "online": bool(f and f.online and now - f.ts < 3 * self.poll_s + 30),
                "age_s": round(now - f.ts, 1) if f else None}

    async def _poll_once(self) -> None:
        async with self._one:
            ok = True
            for side, address in self._units.items():
                try:
                    self._zones[side] = await self._read(side, address)
                except CommandError as e:
                    ok = False
                    self._state = str(e)
                except (ValueError, IndexError):
                    ok = False
                    self._state = f"The {self.name} gave an answer this app doesn't know"
            if ok:
                self._state = "connected"
                self._frame = BedFrame(ts=_now(), zones=dict(self._zones), online=True)

    def _asked(self, side: str, shown: float | None, near: float) -> float | None:
        """The temperature the core asked for when the bed shows (about) that, else what it shows: then it was changed by hand
        or by another app, and the core has to see it."""
        s = self._sent.get(side)
        if s is not None and (_now() - s[1] < self.sent_s or shown is not None and abs(shown - s[0]) <= near):
            return s[0]
        return shown

    async def _read(self, side: str, address: str) -> ZoneFrame:
        raise NotImplementedError

    async def command(self, raw: str) -> str:
        raise CommandError("This bed has no raw console.")
