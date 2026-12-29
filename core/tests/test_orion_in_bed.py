"""What Orion itself says about being in bed (the app's own call), read for the night trace only."""

import asyncio

import httpx

from test_orion_cloud import DEVICES, STATE, make


def _in_bed(status, body):
    asked = []

    def handler(req):
        if req.url.path == "/v1/devices":
            return httpx.Response(200, json=DEVICES)
        if req.url.path == "/v1/sleep-session":
            asked.append((req.method, req.url.host))
            return httpx.Response(status, json=body)
        return httpx.Response(200, json=STATE)
    d = make(handler)
    asyncio.run(d.poll_once())
    return d, asked


def test_what_orion_itself_says_about_being_in_bed():
    """For the night trace only: the app's own call, read without touching the bed's commands."""
    d, asked = _in_bed(200, {"success": True, "response": {"is_in_bed": True, "zone_id": "zone_b", "current_phase": "phase_2",
                                                         "session_id": "s9", "phases": {}}})
    said = asyncio.run(d.maker_in_bed())
    assert asked == [("GET", "api1.orionbed.com")]
    assert said == d.in_bed_said and said["in_bed"] is True and said["side"] == "right" and said["phase"] == "phase_2"
    assert "session_id" not in said                                           # no ids in a trace
    d, _ = _in_bed(200, {"is_in_bed": False})                                 # not wrapped, nobody in bed
    assert asyncio.run(d.maker_in_bed())["in_bed"] is False and d.in_bed_said["side"] is None


def test_a_host_that_does_not_take_the_key_is_left_alone_and_the_bed_is_not_slowed():
    d, asked = _in_bed(403, {})
    assert asyncio.run(d.maker_in_bed()) is None and asyncio.run(d.maker_in_bed()) is None
    assert len(asked) == 1 and d.in_bed_said is None
    d, asked = _in_bed(429, {})
    assert asyncio.run(d.maker_in_bed()) is None
    assert d._cool_until <= d._mono()                                         # commands to the bed go on as before
    d, _ = _in_bed(200, {"response": {"is_in_bed": "yes"}})                   # an answer of another shape says nothing
    assert asyncio.run(d.maker_in_bed()) is None
