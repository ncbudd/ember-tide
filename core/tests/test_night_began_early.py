"""In bed before the night's window opens (an hour before pre-conditioning): the report begins where the night did.
Reported: the night started at 9:00 PM (the earliest start) with an 11:00 PM bedtime, and Sleep said "in bed 9:15 PM",
asleep 15 seconds later."""
from datetime import date

from embertide.engine.stages import collect
from embertide.engine.summary import night_bounds, night_window, summarize
from embertide.store import Store
from test_engine import TZ, person, ts

D = date(2026, 11, 5)
NOW = ts("2026-11-06T12:30")


def _person():
    p = person()
    for rh in p.rhythms:
        rh.schedule.bedtime, rh.schedule.wake = "23:00", "07:00"
    return p


def _rows(store, p, a, b, hr=None):
    """Someone there from a to b (hr given), or nobody."""
    there = 1 if hr else 0
    store.telemetry([(t, p.zone, 1, 20.0, 20.0, there, hr, 15 if hr else None, 0 if hr else 5, 19.0, "fall_asleep", there, p.id)
                     for t in range(int(ts(a)), int(ts(b)), 15)])


def _started(store, p, at, kind="rhythm_started", **more):
    store.event(ts(at), kind, p.id, None, in_bed=ts(at), **more)


def _early(tmp_path, started=True):
    store, p = Store(tmp_path / "n.db"), _person()
    _rows(store, p, "2026-11-05T19:00", "2026-11-05T20:50")
    _rows(store, p, "2026-11-05T20:50", "2026-11-05T21:25", hr=95)            # in bed, heart still fast
    _rows(store, p, "2026-11-05T21:25", "2026-11-06T07:00", hr=55)
    _rows(store, p, "2026-11-06T07:00", "2026-11-06T09:00")
    if started:
        _started(store, p, "2026-11-05T21:00")
    return store, p


def test_the_report_begins_where_the_night_did(tmp_path):
    store, p = _early(tmp_path)
    assert night_window(p, D, TZ, NOW)[0] > ts("2026-11-05T21:10")
    s = summarize(store, p, D, TZ, NOW)
    assert s["in_bed_at"] == ts("2026-11-05T21:00")
    assert s["in_bed_min"] in (600, 601)
    assert 20 <= s["time_to_settle_min"] <= 30 and s["times_up"] == 0


def test_its_end_and_its_trips_are_read_with_the_start(tmp_path):
    """What the report makes of "got up" and of the night's own end hangs on the event of its start."""
    store, p = _early(tmp_path)
    store.event(ts("2026-11-06T06:59"), "night_done", p.id, None)
    _rows(store, p, "2026-11-06T09:00", "2026-11-06T09:10", hr=60)            # back for a moment, the night is over
    s = summarize(store, p, D, TZ, NOW)
    assert s["in_bed_at"] == ts("2026-11-05T21:00") and s["times_up"] == 0


def test_the_stages_cover_the_same_time(tmp_path):
    store, p = _early(tmp_path)
    s = summarize(store, p, D, TZ, NOW)
    est = next(x for x in collect(store, p, *night_bounds(store, p, D, TZ, NOW), asleep_from=s["fell_asleep_est"]) if x["kind"] == "estimate")
    assert est["segments"][0]["start"] == ts("2026-11-05T21:00") and est["segments"][0]["stage"] == "awake"


def test_up_again_before_the_window_stays_as_it_was(tmp_path):
    """Lay down at 9, got up, went to bed at 11: nothing before the window is pulled in."""
    store, p = Store(tmp_path / "n.db"), _person()
    _rows(store, p, "2026-11-05T20:50", "2026-11-05T21:05", hr=70)
    _rows(store, p, "2026-11-05T21:05", "2026-11-05T22:58")
    _rows(store, p, "2026-11-05T22:58", "2026-11-06T07:00", hr=55)
    _rows(store, p, "2026-11-06T07:00", "2026-11-06T09:00")
    _started(store, p, "2026-11-05T21:00")
    assert night_bounds(store, p, D, TZ, NOW) == night_window(p, D, TZ, NOW)
    s = summarize(store, p, D, TZ, NOW)
    assert s["in_bed_at"] == ts("2026-11-05T22:58") and s["times_up"] == 0


def test_in_bed_early_without_a_started_night_stays_as_it_was(tmp_path):
    store, p = _early(tmp_path, started=False)
    assert night_bounds(store, p, D, TZ, NOW) == night_window(p, D, TZ, NOW)


def test_a_start_that_was_the_pet_does_not_count(tmp_path):
    store, p = _early(tmp_path)
    store.event(ts("2026-11-05T21:40"), "start_taken_back", p.id, None, in_bed=ts("2026-11-05T21:00"))
    assert night_bounds(store, p, D, TZ, NOW) == night_window(p, D, TZ, NOW)


def test_the_night_before_is_not_pulled_in(tmp_path):
    """Someone who sleeps through the day: a night that is over does not belong to the next one."""
    store, p = _early(tmp_path)
    store.event(ts("2026-11-05T21:05"), "night_done", p.id, None)
    assert night_bounds(store, p, D, TZ, NOW) == night_window(p, D, TZ, NOW)
