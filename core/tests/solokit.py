"""Rig for the app without a server: the real engine, driver, sign-in and keeper on a virtual clock, against the pretend
Orion cloud with the simulated bed (embertide/solo/practice.py). No network, no waiting."""

from __future__ import annotations

import asyncio
from datetime import datetime
from zoneinfo import ZoneInfo

import embertide.engine.controller as ctlmod
from embertide.clock import FixedClock
from embertide.drivers.sim import SimBed
from embertide.engine.controller import Controller
from embertide.models import load_household
from embertide.seed import default_household
from embertide.solo import setup as S
from embertide.solo.bed import SoloBed
from embertide.solo.keeper import Keeper
from embertide.solo.practice import PracticeOrion
from embertide.solo.signin import OrionSignIn
from embertide.store import Store

NY = "America/New_York"
KEY = "os_practice_key"
BACK = "http://localhost:8790/orion/callback"


def ts(s: str, tz: str = NY) -> float:
    return datetime.fromisoformat(s).replace(tzinfo=ZoneInfo(tz)).timestamp()


class Phone:
    """One phone running Ember & Tide by itself. It can die, come back, sleep and lose its internet."""

    def __init__(self, world: "World", path, user: str) -> None:
        self.w, self.path, self.user = world, path, user
        self.alive, self.net = False, True
        self.asked: list[tuple[float, float | None]] = []      # what the engine wanted, tick by tick
        self.store = Store(path / f"{user}.db")
        self.boot()

    def boot(self) -> None:
        w = self.w
        self.auth = OrionSignIn(self.store, now=w.clock.now_ts, transport=_Link(self))
        self.bed = SoloBed(self.auth, transport=_Link(self), now=w.clock.now_ts, mono=w.clock.now_ts)
        saved = self.store.get("household")
        self.c = Controller(load_household(saved) if saved else default_household(), self.bed, self.store, _PhoneClock(w, w.tz))
        self.c.min_cmd_gap_s = 0.0
        self.k = Keeper(self.c, self.bed)
        S.restore(self.c, self.k, self.bed)
        self.next_poll = 0.0
        self.alive = True

    def die(self) -> None:
        self.c._persist()
        self.alive = False

    def crash(self) -> None:
        """Gone without a chance to save anything more."""
        self.alive = False

    async def tick(self) -> None:
        if not self.alive:
            return
        now = self.w.clock.now_ts()
        if now >= self.next_poll:
            self.next_poll = now + await self.bed.poll_once()
        await self.c.tick()
        for t in list(self.c._inflight.values()):
            await t
        await self.k.sync(now)
        self._n = getattr(self, "_n", 0) + 1
        if self._n % 3 == 0:
            self.c._persist()

    async def press(self, fn) -> None:
        """A tap in the app: applied and sent straight away."""
        fn(self.e, self.w.clock.now_ts())
        await self.c.tick(force={self.me.id})
        for t in list(self.c._inflight.values()):
            await t
        await self.k.sync(self.w.clock.now_ts())

    @property
    def me(self):
        return self.k.person()

    @property
    def e(self):
        return self.c.engines[self.me.id]

    async def sign_in(self, how: str = "sign_in") -> None:
        if how == "key":
            self.w.orion.keys[KEY + self.user] = self.user
            self.auth.use_key(KEY + self.user)
        else:
            url = await self.auth.begin(BACK)
            self.w.orion.sign_in_as = self.user
            from urllib.parse import parse_qs, urlsplit
            await self.auth.finish({k: v[0] for k, v in parse_qs(urlsplit(self.w.orion.allow(url)).query).items()})
        await self.bed.poll_once()

    async def set_up(self, how: str = "sign_in", **kw) -> dict:
        await self.sign_in(how)
        out = await S.start(self.c, self.k, self.bed, **kw)
        await self.bed.poll_once()
        return out


class _Link:
    """This phone's own internet connection to the shared cloud."""

    def __init__(self, phone: Phone) -> None:
        self.p = phone

    async def handle_async_request(self, request):
        await asyncio.sleep(0)                                       # as on a real phone, other work goes on meanwhile
        if not self.p.net:
            import httpx
            raise httpx.ConnectError("no internet", request=request)
        return await self.p.w.orion.handle_async_request(request)

    async def aclose(self) -> None: ...
    async def __aenter__(self): return self
    async def __aexit__(self, *a): ...


class _PhoneClock:
    """The world's time in the phone's (bed's) own zone."""

    speed = 1.0

    def __init__(self, world, tz) -> None:
        self.w, self.tz = world, tz

    def now_ts(self) -> float:
        return self.w.clock.now_ts()

    def now(self) -> datetime:
        return datetime.fromtimestamp(self.now_ts(), self.tz)


class World:
    def __init__(self, tmp_path, start: str, *, users=("user-a",), tz: str = NY, owners=None, step: float = 30, bed_cls=SimBed) -> None:
        ctlmod.MIN_CMD_GAP_S = 0.0
        self.tz = ZoneInfo(tz)
        self.clock = FixedClock(ts(start, tz), tz)
        self.sim = bed_cls(self.clock)
        self.sim.scripted, self.sim.blips = False, False
        self.orion = PracticeOrion(self.clock, self.sim, tz=tz, owners=owners)
        self.step = step
        self.phones = [Phone(self, tmp_path, u) for u in users]
        self.trace: list[tuple[float, dict]] = []       # (time, {side: (on, setpoint, engine target)})

    @property
    def phone(self) -> Phone:
        return self.phones[0]

    def now(self) -> float:
        return self.clock.now_ts()

    def hm(self, t: float | None = None) -> str:
        return datetime.fromtimestamp(self.now() if t is None else t, self.tz).strftime("%H:%M")

    async def run(self, until: str | float, each=None) -> None:
        """Let time pass until a clock time ("23:30", the next one) or for a number of minutes."""
        if isinstance(until, str):
            from datetime import timedelta
            d = datetime.fromtimestamp(self.now(), self.tz)
            h, m = map(int, until.split(":"))
            t = d.replace(hour=h, minute=m, second=0, microsecond=0)
            if t <= d:
                t = (d + timedelta(days=1)).replace(hour=h, minute=m, second=0, microsecond=0)
            end = t.timestamp()
        else:
            end = self.now() + until * 60
        while self.now() < end:
            self.clock.advance(min(self.step, end - self.now()))
            self.orion.run()
            for p in self.phones:
                await p.tick()
            self.note()
            if each:
                each(self)

    def note(self) -> None:
        self.trace.append((self.now(), {s: (bool(z.on), z.setpoint) for s, z in self.sim.z.items()}))
        for p in self.phones:
            if p.alive:
                p.asked.append((self.now(), p.e.s.target_c))

    def bed_at(self, side: str, hhmm: str) -> tuple[bool, float]:
        """What the side was set to at this clock time (the latest one in the trace)."""
        for t, d in reversed(self.trace):
            if self.hm(t) == hhmm:
                return d[side]
        raise AssertionError(f"nothing recorded at {hhmm}")

    def get_in(self, side: str = "left") -> None:
        self.sim.set_presence(side, True)

    async def lie_down(self, side: str, until: str | None = None) -> None:
        """Getting in, second by second: which pad lights up first matters."""
        keep, self.step = self.step, 1
        await self.run(0.4)
        self.get_in(side)
        await self.run(1)
        self.step = keep
        if until:
            await self.run(until)

    def get_up(self, side: str = "left") -> None:
        self.sim.set_presence(side, False)

    def requests(self, method: str = "", path: str = "", since: float = 0) -> list:
        return [x for x in self.orion.log if x[0] >= since and x[1].startswith(method) and path in x[2]]


def off_by(w: World, phone: Phone, start: float, end: float, side: str = "left") -> tuple[float, float]:
    """(worst, average) distance between what the bed did and the engine's own curve for the night, allowing the steps
    their three minutes."""
    from embertide.engine.rhythm import target_at
    n = phone.e.night
    ds = []
    for t, d in w.trace:
        if start <= t < end:
            on, sp = d[side]
            near = [v for x in (-180, -90, 0, 90, 180) if (v := target_at(n, min(max(t + x, n.phases[0].start), n.end - 1))[0]) is not None]
            ds.append(min(abs(sp - v) for v in near) if on else 99.0)
    return max(ds), sum(ds) / len(ds)


def misses(w: World, phone: Phone, start: float, end: float, side: str = "left", tol: float = 0.7, grace: float = 240) -> list:
    """Moments the bed was not where the engine wanted it (while this phone was running), leaving out the first minutes
    after a change: Orion's steps are five minutes apart and the bed is read every 20 seconds."""
    bed = {t: d[side] for t, d in w.trace}
    out, bad_since = [], None
    for t, want in phone.asked:
        if not start <= t < end or t not in bed:
            continue
        on, sp = bed[t]
        ok = (want is None and not on) or (want is not None and on and abs(sp - want) <= tol)
        bad_since = None if ok else (bad_since or t)
        if not ok and t - bad_since > grace:
            out.append((w.hm(t), want, on, sp))
    return out
