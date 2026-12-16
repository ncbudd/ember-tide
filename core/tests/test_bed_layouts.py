"""Bed layouts: one person with the whole bed (usual = whole), split for a night, and the default of a side each."""

import pytest
from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.config import Config
from embertide.models import BedLayout, Household, load_household
from test_autopilot_suite import H, make
from test_scenarios import Night, ts


def whole(n, sleeper="p1", **kw):
    n.c.layout_set("app", usual="whole", sleeper=sleeper, **kw)


def tel(n, person):
    """(zone, person) of every telemetry row written for `person`."""
    with n.store._lock:
        return {tuple(r) for r in n.store._db.execute("SELECT zone, person FROM telemetry WHERE person=?", (person,))}


async def test_default_sides_unchanged(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:40")
    assert n.c.household.layout.usual == "sides" and n.c.snapshot()["layout_zones"] == {"left": "p1", "right": "p2"}
    n.present("left", True)
    n.present("right", True)
    await n.until("2026-11-05T23:30")
    assert n.e(n.p1).s.started and n.e(n.p2).s.started
    assert n.e(n.p1).s.state != "whole_bed" and n.side("left").on and n.side("right").on


async def test_whole_both_zones_follow_the_sleeper(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:40")
    whole(n)
    n.present("left", True)
    await n.until("2026-11-05T23:30")
    assert n.e(n.p1).s.started and n.e(n.p2).s.state == "whole_bed" and not n.e(n.p2).s.started
    assert n.side("left").on and n.side("right").on
    assert n.side("right").setpoint == pytest.approx(n.side("left").setpoint, abs=0.1)
    snap = n.c.snapshot()
    assert snap["layout_zones"] == {"left": "p1", "right": "p1"}
    assert snap["people"][1]["night"]["state"] == "whole_bed" and snap["people"][1]["schedule"] is None


async def test_whole_getting_in_on_the_other_side_counts(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:40")
    whole(n)
    n.present("right", True)
    await n.until("2026-11-05T23:30")
    assert n.e(n.p1).s.started and not n.e(n.p2).s.started
    assert n.side("left").on and n.side("right").on
    assert n.side("left").setpoint == pytest.approx(n.side("right").setpoint, abs=0.1)


async def test_whole_hot_flash_cools_both(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    whole(n)
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    before = n.side("right").setpoint
    f = n.e(n.p1).flash("hot", n.clock.now_ts())
    await n.step(3)
    assert n.side("left").setpoint == pytest.approx(f.target_c, abs=0.1)
    assert n.side("right").setpoint == pytest.approx(f.target_c, abs=0.1) and n.side("right").setpoint < before


async def test_whole_telemetry_for_the_sleeper_only(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    whole(n)
    n.present("right", True)
    await n.until("2026-11-06T00:30")
    with n.store._lock:
        rows = n.store._db.execute("SELECT ts, zone FROM telemetry WHERE person='p1' ORDER BY ts").fetchall()
    assert len({r[0] for r in rows}) == len(rows), "one row per tick, not one per side"
    assert rows[-1][1] == "right"                              # the row comes from the side they are on
    assert tel(n, "p2") == set()                               # nothing for the other person


async def test_split_off_keeps_the_other_side_off_but_recorded(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    whole(n, other="off")
    n.c.layout_live("split", "app")
    n.present("left", True)
    n.present("right", True)
    await n.until("2026-11-06T00:30")
    assert n.e(n.p1).s.started and n.e(n.p2).s.started        # both nights still run and are recorded
    assert n.side("left").on and not n.side("right").on
    assert tel(n, "p2") == {("right", "p2")}
    assert n.events("layout_live")


async def test_split_own_temp_runs_guest_and_whole_stops_it(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    whole(n, other="own_temp", split_temp_c=23.0)
    n.c.layout_live("split", "app")
    assert "right" in n.c.household.guest and n.c.household.layout.split_since is not None
    n.present("right", True)
    await n.step(4)
    assert n.side("right").on and n.side("right").setpoint == pytest.approx(23.0, abs=0.1)
    n.c.layout_live("whole", "app")
    assert n.c.household.guest == {} and n.c.household.layout.live == "whole" and n.c.household.layout.split_since is None


async def test_back_to_whole_in_the_morning(tmp_path):
    n = Night(tmp_path, "2026-11-06T06:00", echo=False)
    whole(n, back_after_min=40)
    n.c.layout_live("split", "app")
    n.present("right", True)
    await n.until("2026-11-06T07:00")
    n.present("right", False)
    await n.until("2026-11-06T07:30")
    assert n.c.household.layout.live == "split", "only 30 min empty"
    await n.until("2026-11-06T07:50")
    assert n.c.household.layout.live == "whole"
    ev = n.events("layout_live")
    assert ev[0]["live"] == "whole" and ev[0]["source"] == "system"


async def test_not_back_to_whole_if_the_side_was_never_used_or_setting_off(tmp_path):
    n = Night(tmp_path, "2026-11-06T06:00", echo=False)
    whole(n, back_to_whole=True)
    n.c.layout_live("split", "app")
    n.present("right", False)
    await n.until("2026-11-06T09:00")
    assert n.c.household.layout.live == "split"


async def test_leak_hold_forces_both_off(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:40")
    whole(n)
    n.present("left", True)
    await n.until("2026-11-05T22:40")
    assert n.side("left").on and n.side("right").on
    n.c.leak_hold = {"since": n.clock.now_ts(), "sources": ["x"]}
    await n.step(3)
    assert not n.side("left").on and not n.side("right").on


async def test_missing_sleeper_behaves_as_sides(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:40")
    n.c.household.layout = BedLayout(usual="whole", sleeper="nobody")
    n.present("left", True)
    n.present("right", True)
    await n.until("2026-11-05T23:30")
    assert n.e(n.p1).s.started and n.e(n.p2).s.started and n.e(n.p2).s.state != "whole_bed"


async def test_guest_on_a_side_wins_over_whole(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:40")
    whole(n)
    n.c.guest_start(["right"], 24.0, None, None)
    n.present("left", True)
    await n.until("2026-11-05T23:30")
    assert n.e(n.p2).s.state == "guest" and n.side("right").setpoint == pytest.approx(24.0, abs=0.1)
    assert n.e(n.p1).s.started


def test_old_household_without_layout_loads():
    hh = Household.model_validate({"people": []})
    assert hh.layout.usual == "sides"
    d = Household(people=[]).model_dump()
    d.pop("layout")
    assert load_household(d).layout == BedLayout()


def test_api_layout_flow_and_validation(tmp_path):
    with make(tmp_path) as c:
        assert c.get("/api/layout").json()["usual"] == "sides"
        assert c.post("/api/layout/live", headers=H, json={"live": "split"}).status_code == 409
        assert c.put("/api/layout", headers=H, json={"usual": "whole"}).status_code == 409
        assert c.put("/api/layout", headers=H, json={"usual": "whole", "sleeper": "nobody"}).status_code == 409
        assert c.put("/api/layout", headers=H, json={"split_temp_c": 99}).status_code == 422
        assert c.put("/api/layout", headers=H, json={"back_after_min": 10}).status_code == 422
        r = c.put("/api/layout", headers=H, json={"usual": "whole", "sleeper": "p2", "other": "own_temp", "split_temp_c": 22})
        assert r.status_code == 200 and r.json()["layout"]["sleeper"] == "p2" and r.json()["layout_zones"] == {"left": "p2", "right": "p2"}
        r = c.post("/api/layout/live", headers=H, json={"live": "split"})
        assert r.status_code == 200 and r.json()["layout"]["live"] == "split" and "left" in r.json()["guest"]
        assert c.put("/api/layout", headers=H, json={"usual": "sides"}).json()["guest"] == {}
        assert c.get("/api/layout").json()["live"] == "whole"


def test_api_layout_permissions(tmp_path):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", True
    with TestClient(create_app(cfg)) as c:
        a = c.app.state.notifier.c
        from embertide.auth import Auth
        au = Auth(a.store, enabled=True)
        au.create_user("owner1", "a long password 1", "owner", "p1")
        au.create_user("sleeper2", "a long password 2", "sleeper", "p2")
        au.create_user("viewer3", "a long password 3", "viewer", None)

        def login(u, pw):
            c.cookies.clear()
            assert c.post("/api/auth/login", headers=H, json={"username": u, "password": pw}).status_code == 200
        login("sleeper2", "a long password 2")
        assert c.put("/api/layout", headers=H, json={"usual": "whole", "sleeper": "p1"}).status_code == 403
        assert c.get("/api/layout").status_code == 200
        login("owner1", "a long password 1")
        assert c.put("/api/layout", headers=H, json={"usual": "whole", "sleeper": "p1"}).status_code == 200
        login("sleeper2", "a long password 2")
        assert c.post("/api/layout/live", headers=H, json={"live": "split"}).status_code == 200
        login("viewer3", "a long password 3")
        assert c.post("/api/layout/live", headers=H, json={"live": "whole"}).status_code == 403
