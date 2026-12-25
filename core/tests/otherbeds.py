"""Pretend beds for the app without a server, all moving the same simulated bed: a Sleepme account (docks and a tracker), an
Eight Sleep Pod with free-sleep that follows its own schedule, and a Home Assistant with a thermostat and its sign-in.
Plus the rig: one phone on a virtual clock that can die, lose its network and come back."""

from __future__ import annotations

import asyncio
import json
from datetime import datetime
from urllib.parse import parse_qs, urlsplit
from zoneinfo import ZoneInfo

import httpx

import embertide.drivers.bedjet_ble as bedjet_ble
import embertide.drivers.ble as ble
import embertide.drivers.free_sleep as free_sleep
import embertide.drivers.ha_climate as ha_climate
import embertide.drivers.ooler_ble as ooler_ble
import embertide.drivers.sleepme as sleepme
import embertide.engine.controller as ctlmod
from embertide.clock import FixedClock
from embertide.config import Config
from embertide.drivers.sim import SimBed
from embertide.engine.controller import Controller
from embertide.models import load_household
from embertide.seed import default_household
from embertide.solo import setup as S
from embertide.solo.phone import SoloPhone
from embertide.solo.plan import DAYS
from embertide.store import Store
from solokit import NY, _PhoneClock, ts

f2c = lambda f: (f - 32) * 5 / 9      # noqa: E731
c2f = lambda c: c * 9 / 5 + 32        # noqa: E731


class Pretend:
    """One maker's service or device. Asked over HTTP; `run()` lets it do its own things as time passes."""

    def __init__(self, clock, sim) -> None:
        self.clock, self.sim = clock, sim
        self.online, self.log = True, []

    def run(self) -> None: ...

    def set(self, side: str, on: bool | None = None, temp: float | None = None) -> None:
        z = self.sim.z[side]
        z.on, z.setpoint = z.on if on is None else on, z.setpoint if temp is None else temp

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        await asyncio.sleep(0)
        if not self.online:
            raise httpx.ConnectError("unplugged", request=request)
        raw = await request.aread()
        kind = request.headers.get("content-type", "")
        body = json.loads(raw) if raw and "json" in kind else {k: v[0] for k, v in parse_qs(raw.decode()).items()} if raw else None
        st, out = self.answer(request.method, request.url.path, dict(request.url.params), body, request.headers)
        self.log.append((self.clock.now_ts(), request.method, request.url.path, body, st))
        return httpx.Response(st, request=request) if out is None else httpx.Response(st, json=out, request=request)

    async def aclose(self) -> None: ...
    async def __aenter__(self): return self
    async def __aexit__(self, *a): ...


class PretendSleepme(Pretend):
    TOKEN = "practice-sleepme-token"

    def __init__(self, clock, sim, docks=("left",), tracker: str | None = None) -> None:
        super().__init__(clock, sim)
        self.docks, self.tracker, self.minute = {f"dock-{s}": s for s in docks}, tracker, []

    def answer(self, method, path, params, body, headers):
        if headers.get("authorization") != f"Bearer {self.TOKEN}":
            return 401, {"message": "Unauthorized"}
        now = self.clock.now_ts()
        self.minute = [t for t in self.minute if int(t // 60) == int(now // 60)] + [now]
        if len(self.minute) > 10:
            return 429, {"message": "Too many requests"}
        path = path.removeprefix("/v1")
        if path == "/devices":
            return 200, [*[{"id": d, "name": f"Dock {s}", "attachments": ["CHILIPAD_PRO"]} for d, s in self.docks.items()],
                         *([{"id": "tracker", "name": "Tracker", "attachments": []}] if self.tracker else [])]
        d = path.removeprefix("/devices/")
        if d == "tracker" and self.tracker:
            o = self.sim.presence.get(self.tracker) if hasattr(self.sim, "presence") else None
            return 200, {"about": {"model": "ST501NA"}, "status": {"is_connected": True, "user_detected": bool(o)}}
        if d not in self.docks:
            return 404, {"message": "Not found"}
        z = self.sim.z[self.docks[d]]
        if method == "PATCH":
            self.set(self.docks[d], None if "thermal_control_status" not in body else body["thermal_control_status"] == "active", body.get("set_temperature_c"))
            return 200, {"set_temperature_c": z.setpoint, "thermal_control_status": "active" if z.on else "standby"}
        return 200, {"about": {"model": "DP999NA"}, "control": {"set_temperature_c": z.setpoint, "thermal_control_status": "active" if z.on else "standby"},
                     "status": {"is_connected": True, "is_water_low": False, "water_level": 100, "water_temperature_c": round(z.measured, 1)}}


class PretendPod(Pretend):
    """free-sleep: the device's state, and jobs that follow its weekly schedule in its own time zone."""

    def __init__(self, clock, sim, tz: str = NY) -> None:
        super().__init__(clock, sim)
        day = {"temperatures": {}, "power": {"on": "21:00", "off": "09:00", "onTemperature": 82, "enabled": False},
               "alarm": {"time": "09:00", "enabled": False, "vibrationIntensity": 1, "vibrationPattern": "rise", "duration": 10, "alarmTemperature": 78}}
        self.week = {s: {d: json.loads(json.dumps(day)) for d in DAYS} for s in ("left", "right")}
        self.settings = {"timeZone": tz, "left": {"name": "Left", "awayMode": False}, "right": {"name": "Right", "awayMode": False}}
        self.last = clock.now_ts()
        self.writes = 0
        self.version, self.until = "3.0.4", {}

    def update(self, side: str, on: bool | None, temp: float | None, at: float) -> None:
        """free-sleep's updateDeviceStatus: with either side away, both are driven; turning on gives 12 hours."""
        both = self.settings["left"]["awayMode"] or self.settings["right"]["awayMode"]
        for s in ("left", "right") if both else (side,):
            self.set(s, on, temp)
            if on is not None:
                self.until[s] = at + 43200 if on else at

    def run(self) -> None:
        now, tz = self.clock.now_ts(), ZoneInfo(self.settings["timeZone"])
        t = self.last // 60 * 60 + 60
        while t <= now:
            d = datetime.fromtimestamp(t, tz)
            hm = d.strftime("%H:%M")
            for side, until in self.until.items():
                if self.sim.z[side].on and t >= until:
                    self.set(side, False)
            for side, week in self.week.items():
                if self.settings[side]["awayMode"]:                      # no jobs for a side that is away
                    continue
                for i, name in enumerate(DAYS):
                    p, temps = week[name]["power"], week[name]["temperatures"]
                    def due(at: str, p=p, i=i) -> bool:
                        return hm == at and d.weekday() == (i if at >= p["on"] else (i + 1) % 7)
                    if p["enabled"] and hm == p["on"] and d.weekday() == i:
                        self.update(side, True, f2c(p["onTemperature"]), t)
                    for at, f in temps.items():                        # (they run whether or not the day is enabled)
                        if due(at):
                            self.update(side, None, f2c(f), t)
                    if p["enabled"] and due(p["off"]):
                        self.update(side, False, None, t)
            t += 60
        self.last = now

    def answer(self, method, path, params, body, headers):
        if path == "/api/settings":
            return 200, self.settings
        if path == "/api/schedules":
            if method == "POST":
                self.writes += 1
                for side, days in body.items():
                    for day, v in days.items():
                        have = self.week[side][day]
                        for hm in [*v.get("temperatures", {}), *[v.get("power", {}).get(k) for k in ("on", "off") if v.get("power", {}).get(k)]]:
                            assert len(hm) == 5 and hm[2] == ":"
                        assert all(isinstance(x, int) and 55 <= x <= 110 for x in v.get("temperatures", {}).values())
                        have["power"].update(v.get("power") or {})
                        for k in ("temperatures", "alarm"):
                            if k in v:
                                have[k] = v[k]
            return 200, json.loads(json.dumps(self.week))
        if path == "/api/deviceStatus":
            if method == "POST":
                for side in ("left", "right"):
                    v = body.get(side) or {}
                    if v:
                        self.update(side, v.get("isOn"), None if "targetTemperatureF" not in v else f2c(v["targetTemperatureF"]), self.clock.now_ts())
                return 204, None
            return 200, {**{s: {"currentTemperatureF": round(c2f(z.measured)), "targetTemperatureF": round(c2f(z.setpoint)), "isOn": bool(z.on),
                                "secondsRemaining": max(0, int(self.until.get(s, 0) - self.clock.now_ts())) if z.on else 0} for s, z in self.sim.z.items()},
                         "waterLevel": "true", "isPriming": False, "freeSleep": {"version": self.version, "branch": "main"}}
        return 404, {"error": {"message": "Not Found"}}


class PretendHome(Pretend):
    """Home Assistant with one thermostat per side, and its sign-in (short access tokens)."""

    def __init__(self, clock, sim, unit: str = "°F") -> None:
        super().__init__(clock, sim)
        self.unit, self.codes, self.refresh, self.access = unit, {}, {}, {}
        self.names = {"climate.bed_left": "left", "climate.bed_right": "right"}

    def allow(self, url: str) -> str:
        """The person signs in on the page: the address the browser is sent back to."""
        q = {k: v[0] for k, v in parse_qs(urlsplit(url).query).items()}
        assert urlsplit(q["client_id"]).netloc == urlsplit(q["redirect_uri"]).netloc and q["response_type"] == "code"
        code = f"code{len(self.codes)}"
        self.codes[code] = q["client_id"]
        return f"{q['redirect_uri']}?code={code}&state={q['state']}"

    def _token(self) -> str:
        t = f"access{len(self.access)}"
        self.access[t] = self.clock.now_ts() + 1800
        return t

    def answer(self, method, path, params, body, headers):
        if path == "/auth/providers":
            return 200, [{"name": "Home Assistant Local", "type": "homeassistant"}]
        if path == "/auth/token":
            if body.get("grant_type") == "authorization_code":
                if self.codes.pop(body["code"], None) != body["client_id"]:
                    return 400, {"error": "invalid_request"}
                r = f"refresh{len(self.refresh)}"
                self.refresh[r] = body["client_id"]
                return 200, {"access_token": self._token(), "refresh_token": r, "expires_in": 1800, "token_type": "Bearer"}
            if self.refresh.get(body.get("refresh_token")) != body.get("client_id"):
                return 400, {"error": "invalid_grant"}
            return 200, {"access_token": self._token(), "expires_in": 1800, "token_type": "Bearer"}
        if path == "/auth/revoke":
            self.refresh.pop(body.get("token"), None)
            return 200, None
        if self.access.get(headers.get("authorization", "").removeprefix("Bearer "), 0) <= self.clock.now_ts():
            return 401, None
        show = (lambda c: round(c2f(c))) if self.unit == "°F" else (lambda c: round(c, 1))
        read = f2c if self.unit == "°F" else float

        def state(e):
            z = self.sim.z[self.names[e]]
            return {"entity_id": e, "state": "heat_cool" if z.on else "off", "attributes": {
                "friendly_name": f"Bed {self.names[e]}", "hvac_modes": ["off", "heat_cool"], "temperature": show(z.setpoint), "current_temperature": show(z.measured),
                "min_temp": show(12), "max_temp": show(46), "target_temp_step": 1}}
        if path == "/api/config":
            return 200, {"unit_system": {"temperature": self.unit}}
        if path == "/api/states":
            return 200, [{"entity_id": "climate.hallway", "state": "heat", "attributes": {"friendly_name": "Hallway"}}, *[state(e) for e in self.names]]
        if path.startswith("/api/states/"):
            e = path.removeprefix("/api/states/")
            return (200, state(e)) if e in self.names else (404, None)
        if path.startswith("/api/services/climate/"):
            if hasattr(self, "jets"):
                return 200, []
            side, what = self.names[body["entity_id"]], path.rsplit("/", 1)[1]
            if what == "set_hvac_mode":
                self.set(side, body["hvac_mode"] != "off")
            elif what == "turn_off":
                self.set(side, False)
            elif what == "turn_on":
                self.set(side, True)
            elif what == "set_temperature":
                self.set(side, True if body.get("hvac_mode") not in (None, "off") else None, read(body["temperature"]))
            return 200, []
        return 404, None


FAN_PERCENT = [f"{i}%" for i in range(5, 101, 5)]
BEDJET_LIMITS = {"cool": (19.0, 25.5), "heat": (22.0, 40.0), "dry": (19.0, 30.5), "fan_only": (19.0, 25.5)}


class HaBedJet:
    """A BedJet as Home Assistant shows it, by either integration.
    "ha-bedjet": off/cool/heat/dry, and min/max are those of the mode it is in (or was in last).
    "esphome": off/heat/fan_only/dry, always 19 to 43 °C, the room's temperature as the current one.
    Home Assistant refuses a temperature outside min/max."""

    def __init__(self, shape: str, unit: str = "°C", name: str = "Bed air") -> None:
        self.shape, self.unit, self.name = shape, unit, name
        self.mode, self.limits_of, self.target, self.fan = "off", "cool", 24.0, "50%"
        self.refused: list[float] = []

    def show(self, c: float) -> float:
        return round(c2f(c)) if self.unit == "°F" else round(c * 2) / 2

    def limits(self) -> tuple[float, float]:
        lo, hi = (19.0, 43.0) if self.shape == "esphome" else BEDJET_LIMITS[self.limits_of]
        return self.show(lo), self.show(hi)

    def state(self, eid: str) -> dict:
        lo, hi = self.limits()
        cold = "fan_only" if self.shape == "esphome" else "cool"
        return {"entity_id": eid, "state": self.mode, "attributes": {
            "friendly_name": self.name, "hvac_modes": ["off", cold, "heat", "dry"] if self.shape == "ha-bedjet" else ["off", "heat", cold, "dry"],
            "fan_modes": FAN_PERCENT, "fan_mode": self.fan, "temperature": self.show(self.target), "current_temperature": self.show(21.0),
            "min_temp": lo, "max_temp": hi, "target_temp_step": 1.0}}

    def call(self, service: str, body: dict) -> int:
        if service == "set_hvac_mode":
            mode = body["hvac_mode"]
            if mode not in self.state("x")["attributes"]["hvac_modes"]:
                return 400
            self.mode = mode
            if mode != "off":
                self.limits_of = mode
        elif service == "set_temperature":
            lo, hi = self.limits()
            v = body["temperature"]
            if not lo <= v <= hi:
                self.refused.append(v)
                return 400
            self.target = f2c(v) if self.unit == "°F" else v
        elif service == "set_fan_mode":
            self.fan = body["fan_mode"]
        return 200


class PretendBedJetHome(PretendHome):
    """The same Home Assistant, its two beds being BedJets."""

    def __init__(self, clock, sim, shape: str = "ha-bedjet", unit: str = "°F") -> None:
        super().__init__(clock, sim, unit)
        self.jets = {e: HaBedJet(shape, unit, f"Air {s}") for e, s in self.names.items()}

    def answer(self, method, path, params, body, headers):
        st, out = super().answer(method, path, params, body, headers)
        if st != 200:
            return st, out
        if path == "/api/states":
            return st, [out[0], *[j.state(e) for e, j in self.jets.items()]]
        if path.startswith("/api/states/"):
            e = path.removeprefix("/api/states/")
            return st, self.jets[e].state(e)
        if path.startswith("/api/services/climate/"):
            e = body["entity_id"]
            j = self.jets[e]
            st = j.call(path.rsplit("/", 1)[1], body)
            z = self.sim.z[self.names[e]]
            z.on = j.mode != "off"
            if j.mode == "heat":
                z.setpoint = j.target
            elif j.mode in ("cool", "fan_only"):
                z.setpoint = 26 - max(0, (int(j.fan[:-1]) / 100 - 0.3) / 0.7) * 10
            return st, out if st == 200 else None
        return st, out


class LiveWorld:
    """A home with one of these beds and one phone, on a virtual clock."""

    def __init__(self, tmp_path, monkeypatch, start: str, make, tz: str = NY, step: float = 30) -> None:
        ctlmod.MIN_CMD_GAP_S = 0.0
        self.tz, self.clock, self.step = ZoneInfo(tz), FixedClock(ts(start, tz), tz), step
        self.sim = SimBed(self.clock)
        self.sim.scripted, self.sim.blips = False, False
        self.sim.presence = {}
        self.maker = make(self.clock, self.sim)
        for m in (free_sleep, ha_climate, sleepme, ble, bedjet_ble, ooler_ble):
            monkeypatch.setattr(m, "_now", self.clock.now_ts)
        self.path, self.trace, self.asked = tmp_path, [], []
        self.alive, self.net = False, True
        self.store = Store(tmp_path / "phone.db")
        self.boot()

    # the phone's network
    async def handle_async_request(self, request):
        await asyncio.sleep(0)
        if not self.net:
            raise httpx.ConnectError("no network", request=request)
        return await self.maker.handle_async_request(request)

    def boot(self) -> None:
        cfg = Config(bed="phone", data_dir=self.path, tz=self.tz.key, port=8790)
        clock = _PhoneClock(self, self.tz)
        self.phone = SoloPhone(cfg, self.store, clock)
        self.phone.net = self
        if isinstance(self.maker, PretendRadio):
            self.phone.ble = self.maker
        saved = self.store.get("household")
        self.c = Controller(load_household(saved) if saved else default_household(), self.phone.driver, self.store, clock)
        self.c.min_cmd_gap_s = 0.0
        self.phone.attach(self.c)
        self.next_poll, self.alive = 0.0, True

    def crash(self) -> None:
        self.alive = False

    async def connect(self, choice: dict, **kw) -> None:
        from embertide.solo import beds
        self.phone.store.put(beds.CHOICE, choice)
        self.seen = await beds.look(choice, self.phone)
        await S.start_live(self.phone, **{"units": {}, "sides": ["left"], "feel": "hot", "bed": "22:15", "wake": "06:30", **kw})

    @property
    def k(self):
        return self.phone.keeper

    @property
    def e(self):
        return self.c.engines[self.k.person().id]

    async def _tick(self) -> None:
        now = self.now()
        if now >= self.next_poll or self.phone.driver.hurry:
            await self.phone.driver.look_once()
            self.next_poll = now + self.phone.driver.inner.poll_s
        await self.c.tick()
        for t in list(self.c._inflight.values()):
            await t
        await self.k.sync(now)
        self.c._persist()

    async def press(self, fn) -> None:
        fn(self.e, self.now())
        await self.c.tick(force={self.k.person().id})
        for t in list(self.c._inflight.values()):
            await t
        await self.k.sync(self.now())

    def now(self) -> float:
        return self.clock.now_ts()

    def hm(self, t: float | None = None) -> str:
        return datetime.fromtimestamp(self.now() if t is None else t, self.tz).strftime("%H:%M")

    async def run(self, until: str | float) -> None:
        from solokit import World
        await World.run(self, until)

    # solokit.World.run drives these
    @property
    def orion(self):
        return self.maker

    @property
    def phones(self):
        return [_Tick(self)]

    def note(self) -> None:
        self.trace.append((self.now(), {s: (bool(z.on), z.setpoint) for s, z in self.sim.z.items()}))
        if self.alive:
            self.asked.append((self.now(), self.e.s.target_c))

    def lie(self, yes: bool, side: str = "left") -> None:
        self.sim.presence[side] = yes
        self.sim.set_presence(side, yes)

    def misses(self, start: float, end: float, side: str = "left", tol: float = 0.7, grace: float = 200) -> list:
        import solokit
        return solokit.misses(self, self, start, end, side, tol, grace)


class _Tick:
    def __init__(self, w: LiveWorld) -> None:
        self.w = w

    async def tick(self) -> None:
        if self.w.alive:
            await self.w._tick()


# ---------- Bluetooth ----------
class PretendRadio:
    """This phone's Bluetooth, with one BedJet or OOLER per side near it."""

    def __init__(self, clock, sim, kind: str, sides=("left",)) -> None:
        self.clock, self.sim, self.kind = clock, sim, kind
        make = BedJetBox if kind == "bedjet" else OolerBox
        self.units = {f"AA:00:00:00:00:0{i}": make(clock, sim, s) for i, s in enumerate(sides)}
        self.online, self.net, self.log, self.linked = True, True, [], set()
        self.silent: dict = {}                               # a link that looks open but says nothing: address -> the last thing heard, when
        self.told: dict = {}                                 # what this link has heard: address -> (status, when)

        self.lets_in: float | None = None                    # an OOLER takes a new phone until then; None: it takes anyone
        self.paired: set = set()
        self.remembered: set = set()                         # units the phone itself still has a pairing for

    def go_silent(self) -> None:
        for a, u in self.units.items():
            self.silent[a] = (u.status(), self.clock.now_ts())

    def run(self) -> None:
        for a, u in self.units.items():
            u.run()
            if a in self.linked and getattr(u, "quiet_when_off", False) and u.mode:
                self.told[a] = (u.status(), self.clock.now_ts())

    def _unit(self, address):
        from embertide.drivers.ble import BleError
        if not self.online or address not in self.units:
            raise BleError("Not in reach")
        self.linked.add(address)
        return self.units[address]

    async def scan(self, prefixes, services, seconds):
        await asyncio.sleep(0)
        return [{"address": a, "name": u.name, "paired": a in self.paired | self.remembered} for a, u in self.units.items() if self.online and u.name.startswith(tuple(prefixes))]

    async def read(self, address, char):
        await asyncio.sleep(0)
        return self._unit(address).read(char)

    async def write(self, address, char, data):
        await asyncio.sleep(0)
        assert isinstance(data, bytes) and 0 < len(data) <= 512
        if self.lets_in is not None and address not in self.paired:
            from embertide.drivers.ble import BleError
            if self.clock.now_ts() > self.lets_in:
                raise BleError("Pairing didn't work")
            self.paired.add(address)
        self._unit(address).write(char, data)
        self.log.append((self.clock.now_ts(), "WRITE", char, data, 200))

    async def heard(self, address, char):
        await asyncio.sleep(0)
        u = self._unit(address)
        if address in self.silent:
            b, at = self.silent[address]
            return b, self.clock.now_ts() - at
        if getattr(u, "quiet_when_off", False):
            if u.mode:
                self.told[address] = (u.status(), self.clock.now_ts())
            if address not in self.told:
                return None
            b, at = self.told[address]
            # off: by the time anyone asks, it has been quiet for a few seconds
            return b, self.clock.now_ts() - at + (0.2 if u.mode else 3.0)
        return u.status(), 0.2

    async def release(self, address):
        self.linked.discard(address)
        self.silent.pop(address, None)
        self.told.pop(address, None)


class BedJetBox:
    """A BedJet 3 as its protocol notes describe it, moving one side of the simulated bed. Its fan is shown as a temperature."""
    name = "BEDJET_V3"
    LONG = {1: 4 * 3600, 3: 10 * 3600, 2: 600, 4: 12 * 3600, 5: 12 * 3600}
    LIMITS = {0: (38, 86), 1: (44, 80), 2: (86, 86), 3: (44, 66), 4: (38, 51), 5: (38, 61)}    # temperature steps per mode

    def __init__(self, clock, sim, side) -> None:
        self.clock, self.sim, self.side = clock, sim, side
        self.mode, self.target, self.fan, self.until = 0, 60, 9, 0.0
        self.quiet_when_off = False                             # a unit that sends no status while it is off
        self.most = dict(self.LONG)                             # the longest each mode may run, as its status says
        self.runtimes = 0                                       # how often its timer was set

    def run(self) -> None:
        if self.mode and self.clock.now_ts() >= self.until:
            self.mode = 0
        self._show()

    def _show(self) -> None:
        z = self.sim.z[self.side]
        z.on = self.mode != 0
        if z.on:
            z.setpoint = self.target / 2 if self.mode in (1, 2, 3) else 26 - max(0, ((self.fan + 1) / 20 - 0.3) / 0.7) * 10

    def write(self, char, d) -> None:
        assert char.startswith("00002004"), char
        if d[0] == 1:
            mode = {1: 0, 2: 4, 3: 1, 4: 2, 5: 5, 6: 3}[d[1]]
            if mode and mode != self.mode:
                self.target, self.fan = {1: 68, 3: 60}.get(mode, 60), 9          # each mode begins with its own settings
                self.until = self.clock.now_ts() + self.most[mode]
            self.mode = mode
        elif self.mode and d[0] == 2:
            self.runtimes += 1
            self.until = self.clock.now_ts() + min(self.most[self.mode], d[1] * 3600 + d[2] * 60)
        elif self.mode and d[0] == 3:
            assert 38 <= d[1] <= 86
            if d[1] <= self.LIMITS[self.mode][1]:               # it doesn't take more than the mode can do
                self.target = d[1]
        elif self.mode and d[0] == 7:
            assert 0 <= d[1] <= 19
            self.fan = d[1]
        self._show()

    def read(self, char) -> bytes:
        assert char.startswith("00002001"), char
        return b"Bedroom\0\0\0"

    def status(self) -> bytes:
        left = int(max(0, self.until - self.clock.now_ts())) if self.mode else 0
        t = int(self.sim.z[self.side].measured * 2)
        most, (lo, hi) = self.most.get(self.mode, 0), self.LIMITS[self.mode]
        return bytes([1, 0x56, 31, 1, left // 3600, left % 3600 // 60, left % 60, t, self.target, self.mode, self.fan, most // 3600, most % 3600 // 60, lo, hi, 0, 0, 42, 0, 1])


class OolerBox:
    """An OOLER: whole °F, deaf for a new temperature while off, and a week's schedule it follows with its own clock."""
    name = "OOLER-1234"

    def __init__(self, clock, sim, side) -> None:
        from embertide.drivers import ooler_ble as o
        self.o, self.clock, self.sim, self.side = o, clock, sim, side
        self.v = {o.POWER: b"\0", o.SET_F: bytes([70]), o.UNIT: b"\0", o.WATER_LEVEL: bytes([100]), o.PLAN_NO: b"\x05\0",
                  o.PLAN_TIMES: bytes(140), o.PLAN_TEMPS: bytes([255] * 70)}
        self.off_by: float | None = None                    # its clock, as a difference to the real local time; None = never set
        self.v[o.CLEAN] = b"\0"
        self.v[o.ZONE] = b"\0\0"
        self.deaf_when_off = False                          # drops every write but the power button while it is off
        self.power_log: list[bytes] = []
        self.last = clock.now_ts()
        self.plans = 0

    def run(self) -> None:
        now = self.clock.now_ts()
        if self.off_by is not None:
            ev = dict(self.o.unpack(self.v[self.o.PLAN_TIMES], self.v[self.o.PLAN_TEMPS]))
            t = self.last // 60 * 60 + 60
            while t <= now:
                f = ev.get(int((t + self.off_by) // 60) % 10080)
                if f == 0:
                    self.v[self.o.POWER] = b"\0"
                elif f is not None:
                    self.v[self.o.POWER], self.v[self.o.SET_F] = b"\1", bytes([f])
                t += 60
        self.last = now
        self._show()

    def _show(self) -> None:
        z = self.sim.z[self.side]
        z.on, z.setpoint = self.v[self.o.POWER] == b"\1", self.o.to_c(self.v[self.o.SET_F][0])

    def clean(self, on: bool) -> None:
        """A clean cycle: it runs at 75 °F by itself and ends switched off."""
        o = self.o
        self.v[o.CLEAN] = bytes([on])
        self.v[o.POWER] = bytes([on])
        if on:
            self.v[o.SET_F] = bytes([75])
        self._show()

    def write(self, char, d) -> None:
        o = self.o
        if char == o.POWER:
            self.power_log.append(d)
        elif self.deaf_when_off and self.v[o.POWER] == b"\0":
            return
        if char == o.CLOCK:
            import struct
            y, mo, day, h, mi, s, dow, _, _ = struct.unpack("<HBBBBBBBB", d)
            assert datetime(y, mo, day).isoweekday() == dow
            self.off_by = ((dow - 1) * 86400 + h * 3600 + mi * 60 + s - self.clock.now_ts()) % 604800
        elif char == o.ZONE:
            self.v[char] = d
        elif char in (o.PLAN_TIMES, o.PLAN_NO):
            assert len(d) == (140 if char == o.PLAN_TIMES else 2)
            self.v[char] = o.swapped(d)
            self.plans += char == o.PLAN_NO
        elif char == o.PLAN_TEMPS:
            assert len(d) == 70
            self.v[char] = d
        elif char == o.POWER or self.v[o.POWER] == b"\1":
            assert char != o.SET_F or 55 <= d[0] <= 115
            self.v[char] = d
        self._show()

    def read(self, char) -> bytes:
        if char == self.o.CLOCK:
            if self.off_by is None:
                return bytes(10)
            t = int(self.clock.now_ts() + self.off_by) % 604800
            return bytes([0xea, 0x07, 1, 1, t % 86400 // 3600, t % 3600 // 60, t % 60, t // 86400 + 1, 0, 0])
        if char == self.o.WATER_TEMP:
            return bytes([round(c2f(self.sim.z[self.side].measured))])
        return self.v[char]
