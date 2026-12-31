"""What a person does to the bed themselves is proof they were awake: "fell asleep" and the bed's stage estimate both
go by it. Reported: in bed at 12:44, light off at 12:54, the side turned off and on and 36 taps warmer at 1:05-1:06,
asleep around 1:45; the summary said 1 minute to drift off and the stage chart showed light sleep from 12:45."""
from datetime import date

from embertide.engine.stages import collect, estimate
from embertide.engine.summary import awake_moments, night_window, summarize
from embertide.store import Store
from test_engine import TZ, person, ts

D = date(2026, 11, 5)
IN_BED = ts("2026-11-06T00:44")
NOW = ts("2026-11-06T11:00")


def _night(tmp_path, name="n.db"):
    """Lying still from getting in, with a heart rate that never moves: to the bed alone, asleep at once."""
    store, p = Store(tmp_path / name), person()
    store.telemetry([(IN_BED + k * 30, p.zone, 1, 30.0, 30.0, 1, 60, 14, 0, 19.0, "fall_asleep", 1, p.id)
                     for k in range(0, 8 * 120)])
    return store, p


def _taps(store, p, at, n=36, source="app"):
    for k in range(n):
        store.event(at + k, "adjust", p.id, source, delta_c=0.5, temp_c=30.0 + k / 2, until="next_phase", phase="fall_asleep")


def _stages(store, p, s):
    win = night_window(p, D, TZ, NOW)
    return next(x for x in collect(store, p, *win, asleep_from=s["fell_asleep_est"]) if x["kind"] == "estimate")


def _stage_at(est, t):
    return next((g["stage"] for g in est["segments"] if g["start"] <= t < g["end"]), None)


def test_lying_still_alone_reads_as_asleep_at_once(tmp_path):
    store, p = _night(tmp_path)
    s = summarize(store, p, D, TZ, NOW)
    assert s["fell_asleep_est"] - IN_BED <= 120 and s["time_to_settle_min"] <= 2


def test_taps_push_fell_asleep_past_them(tmp_path):
    store, p = _night(tmp_path)
    off = ts("2026-11-06T01:05") + 10
    store.event(off, "tonight_skip", p.id, "app")
    store.event(off + 10, "tonight_resume", p.id, "app")
    _taps(store, p, ts("2026-11-06T01:06"))
    last = ts("2026-11-06T01:06") + 35
    s = summarize(store, p, D, TZ, NOW)
    assert last + 5 * 60 <= s["fell_asleep_est"] <= last + 7 * 60            # 1:11 on the reported night
    assert 27 <= s["time_to_settle_min"] <= 29
    still = _night(tmp_path, "still.db")
    before = summarize(still[0], still[1], D, TZ, NOW)
    assert before["settled_min"] - s["settled_min"] >= 26                    # that half hour is no longer "asleep"
    est = _stages(store, p, s)
    assert _stage_at(est, IN_BED + 60) == "awake" and _stage_at(est, ts("2026-11-06T01:00")) == "awake"
    assert _stage_at(est, s["fell_asleep_est"] - 160) == "awake"             # right up to the block sleep began in
    assert _stage_at(est, s["fell_asleep_est"] + 300) != "awake" and _stage_at(est, ts("2026-11-06T01:30")) != "awake"
    assert 25 <= est["totals"]["awake"] <= 30


def test_still_between_two_taps_is_not_sleep(tmp_path):
    store, p = _night(tmp_path)
    _taps(store, p, ts("2026-11-06T00:50"), n=1)
    _taps(store, p, ts("2026-11-06T01:12"), n=1, source="watch")             # 22 minutes later: awake all along
    s = summarize(store, p, D, TZ, NOW)
    assert s["fell_asleep_est"] >= ts("2026-11-06T01:17")


def test_a_tap_in_the_middle_of_the_night_leaves_fell_asleep_alone(tmp_path):
    store, p = _night(tmp_path)
    store.event(ts("2026-11-06T03:00") + 20, "hot_flash", p.id, "ha", minutes=20)
    s = summarize(store, p, D, TZ, NOW)
    assert s["fell_asleep_est"] - IN_BED <= 120
    est = _stages(store, p, s)
    assert _stage_at(est, ts("2026-11-06T03:00") + 20) == "awake"            # awake for the flash, in the stage chart
    assert _stage_at(est, ts("2026-11-06T02:30")) != "awake" and _stage_at(est, ts("2026-11-06T03:30")) != "awake"


def test_what_ember_and_tide_does_on_its_own_says_nothing(tmp_path):
    store, p = _night(tmp_path)
    _taps(store, p, ts("2026-11-06T00:50"), n=3, source="autopilot")
    store.event(ts("2026-11-06T00:52"), "flash_stopped", p.id, "pet")
    store.event(ts("2026-11-06T00:53"), "adjust", "p2", "app", delta_c=0.5)   # the other side's sleeper
    store.event(ts("2026-11-06T00:54"), "adjust_cleared", p.id, None)         # no word on who did it
    assert awake_moments(store.events_between(IN_BED, NOW), p.id) == []
    s = summarize(store, p, D, TZ, NOW)
    assert s["fell_asleep_est"] - IN_BED <= 120


def test_the_light_going_off_counts_as_awake_until_then(tmp_path):
    store, p = _night(tmp_path)
    off = ts("2026-11-06T00:54")
    store.event(off + 30, "sleep_anchor", p.id, None, at=off, why="lights_off", in_bed=IN_BED, late_min=0, held=False)
    s = summarize(store, p, D, TZ, NOW)
    assert off + 5 * 60 <= s["fell_asleep_est"] <= off + 7 * 60


def test_putting_the_phone_on_the_charger_counts_as_awake_until_then(tmp_path):
    """Reported: in bed at 1:12, the phone on the charger by the bed at 1:31, "settled in 0 min"."""
    store, p = _night(tmp_path)
    put = ts("2026-11-06T01:03")
    store.event(put + 40, "sleep_anchor", p.id, None, at=put, why="charger", in_bed=IN_BED, late_min=19, held=False)
    s = summarize(store, p, D, TZ, NOW)
    assert put + 5 * 60 <= s["fell_asleep_est"] <= put + 7 * 60 and 24 <= s["time_to_settle_min"] <= 26
    assert _stage_at(_stages(store, p, s), put - 120) == "awake"


def test_signs_that_are_not_something_they_did_say_nothing(tmp_path):
    """Bedtime mode can come on by a schedule, and the usual bedtime or lying still is no act at all."""
    store, p = _night(tmp_path)
    for k, why in enumerate(("bedtime_mode", "settled", "watch", "bedtime", "quiet", "held_long")):
        at = ts("2026-11-06T01:00") + 60 * k
        store.event(at, "sleep_anchor", p.id, None, at=at, why=why, in_bed=IN_BED, late_min=0, held=False)
    assert awake_moments(store.events_between(IN_BED, NOW), p.id) == []


def test_estimate_without_either_is_as_before():
    rows = [{"ts": IN_BED + k * 30, "occupied": 1, "hr": 60, "status": 0} for k in range(240)]
    assert estimate(rows) == estimate(rows, (), None)
    assert all(g["stage"] != "awake" for g in estimate(rows))
