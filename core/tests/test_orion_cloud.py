"""The Orion cloud driver against the official API's documented answers (docs.orionsleep.com/api), and the fallback for
keys from the older API."""

import asyncio
import json

import httpx
import pytest

from embertide.drivers import orion_cloud as oc
from embertide.drivers.base import CommandError

DEVICES = {"devices": [{"id": "3f6c-dev", "serial_number": "SN0012345", "name": "Bedroom",
                        "zones": [{"id": "zone_a", "user": {"id": "u1"}}, {"id": "zone_b", "user": {"id": "u2"}}],
                        "temperature_range": {"min": 12, "max": 44}, "permissions": {"role": "owner"}}],
           "shared_with": []}
STATE = {"serial_number": "SN0012345", "zones": [{"id": "zone_a", "temp": 19, "on": True}, {"id": "zone_b", "temp": 24, "on": False}],
         "led_brightness": 40, "quiet_mode": False,
         "status": {"online": True, "zones": [{"id": "zone_a", "temp": 26.8}, {"id": "zone_b", "temp": 28.1}]}}


# the layout a real account returns (2026-12-05): sides in data[day].sessions, stages in metrics.sleep_duration.sessions,
# one code every 30 s: 0 awake, 1 light, 2 deep, 3 REM, null no reading. A night that starts in the evening is filed under
# the next calendar day: these are the night of 2 December (docs.orionsleep.com/api/reference/get-insights).
INSIGHTS = {"granularities": {"day": {"data": {"2026-12-03": {
    "sessions": [{"session_id": "s1", "zone_id": "zone_a"}, {"session_id": "s2", "zone_id": "zone_b"}, {"session_id": "s3"}],
    "metrics": {"sleep_duration": {"sessions": [
        {"session_id": "s1", "start_time": "2026-12-03T04:00:00.000Z", "hypnogram": [0, 1, 1, 2, 2, 2, None, 3, 3]},
        {"session_id": "s1", "start_time": "2026-12-03T04:00:00.000Z", "hypnogram": [0, 1, 1, 2, 2, 2, None, 3, 3]},
        {"session_id": "s2", "start_time": "2026-12-03T05:00:00.000Z", "hypnogram": [1, 1]},
        {"session_id": "s3", "start_time": "2026-12-03T06:00:00.000Z", "hypnogram": [1]}]},
        "heart_rate": {"sessions": [{"session_id": "s1", "values": [60, 61]}]}}}}}}}


def make(handler, key="os_test"):
    d = oc.OrionCloud(key, poll_s=10)
    asyncio.run(d._http.aclose())
    d._http = httpx.AsyncClient(transport=httpx.MockTransport(handler), headers=d._http.headers)
    return d


def run(coro):
    return asyncio.run(coro)


def official(seen):
    def h(req: httpx.Request):
        seen.append((req.method, str(req.url), json.loads(req.content) if req.content else None))
        assert req.url.host == "api.orionsleep.com"
        assert req.headers["Authorization"] == "Bearer os_test"
        p = req.url.path
        if p == "/v1/devices":
            return httpx.Response(200, json=DEVICES)
        if p == "/v1/devices/3f6c-dev" and req.method == "GET":
            return httpx.Response(200, json=STATE)
        if p == "/v1/devices/3f6c-dev/zones/zone_b" and req.method == "PUT":
            b = json.loads(req.content)
            return httpx.Response(200, json={"success": True, "zones": [{"id": "zone_a", "temp": 19, "on": True},
                                                                         {"id": "zone_b", "temp": b.get("temp", 24), "on": b["on"]}]})
        if p == "/v1/devices/3f6c-dev/settings" and req.method == "PATCH":
            b = json.loads(req.content)
            return httpx.Response(200, json={"success": True, "led_brightness": b.get("led_brightness"), "quiet_mode": b.get("quiet_mode")})
        if p == "/v1/insights":
            return httpx.Response(200, json=INSIGHTS)
        return httpx.Response(404, json={"error": {"code": "not_found"}})
    return h


async def connect(d):
    await d._find_device()
    d._frame = d._parse(await d._req("GET", d._state_path()))


def test_reads_the_bed_from_the_official_api():
    seen = []
    d = make(official(seen))
    run(connect(d))
    assert not d.legacy and d._device_id == "3f6c-dev" and d._other_id == "SN0012345"
    f = d.latest()
    assert f.zones["left"].on is True and f.zones["left"].setpoint_c == 19 and f.zones["left"].measured_c == 26.8
    assert f.zones["right"].on is False and f.zones["right"].measured_c == 28.1
    assert f.brightness == 40 and f.quiet_mode is False and f.online is True
    assert seen[1][1] == "https://api.orionsleep.com/v1/devices/3f6c-dev"


def test_set_zone_uses_the_zone_route_and_the_beds_own_range():
    seen = []
    d = make(official(seen))
    run(connect(d))
    run(d.set_zone("right", on=True, temp_c=50))
    m, url, body = seen[-1]
    assert (m, url) == ("PUT", "https://api.orionsleep.com/v1/devices/3f6c-dev/zones/zone_b")
    assert body == {"on": True, "temp": 44.0}                       # clamped to temperature_range.max
    r = d.latest().zones["right"]
    # the bed took 44 for the 50 asked: shown as 50 while it holds 44, so the controller doesn't resend every tick
    assert r.on is True and r.setpoint_c == 50 and r.measured_c == 28.1     # measured kept from the last reading
    assert d.latest().zones["left"].setpoint_c == 19                        # the other side untouched
    held = dict(STATE, zones=[STATE["zones"][0], {"id": "zone_b", "temp": 44, "on": True}])
    assert d._parse(held).zones["right"].setpoint_c == 50
    moved = dict(STATE, zones=[STATE["zones"][0], {"id": "zone_b", "temp": 30, "on": True}])
    assert d._parse(moved).zones["right"].setpoint_c == 30                  # changed in Orion's app: shown as it is
    run(d.set_zone("right", on=False, temp_c=20))
    assert seen[-1][2] == {"on": False}


def test_light_and_quiet_mode_go_to_settings():
    seen = []
    d = make(official(seen))
    run(connect(d))
    run(d.set_light(brightness=150))
    assert seen[-1][0] == "PATCH" and seen[-1][2] == {"led_brightness": 100}
    assert d.latest().brightness == 100 and d.latest().quiet_mode is False   # a null in the answer changes nothing
    run(d.set_quiet_fan(True))
    assert seen[-1][2] == {"quiet_mode": True}
    run(d.set_light(brightness=-5))
    assert seen[-1][2] == {"led_brightness": 0}
    with pytest.raises(CommandError):
        run(d.set_light(rgb=(1, 2, 3)))


def test_stages_come_from_insights_for_that_side():
    seen = []
    d = make(official(seen))
    run(connect(d))
    segs = run(d.fetch_stages("2026-12-02", "left"))
    assert [(s["stage"], s["end"] - s["start"]) for s in segs] == [("awake", 30), ("light", 60), ("deep", 90), ("rem", 60)]
    from datetime import datetime
    assert segs[0]["start"] == datetime.fromisoformat("2026-12-03T04:00:00+00:00").timestamp()
    assert segs[3]["start"] - segs[2]["end"] == 30                   # the null epoch is a gap
    assert [s["stage"] for s in run(d.fetch_stages("2026-12-02", "right"))] == ["light"]
    q = httpx.URL(seen[-1][1]).params
    assert q["granularity"] == "day" and q["anchor"] == "2026-12-03" and q["include_all_sessions"] == "true"
    assert len(run(d.fetch_stages("2026-12-02"))) == 6                # every side: s1 once (4), s2 and s3
    assert run(d.fetch_stages("2026-12-03", "left")) == []


def test_rate_limit_holds_every_request_until_the_time_is_up(monkeypatch):
    sent = []
    now = [1000.0]
    monkeypatch.setattr(oc.time, "monotonic", lambda: now[0])
    d = make(lambda req: sent.append(1) or httpx.Response(429, headers={"Retry-After": "42"}, json={"error": {"code": "rate_limited"}}))
    with pytest.raises(oc._RateLimited) as e:
        run(d._req("GET", "/v1/devices"))
    assert e.value.after == 42 and len(sent) == 1
    d._device_id = "x"
    with pytest.raises(CommandError, match="42"):
        run(d.set_zone("left", on=True, temp_c=20))
    with pytest.raises(CommandError):
        run(d.set_quiet_fan(True))
    assert len(sent) == 1                                   # nothing went out while waiting
    now[0] += 43
    with pytest.raises(oc._RateLimited):
        run(d._req("GET", "/v1/devices"))
    assert len(sent) == 2


def test_retry_after_values():
    assert oc._retry_after(None) == 60 and oc._retry_after("nan") == 60 and oc._retry_after("junk") == 60
    assert oc._retry_after("0") == 1 and oc._retry_after("9999") == 300 and oc._retry_after("5") == 5
    from email.utils import formatdate
    assert 100 < oc._retry_after(formatdate(oc.time.time() + 120, usegmt=True)) <= 120


def test_failed_commands_are_plain_errors():
    d = make(lambda req: httpx.Response(502))
    d._device_id = "x"
    with pytest.raises(CommandError, match="502"):
        run(d.set_zone("left", on=True, temp_c=20))
    with pytest.raises(CommandError, match="502"):
        run(d.set_light(brightness=10))


def test_a_serial_that_is_not_on_the_account_is_an_error():
    d = make(official([]))
    d.serial = "SN-OTHER"
    with pytest.raises(CommandError, match="SN-OTHER"):
        run(d._find_device())
    assert d._device_id is None


def test_a_session_with_no_side_is_not_given_to_anyone():
    d = make(official([]))
    run(d._find_device())
    left = run(d.fetch_stages("2026-12-02", "left"))
    right = run(d.fetch_stages("2026-12-02", "right"))
    from datetime import datetime
    six = datetime.fromisoformat("2026-12-03T06:00:00+00:00").timestamp()
    assert left and right and all(g["start"] < six for g in left + right)   # nothing from s3 (06:00, no side)


def _poll_until_connected(d):
    d.poll_s = 0
    async def polls():
        t = asyncio.create_task(d._run())
        for _ in range(50):
            await asyncio.sleep(0.01)
            if d.latest():
                break
        t.cancel()
    run(polls())


def test_a_serial_refused_with_400_is_not_retried_forever():
    # what Orion answers now to a serial number in the path (docs.orionsleep.com/api/errors)
    seen = []

    def h(req):
        seen.append(req.url.path)
        if req.url.path == "/v1/devices":
            return httpx.Response(200, json=DEVICES)
        if req.url.path == "/v1/devices/3f6c-dev":
            return httpx.Response(200, json=STATE)
        return httpx.Response(400, json={"error": {"code": "invalid", "message": "SN0012345 is not a device id."}})

    d = make(h)
    _poll_until_connected(d)
    assert seen[1] == "/v1/devices/3f6c-dev" and "/v1/devices/SN0012345" not in seen
    assert d.latest() is not None and d._state == "connected"


def test_the_serial_is_tried_if_the_id_is_refused():
    # a real account answered 403 to the id and took the serial during the API's first days (2026-12-05)
    seen = []

    def h(req):
        seen.append(req.url.path)
        if req.url.path == "/v1/devices":
            return httpx.Response(200, json=DEVICES)
        if req.url.path == "/v1/devices/SN0012345":
            return httpx.Response(200, json=STATE)
        return httpx.Response(403, json={"error": {"code": "forbidden"}})

    d = make(h)
    _poll_until_connected(d)
    assert seen[1] == "/v1/devices/3f6c-dev" and seen[-1] == "/v1/devices/SN0012345" and d.latest() is not None


def test_the_status_says_what_orion_said():
    def h(req):
        if req.url.path == "/v1/devices":
            return httpx.Response(200, json=DEVICES)
        return httpx.Response(400, json={"error": {"code": "invalid", "message": "Invalid  input.\n"}})

    d = make(h)
    d.poll_s = 0
    async def polls():
        t = asyncio.create_task(d._run())
        await asyncio.sleep(0.1)
        t.cancel()
    run(polls())
    assert d._state == "error (HTTP 400: Invalid input.)" and d.latest() is None


def test_sensor_readings_in_the_real_layout():
    d = make(official([]))
    live = dict(STATE, status={**STATE["status"], "firmware": {"cb": "2.6.2", "ib": "2.6.1"}, "sensors": {
        "sensor1": {"heart_rate": 58, "breath_rate": 14, "status": 0, "status_text": "in_bed", "timestamp": 1793998884,
                    "uptime": 100, "is_working": True},
        "sensor2": {"heart_rate": None, "breath_rate": None, "status": 5, "timestamp": 1674282898, "uptime": 9,
                    "is_working": False}}})
    f = d._parse(live)
    left, right = f.zones["left"].sensor, f.zones["right"].sensor
    assert (left.status, left.hr, left.br, left.clock) == (0, 58, 14, (1793998884, 100))   # Orion's own clock
    assert right.status is None and right.clock is None                                    # not working: no reading
    assert f.firmware == "2.6.2"
    assert d._parse(dict(live, status={**live["status"], "online": False})).online is False


def test_an_older_key_falls_back_to_the_older_api_and_says_so():
    seen = []

    def h(req: httpx.Request):
        seen.append((req.method, str(req.url)))
        if req.url.host == "api.orionsleep.com":
            return httpx.Response(401, json={"error": {"code": "unauthorized"}})
        if req.url.path == "/v1/devices":
            return httpx.Response(200, json={"response": {"devices": [{"serial_number": "SN9"}]}})
        if req.url.path == "/v1/devices/SN9/live":
            return httpx.Response(200, json={"response": STATE})
        return httpx.Response(404)

    d = make(h, key=" legacy-key ")
    run(connect(d))
    assert d.legacy and d._device_id == "SN9" and d._other_id is None
    assert seen[-1] == ("GET", "https://api1.orionbed.com/v1/devices/SN9/live")
    assert d.latest().zones["left"].setpoint_c == 19
    with pytest.raises(CommandError, match="new key"):
        run(d.set_quiet_fan(True))


def test_a_new_key_that_is_refused_does_not_try_the_older_api():
    seen = []

    def h(req):
        seen.append(req.url.host)
        return httpx.Response(401, json={"error": {"code": "unauthorized"}})

    d = make(h)
    with pytest.raises(httpx.HTTPStatusError):
        run(d._find_device())
    assert seen == ["api.orionsleep.com"] and not d.legacy


def test_a_bad_key_keeps_asking_the_official_api():
    d = make(lambda req: httpx.Response(401), key="wrong")
    with pytest.raises(httpx.HTTPStatusError):
        run(d._find_device())
    assert not d.legacy


def _ending(answers):
    """A bed whose two hosts answer the end-of-session call with these status codes; returns (driver, calls)."""
    calls = []

    def handler(req):
        if req.url.path == "/v1/devices":
            return httpx.Response(200, json=DEVICES)
        if req.url.path == "/v1/sleep-sessions/end":
            calls.append((req.method, req.url.host, req.headers.get("authorization"), req.content))
            return httpx.Response(answers[req.url.host], json={})
        return httpx.Response(200, json=STATE)
    d = make(handler)
    asyncio.run(d.poll_once())
    return d, calls


def test_ending_the_sleep_session_is_the_apps_own_call():
    d, calls = _ending({"api1.orionbed.com": 200})
    assert asyncio.run(d.end_sleep_session()) is True
    assert calls == [("POST", "api1.orionbed.com", "Bearer os_test", b"")]     # no body: it ends the account's open session


def test_ending_falls_back_to_the_current_host_and_says_when_neither_takes_it():
    d, calls = _ending({"api1.orionbed.com": 401, "api.orionsleep.com": 200})
    assert asyncio.run(d.end_sleep_session()) is True and [c[1] for c in calls] == ["api1.orionbed.com", "api.orionsleep.com"]
    d, calls = _ending({"api1.orionbed.com": 403, "api.orionsleep.com": 404})
    assert asyncio.run(d.end_sleep_session()) is False and len(calls) == 2


def test_ending_reports_a_broken_cloud():
    d, _ = _ending({"api1.orionbed.com": 500})
    with pytest.raises(CommandError):
        asyncio.run(d.end_sleep_session())
