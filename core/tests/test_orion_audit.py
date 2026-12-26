"""Orion's documented behaviour (docs.orionsleep.com/api) where the app used to differ from it."""

import asyncio
from datetime import date, timedelta
from urllib.parse import parse_qs, urlsplit

import httpx

from embertide import hub
from embertide.drivers import orion_cloud as oc
from embertide.drivers.base import Cap
from embertide.solo import setup as S
from solokit import World, ts
from test_orion_cloud import DEVICES, STATE, make, official, run

D = "2026-12-22"


# ---------- which day a night is filed under ----------
def _day(sessions, metrics):
    return {"sessions": sessions, "metrics": {"sleep_duration": {"sessions": metrics}}}


def _ses(sid, **kw):
    return {"session_id": sid, "zone_id": "zone_a", "is_in_progress": False, **kw}


def _m(sid, start, hyp, **kw):
    return {"session_id": sid, "start_time": start, "hypnogram": hyp, **kw}


def _insights(data, seen):
    def h(req):
        if req.url.path == "/v1/devices":
            return httpx.Response(200, json=DEVICES)
        seen.append(dict(req.url.params))
        return httpx.Response(200, json={"user_id": "u1", "granularities": {"day": {"data": data}}})
    return h


WIN = (ts("2026-12-03T21:00"), ts("2026-12-04T10:00"))


def test_a_night_is_read_from_the_next_calendar_day_and_only_that_night():
    seen = []
    data = {"2026-12-03": _day([_ses("before"), _ses("nap"), _ses("late")],
                               [_m("before", "2026-12-02T23:00:00-05:00", [1] * 4),        # the night before this one
                                _m("nap", "2026-12-03T14:00:00-05:00", [1] * 4),
                                _m("late", "2026-12-03T23:30:00-05:00", [3] * 2)]),        # filed under d all the same
            "2026-12-04": _day([_ses("night")], [_m("night", "2026-12-04T00:30:00-05:00", [2] * 4)])}
    d = make(_insights(data, seen))
    run(d._find_device())
    segs = run(d.fetch_stages("2026-12-03", "left", WIN))
    assert [(s["stage"], s["end"] - s["start"]) for s in segs] == [("rem", 60), ("deep", 120)]
    q = seen[-1]
    assert (q["anchor"], q["count"], q["include_all_sessions"]) == ("2026-12-04", "2", "true")


def test_epoch_length_and_a_session_still_in_progress():
    data = {"2026-12-04": _day([_ses("a", is_in_progress=True)], [_m("a", "2026-12-03T23:00:00-05:00", [2] * 4, epoch_seconds=60)])}
    d = make(_insights(data, []))
    run(d._find_device())
    segs = run(d.fetch_stages("2026-12-03", "left", WIN))
    assert segs[0]["end"] - segs[0]["start"] == 240 and segs.in_progress
    data["2026-12-04"]["sessions"][0]["is_in_progress"] = False
    assert not run(d.fetch_stages("2026-12-03", "left", WIN)).in_progress


async def test_stages_of_a_night_from_the_pretend_orion(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    await w.phone.set_up("key", feel="hot")
    await w.run("22:20")
    w.get_in()
    await w.run("06:29")
    win = (ts(f"{D}T20:00"), w.now())
    segs = await w.phone.bed.fetch_stages(D, "left", win)
    assert segs and segs.in_progress and win[0] <= segs[0]["start"] < win[1]
    w.get_up()
    await w.run("09:00")
    segs = await w.phone.bed.fetch_stages(D, "left", win)
    assert segs and not segs.in_progress
    assert not await w.phone.bed.fetch_stages("2026-12-21", "left", (win[0] - 86400, win[1] - 86400))


# ---------- a guest's side ----------
async def test_owner_and_guest_each_get_only_their_own_side(tmp_path):
    w = World(tmp_path, f"{D}T19:00", users=("user-a", "user-b"))
    a, b = w.phones
    await a.sign_in("key")
    await b.sign_in("sign_in")
    seen = await b.bed.call("GET", "/v1/devices")
    assert seen["shared_with"] == [] and seen["devices"][0]["permissions"]["role"] == "guest"
    assert [x["sides"] for x in (await S.look(a.bed))["beds"]] == [["left"]]
    assert [x["sides"] for x in (await S.look(b.bed))["beds"]] == [["right"]]


async def test_a_guest_keeps_their_side_when_insights_cant_be_read(tmp_path):
    w = World(tmp_path, f"{D}T19:00", users=("user-a", "user-b"))
    b = w.phones[1]
    await b.sign_in("key")
    w.orion.fail.append(("GET", "/v1/insights", 503))
    assert (await S.look(b.bed))["beds"][0]["sides"] == ["right"]


# ---------- signing out ----------
async def test_signing_out_uses_the_published_revocation_address(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    p = w.phone
    await p.sign_in("sign_in")
    token = p.store.get("orion_token")["refresh_token"]
    assert token in w.orion.refresh
    await p.auth.sign_out()
    assert not w.orion.refresh


async def test_the_refresh_token_is_never_sent_to_another_host(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    p = w.phone
    await p.sign_in("sign_in")
    w.orion.iss = "https://evil.example"                      # what the metadata says
    sent = []
    real = w.orion.handle_async_request

    async def watch(req):
        sent.append(req.url.host)
        return await real(req)
    w.orion.handle_async_request = watch
    await p.auth.sign_out()
    assert "evil.example" not in sent and not w.orion.refresh


# ---------- one refusal ----------
def test_a_refusal_of_both_identifiers_looks_the_bed_up_again():
    refuse = {"on": True}
    seen = []

    def h(req):
        seen.append(req.url.path)
        if req.url.path == "/v1/devices":
            return httpx.Response(200, json=DEVICES)
        if req.url.path == "/v1/devices/3f6c-dev" and not refuse["on"]:
            return httpx.Response(200, json=STATE)
        if req.url.path == "/v1/devices/3f6c-dev":
            refuse["on"] = False                               # once only
            return httpx.Response(403, json={"error": {"code": "forbidden"}})
        return httpx.Response(400, json={"error": {"code": "invalid"}})

    d = make(h)

    async def polls():
        for _ in range(4):
            await d.poll_once()
    run(polls())
    assert d._device_id == "3f6c-dev" and d.latest() is not None and d._state == "connected"


# ---------- water ----------
def test_water_is_only_reported_when_orion_says_something():
    d = make(official([]))
    assert d._parse(STATE).hub is None and d._parse(dict(STATE, water_fill="unknown")).hub is None
    assert d._parse(dict(STATE, water_fill=None)).hub is None
    h = d._parse(dict(STATE, water_fill="low")).hub
    assert h.water_ok is False and hub.status_line(h) == "Check the water"
    assert Cap.WATER_STATUS in oc.OrionCloud.capabilities and Cap.HUB_HEALTH in oc.OrionCloud.capabilities
    assert Cap.WATER_STATUS in oc.OrionCloud.untried


async def test_low_water_on_the_pretend_orion_reaches_the_app(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    await w.phone.set_up("key", feel="hot")
    await w.run(2)
    assert w.phone.c.hub_summary() is None
    w.sim.low_water = True
    await w.run(3)
    assert w.phone.c.hub_summary()["line"] == "Check the water"
    title, advice = __import__("embertide.notify", fromlist=["Notifier"]).Notifier._water_words(type("N", (), {"c": w.phone.c})())
    assert "Add water" not in advice and "maker's app" in advice


# ---------- degrees ----------
async def test_the_phones_degrees_are_used_when_orion_has_none(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    await w.phone.sign_in("key")
    assert (await S.look(w.phone.bed))["units"] is None
    await S.start(w.phone.c, w.phone.k, w.phone.bed, feel="hot", degrees="C")
    assert w.phone.me.settings.units == "C"


# ---------- the pretend Orion keeps to the docs ----------
async def _call(w, key, method, path, **kw):
    r = await w.orion.handle_async_request(httpx.Request(method, "https://api.orionsleep.com" + path,
                                                         headers={"Authorization": f"Bearer {key}"}, **kw))
    return r.status_code, r.json()


async def test_the_pretend_orion_answers_as_the_docs_say(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    w.orion.keys.update(a="user-a", b="user-b")
    s, out = await _call(w, "a", "GET", "/v1/devices/SERIAL")
    assert (s, out["error"]["code"]) == (400, "invalid")
    ev = {"device_id": "dev-practice", "at": f"{D}T23:00:00-05:00", "zones": [{"id": "zone_a", "temp": 18}]}
    s, out = await _call(w, "a", "POST", "/v1/timeline-events", json=ev)
    assert s == 200 and out["zones"] == [{"id": "zone_a"}]
    s, out = await _call(w, "a", "GET", "/v1/timeline-events", params={"device_id": "dev-practice"})
    assert out["events"][0]["zones"] == [{"id": "zone_a"}]
    s, _ = await _call(w, "b", "POST", "/v1/timeline-events", json={**ev, "at": f"{D}T23:02:00-05:00"})
    assert s == 200                                             # the 5 minutes are between your own events
    s, _ = await _call(w, "a", "POST", "/v1/timeline-events", json={**ev, "at": f"{D}T23:03:00-05:00"})
    assert s == 400
    w.orion.bed_online = False
    w.sim.z["left"].on, w.sim.z["left"].setpoint = False, 30.0
    s, out = await _call(w, "a", "PUT", "/v1/devices/dev-practice/zones/zone_a", json={"temp": 20, "on": True})
    assert s == 200 and out["success"] and out["zones"][0] == {"id": "zone_a", "temp": 20, "on": True}
    assert w.sim.z["left"].on is False                          # not there yet
    w.orion.bed_online = True
    w.orion.run()
    assert (w.sim.z["left"].on, w.sim.z["left"].setpoint) == (True, 20.0)


def test_a_night_still_going_is_read_from_orion_again_after_a_time_out_of_bed(tmp_path, monkeypatch):
    """At 03:00 Orion has closed the first session. The night isn't over, so the stages are asked for again later
    (a second session follows once the person is back in bed); after the night's end they are asked for once more only."""
    from datetime import datetime
    from zoneinfo import ZoneInfo

    from fastapi.testclient import TestClient

    from embertide import studio_api
    from embertide.app import create_app
    from embertide.config import Config
    from embertide.drivers.orion_cloud import Stages
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, False
    mono = [1000.0]
    monkeypatch.setattr(studio_api.time, "monotonic", lambda: mono[0])
    monkeypatch.setattr("embertide.bed_sleep.FIRST_S", 1e9)   # opening the night is what's tested here (the read by itself: test_bed_sleep_auto)
    start = datetime(2026, 11, 5, 23, 0, tzinfo=ZoneInfo("America/New_York")).timestamp()
    asked = []

    async def fetch(day, zone, win):
        asked.append(day)
        out = Stages([{"start": start, "end": start + 3600, "stage": "light"}])       # one finished session
        return out
    with TestClient(create_app(cfg)) as c:
        drv = c.app.state.et_state.controller.driver
        monkeypatch.setattr(drv, "id", "orion-cloud", raising=False)
        monkeypatch.setattr(drv, "fetch_stages", fetch, raising=False)
        clock = c.app.state.et_state.controller.clock
        clock.jump_to(start + 4 * 3600)                     # 03:00
        for _ in range(3):
            assert c.get("/api/people/p1/stages?date=2026-11-05").status_code == 200
            mono[0] += 16 * 60
        assert len(asked) == 3                              # the night is still going: never "done"
        clock.jump_to(start + 14 * 3600)                    # 13:00: over
        for _ in range(3):
            c.get("/api/people/p1/stages?date=2026-11-05")
            mono[0] += 16 * 60
        assert len(asked) == 4                              # over: read once more, then left alone
