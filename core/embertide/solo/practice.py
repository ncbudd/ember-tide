"""A pretend Orion cloud with a simulated bed behind it, for the practice bed and for the tests.

It answers the way docs.orionsleep.com/api describes (checked 2026-12-23): the same paths, limits and refusals. It runs
on the app's clock, so a night can pass in a second. Used as an httpx transport: nothing goes over the network."""

from __future__ import annotations

import hashlib
import json
import secrets
from base64 import urlsafe_b64encode
from datetime import date, datetime, timedelta
from urllib.parse import parse_qs, urlencode, urlsplit
from zoneinfo import ZoneInfo

import httpx

from ..drivers.sim import SimBed

ZONES = {"zone_a": "left", "zone_b": "right"}
DAYS = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
PHASES = ("bedtime", "night", "dawn", "alarm")
OWN_LABELS = {"bedtime", "night", "dawn", "alarm", "turn_off", "turn_on"}      # the schedule's own steps
CODE = {"awake": 0, "light": 1, "deep": 2, "rem": 3}


class Refused(Exception):
    def __init__(self, status: int, code: str, message: str, headers: dict | None = None) -> None:
        super().__init__(message)
        self.status, self.code, self.headers = status, code, headers or {}


def _week(bed: str, night: str, dawn: str, alarm: str, temps=(20.0, 18.0, 19.5, 23.0), alarm_on=False) -> list[dict]:
    return [{"day": d, "enabled": True, "alarm_enabled": alarm_on,
             "phases": [{"phase": p, "time": t, "temp_c": c} for p, t, c in zip(PHASES, (bed, night, dawn, alarm), temps)]}
            for d in DAYS]


class PracticeOrion(httpx.AsyncBaseTransport):
    def __init__(self, clock, bed: SimBed | None = None, *, tz: str = "America/New_York", owners: dict[str, str] | None = None,
                 serial: str = "PRACTICE01") -> None:
        self.clock, self.tz = clock, ZoneInfo(tz)
        self.bed = bed or SimBed(clock)
        self.device_id, self.serial = "dev-practice", serial
        # who sleeps where: zone -> user id
        self.owners = owners or {"zone_a": "user-a", "zone_b": "user-b"}
        users = list(dict.fromkeys(self.owners.values()))
        self.roles = {u: "guest" if i else "owner" for i, u in enumerate(users)}     # a second person is a guest
        self.week = {u: _week("22:15", "23:00", "05:45", "06:30") for u in users}
        self.nights: dict[str, dict[str, dict]] = {u: {} for u in users}
        self.away: dict[str, dict] = {u: {"is_away": False, "returns_at": None} for u in users}
        self.events: list[dict] = []
        self.keys: dict[str, str] = {}                 # API key -> user id
        self.intelligence: list[dict] = []
        self.range = (10.0, 45.0)
        self.relief: dict[str, dict] = {}
        # Orion's sign-in
        self.clients: dict[str, dict] = {}
        self.codes: dict[str, dict] = {}
        self.access: dict[str, dict] = {}
        self.refresh: dict[str, dict] = {}
        self.sign_in_as = users[0]
        self.iss = "https://auth.orionsleep.com"
        self.access_s, self.session_s = 3600, 30 * 86400
        # things that can go wrong
        self.offline = False                           # this phone has no internet
        self.bed_online = True                         # the bed is connected to Orion
        self.fail: list[tuple[str, str, int]] = []     # (method, path start, status) for the next matching requests
        self.limit = 120                               # requests a minute
        self.set_zone_moves_night = False              # "can also change the rest of tonight's schedule"
        # what happened
        self.log: list[tuple[float, str, str, dict | None, int]] = []
        self.ran: list[tuple[float, str, str, float | None, bool]] = []      # (when, what, zone, temp, on) the cloud did by itself
        self.skipped: list[dict] = []
        self.history: dict[str, list[tuple[float, int | None]]] = {z: [] for z in ZONES}
        self._hits: list[float] = []
        self._n = 0
        self._done_steps: set = set()
        self._moved: dict[tuple[str, str], float] = {}
        self._waiting: dict[str, dict] = {}            # zone -> set while the bed was offline
        self._last = clock.now_ts()

    # ---------- the bed ----------
    def _set(self, zone: str, temp: float | None, on: bool | None) -> None:
        z = self.bed.z[ZONES[zone]]
        if temp is not None:
            z.setpoint = round(min(self.range[1], max(self.range[0], float(temp))), 2)
        if on is not None:
            z.on = bool(on)

    def _zone(self, zone: str) -> dict:
        z = self.bed.z[ZONES[zone]]
        return {"id": zone, "temp": z.setpoint, "on": bool(z.on), **self._waiting.get(zone, {})}

    def _apply(self, t: float, what: str, zone: str, temp: float | None, on: bool | None) -> None:
        """Something due by itself. While relief runs it waits, and becomes what relief goes back to."""
        r = self.relief.get(zone)
        if r is not None:
            r["back"] = (temp if temp is not None else r["back"][0], r["back"][1] if on is None else on)
        else:
            self._set(zone, temp, on)
        self.ran.append((t, what, zone, temp, bool(self._zone(zone)["on"] if on is None else on)))

    # ---------- time ----------
    def sleep_day(self, t: float) -> date:
        d = datetime.fromtimestamp(t, self.tz)
        return (d - timedelta(days=1)).date() if d.hour < 12 else d.date()

    def _at(self, day: date, hm: str) -> float:
        h, m = map(int, hm.split(":"))
        return datetime(day.year, day.month, day.day, h, m, tzinfo=self.tz).timestamp() if h >= 12 else \
            datetime.combine(day + timedelta(days=1), datetime.min.time().replace(hour=h, minute=m), self.tz).timestamp()

    def night_of(self, user: str, day: date) -> dict:
        base = next(w for w in self.week[user] if w["day"] == DAYS[day.weekday()])
        out = json.loads(json.dumps({k: v for k, v in base.items() if k != "day"}))
        own = self.nights[user].get(day.isoformat())
        if own:
            _merge(out, own)
        return {"sleep_day": day.isoformat(), **out}

    def steps(self, user: str, day: date) -> list[tuple[float, str, float | None, bool]]:
        n = self.night_of(user, day)
        if not n["enabled"] or self.away[user]["is_away"]:
            return []
        out = [(self._at(day, p["time"]), p["phase"], p["temp_c"] + self._moved.get((user, day.isoformat()), 0.0), True)
               for p in n["phases"] if p["time"]]
        alarm = next((s for s in out if s[1] == "alarm"), None)
        if alarm and n["alarm_enabled"]:
            out.append((alarm[0] + 600, "turn_off", None, False))
        elif alarm is not None:
            out = [s for s in out if s[1] != "alarm"]          # the alarm phase is off: the bed keeps running
        return sorted(out)

    def run(self) -> None:
        """Do everything that came due since the last call, minute by minute."""
        now = self.clock.now_ts()
        if now < self._last:                                    # the clock was set back
            self._last = now
        t = self._last
        while t < now:
            t = min(now, (int(t) // 60 + 1) * 60)
            self._due(t)
        self._last = now
        if self.bed_online:
            for zone in list(self._waiting):                   # what was set while it was offline reaches the bed
                w = self._waiting.pop(zone)
                self._set(zone, w.get("temp"), w.get("on"))
        self.bed._tick()
        self._record(now)

    def _due(self, t: float) -> None:
        for zone, r in list(self.relief.items()):
            if t >= r["end"]:
                self._end_relief(zone)
        for u, a in self.away.items():
            if a["is_away"] and a["returns_at"] and self.sleep_day(t).isoformat() >= a["returns_at"]:
                a.update(is_away=False, returns_at=None)
        if self.bed_online:
            for zone, u in self.owners.items():
                for at, name, temp, on in self.steps(u, self.sleep_day(t)):
                    key = (zone, at, name)
                    if at <= t and key not in self._done_steps:
                        self._done_steps.add(key)
                        if t - at <= 1800:
                            self._apply(t, name, zone, temp, on)
        for ev in sorted(self.events, key=lambda e: e["at"]):
            if ev["at"] > t:
                continue
            if t - ev["at"] > 1800:
                self.skipped.append(ev)
                self.events.remove(ev)
            elif self.bed_online:
                self.events.remove(ev)
                for z in ev["zones"]:
                    self._apply(t, ev["label"], z["id"], z.get("temp"), z.get("on"))

    def _end_relief(self, zone: str) -> None:
        r = self.relief.pop(zone)
        self._set(zone, r["back"][0], r["back"][1])

    def _record(self, now: float) -> None:
        for zone, side in ZONES.items():
            h = self.history[zone]
            st = self.bed.true_stage(side, now)
            if h and now - h[-1][0] < 30:
                continue
            h.append((now, CODE.get(st) if st else None))
            if len(h) > 12000:
                del h[:2000]

    # ---------- requests ----------
    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        if self.offline:
            raise httpx.ConnectError("no internet", request=request)
        body = await request.aread()
        status, out, headers = self.answer(request.method, request.url.host, request.url.path, dict(request.url.params),
                                           body, request.headers)
        return httpx.Response(status, json=out, headers=headers, request=request)

    def answer(self, method: str, host: str, path: str, params: dict, body: bytes, headers) -> tuple[int, dict, dict]:
        self.run()
        now = self.clock.now_ts()
        data = None
        try:
            if path == "/.well-known/oauth-authorization-server":
                return 200, {"issuer": self.iss, "token_endpoint": self.iss + "/oauth/token", "registration_endpoint": self.iss + "/oauth/register",
                             "revocation_endpoint": self.iss + "/oauth/token"}, {}
            if path.startswith("/oauth/"):
                return 200, self._oauth(path, {k: v[0] for k, v in parse_qs(body.decode()).items()} if b"{" not in body[:1]
                                        else json.loads(body)), {}
            data = json.loads(body) if body else {}
            for f in self.fail:
                if f[0] == method and path.startswith(f[1]):
                    self.fail.remove(f)
                    raise Refused(f[2], "error", "something went wrong", {"Retry-After": "5"} if f[2] == 429 else None)
            self._hits = [h for h in self._hits if now - h < 60]
            if len(self._hits) >= self.limit:
                raise Refused(429, "rate_limited", "Too many requests", {"Retry-After": str(max(1, int(60 - (now - self._hits[0]))))})
            self._hits.append(now)
            user = self._who(headers.get("Authorization") or "")
            out = self._route(method, path, params, data, user)
            self.bed._tick()
            self.log.append((now, method, path, data or None, 200))
            return 200, out, {}
        except Refused as e:
            self.log.append((now, method, path, data or None, e.status))
            return e.status, {"error": {"code": e.code, "message": str(e)}}, e.headers

    def _who(self, auth: str) -> str:
        tok = auth.removeprefix("Bearer ").strip()
        if tok in self.keys:
            return self.keys[tok]
        a = self.access.get(tok)
        if a and a["end"] > self.clock.now_ts() and a["session"] in {r["session"] for r in self.refresh.values()}:
            return a["user"]
        raise Refused(401, "unauthorized", "Use an API key that starts with os_ or an access token from Orion sign-in for this API")

    def _route(self, method: str, path: str, params: dict, b: dict, user: str) -> dict:
        p = [x for x in path.split("/") if x]
        if p[:1] != ["v1"]:
            raise Refused(404, "not_found", "No such operation")
        what, rest = p[1] if len(p) > 1 else "", p[2:]
        mine = [z for z, u in self.owners.items() if u == user]
        if what == "devices" and not rest:
            return self._devices(user)
        if what == "devices":
            self._mine(rest[0])
            if len(rest) == 1:
                return self._live()
            if rest[1] == "zones":
                ups = [{"id": rest[2], **b}] if len(rest) == 3 else b.get("zones") or []
                return self._put_zones(ups, user)
            if rest[1] == "thermal-relief":
                return self._relief(method, b)
            if rest[1] == "settings":
                if b.get("led_brightness") is not None:
                    self.bed.brightness = int(b["led_brightness"])
                if b.get("quiet_mode") is not None:
                    self.bed.quiet = bool(b["quiet_mode"])
                return {"success": True, "led_brightness": self.bed.brightness, "quiet_mode": self.bed.quiet}
        if what == "sleep-configuration" and not rest:
            return {"configuration": {"away": {**self.away[user], "return_device_id": None}, "zone_split_mode": "split"}}
        if what == "sleep-configuration" and rest == ["away"]:
            self.away[user] = {"is_away": bool(b["is_away"]), "returns_at": b.get("return_date")}
            if b["is_away"]:
                self.events = [e for e in self.events if e["user"] != user]
                for z in mine:
                    self._set(z, None, False)
            return {"success": True}
        if what == "schedules":
            return self._schedules(method, rest, params, b, user)
        if what == "timeline-events":
            return self._timeline(method, params, b, user)
        if what == "insights":
            return self._insights(params, user, mine)
        if what == "intelligence":
            if method == "GET":
                return {"changes": list(self.intelligence), "next": None}
            ids = b.get("change_ids") or [b.get("change_id")]
            for c in self.intelligence:
                if c["id"] in ids:
                    c.update(status="undone" if b["action"] == "undo" else b["action"], actions=[])
            return {"results": [{"change_id": i, "decision_id": i, "ok": True, "status": b["action"]} for i in ids]}
        raise Refused(404, "not_found", "No such operation")

    def _mine(self, device_id: str) -> None:
        if device_id != self.device_id:
            raise Refused(400, "invalid", f"{device_id} is not a device id")

    def _devices(self, user: str) -> dict:
        role = self.roles.get(user, "owner")
        others = [u for u in dict.fromkeys(self.owners.values()) if u != user and role != "guest"]
        return {"devices": [{"id": self.device_id, "serial_number": self.serial, "name": "Practice bed",
                             "zones": [{"id": z, "user": {"id": u}} for z, u in self.owners.items()],
                             "temperature_range": {"min": self.range[0], "max": self.range[1]}, "permissions": {"role": role}}],
                "shared_with": [{"user": {"id": u}, "is_away": self.away[u]["is_away"]} for u in others]}

    def _live(self) -> dict:
        f = self.bed.latest()
        sensors = {}
        for key, side in (("sensor1", "left"), ("sensor2", "right")):
            s = f.zones[side].sensor
            sensors[key] = {"heart_rate": s.hr, "breath_rate": s.br, "status": s.status, "is_working": True,
                            "timestamp": int(self.clock.now_ts()) if self.bed_online else 0,
                            "uptime": sum((v or 0) << (8 * i) for i, v in enumerate(s.clock or (0,)))}
        out = {"serial_number": self.serial, "zones": [self._zone(z) for z in ZONES], "led_brightness": self.bed.brightness,
               "quiet_mode": self.bed.quiet, "water_fill": "low" if self.bed.low_water else "unknown",
               "status": {"online": self.bed_online, "firmware": {"cb": "practice"},
                          "zones": [{"id": z, "temp": f.zones[s].measured_c} for z, s in ZONES.items()], "sensors": sensors}}
        if self.relief:
            r = next(iter(self.relief.values()))
            out["thermal_relief"] = {"type": r["type"], "end_time": int(r["end"] * 1000)}
        return out

    def _put_zones(self, ups: list[dict], user: str) -> dict:
        for u in ups:
            z = u.get("id")
            if z not in ZONES:
                raise Refused(400, "invalid", f"{z} is not a zone of this bed")
            if u.get("temp") is None and u.get("on") is None:
                raise Refused(400, "invalid", "Provide at least one of temp / on")
            self.relief.pop(z, None)
            before = self._zone(z)["temp"]
            if self.bed_online:
                self._set(z, u.get("temp"), u.get("on"))
            else:                                               # taken all the same; the bed gets it when it is back
                temp = u.get("temp")
                if temp is not None:
                    temp = min(self.range[1], max(self.range[0], temp))
                self._waiting.setdefault(z, {}).update({k: v for k, v in (("temp", temp), ("on", u.get("on"))) if v is not None})
            if self.set_zone_moves_night and u.get("temp") is not None:
                key = (self.owners[z], self.sleep_day(self.clock.now_ts()).isoformat())
                self._moved[key] = self._moved.get(key, 0.0) + (float(u["temp"]) - before)
        return {"success": True, "zones": [self._zone(z) for z in ZONES]}

    def _relief(self, method: str, b: dict) -> dict:
        zones = b.get("zones") or list(ZONES)
        if method == "DELETE":
            for z in zones:
                if z in self.relief:
                    self._end_relief(z)
        else:
            m = b.get("duration_minutes", 30)
            if b.get("type") not in ("heat", "cool") or not 1 <= m <= 120:
                raise Refused(400, "invalid", "type heat or cool, 1 to 120 minutes")
            for z in zones:
                cur = self._zone(z)
                back = self.relief[z]["back"] if z in self.relief else (cur["temp"], cur["on"])
                self.relief[z] = {"type": b["type"], "end": self.clock.now_ts() + m * 60, "back": back}
                self._set(z, 45.0 if b["type"] == "heat" else 10.0, True)
        return {"success": True, "zones": [self._zone(z) for z in ZONES]}

    # ---------- schedules ----------
    def _schedules(self, method: str, rest: list[str], params: dict, b: dict, user: str) -> dict:
        now = self.clock.now_ts()
        today = self.sleep_day(now)
        if method == "PUT" and not rest:
            if not b.get("week"):
                raise Refused(400, "invalid", "week needs at least one day")
            for d in b["week"]:
                _check(d)
                _merge(next(w for w in self.week[user] if w["day"] == d["day"]), d)
        elif rest == ["nights"]:
            day = b.get("sleep_day") or today.isoformat()
            if day < today.isoformat():
                raise Refused(400, "invalid", "sleep_day is in the past")
            if method == "DELETE":
                self.nights[user].pop(day, None)
            else:
                _check(b)
                own = self.nights[user].setdefault(day, {})
                for k in ("enabled", "alarm_enabled"):
                    if b.get(k) is not None:
                        own[k] = b[k]
                if b.get("phases"):
                    was = {p["phase"]: p for p in own.get("phases", [])}
                    for p in b["phases"]:
                        was[p["phase"]] = {**was.get(p["phase"], {}), **p}
                    own["phases"] = list(was.values())
            # a step whose new time has already passed doesn't run again
            for zone, u in self.owners.items():
                if u == user:
                    self._done_steps |= {(zone, at, name) for at, name, _, _ in self.steps(u, today) if at <= now}
        days = int(params.get("days") or 1)
        only = params.get("user_id")
        see = [u for u in self.week if u == user or self.roles.get(user, "owner") != "guest"]
        if only is not None and only not in see:
            raise Refused(403, "forbidden", "You may not see this person's schedule")
        return {"schedules": {u: {"user_id": u, "timezone": str(self.tz), "today": today.isoformat(),
                                  "week": json.loads(json.dumps(self.week[u])),
                                  "nights": [self.night_of(u, today + timedelta(days=i)) for i in range(days)]}
                              for u in see if only in (None, u)}}

    # ---------- timeline events ----------
    def _timeline(self, method: str, params: dict, b: dict, user: str) -> dict:
        now = self.clock.now_ts()
        self._mine(b.get("device_id") or params.get("device_id") or "")
        if method == "GET":
            return {"events": [_shown(e) for e in sorted(self.events, key=lambda e: e["at"]) if e["user"] == user]}
        if method == "DELETE":
            ids = b.get("event_ids") or [b.get("event_id")]
            if len(ids) > 200:
                raise Refused(400, "invalid", "at most 200 event ids")
            have = {e["id"] for e in self.events if e["user"] == user}
            self.events = [e for e in self.events if e["id"] not in ids or e["user"] != user]
            return {"results": [{"event_id": i, "ok": i in have, "status": "cancelled" if i in have else "not_found"} for i in ids]}
        if self.away[user]["is_away"]:
            raise Refused(400, "invalid", "You are away from this bed")
        try:
            dt = datetime.fromisoformat(b["at"])
        except (KeyError, ValueError):
            raise Refused(400, "invalid", "at must be an ISO 8601 time") from None
        if dt.tzinfo is None:
            raise Refused(400, "invalid", "at needs a timezone offset")
        at = int(dt.timestamp()) // 60 * 60
        label = b.get("label") or "manual"
        if label in OWN_LABELS or not (1 <= len(label) <= 40) or not all(c.islower() or c.isdigit() or c == "_" for c in label):
            raise Refused(400, "invalid", f"label {label!r} can't be used")
        if at <= now:
            raise Refused(400, "invalid", "The event must be in the future")
        if at > now + 7 * 86400:
            raise Refused(400, "invalid", "The event is more than 7 days away")
        for z in b.get("zones") or []:
            if z.get("id") not in ZONES or (z.get("temp") is None and z.get("on") is None):
                raise Refused(400, "invalid", "each zone needs an id and temp or on")
            if z.get("temp") is not None and not self.range[0] <= z["temp"] <= self.range[1]:
                raise Refused(400, "invalid", "temp is outside the bed's range")
            for e in (e for e in self.events if e["user"] == user):
                for o in e["zones"]:
                    if o["id"] != z["id"]:
                        continue
                    if e["at"] == at and o == z and e["label"] == label:
                        return _shown(e)                       # the same event again: not added twice
                    if abs(e["at"] - at) < 300:
                        raise Refused(400, "invalid", "Events on the same zone must be at least 5 minutes apart")
        self._n += 1
        ev = {"id": f"ev{self._n}", "user": user, "at": at, "label": label, "zones": [dict(z) for z in b["zones"]]}
        self.events.append(ev)
        return _shown(ev)

    # ---------- sleep ----------
    def _insights(self, params: dict, user: str, mine: list[str]) -> dict:
        now = self.clock.now_ts()
        anchor = date.fromisoformat(params.get("anchor") or datetime.fromtimestamp(now, self.tz).date().isoformat())
        want = int(params.get("count") or 14)
        every = params.get("include_all_sessions") == "true"
        days: dict[str, dict] = {}
        for zone in mine:
            groups: dict[str, list] = {}
            for t, code in self.history[zone]:
                if code is not None:                            # a night is filed under the next calendar day
                    groups.setdefault((self.sleep_day(t) + timedelta(days=1)).isoformat(), []).append((t, code))
            for day, pts in groups.items():
                if not 0 <= (anchor - date.fromisoformat(day)).days < want or len(pts) < 20:
                    continue
                hyp, i, t = [], 0, pts[0][0]
                while t <= pts[-1][0]:
                    while i + 1 < len(pts) and pts[i + 1][0] <= t:
                        i += 1
                    hyp.append(pts[i][1])
                    t += 30
                d = days.setdefault(day, {"sessions": [], "metrics": {"sleep_duration": {"sessions": []}}})
                if not every and day != anchor.isoformat():
                    continue
                sid = f"{day}-{zone}"
                start = datetime.fromtimestamp(pts[0][0], self.tz).isoformat()
                d["sessions"].append({"session_id": sid, "zone_id": zone, "start_time": start,
                                      "is_in_progress": now - pts[-1][0] < 300,
                                      "end_time": datetime.fromtimestamp(pts[-1][0] + 30, self.tz).isoformat()})
                d["metrics"]["sleep_duration"]["sessions"].append({"session_id": sid, "start_time": start, "hypnogram": hyp})
        return {"user_id": user, "timezone": str(self.tz), "granularities": {"day": {"data": {k: days[k] for k in sorted(days)}}}}

    # ---------- sign-in ----------
    def register(self, b: dict) -> dict:
        uris = b.get("redirect_uris") or []
        for u in uris:
            s = urlsplit(u)
            if s.scheme != "https" and not (s.scheme == "http" and s.hostname in ("localhost", "127.0.0.1")):
                raise Refused(400, "invalid_redirect_uri", "Use https or a localhost address")
        cid = f"client-{len(self.clients) + 1}"
        self.clients[cid] = {"redirect_uris": uris, "client_name": b.get("client_name")}
        return {"client_id": cid, "redirect_uris": uris, "token_endpoint_auth_method": "none"}

    def allow(self, url: str, allow: bool = True) -> str:
        """What tapping Allow (or Cancel) on Orion's page does: the address the browser is sent back to."""
        q = {k: v[0] for k, v in parse_qs(urlsplit(url).query).items()}
        c = self.clients.get(q.get("client_id", ""))
        if c is None or q.get("redirect_uri") not in c["redirect_uris"]:
            raise Refused(400, "invalid_request", "unknown client or redirect address")
        if q.get("code_challenge_method") != "S256" or not q.get("code_challenge"):
            raise Refused(400, "invalid_request", "PKCE with S256 is required")
        back = {"state": q.get("state", ""), "iss": self.iss}
        if not allow:
            return q["redirect_uri"] + "?" + urlencode({"error": "access_denied", **back})
        code = secrets.token_urlsafe(16)
        self.codes[code] = {"client": q["client_id"], "redirect": q["redirect_uri"], "challenge": q["code_challenge"],
                            "scope": q.get("scope", ""), "resource": q.get("resource"), "end": self.clock.now_ts() + 300,
                            "user": self.sign_in_as}
        return q["redirect_uri"] + "?" + urlencode({"code": code, **back})

    def _oauth(self, path: str, b: dict) -> dict:
        now = self.clock.now_ts()
        if path == "/oauth/register":
            return self.register(b)
        if path != "/oauth/token":
            raise Refused(404, "not_found", "No such page")
        if "token" in b and "grant_type" not in b:              # revoking: the published revocation address is this one
            r = self.refresh.get(b["token"])
            if r and r["client"] == b.get("client_id"):
                self.refresh = {k: v for k, v in self.refresh.items() if v["session"] != r["session"]}
            return {}
        if b.get("grant_type") == "authorization_code":
            c = self.codes.pop(b.get("code", ""), None)
            made = urlsafe_b64encode(hashlib.sha256(b.get("code_verifier", "").encode()).digest()).rstrip(b"=").decode()
            if c is None or c["end"] < now or c["client"] != b.get("client_id") or c["redirect"] != b.get("redirect_uri") or made != c["challenge"]:
                raise Refused(400, "invalid_grant", "The code is not valid")
            return self._tokens(c["user"], c["client"], secrets.token_hex(4), now + self.session_s, c["scope"])
        if b.get("grant_type") == "refresh_token":
            if b.get("client_id") not in self.clients:
                raise Refused(401, "invalid_client", "Unknown client")
            r = self.refresh.get(b.get("refresh_token", ""))
            if r is None or r["client"] != b.get("client_id") or r["end"] < now:
                raise Refused(400, "invalid_grant", "The session has ended")
            if r["used"]:                                        # an old one again: the whole session ends
                self.refresh = {k: v for k, v in self.refresh.items() if v["session"] != r["session"]}
                raise Refused(400, "invalid_grant", "The session has ended")
            r["used"] = True
            return self._tokens(r["user"], r["client"], r["session"], r["end"], r["scope"])
        raise Refused(400, "unsupported_grant_type", "Not supported")

    def _tokens(self, user: str, client: str, session: str, end: float, scope: str) -> dict:
        a, r = "at_" + secrets.token_urlsafe(12), "rt_" + secrets.token_urlsafe(12)
        self.access[a] = {"user": user, "session": session, "end": self.clock.now_ts() + self.access_s}
        self.refresh[r] = {"user": user, "client": client, "session": session, "end": end, "used": False, "scope": scope}
        return {"access_token": a, "refresh_token": r, "token_type": "Bearer", "expires_in": self.access_s, "scope": scope}

    def end_sessions(self) -> None:
        """Signed out everywhere (the person did it on Orion's site, or the session ran out)."""
        self.refresh.clear()
        self.access.clear()


def _shown(e: dict) -> dict:
    return {"id": e["id"], "label": e["label"], "scheduledTime": datetime.fromtimestamp(e["at"], ZoneInfo("UTC")).isoformat().replace("+00:00", "Z"),
            "status": "pending", "zones": [{"id": z["id"]} for z in e["zones"]]}


def _check(d: dict) -> None:
    if d.get("day") is not None and d["day"] not in DAYS:
        raise Refused(400, "invalid", "unknown day")
    for p in d.get("phases") or []:
        if p.get("phase") not in PHASES:
            raise Refused(400, "invalid", "unknown phase")
        if p.get("remove") and (p["phase"] in ("bedtime", "alarm") or len(p) > 2):
            raise Refused(400, "invalid", "only night and dawn can be removed, with nothing else sent")
        if p.get("temp_c") is not None and not 10 <= p["temp_c"] <= 45:
            raise Refused(400, "invalid", "temp_c is outside the bed's range")


def _merge(into: dict, change: dict) -> None:
    for k in ("enabled", "alarm_enabled"):
        if change.get(k) is not None:
            into[k] = change[k]
    have = {p["phase"]: p for p in into["phases"]}
    for p in change.get("phases") or []:
        if p.get("remove"):
            have[p["phase"]] = {"phase": p["phase"], "time": None, "temp_c": None}
            continue
        cur = have.setdefault(p["phase"], {"phase": p["phase"], "time": None, "temp_c": None})
        for k in ("time", "temp_c"):
            if p.get(k) is not None:
                cur[k] = p[k]
    into["phases"] = [have[p] for p in PHASES if p in have]
