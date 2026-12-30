"""Turning a side off ends everything that keeps it on.

A side turned on by hand during the day, then a flash, then "Turn off" (the watch, the widget, the keyboard, a
notification button: they all clear the by-hand session): the session went, the flash did not, and the side kept
heating or cooling under a "Turned off" message until the flash ran out."""
import pytest
from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.config import Config


def client(tmp_path):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, False
    return TestClient(create_app(cfg))


def side(snap, pid="p1"):
    return next(p for p in snap["people"] if p["id"] == pid)


def now_view(c, pid="p1"):
    return side(c.get("/api/snapshot").json(), pid)


def by_hand(c, pid="p1", temp_c=20.0):
    """An afternoon, nobody in bed, the rhythm idle: the side is turned on by hand for an hour."""
    p = side(c.post(f"/api/people/{pid}/adjust", json={"temp_c": temp_c, "minutes": 60}).json(), pid)
    assert p["night"]["override"]["manual"] is True and p["night"]["target_c"] == temp_c
    return p


def assert_off(p):
    assert p["night"]["target_c"] is None, p["night"]
    assert not p["night"].get("flash"), p["night"]["flash"]
    assert not p["night"].get("override")


@pytest.fixture
def day(tmp_path):
    with client(tmp_path) as c:
        assert c.post("/api/sim", json={"jump_to": "2026-11-05T14:00", "presence": {"left": False, "right": False}}).status_code == 200
        assert now_view(c)["night"]["state"] == "day"
        yield c


@pytest.mark.parametrize("kind", ["cold", "hot"])
def test_turn_off_ends_a_running_flash(day, kind):
    by_hand(day)
    p = side(day.post("/api/people/p1/flash", json={"kind": kind}).json())
    assert p["night"]["flash"]["kind"] == kind and p["night"]["target_c"] == p["night"]["flash"]["target_c"]
    p = side(day.post("/api/people/p1/adjust/clear?source=watch").json())
    assert_off(p)
    assert_off(now_view(day))                      # and it stays off on the next look
    said = [(e["kind"], e.get("source")) for e in day.get("/api/events?limit=20").json()]
    assert ("flash_stopped", "watch") in said and ("adjust_cleared", "watch") in said, said


def test_turn_off_ends_a_flash_that_is_easing_back(day):
    by_hand(day)
    day.post("/api/people/p1/flash", json={"kind": "cold"})
    p = side(day.post("/api/people/p1/flash/stop").json())
    assert p["night"]["flash"], "stopped by hand: the flash eases back for a while"
    assert_off(side(day.post("/api/people/p1/adjust/clear").json()))


def test_turn_off_twice_stays_off(day):
    by_hand(day)
    day.post("/api/people/p1/flash", json={"kind": "cold"})
    assert_off(side(day.post("/api/people/p1/adjust/clear?source=widget").json()))
    r = day.post("/api/people/p1/adjust/clear?source=widget")
    assert r.status_code == 200
    assert_off(side(r.json()))


def test_turn_off_without_a_flash_still_turns_off(day):
    by_hand(day)
    assert_off(side(day.post("/api/people/p1/adjust/clear").json()))


def test_the_other_side_is_left_alone(day):
    by_hand(day, "p1")
    by_hand(day, "p2", 22.0)
    day.post("/api/people/p1/flash", json={"kind": "cold"})
    day.post("/api/people/p2/flash", json={"kind": "hot"})
    snap = day.post("/api/people/p1/adjust/clear?source=watch").json()
    assert_off(side(snap, "p1"))
    other = side(snap, "p2")["night"]
    assert other["flash"]["kind"] == "hot" and other["override"]["manual"] is True and other["target_c"] == other["flash"]["target_c"]


def test_tonight_still_starts_after_a_turn_off(day):
    by_hand(day)
    day.post("/api/people/p1/flash", json={"kind": "cold"})
    assert_off(side(day.post("/api/people/p1/adjust/clear").json()))
    day.post("/api/sim", json={"jump_to": "2026-11-05T22:40", "presence": {"left": True, "right": True}})
    n = now_view(day)["night"]
    assert n["state"] not in ("skipped", "paused", "day", "done"), n["state"]
    assert n["target_c"] is not None


def test_undoing_a_change_during_the_night_keeps_the_flash(tmp_path):
    """"Undo the change" in the middle of a night is not Off: the rhythm carries on, and so does a flash."""
    with client(tmp_path) as c:
        c.post("/api/sim", json={"jump_to": "2026-11-05T22:40", "presence": {"left": True, "right": True}})
        c.post("/api/people/p1/tonight", json={"action": "start_now"})
        p = side(c.post("/api/people/p1/adjust", json={"delta_c": -0.5}).json())
        assert p["night"]["override"] and not p["night"]["override"].get("manual")
        c.post("/api/people/p1/flash", json={"kind": "hot"})
        n = side(c.post("/api/people/p1/adjust/clear").json())["night"]
        assert not n.get("override")
        assert n["flash"]["kind"] == "hot" and n["target_c"] == n["flash"]["target_c"]


def test_the_bed_itself_goes_off(day):
    """Not only the target: the simulated pad stops being driven once the command reaches it."""
    import time
    by_hand(day)
    day.post("/api/people/p1/flash", json={"kind": "cold"})
    deadline = time.time() + 10
    while time.time() < deadline and not now_view(day)["bed"]["on"]:
        time.sleep(0.2)
    assert now_view(day)["bed"]["on"] is True
    day.post("/api/people/p1/adjust/clear?source=notification")
    deadline = time.time() + 15
    while time.time() < deadline and now_view(day)["bed"]["on"]:
        time.sleep(0.2)
    assert now_view(day)["bed"]["on"] is False
