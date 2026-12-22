"""Choosing the bed in the app: tried first, kept sealed, never shown again, and the server's own setting wins."""

import json
from types import SimpleNamespace

import httpx
import pytest
from fastapi.testclient import TestClient

from embertide import bed_setup
from embertide.app import create_app
from embertide.config import Config
from embertide.drivers import free_sleep, orion_cloud
from embertide.store import Store
from test_autopilot_suite import H
from test_ha_connection import TOKEN

KEY = "os_live_not_a_real_key"
STATES = [{"entity_id": "climate.bed_left", "state": "off", "attributes": {"friendly_name": "Bed left", "temperature": 25, "current_temperature": 24,
                                                                        "min_temp": 10, "max_temp": 40, "hvac_modes": ["off", "heat_cool"]}},
          {"entity_id": "light.bedroom", "state": "on", "attributes": {}}]


def cfg(tmp_path, **kw):
    c = Config(bed="sim", data_dir=tmp_path, tz="America/New_York", web_dir=tmp_path / "noweb", llm_url=None, auth=False, ha_url=None, ha_token=None)
    for k, v in kw.items():
        setattr(c, k, v)
    return c


def client(tmp_path, restarts=None, **kw):
    app = create_app(cfg(tmp_path, **kw))
    app.state.et_state.bed_try_s = 1.0
    if restarts is not None:
        app.state.et_state.restart = lambda: restarts.append(1)
    return TestClient(app)


def answer_with(monkeypatch, module, handler):
    """This driver module's requests go to `handler`."""
    class Client(httpx.AsyncClient):
        def __init__(self, *a, **k):
            super().__init__(*a, **{**k, "transport": httpx.MockTransport(handler)})
    monkeypatch.setattr(module, "httpx", SimpleNamespace(**{**vars(httpx), "AsyncClient": Client}))


@pytest.fixture
def beds(monkeypatch):
    """A fake Orion cloud with one good key."""
    def orion(req):
        if req.headers.get("authorization") != f"Bearer {KEY}":
            return httpx.Response(401, json={"error": "bad key"})
        if req.url.path.endswith("/devices"):
            return httpx.Response(200, json={"devices": [{"id": "d1", "serial_number": "S1", "temperature_range": {"min": 10, "max": 45}}]})
        return httpx.Response(200, json={"online": True, "zones": [{"id": "zone_a", "on": False, "temp": 25.0}, {"id": "zone_b", "on": False, "temp": 25.0}]})
    answer_with(monkeypatch, orion_cloud, orion)


def put(c, **body):
    return c.put("/api/bed-setup", json=body, headers=H)


def test_a_wrong_key_is_explained_and_not_saved(tmp_path, beds):
    restarts = []
    with client(tmp_path, restarts) as c:
        c.app.state.et_state.bed_try_s = 60.0                        # refused is refused: it doesn't wait this out
        r = put(c, bed="orion-cloud", key="os_live_wrong").json()
        assert not r["saved_now"] and not r["test"]["ok"]
        assert "refused that key" in r["test"]["error"] and "os_live_wrong" not in json.dumps(r)
        assert c.get("/api/bed-setup").json()["from"] == "none"
        assert not restarts


def test_a_key_is_checked_for_typing_slips(tmp_path):
    with client(tmp_path) as c:
        assert put(c, bed="orion-cloud").status_code == 422
        assert put(c, bed="orion-cloud", key="os_live_a b").status_code == 422
        assert put(c, bed="free-sleep", url="http://169.254.169.254").status_code == 422
        assert put(c, bed="orion-mqtt", url="http://broker").status_code == 422
        assert put(c, bed="python:os:system").status_code == 422
        assert put(c, bed="ha-climate", left="light.bedroom").status_code == 422
        assert put(c, bed="ha-climate", left="climate.a", right="climate.a").status_code == 422
        r = put(c, bed="ha-climate", left="climate.a")
        assert r.status_code == 422 and "Connect Home Assistant first" in r.json()["detail"]


def test_the_choice_is_used_after_the_restart_and_the_key_stays_hidden(tmp_path, monkeypatch):
    monkeypatch.setattr(bed_setup, "try_bed", _works)
    restarts = []
    with client(tmp_path, restarts) as c:
        r = put(c, bed="orion-cloud", key=KEY).json()
        assert r["saved_now"] and r["restarting"]
        c.portal.call(_sleep, 0.7)
        assert restarts == [1]
    s = Store(tmp_path / "embertide.db")
    raw = s._db.execute("SELECT value FROM kv WHERE key='bed_setup'").fetchone()[0]
    s._db.close()
    assert KEY not in raw
    with client(tmp_path) as c:
        v = c.get("/api/bed-setup").json()
        assert v["bed"] == "orion-cloud" and v["from"] == "app" and v["saved"]["key_set"]
        assert KEY not in json.dumps(v) and KEY not in c.get("/api/export").text
        assert c.get("/api/snapshot").json()["system"]["driver"] == "orion-cloud"
        assert put(c, bed="sleepme").status_code == 422            # a saved key is only used for the bed it was saved for
        assert put(c, bed="sim").json()["saved_now"]
    with client(tmp_path) as c:
        assert c.get("/api/bed-setup").json()["bed"] == "sim"


def test_the_servers_own_setting_wins(tmp_path):
    s = Store(tmp_path / "embertide.db")
    s.put(bed_setup.KEY, {"bed": "orion-cloud", "key": KEY})
    s._db.close()
    with client(tmp_path, bed="free-sleep", free_sleep_url="http://192.0.2.5:3000") as c:
        v = c.get("/api/bed-setup").json()
        assert v["bed"] == "free-sleep" and v["from"] == "server"
        assert put(c, bed="orion-cloud", key=KEY).status_code == 409


def test_an_unplugged_bed_can_be_saved_anyway(tmp_path):
    with client(tmp_path) as c:
        c.app.state.et_state.bed_try_s = 6.0                         # Windows takes 2 s to say nobody is listening
        body = {"bed": "free-sleep", "url": "127.0.0.1:9"}
        r = put(c, **body).json()
        assert not r["saved_now"] and "Can't reach the Pod" in r["test"]["error"]
        r = put(c, **body, anyway=True).json()
        assert r["saved_now"] and not r["restarting"] and not r["can_restart"]
        assert r["saved"]["url"] == "http://127.0.0.1:9"


def test_a_lost_key_says_so_instead_of_showing_the_simulator(tmp_path):
    s = Store(tmp_path / "embertide.db")
    s.put(bed_setup.KEY, {"bed": "orion-cloud", "key": KEY})
    s._db.close()
    (tmp_path / "cloud-secret.key").write_bytes(b"x" * 32)
    with client(tmp_path) as c:
        v = c.get("/api/bed-setup").json()
        assert v["bed"] == "none" and "Connect the bed again" in v["problem"]
        snap = c.get("/api/snapshot").json()
        assert snap["system"]["online"] is False
        pid = snap["people"][0]["id"]
        assert c.post(f"/api/people/{pid}/adjust", json={"delta": 1}, headers=H).status_code < 500
        for path in ("/api/hub", "/api/calibration", "/api/care", f"/api/people/{pid}/nights?count=2"):
            assert c.get(path).status_code < 500, path


def test_a_bed_in_home_assistant_uses_the_apps_connection(tmp_path):
    def ha(req):
        if req.headers.get("authorization") != f"Bearer {TOKEN}":
            return httpx.Response(401)
        return httpx.Response(200, json=STATES if req.url.path == "/api/states" else {"version": "2026.12.3"},
                              headers={"content-type": "application/json"})
    restarts = []
    with client(tmp_path, restarts) as c:
        assert c.get("/api/bed-setup/thermostats").status_code == 409
        c.app.state.et_state.sources.http_transport = httpx.MockTransport(ha)
        conn = {"url": "http://192.0.2.9:8123", "token": TOKEN}
        assert c.put("/api/ha/connection", json=conn, headers=H).status_code == 200
        assert c.get("/api/bed-setup/thermostats").json() == [{"entity_id": "climate.bed_left", "name": "Bed left"}]
        assert put(c, bed="ha-climate", left="climate.bed_left", anyway=True).json()["saved_now"]
        c.portal.call(_sleep, 0.7)
        assert c.put("/api/ha/connection", json=conn, headers=H).status_code == 200
        c.portal.call(_sleep, 0.7)
        assert restarts == [1, 1]                                   # a new token reaches the bed's link too
        assert c.delete("/api/ha/connection", headers=H).status_code == 409
    with client(tmp_path) as c:
        assert c.get("/api/bed-setup").json()["bed"] == "ha-climate"


def test_the_pretend_devices_and_practice_nights_end_with_the_first_real_bed(tmp_path):
    with client(tmp_path) as c:
        assert any(x["id"] == "simroom" for x in c.get("/api/sources").json()["sources"])
        assert put(c, bed="free-sleep", url="127.0.0.1:9", anyway=True).json()["saved_now"]
    with client(tmp_path) as c:
        assert not c.get("/api/sources").json()["sources"]
        since = [p.settings.autopilot.learn_since for p in c.app.state.et_state.controller.household.people]
        assert all(since)
    with client(tmp_path) as c:                                      # only the first time
        assert [p.settings.autopilot.learn_since for p in c.app.state.et_state.controller.household.people] == since


def test_a_server_that_already_had_a_real_bed_keeps_its_learning(tmp_path):
    with client(tmp_path, bed="free-sleep", free_sleep_url="http://127.0.0.1:9") as c:
        assert not any(p.settings.autopilot.learn_since for p in c.app.state.et_state.controller.household.people)
    with client(tmp_path):                                           # back to the simulator for a look, and then again
        pass
    with client(tmp_path, bed="free-sleep", free_sleep_url="http://127.0.0.1:9") as c:
        assert not any(p.settings.autopilot.learn_since for p in c.app.state.et_state.controller.household.people)


async def test_trying_a_bed_only_reads(monkeypatch):
    from embertide.app import make_driver
    from embertide.clock import Clock
    seen = []
    pod = {s: {"isOn": False, "targetTemperatureF": 80, "currentTemperatureF": 79} for s in ("left", "right")}

    def handler(req):
        seen.append(req.method)
        return httpx.Response(200, json=pod)
    answer_with(monkeypatch, free_sleep, handler)
    c = Config(bed="free-sleep", free_sleep_url="http://192.0.2.5:3000")
    out = await bed_setup.try_bed(c, Clock("UTC"), make_driver, 2.0)
    assert out == {"ok": True, "name": out["name"], "sides": ["left", "right"]}
    assert seen and set(seen) == {"GET"}


async def test_nobody_at_that_address_says_so_soon_and_plainly(monkeypatch):
    import time

    from embertide.app import make_driver
    from embertide.clock import Clock

    def nobody(req):
        raise httpx.ConnectError("no route")
    answer_with(monkeypatch, free_sleep, nobody)
    monkeypatch.setattr(bed_setup, "NOBODY_S", 0.5)
    t = time.monotonic()
    out = await bed_setup.try_bed(Config(bed="free-sleep", free_sleep_url="http://192.0.2.5:3000"), Clock("UTC"), make_driver, 60.0)
    assert not out["ok"] and out["error"].startswith("Can't reach the Pod at that address.") and time.monotonic() - t < 20


def test_no_error_class_names_in_what_people_read():
    for bed in ("orion-cloud", "sleepme", "ha-climate", "free-sleep", "orion-mqtt"):
        for d in ("can't reach the Pod (ConnectError)", "error (ConnectTimeout)", "error (ReadTimeout)", "ConnectError", "error", "", "HTTP 500"):
            said = bed_setup.explain(bed, d)
            assert "Error" not in said and "Timeout" not in said and said.endswith((".", ")")), (bed, d, said)


def test_the_server_starts_itself_again(tmp_path, monkeypatch):
    """One process, two rounds: the restart asked for by the app, then an ordinary stop."""
    import socket
    import threading
    import time

    from embertide import __main__ as m
    with socket.socket() as sk:
        sk.bind(("127.0.0.1", 0))
        port = sk.getsockname()[1]
    for k, v in {"ET_DATA_DIR": str(tmp_path), "ET_PORT": str(port), "ET_HOST": "127.0.0.1", "ET_BED": "sim", "ET_AUTH": "off"}.items():
        monkeypatch.setenv(k, v)
    servers = []
    real = m.uvicorn.Server

    class Server(real):
        def __init__(self, config):
            super().__init__(config)
            servers.append(self)
    monkeypatch.setattr(m.uvicorn, "Server", Server)
    rounds = []

    def run():
        while m.serve("none"):
            rounds.append("again")
        rounds.append("stopped")
    t = threading.Thread(target=run, daemon=True)
    t.start()

    def wait(cond):
        end = time.monotonic() + 30
        while not cond():
            assert time.monotonic() < end
            time.sleep(0.05)
    wait(lambda: servers and servers[0].started)
    base = f"http://127.0.0.1:{port}"
    r = httpx.put(base + "/api/bed-setup", json={"bed": "free-sleep", "url": "127.0.0.1:9", "anyway": True}, headers=H, timeout=40).json()
    assert r["restarting"]
    wait(lambda: len(servers) == 2 and servers[1].started)
    assert httpx.get(base + "/api/bed-setup", timeout=10).json()["bed"] == "free-sleep"
    servers[1].should_exit = True
    t.join(20)
    assert rounds == ["again", "stopped"]


async def _works(*a, **k):
    return {"ok": True, "name": "Orion", "sides": ["left", "right"]}


async def _sleep(s):
    import asyncio
    await asyncio.sleep(s)
