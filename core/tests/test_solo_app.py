"""The phone app without a server, through its own HTTP API: who gets in, signing in or pasting a key, the practice bed,
setting up and giving the bed back. The pretend Orion answers in place of the internet."""

import asyncio
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest
from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.config import Config
from embertide.drivers.sim import SimBed
from embertide.solo.practice import PracticeOrion

BASE = "http://127.0.0.1:8790"


class App:
    def __init__(self, tmp_path, monkeypatch) -> None:
        monkeypatch.setenv("ET_SOLO_SECRET", "phone-secret")
        monkeypatch.setenv("ET_PUSH_RELAY", "off")
        cfg = Config(bed="phone", data_dir=tmp_path, tz="America/New_York", port=8790)
        self.app = create_app(cfg)
        self.http = TestClient(self.app, base_url=BASE, follow_redirects=False)

    def __enter__(self):
        self.http.__enter__()
        self.phone = self.app.state.et_state.solo
        self.orion = PracticeOrion(self.phone.clock, SimBed(self.phone.clock))
        self.orion.keys["os_good_key_123"] = "user-a"
        self.phone.link.real = self.orion
        return self

    def __exit__(self, *a):
        self.http.__exit__(*a)

    def open(self):
        r = self.http.get("/open?k=phone-secret")
        assert r.status_code == 303 and "HttpOnly" in r.headers["set-cookie"] and "SameSite=Strict" in r.headers["set-cookie"]
        return self

    def get(self, p="/api/solo"):
        return self.http.get(p).json()

    def post(self, p, body=None, want=200):
        r = self.http.post(p, json=body or {})
        assert r.status_code == want, r.text
        return r.json()

    def wait(self, ok, s=12):
        t = time.time()
        while time.time() - t < s:
            v = self.get()
            if ok(v):
                return v
            time.sleep(0.2)
        raise AssertionError(v)


@pytest.fixture
def app(tmp_path, monkeypatch):
    with App(tmp_path, monkeypatch) as a:
        yield a


def test_only_this_phones_app_gets_in(app):
    h = app.http
    for p in ("/", "/api/solo", "/api/snapshot", "/api/household", "/open", "/open?k=wrong", "/assets/x.js"):
        assert h.get(p).status_code == 403, p
    assert h.post("/api/solo/practice").status_code == 403
    with pytest.raises(Exception):
        with h.websocket_connect("/api/live"):
            pass
    assert h.get("/healthz").status_code == 200
    assert h.get("/healthz", headers={"host": "evil.example:8790"}).status_code == 403        # a web page's trick name
    assert h.get("/orion/callback?code=x&state=y").status_code == 400
    app.open()
    assert app.get()["solo"] is True
    assert h.get("/api/solo", headers={"host": "evil.example:8790"}).status_code == 403


def test_it_listens_on_this_phone_only():
    c = Config(bed="phone", host="0.0.0.0", auth=True, trust_proxy=True, update_check=True)
    assert (c.host, c.auth, c.trust_proxy, c.update_check) == ("127.0.0.1", False, False, False)


def test_signing_in_through_the_browser_and_setting_up(app):
    app.open()
    v = app.get()
    assert (v["set_up"], v["how"], v["practice"]) == (False, None, False)
    url = app.post("/api/solo/sign-in")["url"]
    q = parse_qs(urlsplit(url).query)
    assert url.startswith("https://app.orionsleep.com/oauth/authorize?") and q["redirect_uri"] == ["http://localhost:8790/orion/callback"]
    assert q["code_challenge_method"] == ["S256"] and q["scope"] == ["orion:api"]
    back = urlsplit(app.orion.allow(url))
    called = []
    app.phone.on_signed_in = lambda: called.append(1)
    app.http.cookies.clear()                                        # the browser isn't the app: it has no cookie
    r = app.http.get(f"{back.path}?{back.query}", headers={"host": "localhost:8790"})
    assert r.status_code == 200 and "signed in" in r.text and "embertide-solo://back" in r.text and called == [1]
    assert app.http.get(f"{back.path}?{back.query}").status_code == 400                       # once only
    app.open()
    assert app.get()["how"] == "sign_in"
    seen = app.get("/api/solo/look")
    assert set(seen["beds"][0].pop("feels")) == {"hot", "cold", "between"}
    assert seen["beds"] == [{"serial": "PRACTICE01", "name": "Practice bed", "sides": ["left"]}]
    assert seen["usual"]["bed"] == "22:15" and seen["units"] is None      # Orion has no degrees setting to read
    assert not [x for x in app.orion.log if x[1] != "GET"]          # looking changes nothing
    v = app.post("/api/solo/start", {"feel": "hot", "name": "Sam", "degrees": "C"})
    assert v["set_up"] and v["sides"] == ["left"]
    assert set(v["plan"]) == {"on", "waiting", "missing", "tonight", "nights", "away_in_orion", "other_phone", "error", "now_c"}      # (web/src/solo.tsx)
    assert all(set(x) == {"at", "temp_c", "sent"} for x in v["plan"]["tonight"])
    v = app.wait(lambda v: v["plan"]["waiting"] >= 40 and v["bed"]["online"])
    tonight = [s for s in v["plan"]["tonight"]]
    assert all(s["sent"] for s in tonight)                          # tonight first, the coming nights behind it
    time.sleep(3)
    assert len(app.orion.log) < 80 and not [x for x in app.orion.log if x[4] == 429]
    snap = app.get("/api/snapshot")
    assert [p["name"] for p in snap["people"]] == ["Sam"] and snap["people"][0]["settings"]["welcomed"]
    assert snap["people"][0]["settings"]["units"] == "C"
    v = app.post("/api/solo/give-back")
    assert not v["set_up"] and not app.orion.events
    app.post("/api/solo/sign-out")
    assert app.get()["how"] is None and not app.orion.refresh


def test_cancelled_on_orions_page(app):
    app.open()
    back = urlsplit(app.orion.allow(app.post("/api/solo/sign-in")["url"], allow=False))
    r = app.http.get(f"{back.path}?{back.query}")
    assert r.status_code == 400 and "cancelled" in r.text


def test_nothing_from_the_address_is_shown_as_html(app):
    app.open()
    app.post("/api/solo/sign-in")
    r = app.http.get("/orion/callback?error=%3Cscript%3Ealert(1)%3C/script%3E&state=%3Cb%3E")
    assert "<script" not in r.text and "<b>" not in r.text and "default-src 'none'" in r.headers["content-security-policy"]


def test_pasting_a_key(app):
    app.open()
    assert "os_" in app.post("/api/solo/key", {"key": "something-else"}, 422)["detail"]
    said = app.post("/api/solo/key", {"key": "os_wrong_key_9"}, 409)["detail"]
    assert "didn't accept that key" in said and "Sign in" not in said        # on the key screen there is nothing to sign in to
    assert app.get()["how"] is None                                 # a wrong key isn't kept
    v = app.post("/api/solo/key", {"key": " os_good_key_123 "})
    assert v["how"] == "key" and "os_good_key_123" not in str(v)
    v = app.post("/api/solo/start", {"feel": "keep"})
    assert v["set_up"]
    app.orion.offline = True
    assert "internet" in app.post("/api/solo/give-back", want=503)["detail"]
    assert app.get()["set_up"]
    app.orion.offline = False
    app.post("/api/solo/sign-out", want=409)
    assert not app.post("/api/solo/give-back")["set_up"]


def test_the_practice_bed_never_reaches_orion(app):
    app.open()
    v = app.post("/api/solo/practice")
    assert v["practice"]
    app.post("/api/solo/start", {"feel": "cold"})
    app.wait(lambda v: v["plan"]["waiting"] > 20 and v["bed"]["online"])
    assert not app.orion.log
    app.post("/api/solo/give-back")
    app.post("/api/solo/sign-out")
    assert not app.get()["practice"]


def test_it_remembers_everything_after_being_closed(tmp_path, monkeypatch):
    with App(tmp_path, monkeypatch) as a:
        a.open()
        a.post("/api/solo/key", {"key": "os_good_key_123"})
        a.post("/api/solo/start", {"feel": "hot"})
        a.wait(lambda v: v["plan"]["waiting"] >= 30)
        n = a.get()["plan"]["waiting"]
        events, week = list(a.orion.events), a.orion.week
    with App(tmp_path, monkeypatch) as a:
        a.orion.events, a.orion.week = events, week
        a.open()
        v = a.wait(lambda v: v["bed"]["online"] and v["plan"]["waiting"] >= n)
        assert v["set_up"] and v["how"] == "key" and v["sides"] == ["left"]
        time.sleep(2)
        assert not [x for x in a.orion.log if x[1] == "DELETE"]     # nothing that was there is done over
        assert len({(e["at"], str(e["zones"])) for e in a.orion.events}) == len(a.orion.events)


def test_no_other_install_has_any_of_this(tmp_path):
    with TestClient(create_app(Config(bed="sim", data_dir=tmp_path, auth=False))) as c:
        assert c.get("/api/solo").json() == {"solo": False}
        assert c.post("/api/solo/practice").status_code == 404 and c.post("/api/solo/key", json={"key": "os_12345678"}).status_code == 404


def test_it_starts_with_only_what_a_phone_has(tmp_path):
    """No package that has no Android build may be needed to start and run a night."""
    code = f"""
import sys, os
BLOCK = {{"mcp", "aiomqtt", "paho", "uvloop", "httptools", "watchfiles", "pywebpush", "anthropic", "rpds", "lxml", "orjson"}}
class No:
    def find_spec(self, n, p=None, t=None):
        if n.split(".")[0] in BLOCK: raise ModuleNotFoundError("not on a phone: " + n, name=n)
sys.meta_path.insert(0, No())
os.environ.update(ET_BED="phone", ET_DATA_DIR={str(tmp_path)!r}, ET_SOLO_SECRET="s", ET_PUSH_RELAY="off", ET_TZ="America/New_York")
from fastapi.testclient import TestClient
from embertide.app import create_app
with TestClient(create_app(), base_url="http://127.0.0.1:8790") as c:
    c.get("/open?k=s", follow_redirects=False)
    assert c.post("/api/solo/practice").status_code == 200
    r = c.post("/api/solo/start", json={{"feel": "hot"}}); assert r.status_code == 200, r.text
    assert c.get("/api/snapshot").status_code == 200
print("started")
"""
    r = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, timeout=120, cwd=Path(__file__).parents[1])
    assert r.stdout.strip().endswith("started"), r.stderr[-2000:]


def test_sign_in_works_again_after_orion_forgot_this_phone(app):
    app.open()
    app.post("/api/solo/sign-in")                                    # opened, never finished
    app.orion.clients.clear()                                        # and by the next try Orion has forgotten this phone
    real = app.phone.auth._now
    app.phone.auth._now = lambda: real() + 3 * 86400
    back = urlsplit(app.orion.allow(app.post("/api/solo/sign-in")["url"]))
    app.phone.auth._now = real
    a = app.phone.store.get("orion_app")
    app.phone.store.put("orion_app", {**a, "login": {**a["login"], "until": real() + 600}})
    assert app.http.get(f"{back.path}?{back.query}").status_code == 200 and app.get()["how"] == "sign_in"


async def test_a_renewal_refused_because_the_phone_is_unknown_registers_again(app):
    app.open()
    back = urlsplit(app.orion.allow(app.post("/api/solo/sign-in")["url"]))
    assert app.http.get(f"{back.path}?{back.query}").status_code == 200
    app.orion.clients.clear()
    with pytest.raises(Exception):
        await app.phone.auth.get(fresh=True)
    assert app.get()["ended"]
    back = urlsplit(app.orion.allow(app.post("/api/solo/sign-in")["url"]))
    assert app.http.get(f"{back.path}?{back.query}").status_code == 200 and not app.get()["ended"]


def test_from_the_practice_bed_to_the_real_one(app):
    """Nothing planned for the practice bed may reach the real one, and setup starts over with the real bed."""
    app.open()
    app.post("/api/solo/practice")
    app.post("/api/solo/start", {"feel": "cold"})
    app.wait(lambda v: v["plan"]["waiting"] > 10)
    back = urlsplit(app.orion.allow(app.post("/api/solo/sign-in")["url"]))
    assert app.http.get(f"{back.path}?{back.query}").status_code == 200
    v = app.get()
    assert (v["practice"], v["set_up"], v["how"]) == (False, False, "sign_in")
    time.sleep(2)
    assert not [x for x in app.orion.log if x[1] != "GET"] and not app.orion.events
    app.post("/api/solo/practice")                                   # and back to practising, then a key this time
    app.post("/api/solo/start", {"feel": "cold"})
    v = app.post("/api/solo/key", {"key": "os_good_key_123"})
    assert (v["practice"], v["set_up"], v["how"]) == (False, False, "key") and not app.orion.events
    app.post("/api/solo/start", {"feel": "hot"})
    app.post("/api/solo/practice", want=409)                         # never drops a real bed's plan by looking around


def _row(app, ts):
    app.phone.store.telemetry([(ts, "left", 1, 20.0, 20.5, 1, None, None, "", 20.0, "deep", 1, "p1")])


@pytest.mark.parametrize("by", ["button", "key"])
def test_nothing_from_the_practice_bed_stays(app, tmp_path, monkeypatch, by):
    """What was pressed, recorded and answered while practicing is gone with the practice bed; nights from before stay."""
    store = app.phone.store
    now = time.time()
    app.open()
    _row(app, now - 40 * 3600)                                       # an own night, before looking around
    store.put("feedback:p1:2026-12-20", {"temp": "warm"})
    own = {"on": False, "serial": "X1", "orion_week": [{"day": "monday"}], "orion_sent": [{"day": "monday"}]}
    store.put("solo_setup", own)                                     # an own bed that still has to get its week back
    app.post("/api/solo/practice")
    app.post("/api/solo/start", {"feel": "cold"})
    app.post("/api/solo/practice")                                   # (again, or the app opened again: still the same practice)
    app.post("/api/solo/start", {"feel": "cold"})
    app.post("/api/people/p1/adjust", {"temp_c": 23.0, "minutes": 60})
    app.post("/api/people/p1/flash", {"kind": "hot"})
    _row(app, time.time())
    store.put("feedback:p1:2026-12-20", {"temp": "cold"})
    store.put("feedback:p1:2026-12-21", {"temp": "cold"})
    app.phone.controller._persist()
    assert app.phone.controller.engines["p1"].s.flash
    if by == "button":
        app.post("/api/solo/give-back")
        app.post("/api/solo/sign-out")
    app.post("/api/solo/key", {"key": "os_good_key_123"})
    assert [r[0] for r in store._db.execute("SELECT ts FROM telemetry")] == [now - 40 * 3600]
    assert not [e for e in store.events(limit=500) if e["kind"] in ("hot_flash", "adjust")]
    assert app.phone.setup == own
    assert store.get("feedback:p1:2026-12-20") == {"temp": "warm"} and store.get("feedback:p1:2026-12-21") is None
    app.post("/api/solo/start", {"feel": "hot"})
    s = app.phone.controller.engines["p1"].s
    assert s.flash is None and s.override is None
    kept = store.get("nights")["p1"]                                 # Android may end the app at any moment: what it would start with
    assert not kept.get("flash") and not kept.get("override")
    app.wait(lambda v: v["plan"]["waiting"] > 5)
    assert not [x for x in app.orion.log if "thermal-relief" in x[2]]


def test_what_the_practice_bed_was_asked_does_not_count_at_orion(app):
    """Orion takes so many requests a minute, and the coming nights wait while many were made. None of these were."""
    app.open()
    app.post("/api/solo/practice")
    app.post("/api/solo/start", {"feel": "cold"})
    app.phone.bed._asked += [time.time()] * 60                       # a minute of trying everything
    app.post("/api/solo/key", {"key": "os_good_key_123"})
    assert app.phone.bed.busy() < 20
    assert app.post("/api/solo/start", {"feel": "hot"})["plan"]["waiting"] > 5


def test_a_phone_that_only_watches_changes_nothing(app):
    app.open()
    app.post("/api/solo/key", {"key": "os_good_key_123"})
    app.post("/api/solo/start", {"feel": "hot"})
    app.post("/api/people/p1/flash", {"kind": "hot"})
    app.phone.keeper.rival = True
    n = len([x for x in app.orion.log if x[1] != "GET"])
    r = app.post("/api/people/p1/flash", {"kind": "cold"}, want=409)
    assert "Use this phone" in r["detail"]
    time.sleep(2.5)
    assert len([x for x in app.orion.log if x[1] != "GET"]) == n
    assert app.post("/api/solo/take-over")["plan"]["other_phone"] is False
    app.post("/api/people/p1/flash", {"kind": "cold"})


# ---------- the other beds ----------
def _bed(app, kind):
    """A pretend bed of this kind on the phone's network or near its Bluetooth, and what the person gives to connect."""
    from otherbeds import PretendHome, PretendPod, PretendRadio, PretendSleepme
    c = app.phone.clock
    sim = SimBed(c)
    sim.presence = {}
    if kind in ("bedjet", "ooler"):
        app.phone.ble = m = PretendRadio(c, sim, kind)
        return m, {"bed": kind}
    m = {"sleepme": PretendSleepme, "free-sleep": PretendPod, "ha-climate": PretendHome}[kind](c, sim)
    app.phone.net = m
    return m, {"bed": kind, "key": f" {PretendSleepme.TOKEN}\n" if kind == "sleepme" else "", "url": {"free-sleep": "192.168.1.60", "ha-climate": "homeassistant.local"}.get(kind, "")}


@pytest.mark.parametrize("kind", ["sleepme", "free-sleep", "ha-climate", "bedjet", "ooler"])
def test_every_other_bed_from_first_contact_to_giving_it_back(app, kind):
    app.open()
    m, give = _bed(app, kind)
    v = app.post("/api/solo/connect", give)
    assert not v["set_up"] and v["connecting"]["bed"] == kind
    if kind == "ha-climate":
        assert not v["connecting"]["ready"] and v["url"].startswith("http://homeassistant.local:8123/auth/authorize?")
        back = m.allow(v["url"])
        assert back.startswith("http://localhost:8790/ha/callback")
        assert app.http.get(back.replace("http://localhost:8790", "") + "x").status_code == 400          # not our sign-in
        v = app.post("/api/solo/connect", give)
        r = app.http.get(m.allow(v["url"]).replace("http://localhost:8790", ""))
        assert r.status_code == 200 and app.get()["connecting"]["ready"]
    seen = app.get("/api/solo/look")
    assert seen["beds"] and all(b["id"] and b["name"] for b in seen["beds"])
    unit = {} if kind == "free-sleep" else {"unit": seen["beds"][0]["id"]}
    v = app.post("/api/solo/start", {"feel": "hot", "sides": ["left"], "bed": "22:30", "wake": "06:45", "degrees": "F", **unit})
    assert app.post("/api/solo/start", {"feel": "hot", "sides": ["left"], "bed": "22:30", "wake": "06:45", **unit})["bed"] == v["bed"]      # the answer got lost
    assert v["set_up"] and v["bed"]["kind"] == kind and v["bed"]["online"] and v["sides"] == ["left"]
    assert v["bed"]["keeps_plan"] is (kind in ("free-sleep", "ooler")) and not v["bed"]["feels_you"]
    p = app.get("/api/household")["people"][0]
    assert p["rhythms"][0]["schedule"]["bedtime"] == "22:30" and p["settings"]["units"] == "F"
    assert app.phone.kind == kind and app.phone.controller.driver.inner.id in (kind, "ha-climate")
    # nothing else can be set up over it
    assert "Give that one back" in app.post("/api/solo/connect", give, want=409)["detail"]
    app.post("/api/solo/key", {"key": "os_good_key_123"}, want=409)
    app.post("/api/people/p1/flash", {"kind": "hot"})
    app.wait(lambda _: m.sim.z["left"].on)
    v = app.post("/api/solo/give-back")
    assert not v["set_up"] and v["bed"]["kind"] == "orion" and not m.sim.z["left"].on
    app.post("/api/solo/sign-out")
    assert not app.get()["connecting"] and not app.phone.ha.saved
    # and Orion after that
    app.post("/api/solo/key", {"key": "os_good_key_123"})
    assert app.post("/api/solo/start", {"feel": "keep"})["bed"]["kind"] == "orion"


@pytest.mark.parametrize(("give", "says"), [
    ({"bed": "sleepme", "key": "wrong-token-1234"}, "didn't accept that token"), ({"bed": "sleepme", "key": " "}, "Paste the token"),
    ({"bed": "free-sleep", "url": ""}, "for example 192.168.1.60"), ({"bed": "free-sleep", "url": "192.168.1.99"}, "Can't find the Pod"),
    ({"bed": "ha-climate", "url": "192.168.1.99"}, "Can't find Home Assistant"), ({"bed": "bedjet"}, "No BedJet found"),
    ({"bed": "ooler"}, "Hold its power button")])
def test_what_goes_wrong_while_connecting_is_said_plainly(app, give, says):
    app.open()
    m, _ = _bed(app, "sleepme")
    m.online = give["bed"] == "sleepme"
    if give["bed"] in ("bedjet", "ooler"):
        _bed(app, give["bed"])[0].online = False
    r = app.http.post("/api/solo/connect", json=give)
    assert r.status_code in (409, 422) and says in r.json()["detail"], r.text
    v = app.get()
    assert not v["set_up"] and v["connecting"] is None


def test_a_bed_that_is_gone_can_not_be_given_back_unseen(app):
    app.open()
    m, give = _bed(app, "free-sleep")
    app.post("/api/solo/connect", give)
    app.post("/api/solo/start", {"feel": "hot", "sides": ["right"]})
    m.online = False
    assert "Can't reach your Eight Sleep Pod" in app.post("/api/solo/give-back", want=503)["detail"]
    assert app.get()["set_up"]
    m.online = True
    v = app.post("/api/solo/give-back")
    assert not v["set_up"] and app.phone.driver.inner is app.phone.bed


@pytest.mark.parametrize("kind", ["ooler", "sleepme", "orion"])
def test_a_bed_that_never_comes_back_can_be_let_go(app, monkeypatch, kind):
    async def gone(request):
        raise httpx.ConnectError("gone")
    app.open()
    clock = app.phone.clock                                         # in the night: by day the side is off, and nothing is left to give back
    clock.jump_to(clock.now().replace(hour=23, minute=0).timestamp())
    if kind == "orion":
        m = app.orion
        app.post("/api/solo/key", {"key": "os_good_key_123"})
        app.post("/api/solo/start", {"feel": "keep"})
        monkeypatch.setattr(app.orion, "handle_async_request", gone)
    else:
        m, give = _bed(app, kind)
        app.post("/api/solo/connect", give)
        app.post("/api/solo/start", {"feel": "hot", "sides": ["left"], "unit": app.get("/api/solo/look")["beds"][0]["id"]})
        m.online = False
    app.post("/api/solo/give-back", want=503)
    v = app.post("/api/solo/give-back", {"anyway": True})
    assert not v["set_up"] and v["bed"]["kind"] == "orion" and app.phone.driver.inner is app.phone.bed


@pytest.mark.parametrize("anyway", [True, False])
def test_letting_go_of_a_bed_is_one_step(app, monkeypatch, anyway):
    """Over Bluetooth the last question to a bed out of reach can take most of a minute. Nobody waits for that, and the app never
    looks half connected meanwhile (the setup would skip the first questions)."""
    from embertide.solo import live
    monkeypatch.setattr(live, "LET_GO_S", .1)
    app.open()
    _, give = _bed(app, "bedjet")
    app.post("/api/solo/connect", give)
    app.post("/api/solo/start", {"feel": "hot", "sides": ["left"], "unit": app.get("/api/solo/look")["beds"][0]["id"]})
    p, seen = app.phone, []

    async def slow():
        seen.append((p.choice, p.setup.get("bed"), p.keeper.on(), p.kind))
        await asyncio.sleep(20)
    monkeypatch.setattr(p.driver.inner, "stop", slow)
    t = time.monotonic()
    v = app.post("/api/solo/give-back", {"anyway": anyway})
    assert time.monotonic() - t < 5
    assert seen == [(None, None, False, "orion")]
    assert not v["set_up"] and v["connecting"] is None and v["how"] is None


def test_sleepme_setup_stays_under_its_limit(app):
    """Two docks and a tracker, set up as fast as a person can tap: ten requests a minute is all Sleepme allows."""
    from otherbeds import PretendSleepme
    app.open()
    sim = SimBed(app.phone.clock)
    sim.presence = {}
    app.phone.net = m = PretendSleepme(app.phone.clock, sim, docks=("left", "right"), tracker="left")
    app.post("/api/solo/connect", {"bed": "sleepme", "key": m.TOKEN})
    v = app.post("/api/solo/start", {"feel": "hot", "unit": "dock-left", "unit2": "dock-right", "tracker": "tracker", "start_by": "in_bed"})
    assert v["bed"]["feels_you"] and v["bed"]["start_by"] == "in_bed" and v["sides"] == ["left", "right"]
    time.sleep(1.5)
    assert len(m.log) <= 6 and not [x for x in m.log if x[4] >= 400]


def test_looking_for_a_bed_on_the_wifi(app):
    app.open()
    _bed(app, "free-sleep")
    app.phone.hosts = [f"192.168.1.{i}" for i in range(1, 255)]

    async def reach(host, port):
        return host in ("192.168.1.60", "192.168.1.77")
    app.phone.reach = reach
    assert app.get("/api/solo/find?bed=free-sleep")["found"] == ["http://192.168.1.60:3000", "http://192.168.1.77:3000"]
    assert app.get("/api/solo/find?bed=ha-climate")["found"] == []          # something answers there, but not Home Assistant
    assert app.http.get("/api/solo/find?bed=orion").status_code == 422


def test_a_new_token_or_address_keeps_everything(app):
    from otherbeds import PretendSleepme
    app.open()
    m, give = _bed(app, "sleepme")
    app.post("/api/solo/connect", give)
    app.post("/api/solo/start", {"feel": "hot", "sides": ["left"], "unit": "dock-left", "bed": "21:45"})
    m.TOKEN = "another-token-now"
    app.phone.driver.inner._state = "Sleepme refused the API token. Make a new one in your Sleepme account."
    assert app.get()["ended"]
    assert "didn't accept" in app.post("/api/solo/reconnect", {"key": "wrong-again-123"}, want=409)["detail"]
    v = app.post("/api/solo/reconnect", {"key": "another-token-now"})
    assert v["set_up"] and not v["ended"] and v["bed"]["online"] and app.get("/api/household")["people"][0]["rhythms"][0]["schedule"]["bedtime"] == "21:45"
    assert PretendSleepme.TOKEN != m.TOKEN and app.phone.choice["key"] == m.TOKEN


def test_home_assistant_at_another_address(app):
    app.open()
    m, give = _bed(app, "ha-climate")
    url = app.post("/api/solo/connect", give)["url"]
    app.http.get(m.allow(url).replace("http://localhost:8790", ""))
    app.post("/api/solo/start", {"feel": "hot", "sides": ["left"], "unit": "climate.bed_left"})
    v = app.post("/api/solo/reconnect", {"url": "192.168.1.5"})
    assert v["set_up"] and v["bed"]["online"] and app.phone.ha.saved["url"] == "http://192.168.1.5:8123"


def test_how_the_night_starts_can_change_later(app):
    app.open()
    _, give = _bed(app, "bedjet")
    seen = app.post("/api/solo/connect", give)["look"]["beds"][0]
    assert seen["feels"]["cold"]["deep"] >= 30 and seen["feels"]["hot"]["deep"] < 18
    app.post("/api/solo/start", {"feel": "cold", "sides": ["left"], "unit": seen["id"]})
    assert app.post("/api/solo/start-by", {"start_by": "charger"})["bed"]["start_by"] == "charger"
    app.post("/api/solo/start-by", {"start_by": "in_bed"}, want=409)


def test_secrets_of_the_other_beds_are_sealed(app):
    from otherbeds import PretendSleepme
    app.open()
    _, give = _bed(app, "sleepme")
    app.post("/api/solo/connect", give)
    app.phone.store._db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    raw = b"".join(p.read_bytes() for p in Path(app.phone.cfg.data_dir).glob("*.db*"))
    assert PretendSleepme.TOKEN.encode() not in raw and PretendSleepme.TOKEN not in app.http.get("/api/solo").text
