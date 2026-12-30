"""A suggestion that was applied is not offered again.

Found in the review before 1.0: "You made Deep 2 °F cooler last night: add it to your rhythm?" was offered again right
after it was applied, one step further (72 → 70 was applied, then 70 → 68 was offered), because the change is worked
out from last night's presses against the rhythm as it is now. A second tap would have cooled the bed twice."""

from __future__ import annotations

from datetime import datetime
from zoneinfo import ZoneInfo

import pytest
from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.config import Config

H = {"X-Embertide": "1"}
TZ = "America/New_York"


def make(tmp_path):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.auth = tmp_path, TZ, "sim", tmp_path / "noweb", False
    return TestClient(create_app(cfg))


def at(s: str) -> float:
    return datetime.fromisoformat(s).replace(tzinfo=ZoneInfo(TZ)).timestamp()


def deep(c) -> float:
    return next(p for p in c.get("/api/people/p1/rhythms", headers=H).json()[0]["phases"] if p["id"] == "deep")["temp_c"]


def morning_after_two_presses(c):
    """The morning of 6 November, after two presses on "cooler" in Deep the night before; the calibration week is over."""
    ctl = c.app.state.et_state.controller
    s = c.get("/api/household", headers=H).json()["people"][0]["settings"]
    assert c.put("/api/people/p1/settings", json={**s, "autopilot": {**s["autopilot"], "learn_skip": True}}, headers=H).status_code == 200
    ctl.store.event(at("2026-11-06T00:30"), "adjust", "p1", "ha", delta_c=-0.56, until="next_phase", phase="deep", total_delta_c=-0.56)
    ctl.store.event(at("2026-11-06T00:31"), "adjust", "p1", "ha", delta_c=-0.56, until="next_phase", phase="deep", total_delta_c=-1.12)
    assert c.post("/api/sim", json={"jump_to": "2026-11-06T09:00"}, headers=H).status_code == 200


def offered(c) -> list[dict]:
    return c.get("/api/people/p1/autopilot/suggestions?all=true", headers=H).json()["items"]


def test_an_applied_change_of_your_own_is_not_offered_again(tmp_path):
    with make(tmp_path) as c:
        morning_after_two_presses(c)
        was = deep(c)
        first = offered(c)
        assert [x["kind"] for x in first] == ["manual"]
        s = first[0]
        assert s["proposal"]["from"] == was and s["proposal"]["to"] == pytest.approx(was - 1.12, abs=0.01)
        assert [x["id"] for x in c.get("/api/people/p1/review", headers=H).json()["suggestions"]] == [s["id"]]

        r = c.post("/api/people/p1/insights/apply", json={"proposal": s["proposal"], "insight_id": s["id"], "source": "suggestion"}, headers=H)
        assert r.status_code == 200
        assert deep(c) == pytest.approx(was - 1.12, abs=0.01)

        assert offered(c) == []                                   # not once more, one step further
        assert c.get("/api/people/p1/autopilot/suggestions", headers=H).json()["items"] == []
        page = c.get("/api/people/p1/review", headers=H).json()
        assert page["suggestions"] == [] and [a["id"] for a in page["applied"]] == [s["id"]]
        assert not [x for x in c.get("/api/people/p1/morning", headers=H).json()["cards"] if x["kind"] == "sugg"]
        assert deep(c) == pytest.approx(was - 1.12, abs=0.01)     # and nothing moved the rhythm a second time


def test_undoing_it_offers_the_same_change_again(tmp_path):
    with make(tmp_path) as c:
        morning_after_two_presses(c)
        was = deep(c)
        s = offered(c)[0]
        assert c.post("/api/people/p1/insights/apply", json={"proposal": s["proposal"], "insight_id": s["id"], "source": "suggestion"}, headers=H).status_code == 200
        assert c.post("/api/people/p1/insights/undo", json={"insight_id": s["id"]}, headers=H).status_code == 200
        assert deep(c) == was
        again = offered(c)
        assert [x["id"] for x in again] == [s["id"]] and again[0]["proposal"] == s["proposal"]


def test_an_applied_pattern_waits_for_new_nights(tmp_path):
    with make(tmp_path) as c:
        ctl = c.app.state.et_state.controller
        s = c.get("/api/household", headers=H).json()["people"][0]["settings"]
        assert c.put("/api/people/p1/settings", json={**s, "autopilot": {**s["autopilot"], "learn_skip": True}}, headers=H).status_code == 200
        for day in ("03", "04", "05"):                            # "too hot" in Deep, three nights running
            ctl.store.event(at(f"2026-11-{day}T00:30"), "feel", "p1", "app", feel="too_hot", phase="deep")
        assert c.post("/api/sim", json={"jump_to": "2026-11-05T09:00"}, headers=H).status_code == 200
        was = deep(c)
        first = offered(c)
        assert [x["kind"] for x in first] == ["pattern"] and first[0]["proposal"]["to"] < was
        s1 = first[0]
        assert c.post("/api/people/p1/insights/apply", json={"proposal": s1["proposal"], "insight_id": s1["id"], "source": "suggestion"}, headers=H).status_code == 200
        assert offered(c) == []                                   # the same three nights don't ask for a second step
        assert c.get("/api/people/p1/autopilot/suggestions", headers=H).json()["items"] == []

        ctl.store.event(at("2026-11-06T00:30"), "feel", "p1", "app", feel="too_hot", phase="deep")      # still too hot
        assert c.post("/api/sim", json={"jump_to": "2026-11-06T09:00"}, headers=H).status_code == 200      # same rhythm
        later = offered(c)
        assert [x["kind"] for x in later] == ["pattern"] and later[0]["id"] != s1["id"]
        assert later[0]["proposal"]["from"] == pytest.approx(s1["proposal"]["to"]) and later[0]["proposal"]["to"] < s1["proposal"]["to"]
