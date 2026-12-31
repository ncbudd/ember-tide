"""Moving from the app without a server to a server: two whole apps talking to each other, the phone's and the server's, with
a pretend bed both can reach. Nothing may get lost, nobody may be left without someone moving the bed, and a stranger on
the network learns nothing."""

import asyncio
import json
import time
from datetime import datetime, timedelta
from types import SimpleNamespace
from zoneinfo import ZoneInfo

import httpx
import pytest
from fastapi.testclient import TestClient

import embertide.app as appmod
from embertide import move as M
from embertide.app import create_app
from embertide.config import Config
from embertide.drivers import free_sleep, ha_climate, orion_cloud, sleepme
from embertide.ha_bridge import HaBridge
from embertide.solo import leave
from test_solo_app import App, _bed

AT = "http://192.168.1.20:8790"
KEY = "os_good_key_123"


class Server:
    """An ordinary server at home. `start()` again is its restart."""

    def __init__(self, tmp_path, monkeypatch, phone: App, pretend=None, auth=False, **kw) -> None:
        self.dir, self.phone, self.bed, self.kw, self.restarts, self.bodies = tmp_path / "server", phone, pretend or phone.orion, {"auth": auth, **kw}, [], []
        self.lose_answers = 0
        monkeypatch.delenv("ET_SOLO_SECRET", raising=False)
        out = self.bed
        for name, make in {"orion-cloud": lambda c, _: orion_cloud.OrionCloud(c.orion_api_key, c.orion_serial, transport=out),
                           "sleepme": lambda c, _: sleepme.SleepmeBed(c.sleepme_token, sleepme.parse_devices(c.sleepme_devices), transport=out, trackers=sleepme.parse_devices(c.sleepme_trackers)),
                           "free-sleep": lambda c, _: free_sleep.FreeSleepBed(c.free_sleep_url, transport=out),
                           "ha-climate": lambda c, k: ha_climate.HaClimateBed(c.ha_url, c.ha_token, ha_climate.parse_entities(c.bed_entities), transport=out)
                           if c.ha_url and c.ha_token else real["ha-climate"](c, k)}.items():
            monkeypatch.setitem(appmod.DRIVERS, name, make)
        phone.phone.net = self
        self.http = None
        self.start()

    async def handle_async_request(self, request):
        if request.url.host != "192.168.1.20":
            return await self.bed.handle_async_request(request)
        if self.http is None:
            raise httpx.ConnectError("refused", request=request)
        data = b"".join([c async for c in request.stream])
        self.bodies.append(data)
        r = await asyncio.to_thread(self.http.request, request.method, request.url.raw_path.decode(), content=data)
        if self.lose_answers and b"/api/move/in" in request.url.raw_path:
            self.lose_answers -= 1
            raise httpx.ReadTimeout("lost", request=request)
        return httpx.Response(r.status_code, content=r.content, headers={"content-type": r.headers.get("content-type", "")}, request=request)

    def start(self) -> None:
        self.stop()
        self.dir.mkdir(exist_ok=True)
        c = Config(bed="sim", data_dir=self.dir, tz="America/New_York", web_dir=self.dir / "noweb", llm_url=None, ha_url=None, ha_token=None)
        for k, v in self.kw.items():
            setattr(c, k, v)
        self.app = create_app(c)
        self.app.state.et_state.bed_try_s = 3.0
        self.app.state.et_state.restart = lambda: self.restarts.append(1)
        self.http = TestClient(self.app, base_url=AT, client=("192.168.1.31", 40000))
        self.http.__enter__()
        self.st = self.app.state.et_state

    def stop(self) -> None:
        if self.http is not None:
            self.http.__exit__(None, None, None)
            self.http = None

    def code(self) -> str:
        return self.http.post("/api/move/code", headers={"X-Embertide": "1"}).json()["code"]

    def rows(self, q, *a):
        with self.st.controller.store._lock:
            return self.st.controller.store._db.execute(q, a).fetchall()


real = dict(appmod.DRIVERS)


SLEEPING = leave.sleeping


@pytest.fixture
def phone(tmp_path, monkeypatch):
    monkeypatch.setattr(leave, "sleeping", lambda p: False)          # these tests also run after bedtime
    monkeypatch.setattr(leave, "TRIES", (0, 0.05, 0.05))
    d = tmp_path / "phone"
    d.mkdir()
    with App(d, monkeypatch) as a:
        a.open()
        yield a


@pytest.fixture
def home(phone, tmp_path, monkeypatch):
    made = []

    def make(**kw):
        s = Server(tmp_path, monkeypatch, phone, **kw)
        made.append(s)
        return s
    yield make
    for s in made:
        s.stop()


def set_up(app, kind="orion"):
    """The phone looks after a pretend bed of this kind; returns the bed."""
    if kind == "orion":
        app.post("/api/solo/key", {"key": KEY})
        app.post("/api/solo/start", {"feel": "hot", "name": "Sam"})
        app.wait(lambda v: v["plan"]["waiting"] >= 20 and v["bed"]["online"])
        return app.orion
    m, give = _bed(app, kind)
    v = app.post("/api/solo/connect", give)
    if kind == "ha-climate":
        assert app.http.get(m.allow(v["url"]).replace("http://localhost:8790", "")).status_code == 200
    seen = app.get("/api/solo/look")
    unit = {} if kind == "free-sleep" else {"unit": seen["beds"][0]["id"]}
    app.post("/api/solo/start", {"feel": "hot", "sides": ["left"], "bed": "22:30", "wake": "06:45", "degrees": "F", "name": "Sam", **unit})
    return m


def lived_in(app, nights=30):
    """History as after some weeks: nights, changes, check-ins and what was learned."""
    st, now = app.phone.store, app.phone.clock.now_ts()
    t0 = (now // 86400 - nights) * 86400 + 3 * 3600
    st.telemetry([(t0 + d * 86400 + i * 60, "left", 1, 20.0 + i / 100, 20.5, 1, 55, 14, 1, 20.0, "deep", 1, "p1") for d in range(nights) for i in range(420)])
    for d in range(nights):
        st.event(t0 + d * 86400, "flash_started", "p1", "app", flash="hot", target=30.5)
    st.sample(t0, "ap:p1:hr", 55.0)
    st.put_stages("p1", "orion", "Orion", [{"start": t0, "end": t0 + 3600, "stage": "deep"}], t0 - 1, t0 + 1)
    st.put("feedback:p1:2026-12-01", {"feel": "good"})
    st.put("push:p1", [{"token": "only-for-this-phone"}])
    return nights


@pytest.mark.parametrize("tz", ["America/Los_Angeles", "America/New_York", "Europe/Berlin", "Asia/Tokyo", "Pacific/Auckland"])
def test_nights_are_counted_where_the_phone_is(tmp_path, tz):
    """Nine nights from 10 PM to 8:30 AM are nine wherever that is, and a bed that only just got warm isn't one yet."""
    from embertide.store import Store
    zone = ZoneInfo(tz)
    phone = SimpleNamespace(store=Store(tmp_path / "x.db"), controller=SimpleNamespace(clock=SimpleNamespace(tz=zone)))
    rows = lambda start, minutes: [(start + i * 60, "left", 1, 20.0, 20.5, 1, 55, 14, 1, 20.0, "deep", 1, "p1") for i in range(minutes)]
    today = datetime.now(zone).replace(hour=22, minute=0, second=0, microsecond=0)
    phone.store.telemetry(rows(today.timestamp(), 10))
    assert leave.nights(phone) == 0
    for d in range(1, 10):
        phone.store.telemetry(rows((today - timedelta(days=d)).timestamp(), 630))
    assert leave.nights(phone) == 9


def give(app, server, **kw):
    return {"url": "192.168.1.20", "code": server.code(), **kw}


# ---------- the whole way, for every bed a server can reach ----------
@pytest.mark.parametrize("kind", ["orion", "sleepme", "free-sleep", "ha-climate"])
def test_everything_moves_and_only_the_server_moves_the_bed(phone, home, kind):
    bed = set_up(phone, kind)
    n = lived_in(phone)
    own = json.loads(json.dumps(phone.phone.controller.household.model_dump(mode="json")))["people"][0]
    ha = {"ha_url": "http://homeassistant.local:8123", "ha_token": bed._token()} if kind == "ha-climate" else {}
    s = home(pretend=bed, **ha)
    v = phone.post("/api/solo/move/check", give(phone, s))
    assert v["bed"]["state"] == "ready", v
    assert v["nights"] in (n, n + 1) and v["person"] and v["tz"] is None
    assert not s.restarts and phone.get()["set_up"] and phone.phone.moved is None          # asking changes nothing
    if kind == "free-sleep":
        phone.wait(lambda v: not v["plan"]["missing"])
    v = phone.post("/api/solo/move", give(phone, s))
    assert v["moved"]["url"] == AT and v["moved"]["left"] and not v["set_up"]
    time.sleep(1.3)
    assert s.restarts == [1]
    # nothing of the phone's is left on the bed or in the phone
    assert not phone.phone.auth.how() and not phone.phone.ha.saved and not phone.phone.store.get("solo_bed")
    if kind == "orion":
        assert not [e for e in bed.events if str(e.get("label", "")).startswith("ember_tide")] and not bed.nights["user-a"]
    if kind == "sleepme":
        # The pretend Sleepme answers ten requests a minute, like the real one. Setting the phone up, asking and moving
        # take eight of them and the server's start two: exactly ten, so one more poll in that minute (a slow machine)
        # got a 429, the driver waited its 10 s and the 8 s below ran out. The server's start gets a minute of its own.
        bed.minute.clear()
    s.start()                                                                            # the server's own restart
    s.st.controller.driver.status()
    t = time.time()
    while time.time() - t < 8 and not s.st.controller.driver.status()["online"]:
        time.sleep(0.1)
    d = s.st.controller.driver
    assert d.id == {"orion": "orion-cloud"}.get(kind, kind) and d.status()["online"], d.status()
    p = next(x for x in s.http.get("/api/household").json()["people"] if x["name"] == "Sam")
    assert p["zone"] == own["zone"] and p["settings"]["welcomed"] and p["settings"]["units"] == own["settings"]["units"]
    assert [r["schedule"] for r in p["rhythms"]] == [r["schedule"] for r in own["rhythms"]] and p["rhythms"][0]["phases"][0]["temp_c"] == own["rhythms"][0]["phases"][0]["temp_c"]
    assert p["settings"]["autopilot"]["learn_since"] == own["settings"]["autopilot"]["learn_since"]    # what was learned still counts
    assert s.rows("SELECT COUNT(*) FROM telemetry WHERE person=? AND phase='deep' AND hr=55", p["id"])[0][0] == n * 420
    assert s.rows("SELECT COUNT(*) FROM events WHERE kind='flash_started' AND person=?", p["id"])[0][0] == n
    assert s.rows("SELECT value FROM samples WHERE source=?", f"ap:{p['id']}:hr") == [(55.0,)] and s.rows("SELECT stage FROM stages WHERE person=?", p["id"]) == [("deep",)]
    assert s.st.controller.store.get(f"feedback:{p['id']}:2026-12-01") == {"feel": "good"} and not s.st.controller.store.get(f"push:{p['id']}")
    assert not [c for c in s.st.sources.configs if c.driver == "sim"]                      # the practice sensors are gone
    # the other side is nobody's yet: the phone never touched it, and the server doesn't either
    other = next(x for x in s.st.controller.household.people if x.id != p["id"])
    snap = s.http.get("/api/snapshot").json()
    o = next(x for x in snap["people"] if x["id"] == other.id)
    assert o["night"]["state"] == "not_set_up" and o["night"]["target_c"] is None and not o["phases"]
    # the phone keeps its hands off from now on, also after it starts again
    r = phone.http.post("/api/people/p1/flash", json={"kind": "hot"})
    time.sleep(1.0)
    assert phone.phone.driver.parked and not phone.get()["set_up"], r.text
    assert phone.phone.phone_view(time.time())["on"] is False
    phone.post("/api/solo/move", {"url": "192.168.1.20", "code": "ABCD-EFGH"}, want=409)
    # and it can start over without the server
    v = phone.post("/api/solo/move/stay")
    assert v["moved"] is None and not v["set_up"] and not phone.phone.driver.parked


def test_the_pod_and_orion_get_their_own_schedule_back_switched_off(phone, home):
    pod = set_up(phone, "free-sleep")
    phone.wait(lambda v: not v["plan"]["missing"])
    s = home(pretend=pod)
    phone.post("/api/solo/move", give(phone, s))
    week = pod.week["left"]
    assert week and not any(d["power"]["enabled"] for d in week.values())


def test_orions_own_week_comes_back_switched_off(phone, home):
    o = set_up(phone)
    before = {d["day"]: [(p["phase"], p.get("time")) for p in d["phases"]] for d in phone.phone.setup["orion_week"]}
    phone.post("/api/solo/move", give(phone, home()))
    now = o.week["user-a"]
    assert not any(d.get("enabled") for d in now)
    assert {d["day"]: [(p["phase"], p.get("time")) for p in d["phases"]] for d in now} == before


# ---------- the bed is never without someone ----------
@pytest.mark.parametrize("kind", ["bedjet", "ooler", "ha-climate"])
def test_the_phone_keeps_the_bed_until_the_server_can_reach_it(phone, home, kind):
    set_up(phone, kind)
    s = home(pretend=phone.phone.net)
    v = phone.post("/api/solo/move/check", give(phone, s))
    assert v["bed"]["state"] == "needs_ha" and v["bed"]["bluetooth"] is (kind != "ha-climate")
    r = phone.post("/api/solo/move", give(phone, s), want=409)
    assert "can't reach the bed yet" in r["detail"]
    v = phone.get()
    assert v["set_up"] and v["moved"] is None and not phone.phone.driver.parked and not s.restarts
    assert s.st.controller.store.get("move_done") is None


def test_a_bluetooth_bed_moves_once_the_server_has_it(phone, home, monkeypatch):
    """The server got its bed first (through Home Assistant): then plans and nights move, and its bed choice stays."""
    set_up(phone, "bedjet")
    n = lived_in(phone, 3)
    s = home(bed_entities="left=climate.bedjet", bed="ha-climate", ha_url="http://ha.local:8123", ha_token="practice-token-123")
    v = phone.post("/api/solo/move/check", give(phone, s))
    assert v["bed"]["state"] == "has"
    v = phone.post("/api/solo/move", give(phone, s))
    assert v["moved"]["left"] and v["moved"]["nights"] >= n
    time.sleep(1.2)
    assert not s.restarts and s.st.controller.store.get("bed_setup") is None
    assert "Sam" in [p.name for p in s.st.controller.household.people]                     # at once, without a restart


def test_with_orions_sign_in_the_server_needs_a_key(phone, home):
    from urllib.parse import urlsplit
    phone.http.get(urlsplit(phone.orion.allow(phone.post("/api/solo/sign-in")["url"]))._replace(scheme="", netloc="").geturl(), headers={"host": "localhost:8790"})
    phone.open()
    phone.post("/api/solo/start", {"feel": "hot"})
    s = home()
    assert phone.post("/api/solo/move/check", give(phone, s))["bed"]["state"] == "needs_key"
    phone.post("/api/solo/move/check", give(phone, s, key="not-a-key"), want=422)
    v = phone.post("/api/solo/move/check", give(phone, s, key="os_wrong_key_999"))
    assert v["bed"]["state"] == "needs_key" and "refused that key" in v["bed"]["error"]      # so there is a place to paste another
    v = phone.post("/api/solo/move/check", give(phone, s, key=KEY))
    assert v["bed"]["state"] == "ready"
    assert phone.phone.auth.how() == "sign_in"                                             # the key was only for the server
    assert phone.post("/api/solo/move", give(phone, s, key=KEY))["moved"]["left"] and not phone.orion.refresh


def test_a_bed_that_cant_be_let_go_of_is_not_steered_and_let_go_later(phone, home, monkeypatch):
    o = set_up(phone)
    s = home()
    real_call = phone.phone.bed.call

    async def down(method, path, **kw):
        if method != "GET":
            raise httpx.ConnectError("no internet")
        return await real_call(method, path, **kw)
    monkeypatch.setattr(phone.phone.bed, "call", down)
    v = phone.post("/api/solo/move", give(phone, s))
    assert v["moved"] and not v["moved"]["left"]
    assert phone.phone.phone_view(time.time())["awake"]                                    # the phone stays up for it
    sent = len([x for x in o.log if x[1] == "POST" and "timeline" in x[2]])
    phone.post("/api/solo/move/stay", want=409)
    monkeypatch.setattr(phone.phone.bed, "call", real_call)
    phone.phone.move_retry = 0
    phone.wait(lambda v: v["moved"]["left"], 15)
    assert not [e for e in o.events if str(e.get("label", "")).startswith("ember_tide")]
    assert len([x for x in o.log if x[1] == "POST" and "timeline" in x[2]]) == sent         # nothing new in the meantime


def test_a_lost_answer_is_asked_again_and_nothing_doubles(phone, home):
    set_up(phone)
    n = lived_in(phone, 5)
    s = home()
    s.lose_answers = 1
    v = phone.post("/api/solo/move", give(phone, s))
    assert v["moved"]["left"]
    assert s.rows("SELECT COUNT(*) FROM telemetry WHERE phase='deep' AND hr=55")[0][0] == n * 420


def test_every_answer_lost_then_tried_again_by_hand_after_the_servers_restart(phone, home):
    set_up(phone)
    n = lived_in(phone, 5)
    s = home()
    s.lose_answers = 3
    r = phone.post("/api/solo/move", give(phone, s), want=409)
    assert "Try again" in r["detail"] and phone.get()["moved"] is None
    s.start()
    phone.post("/api/solo/move", {"url": "192.168.1.20", "code": "ABCD-EFGH"}, want=409)              # a wrong code can't open that answer
    s.http.cookies.clear()
    assert phone.post("/api/solo/move", give(phone, s))["moved"]["left"]                               # a new one can
    assert s.rows("SELECT COUNT(*) FROM telemetry WHERE phase='deep' AND hr=55")[0][0] == n * 420


# ---------- strangers and mistakes ----------
def test_codes(phone, home):
    set_up(phone)
    s = home()
    c = s.code()
    assert len(c) == 9 and c[4] == "-" and s.http.get("/api/move").json()["code"] == c
    ask = {"url": "192.168.1.20", "code": c}
    assert phone.post("/api/solo/move/check", {**ask, "code": c.lower().replace("-", " ")})["ok"]       # however it is typed
    assert "8 letters" in phone.post("/api/solo/move/check", {**ask, "code": "ABC"}, want=422)["detail"]
    assert "doesn't fit" in phone.post("/api/solo/move/check", {**ask, "code": "ABCD-EFGH"}, want=409)["detail"]
    s.st.move.until = 0
    assert "isn't valid any more" in phone.post("/api/solo/move/check", ask, want=409)["detail"]
    assert s.http.get("/api/move").json()["code"] is None
    c = s.code()
    for _ in range(9):
        phone.post("/api/solo/move/check", {**ask, "code": "ABCD-EFGH"}, want=409)
    assert "Too many tries" in phone.post("/api/solo/move/check", {**ask, "code": c}, want=409)["detail"]


def test_nothing_readable_and_no_code_travels(phone, home):
    set_up(phone)
    lived_in(phone, 2)
    s = home()
    c = s.code()
    phone.post("/api/solo/move", {"url": "192.168.1.20", "code": c})
    sent = b"".join(s.bodies)
    for secret in (KEY.encode(), c.encode(), M.clean_code(c).encode(), b"Sam", b"telemetry", b"household"):
        assert secret not in sent
    assert KEY not in json.dumps(s.http.get("/api/move").json()) + json.dumps(s.http.get("/api/bed-setup").json())
    assert KEY.encode() not in b"".join(p.read_bytes() for p in s.dir.glob("embertide.db*"))        # sealed on the server


def test_something_else_at_the_address_gets_and_does_nothing(phone, home, monkeypatch):
    set_up(phone)
    s = home()

    async def imposter(request):
        return httpx.Response(200, json={"sealed": "00" * 80, "ok": True}, request=request)
    monkeypatch.setattr(s, "handle_async_request", imposter)
    r = phone.post("/api/solo/move", {"url": "192.168.1.20", "code": "ABCD-EFGH"}, want=409)
    assert "can't be read" in r["detail"] and phone.get()["set_up"] and not phone.phone.driver.parked


def test_from_outside_or_without_a_code_nothing_opens(phone, home):
    set_up(phone)
    s = home()
    assert s.http.post("/api/move/in", content=b"x" * 5000).status_code == 422
    _, parts = M.pack(phone.phone.store, "ABCD-EFGH", b"1" * 16, {"v": 1}, False)
    body = b"".join(parts)
    assert s.http.post("/api/move/in", content=body).status_code == 403                    # nobody asked for a code
    c = s.code()
    assert s.http.post("/api/move/in", content=body).status_code == 403
    assert s.http.post("/api/move/in", content=body, headers={"x-forwarded-for": "8.8.8.8"}).json()["detail"].startswith("Moving in works on your home")
    _, parts = M.pack(phone.phone.store, c, b"1" * 16, {"v": 2}, False)
    assert "Update the server" in s.http.post("/api/move/in", content=b"".join(parts)).json()["detail"]
    r = s.http.post("/api/move/in", content=b"ETM1" + b"0" * 16 + (3_000_000).to_bytes(4, "big"))
    assert r.status_code == 422


def test_cut_off_or_changed_on_the_way_nothing_is_kept(phone, home):
    set_up(phone)
    lived_in(phone, 30)
    s = home()
    head = leave.header(phone.phone, "", False)
    was = s.rows("SELECT COUNT(*) FROM telemetry WHERE hr=55")
    for spoil in (lambda b: b[:-40], lambda b: b[: len(b) // 2], lambda b: b[:-60] + bytes([b[-60] ^ 1]) + b[-59:], lambda b: b + b"\0\0"):
        _, parts = M.pack(phone.phone.store, s.code(), b"2" * 16, head, True)
        r = s.http.post("/api/move/in", content=spoil(b"".join(parts)))
        assert r.status_code == 422, r.text
        assert s.rows("SELECT COUNT(*) FROM telemetry WHERE hr=55") == was and not s.restarts
        assert s.st.move is not None and s.st.controller.store.get("bed_setup") is None      # the code still works for the next try
    assert "Sam" not in [p.name for p in s.st.controller.household.people]


def test_rows_that_make_no_sense_are_left_out():
    who, z = {"p1": "p2"}, {"left", "right"}
    ok = [1.0, "left", 1, 20.0, 20.0, 1, 55, 14, 1, 20.0, "deep", 1, "p1"]
    assert M._clean("telemetry", ok, who, z)[-1] == "p2"
    assert M._clean("telemetry", [*ok[:-1], "p9"], who, z) is None and M._clean("telemetry", [1.0, "middle", *ok[2:]], who, z) is None
    assert M._clean("telemetry", ["1; DROP", *ok[1:]], who, z) is None and M._clean("samples", [1.0, "x", float("nan")], who, z) is None
    assert M._clean("events", [1.0, "k", None, None, "[1]"], who, z) is None and M._clean("events", [1.0, "k", None, None, "{}"], who, z)
    with pytest.raises(M.MoveError):
        M._clean("samples", [1.0], who, z)


def test_a_night_that_is_running_waits_for_the_morning(phone, home, monkeypatch):
    monkeypatch.setattr(leave, "sleeping", SLEEPING)
    set_up(phone)
    s = home()
    e = phone.phone.controller.engines["p1"].s
    assert not phone.get("/api/solo")["asleep"] and not phone.post("/api/solo/move/check", give(phone, s))["asleep"]
    e.started, e.state = True, "running"
    assert SLEEPING(phone.phone)
    monkeypatch.setattr(leave, "sleeping", lambda p: True)                  # (by day the next look ends that night again)
    assert phone.get("/api/solo")["asleep"]
    v = phone.post("/api/solo/move/check", give(phone, s))                  # everything can be got ready in the evening
    assert v["asleep"] and v["bed"]["state"] == "ready"
    assert "Move in the morning" in phone.post("/api/solo/move", give(phone, s), want=409)["detail"]


def test_the_practice_bed_has_nothing_to_move(phone, home):
    phone.post("/api/solo/practice")
    phone.post("/api/solo/start", {"feel": "keep"})
    s = home()
    assert "Set up your bed here first" in phone.post("/api/solo/move/check", give(phone, s), want=409)["detail"]


def test_a_server_that_is_too_old_or_away_is_said_plainly(phone, home):
    set_up(phone)
    s = home()
    c = s.code()
    s.stop()
    r = phone.post("/api/solo/move", {"url": "192.168.1.20", "code": c}, want=409)
    assert "Can't find the server" in r["detail"] and phone.get()["set_up"]


def test_a_server_on_another_clock_is_pointed_out(phone, home):
    set_up(phone)
    s = home(tz="Asia/Tokyo")
    assert phone.post("/api/solo/move/check", give(phone, s))["tz"] == "Asia/Tokyo"


# ---------- two people ----------
def test_with_accounts_the_code_is_for_the_person_who_asked(phone, home):
    set_up(phone)
    s = home(auth=True)
    h = {"X-Embertide": "1"}
    assert s.http.get("/api/move").status_code == 401 and s.http.post("/api/move/code", headers=h).status_code == 401
    a = s.st.auth
    a.create_user("owner", "a long practice password", "owner", "p2")
    a.create_user("partner", "a long practice password", "sleeper", "p1")
    a.create_user("guest", "a long practice password", "viewer", None)

    def as_(name):
        s.http.cookies.clear()
        assert s.http.post("/api/auth/login", json={"username": name, "password": "a long practice password"}, headers=h).status_code == 200
        return s.http.post("/api/move/code", headers=h)
    assert as_("guest").status_code == 403
    r = as_("partner").json()
    assert r["person"] == "p1"
    v = phone.post("/api/solo/move/check", {"url": "192.168.1.20", "code": r["code"]})
    assert v["bed"]["state"] == "owner"                                                    # the bed's key is the owner's to give
    r = as_("owner").json()
    assert r["person"] == "p2"
    assert phone.post("/api/solo/move", {"url": "192.168.1.20", "code": r["code"]})["moved"]["left"]
    people = {p.id: p for p in s.st.controller.household.people}
    assert people["p2"].name == "Sam" and people["p2"].zone == "left" and people["p1"].zone == "right"      # two people, two sides


def test_the_partner_moves_in_next_and_nobody_elses_nights_change(phone, home):
    set_up(phone)
    lived_in(phone, 4)
    s = home(bed_entities="left=climate.a,right=climate.b", bed="ha-climate", ha_url="http://ha.local:8123", ha_token="practice-token-123")
    st = s.st.controller.store
    now = time.time()
    st.telemetry([(now - i * 60, "right", 1, 25.0, 25.0, 1, 61, 15, 1, 25.0, "late", 1, "p2") for i in range(500)])
    theirs = s.st.controller.person("p2").model_dump()
    phone.post("/api/solo/move", give(phone, s))
    assert s.rows("SELECT COUNT(*) FROM telemetry WHERE person='p2' AND hr=61") == [(500,)]
    assert s.st.controller.person("p2").model_dump() == theirs


@pytest.mark.parametrize("hour", [3, 10, 15, 23])
@pytest.mark.parametrize("how", ["warmer", "flash", "start", "welcome", "rhythm", "ha"])
def test_the_other_side_is_left_alone_until_someone_sets_it_up(phone, home, how, hour):
    bed = set_up(phone, "sleepme")
    s = home(pretend=bed)
    s.st.controller.engines["p2"].s.started = True                                        # someone in the practice bed
    phone.post("/api/solo/move", give(phone, s))
    sent = []
    s.start()                                                                            # (its real bed now)
    c = s.st.controller
    real_set = c.driver.set_zone

    async def note(zone, **kw):
        sent.append((zone, kw.get("on")))
        return await real_set(zone, **kw)
    c.driver.set_zone = note
    me = next(p for p in c.household.people if p.name == "Sam")
    other = next(p for p in c.household.people if p.id != me.id)

    def state():
        return next(x for x in s.http.get("/api/snapshot").json()["people"] if x["id"] == other.id)["night"]
    h = {"X-Embertide": "1"}
    for _ in range(3):
        s.http.post(f"/api/people/{me.id}/flash", json={"kind": "hot"}, headers=h)
    assert state()["state"] == "not_set_up" and not [x for x in sent if x[0] == other.zone]
    s.start()                                                                            # also after another restart
    c = s.st.controller
    c.clock.jump_to(c.clock.now().replace(hour=hour, minute=20).timestamp())              # (the first press counts at any time of day)
    s.http.post(f"/api/people/{me.id}/flash", json={"kind": "hot"}, headers=h)
    assert c.hands_off(other.id) and not c.engines[other.id].s.started
    other, url = c.person(other.id), f"/api/people/{other.id}"
    if how == "warmer":
        r = s.http.post(f"{url}/adjust", json={"temp_c": 24.0, "until": "next_phase"}, headers=h)
    elif how == "flash":
        r = s.http.post(f"{url}/flash", json={"kind": "hot"}, headers=h)
    elif how == "start":
        r = s.http.post(f"{url}/tonight", json={"action": "start_now"}, headers=h)
    elif how == "welcome":
        r = s.http.patch(f"{url}/settings", json={"welcomed": True}, headers=h)
    elif how == "rhythm":
        rh = s.http.get(f"{url}/rhythms").json()[0]
        r = s.http.put(f"{url}/rhythms/{rh['id']}", json=rh, headers=h)
    else:
        b = HaBridge(c, "mqtt://x")
        assert s.http.portal.call(b.handle, f"embertide/{other.id}/set/mode", "heat_cool")
        r = s.http.get("/api/snapshot")
    assert r.status_code == 200, r.text
    assert state()["state"] != "not_set_up" and not c.hands_off(other.id)
    if how == "warmer":
        assert state()["target_c"] == 24.0
    if how == "flash":
        assert state()["flash"] and state()["target_c"] < 18
    if how == "start":
        assert c.engines[other.id].s.started


def test_water_in_the_bed_switches_off_a_side_nobody_set_up_too(home, phone):
    s = home()
    c = s.st.controller
    c.leave_alone("p2")
    c.leak_hold = {"since": 1.0, "sensor": "x", "sensor_id": "x", "wet": True}
    zone = c.person("p2").zone
    s.http.portal.call(lambda: c.driver.set_zone(zone, temp_c=21.0, on=True))          # really on, at any time of day
    sent = []

    async def note(zone, **kw):
        sent.append((zone, kw.get("on")))
        return True
    c.driver.set_zone = note
    s.http.post("/api/people/p1/tonight", json={"action": "resume"}, headers={"X-Embertide": "1"})
    t = time.time()
    while time.time() - t < 5 and (c.person("p2").zone, False) not in sent:
        time.sleep(0.1)
    assert (c.person("p2").zone, False) in sent


def test_the_whole_bed_stays_the_whole_bed(phone, home):
    m, g = _bed(phone, "free-sleep")
    phone.post("/api/solo/connect", g)
    phone.post("/api/solo/start", {"feel": "hot", "sides": ["left", "right"], "name": "Sam"})
    s = home(pretend=m)
    phone.post("/api/solo/move", give(phone, s))
    lay = s.st.controller.household.layout
    assert lay.usual == "whole" and s.st.controller.person(lay.sleeper).name == "Sam"


def test_the_phone_itself_is_no_server_to_move_to(phone):
    assert phone.http.post("/api/move/code").status_code == 404
