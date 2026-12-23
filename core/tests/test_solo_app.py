"""The phone app without a server, through its own HTTP API: who gets in, signing in or pasting a key, the practice bed,
setting up and giving the bed back. The pretend Orion answers in place of the internet."""

import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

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
        cfg = Config(bed="orion-solo", data_dir=tmp_path, tz="America/New_York", port=8790)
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
    c = Config(bed="orion-solo", host="0.0.0.0", auth=True, trust_proxy=True, update_check=True)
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
    assert seen["beds"] == [{"serial": "PRACTICE01", "name": "Practice bed", "sides": ["left"]}]
    assert seen["usual"]["bed"] == "22:15" and seen["units"] == "F"
    assert not [x for x in app.orion.log if x[1] != "GET"]          # looking changes nothing
    v = app.post("/api/solo/start", {"feel": "hot", "name": "Sam"})
    assert v["set_up"] and v["sides"] == ["left"]
    assert set(v["plan"]) == {"on", "waiting", "missing", "tonight", "nights", "away_in_orion", "other_phone", "error"}      # (web/src/solo.tsx)
    assert all(set(x) == {"at", "temp_c", "sent"} for x in v["plan"]["tonight"])
    v = app.wait(lambda v: v["plan"]["waiting"] >= 40 and v["bed"]["online"])
    tonight = [s for s in v["plan"]["tonight"]]
    assert all(s["sent"] for s in tonight)                          # tonight first, the coming nights behind it
    time.sleep(3)
    assert len(app.orion.log) < 80 and not [x for x in app.orion.log if x[4] == 429]
    snap = app.get("/api/snapshot")
    assert [p["name"] for p in snap["people"]] == ["Sam"] and snap["people"][0]["settings"]["welcomed"]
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
    assert "didn't accept" in app.post("/api/solo/key", {"key": "os_wrong_key_9"}, 409)["detail"]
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
os.environ.update(ET_BED="orion-solo", ET_DATA_DIR={str(tmp_path)!r}, ET_SOLO_SECRET="s", ET_PUSH_RELAY="off", ET_TZ="America/New_York")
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
