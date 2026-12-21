"""Regression tests for security, reliability, driver, and Home Assistant bridge audit fixes."""

from __future__ import annotations

import asyncio
import time
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

import pytest
from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.auth import Auth
from embertide.auth_api import current_setup_code
from embertide.clock import FixedClock
from embertide.config import Config
from embertide.drivers.base import BedFrame, Cap, CommandError, SensorFrame, ZoneFrame
from embertide.drivers.free_sleep import FreeSleepBed
from embertide.drivers.ha_climate import HaClimateBed
from embertide.drivers.orion_cloud import OrionCloud
from embertide.drivers.orion_mqtt import validate as validate_orion_cmd
from embertide.drivers.sleepme import SleepmeBed
from embertide.engine import phone_context as PC
from embertide.engine.controller import Controller
from embertide.engine.guide import tuning_guide
from embertide.engine.insights import insights
from embertide.engine.night import NightEngine
from embertide.ha_bridge import HaBridge
from embertide.ha_connection_api import _clean_url
from embertide.notify import Notifier
from embertide.seed import default_household
from embertide.sources import scrub_urls
from embertide.store import Store, is_sealed_key
from embertide.studio_api import ha_origin, ha_url_ok

H = {"X-Embertide": "1"}
PW = "correct horse battery"
HOME = ("127.0.0.1", 50000)


def _cfg(tmp_path):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, True
    return cfg


def _setup_owner_and_partner(c):
    r = c.post("/api/auth/setup", json={"username": "alex", "password": PW, "person": "p1", "setup_code": current_setup_code(c)})
    assert r.status_code == 200, r.text
    code = c.post("/api/auth/invites", json={"person": "p2", "role": "sleeper"}, headers=H).json()["code"]
    partner = TestClient(c.app)
    assert partner.post("/api/auth/accept", json={"code": code, "username": "sam", "password": PW}).status_code == 200
    return partner


def test_partner_mutating_endpoints_and_household_redact_other_person(tmp_path):
    with TestClient(create_app(_cfg(tmp_path)), client=HOME) as c:
        partner = _setup_owner_and_partner(c)
        ctl = c.app.state.notifier.c
        # populate owner vitals and home verdict
        ctl.driver.set_presence("left", True)
        ctl.home["p1"] = True
        asyncio.run(ctl.tick())

        # mutating own side returns a snapshot that must still redact p1
        r = partner.post("/api/people/p2/flash", json={"kind": "hot"}, headers=H)
        assert r.status_code == 200, r.text
        p1 = next(p for p in r.json()["people"] if p["id"] == "p1")
        assert p1["presence"]["hr"] is None
        assert p1["presence"]["br"] is None
        assert p1["night"]["home"] is None
        assert p1["night"]["context"] is None
        assert "notify" not in p1["settings"]
        assert "autopilot" not in p1["settings"]

        # GET /api/household also redacts p1's private settings for the partner
        hh = partner.get("/api/household")
        assert hh.status_code == 200
        hp1 = next(p for p in hh.json()["people"] if p["id"] == "p1")
        assert "notify" not in hp1["settings"]
        assert "autopilot" not in hp1["settings"]

        # owner still sees full settings
        oh = c.get("/api/household").json()
        op1 = next(p for p in oh["people"] if p["id"] == "p1")
        assert "notify" in op1["settings"]

        # whole-bed layout live toggle also redacts p1 for partner
        assert c.put("/api/layout", json={"usual": "whole", "sleeper": "p1"}, headers=H).status_code == 200
        lr = partner.post("/api/layout/live", json={"live": "split"}, headers=H)
        assert lr.status_code == 200, lr.text
        lp1 = next(p for p in lr.json()["people"] if p["id"] == "p1")
        assert lp1["presence"]["hr"] is None
        assert lp1["night"]["home"] is None
        assert "notify" not in lp1["settings"]


def test_ha_origin_blocks_ssrf_and_injection():
    assert ha_origin("http://192.168.1.10:8123/") == "http://192.168.1.10:8123"
    assert ha_origin("https://homeassistant.local:8123") == "https://homeassistant.local:8123"
    assert ha_url_ok("http://192.168.1.10:8123")
    # path, query, fragment, userinfo injection
    assert ha_origin("http://192.168.1.10:8123/admin?x=1") is None
    assert ha_origin("http://192.168.1.10:8123#frag") is None
    assert ha_origin("http://user:pass@192.168.1.10:8123") is None
    assert ha_origin("http://192.168.1.10:8123/extra") is None
    # link-local IPv4, IPv6, and IPv4-mapped IPv6
    assert ha_origin("http://169.254.169.254") is None
    assert ha_origin("http://[fe80::1]:8123") is None
    assert ha_origin("http://[::ffff:169.254.169.254]:8123") is None
    assert ha_origin("http://0.0.0.0:8123") is None
    with pytest.raises(Exception):
        _clean_url("http://[::ffff:169.254.169.254]:8123")


@pytest.mark.parametrize("addresses, ok", [
    (["fe80::1%12", "192.168.1.10", "fd00::10"], True),        # Home Assistant's own .local answer
    (["192.168.1.10"], True),
    ([], True),                                                 # not found right now: the connection says so
    (["fe80::1%12"], False),
    (["192.168.1.10", "169.254.169.254"], False),
    (["fe80::1", "169.254.169.254"], False),
    (["192.168.1.10", "::ffff:169.254.169.254"], False),
    (["192.168.1.10", "0.0.0.0"], False),
])
def test_ha_name_with_a_link_local_address_next_to_real_ones(monkeypatch, addresses, ok):
    import socket
    monkeypatch.setattr(socket, "getaddrinfo", lambda host, port, **kw: [(0, 0, 0, "", (a, port)) for a in addresses])
    url = "http://homeassistant.local:8123"
    assert ha_origin(url) == (url if ok else None)


def test_sources_kv_is_sealed_at_rest(tmp_path):
    assert is_sealed_key("sources")
    st = Store(tmp_path / "et.db")
    secret = "ha_super_secret_token_value_999"
    st.put("sources", [{"id": "s1", "params": {"url": "http://192.168.1.10:8123", "token": secret}}])
    raw = st._db.execute("SELECT value FROM kv WHERE key='sources'").fetchone()[0]
    assert secret not in raw
    got = st.get("sources")
    assert got[0]["params"]["token"] == secret


def test_put_group_blocks_masked_secret_reuse_across_host_change(tmp_path):
    with TestClient(create_app(_cfg(tmp_path)), client=HOME) as c:
        _setup_owner_and_partner(c)
        body = {
            "name": "Bed radar",
            "driver": "ha-entity",
            "kind": "radar",
            "parts": [
                {"zone": "left", "params": {"url": "http://192.168.1.10:8123", "token": "tok_original", "entity_id": "binary_sensor.bed_left"}},
                {"zone": "right", "params": {"url": "http://192.168.1.10:8123", "token": "tok_original", "entity_id": "binary_sensor.bed_right"}},
            ],
        }
        r = c.post("/api/sources/group", json=body, headers=H)
        assert r.status_code == 200, r.text
        gid = r.json()["group"]
        ids = [s["id"] for s in r.json()["sources"]]
        body["parts"][0]["id"] = ids[0]
        body["parts"][1]["id"] = ids[1]
        # change host while sending masked token back -> must refuse with 422
        body["parts"][0]["params"]["url"] = "http://192.168.1.99:8123"
        body["parts"][0]["params"]["token"] = "•••"
        r2 = c.put(f"/api/sources/group/{gid}", json=body, headers=H)
        assert r2.status_code == 422


def test_auth_inflight_throttling_blocks_concurrent_burst(tmp_path):
    st = Store(tmp_path / "et.db")
    a = Auth(st, enabled=True)
    now = time.time()
    for _ in range(5):
        a.begin_try("u:alex|127.0.0.1")
    assert a.throttled("u:alex|127.0.0.1", now, 5, 300) is True
    a.end_try("u:alex|127.0.0.1")
    assert a.throttled("u:alex|127.0.0.1", now, 5, 300) is False


def test_scrub_urls_hides_mqtt_and_webcal_credentials():
    msg = "failed connecting to mqtts://user:secret@broker.local:8883 and webcal://cal.example/priv/token123"
    cleaned = scrub_urls(msg)
    assert "secret" not in cleaned and "token123" not in cleaned
    assert cleaned.count("<link hidden>") == 2


def test_orion_mqtt_validate_non_numeric_temp_raises_command_error():
    with pytest.raises(CommandError):
        validate_orion_cmd("SET LEFT notanumber")


def test_http_polling_drivers_flip_online_false_when_stale():
    old_ts = time.time() - 10_000
    oc = OrionCloud("os_test_key", poll_s=15)
    oc._frame = BedFrame(ts=old_ts, zones={}, online=True)
    assert oc.latest().online is False

    hc = HaClimateBed("http://192.168.1.10:8123", "tok", {"left": "climate.bed_l"}, poll_s=15)
    hc._frame = BedFrame(ts=old_ts, zones={}, online=True)
    assert hc.latest().online is False

    fs = FreeSleepBed("http://192.168.1.60:3000", poll_s=15)
    fs._frame = BedFrame(ts=old_ts, zones={}, online=True)
    assert fs.latest().online is False

    sm = SleepmeBed("sm_tok", {"left": "dev1"}, poll_s=60)
    sm._frame = BedFrame(ts=old_ts, zones={}, online=True)
    assert sm.latest().online is False


class _StubNoOccDriver:
    id = "stub"
    name = "Stub"
    capabilities = frozenset({Cap.ZONE_TEMP})
    zones = ("left", "right")

    def __init__(self):
        self.frame = BedFrame(ts=time.time(), online=False, zones={
            "left": ZoneFrame(on=False, sensor=SensorFrame(status=None)),
            "right": ZoneFrame(on=False, sensor=SensorFrame(status=None)),
        })

    def latest(self):
        return self.frame

    def status(self):
        return {"driver": self.id, "online": self.frame.online}

    async def set_zone(self, zone, *, on=False, temp_c=None):
        self.frame.zones[zone].on = on
        self.frame.zones[zone].setpoint_c = temp_c
        return True


def test_controller_ready_recovery_for_non_occupancy_driver(tmp_path):
    tz = ZoneInfo("America/New_York")
    clock = FixedClock(datetime(2026, 12, 15, 22, 0, tzinfo=tz).timestamp(), "America/New_York")
    drv = _StubNoOccDriver()
    ctl = Controller(default_household(), drv, Store(tmp_path / "et.db"), clock)
    asyncio.run(ctl.tick())
    assert ctl._was_ready is False
    ctl._unconfirmed = {"left": 2}
    ctl._last_cmd["left"] = (20.0, clock.now_ts())

    drv.frame.online = True
    asyncio.run(ctl.tick())
    assert ctl._was_ready is True
    assert ctl.__dict__.get("_unconfirmed", {}).get("left", 0) == 0


def test_post_midnight_bedtime_uses_logical_night_date(tmp_path):
    tz = ZoneInfo("America/New_York")
    hh = default_household()
    p1 = hh.people[0]
    for rh in p1.rhythms:
        rh.schedule.bedtime = "00:30"
        rh.schedule.wake = "09:30"
        rh.schedule.window_start = "23:30"
        rh.schedule.window_end = "02:30"
    # Logical night is 2026-12-15; bedtime is 2026-12-16 00:30
    now = datetime(2026, 12, 16, 1, 0, tzinfo=tz).timestamp()
    clock = FixedClock(now, "America/New_York")
    drv = _StubNoOccDriver()
    drv.frame.online = True
    ctl = Controller(hh, drv, Store(tmp_path / "et.db"), clock)
    snap = asyncio.run(ctl.tick())
    pv = next(p for p in snap["people"] if p["id"] == p1.id)
    assert pv["schedule"]["date"] == "2026-12-15"

    ntf = Notifier(ctl, ctl.store)
    assert ntf._night_key(pv["schedule"]) == "2026-12-15"

    br = HaBridge(ctl, url=None)
    pv_done = {**pv, "night": {**pv["night"], "state": "done"}}
    assert br._checkin_night(p1, pv_done, pv["schedule"]["end"] + 60) == "2026-12-15"


def test_insights_and_guide_exclude_slept_away_nights(tmp_path):
    tz = ZoneInfo("America/New_York")
    hh = default_household()
    p1 = hh.people[0]
    now = datetime(2026, 12, 15, 10, 0, tzinfo=tz).timestamp()
    fake_nights = [{"date": "2026-12-14", "has_data": True, "in_progress": False, "slept_away": True,
                    "settle_min": 60, "ups": 4, "in_bed": now - 36000, "out_of_bed": now - 7200}]
    ins = insights(p1, fake_nights, tz, now)
    assert ins[0]["id"] == "need_data"

    clock = FixedClock(now, "America/New_York")
    ctl = Controller(hh, _StubNoOccDriver(), Store(tmp_path / "et.db"), clock)
    # tuning_guide runs cleanly with no non-slept_away nights
    res = tuning_guide(ctl, p1, now)
    assert not any(x["id"] in ("guide-bedtime", "guide-wake") for x in res)


def test_phone_context_bedside_side_handles_tied_unknown_beacon(tmp_path):
    st = Store(tmp_path / "et.db")
    now = 1_700_000_000.0
    st.put("dial_beacons", [{"minor": 1, "side": "left", "name": "Left dial"}])
    cur = {
        "ts": {"dials": now - 900, "charging": now - 900},
        "charging_since": now - 600,
        "near": {"side": "left", "at": now - 300},
        "data": {
            "charging": True,
            "dials": [
                {"minor": 999, "rssi": -60, "seen_at": now},
                {"minor": 1, "rssi": -60, "seen_at": now},
            ],
        },
    }
    assert PC.bedside_side(st, cur, now) == "left"


def test_hand_wait_clears_when_done_and_in_side_fields():
    assert "hand_wait" in Controller.SIDE_FIELDS
    tz = ZoneInfo("America/New_York")
    hh = default_household()
    p1 = hh.people[0]
    eng = NightEngine(p1, tz)
    eng.s.started = True
    eng.s.state = "done"
    eng.s.hand_wait = datetime(2026, 12, 15, 22, 0, tzinfo=tz).timestamp()
    eng.tick(datetime(2026, 12, 16, 10, 0, tzinfo=tz).timestamp(), False, True)
    assert eng.s.hand_wait is None


def test_ha_bridge_guest_commands_tick_and_publish_state_does_not_cache_failure(tmp_path):
    tz = ZoneInfo("America/New_York")
    clock = FixedClock(datetime(2026, 12, 15, 22, 0, tzinfo=tz).timestamp(), "America/New_York")
    drv = _StubNoOccDriver()
    drv.frame.online = True
    ctl = Controller(default_household(), drv, Store(tmp_path / "et.db"), clock)
    ctl.guest_start(["left"], 21.0, 40, None, "app")
    br = HaBridge(ctl, url=None)

    res = asyncio.run(br.handle("embertide/p1/set/target", "72"))
    assert res == "guest target 72"
    assert br.handled == 1

    class _FailingClient:
        async def publish(self, topic, payload, retain=True):
            raise RuntimeError("broker offline")

    br._client = _FailingClient()
    snap = asyncio.run(ctl.tick())
    asyncio.run(br.publish_state(snap))
    assert br._last == {}


def test_dial_yaml_has_celsius_decimal_glyph():
    yaml_path = Path(__file__).resolve().parents[1] / "embertide" / "dial" / "embertide-dial-common.yaml"
    text = yaml_path.read_text(encoding="utf-8")
    assert 'glyphs: "-.0123456789"' in text
