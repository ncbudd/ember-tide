"""What Autopilot does on top of a person's own change, what counts as the person's own, and what a watch may teach."""

import pytest

from embertide.engine import autopilot as AP
from embertide.engine import compare as C
from embertide.engine.autopilot import Decision, evaluate
from embertide.engine.insights import insights
from embertide.engine.summary import _moments
from embertide.models import AutopilotPolicy
from test_autopilot_suite import tap, win
from test_cloud import TZ
from test_scenarios import Night, ts


# ───────── Autopilot on top of the person's change ─────────
async def _nudged(tmp_path, monkeypatch, **change):
    n = Night(tmp_path, "2026-11-05T22:20")
    p = n.p1
    p.settings.autopilot.mode, p.settings.autopilot.learn_skip = "act", True
    n.present("left", True)
    await n.until("2026-11-05T23:50")
    e, now = n.e(p), n.clock.now_ts()
    e.adjust(now, source="app", **change)
    before = e.tick(now, True)
    monkeypatch.setattr(AP, "evaluate", lambda w, pol, t, h, settled=None: Decision(
        w.now, "", w.phase, 1.0, 0.5, "warmer", 0.56, [], signals={}, target_before=t, status="applied"))
    n.c.autopilot._tick_person(p, now + 60)
    return n, e, before, e.tick(now + 60, True)


async def test_a_nudge_adds_to_a_change_made_for_the_rest_of_the_night(tmp_path, monkeypatch):
    n, e, before, after = await _nudged(tmp_path, monkeypatch, delta_c=1.11, until="night")
    assert after == pytest.approx(before + 0.56, abs=0.05)
    assert e.s.override.until == "night" and e.s.override.delta_c == pytest.approx(1.67, abs=0.01)


async def test_a_nudge_keeps_a_temperature_set_for_the_night(tmp_path, monkeypatch):
    n, e, before, after = await _nudged(tmp_path, monkeypatch, temp_c=19.0, until="night")
    assert before == pytest.approx(19.0) and after == pytest.approx(19.56, abs=0.01)


async def test_a_nudge_keeps_the_timer_of_a_change(tmp_path, monkeypatch):
    n, e, _, _ = await _nudged(tmp_path, monkeypatch, delta_c=1.11, until="night", minutes=90)
    assert e.s.override.end_ts == pytest.approx(n.clock.now_ts() + 90 * 60, abs=61)


def test_the_limits_count_where_a_ramp_is_heading():
    """Still cooling from 20.5 towards Deep at 18.3 with never below 18.0: "cooler" would end at 17.7."""
    pol = AutopilotPolicy(mode="act", floor_c=18.0)
    w = win(events=[tap("too_hot")])
    assert evaluate(w, pol, 20.5, []).status == "applied"
    d = evaluate(w, pol, 20.5, [], settled=18.3)
    assert d.status == "blocked" and any("never-below" in b for b in d.blocked_by)


# ───────── whose change was it ─────────
def test_autopilots_changes_are_not_called_yours(tmp_path):
    n = Night(tmp_path, "2026-11-05T12:00")
    t = ts("2026-11-05T01:00")

    def night(src):
        return {"has_data": True, "in_progress": False, "date": "2026-11-05", "moments":
                [{"kind": "adjust", "ts": t + i * 3600, "count": 1, "delta_c": -0.56, "source": src} for i in range(3)]}
    ids = lambda src: {x["id"] for x in insights(n.p1, [night(src)] * 3, TZ, t + 86400)}  # noqa: E731
    assert "manual_bias" in ids("app") and "manual_bias" not in ids("autopilot")


def test_your_change_right_after_autopilots_stays_yours():
    ev = [{"kind": "adjust", "ts": 1000.0, "phase": "deep", "delta_c": 0.56, "source": "autopilot"},
          {"kind": "adjust", "ts": 1300.0, "phase": "deep", "delta_c": -1.11, "source": "app"},
          {"kind": "adjust", "ts": 1320.0, "phase": "deep", "delta_c": -0.56, "source": "dial"}]
    assert [(m["source"], m["count"]) for m in _moments(ev, TZ)] == [("autopilot", 1), ("app", 2)]


# ───────── a watch that only starts at falling asleep ─────────
def _blind_night(n, d_from="2026-11-05T23:00", d_to="2026-11-06T06:30"):
    segs = [{"start": ts(d_from), "end": ts(d_to), "stage": "light"}]
    n.store.put_stages("p1", "hc", "Ring · Health Connect", segs, segs[0]["start"], segs[-1]["end"])


async def test_it_does_not_teach_a_false_getting_in_time(tmp_path):
    from test_night_fix import _night
    n = await _night(tmp_path)
    _blind_night(n)
    C.compare_night(n.c, n.p1, "2026-11-05")
    assert not (n.store.get("inbed_offsets:p1") or {}).get("2026-11-05")


async def test_what_it_taught_before_is_dropped_once_and_corrections_stay(tmp_path):
    from test_night_fix import _night
    n = await _night(tmp_path)
    n.store.put("inbed_offsets:p1", {f"2026-10-{d}": {"in": -1200} for d in range(20, 26)})
    n.store.put("night_fix:p1:2026-10-22", {"in_bed_at": 1.0})
    _blind_night(n)
    C.compare_night(n.c, n.p1, "2026-11-05")
    assert set(n.store.get("inbed_offsets:p1")) == {"2026-10-22"}
    n.store.put("inbed_offsets:p1", {"2026-10-23": {"in": 300}})
    C.compare_night(n.c, n.p1, "2026-11-05")
    assert "2026-10-23" in n.store.get("inbed_offsets:p1")                 # only once
