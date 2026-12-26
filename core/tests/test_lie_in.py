"""Lying in: still in bed when the night ends, the wake target runs on until they get up (or a cap)."""
from datetime import datetime

from test_scenarios import TZ, Night, ts


async def _to_end(tmp_path, snooze=None):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    e = n.e(n.p1)
    end = e.night.end
    return n, e, end, datetime.fromtimestamp(end, TZ).isoformat()


def iso(t):
    return datetime.fromtimestamp(t, TZ).replace(tzinfo=None).isoformat()


async def test_lie_in_keeps_side_on_until_they_get_up(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    await n.until(iso(end + 600))
    assert e.s.state == "rhythm" and e.s.phase_id == "wake" and n.side("left").on
    assert not n.events("night_done") and n.events("lie_in_started")
    n.present("left", False)
    up = n.clock.now_ts()
    await n.until(iso(up + 120))
    assert e.s.state != "done" and n.side("left").on
    await n.until(iso(up + 300))
    assert not n.side("left").on and e.s.state == "out_of_bed"               # 3 minutes out: off, an empty bed isn't heated
    assert e.s.lie_in and not n.events("night_done")                         # ... but not over: they may be back
    await n.until(iso(up + 17 * 60))
    assert e.s.lie_in and not n.events("night_done")
    await n.until(iso(up + 19 * 60))                                         # still out 15 minutes after that: they got up
    assert e.s.state == "done" and not n.side("left").on
    nd = n.events("night_done")
    assert len(nd) == 1 and up + 18 * 60 - 30 <= nd[0]["ts"] <= up + 19 * 60
    ended = n.events("lie_in_ended")
    assert len(ended) == 1 and ended[0]["reason"] == "got up" and abs(ended[0]["up_since"] - up) <= 60


async def test_back_in_bed_soon_carries_the_lie_in_on(tmp_path):
    # the bathroom, a look at a child: the side goes off after 3 minutes and comes back with them
    n, e, end, _ = await _to_end(tmp_path)
    await n.until(iso(end + 600))
    warm = n.side("left").setpoint
    n.present("left", False)
    up = n.clock.now_ts()
    await n.until(iso(up + 10 * 60))
    assert not n.side("left").on and e.s.lie_in and len(n.events("lie_in_paused")) == 1
    n.present("left", True)
    await n.step(3)
    assert n.side("left").on and n.side("left").setpoint == warm and e.s.state == "rhythm" and e.s.phase_id == "wake"
    assert len(n.events("lie_in_resumed")) == 1 and not n.events("night_done") and not n.events("lie_in_ended")
    await n.until(iso(up + 40 * 60))
    assert e.s.lie_in and n.side("left").on                                  # and it lasts while they're in bed, as before
    n.present("left", False)                                                 # up for good this time
    await n.until(iso(up + 40 * 60 + 19 * 60))
    assert e.s.state == "done" and len(n.events("night_done")) == 1


async def test_back_too_late_does_not_start_it_again(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    await n.until(iso(end + 600))
    n.present("left", False)
    up = n.clock.now_ts()
    await n.until(iso(up + 20 * 60))
    assert e.s.state == "done"
    n.present("left", True)
    await n.step(10)
    assert e.s.state == "done" and not n.side("left").on and not n.events("lie_in_resumed")


async def test_their_own_minutes_out_of_bed(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    n.p1.settings.lie_in_up_min = 10
    await n.until(iso(end + 600))
    n.present("left", False)
    up = n.clock.now_ts()
    await n.until(iso(up + 9 * 60))
    assert n.side("left").on and not n.events("lie_in_paused")               # 10 minutes of their own, not 3
    await n.until(iso(up + 11 * 60))
    assert not n.side("left").on and e.s.lie_in
    await n.until(iso(up + 24 * 60))
    assert e.s.lie_in and not n.events("night_done")                         # the 15 minutes to come back follow it
    await n.until(iso(up + 26 * 60))
    assert e.s.state == "done"


async def test_lie_in_runs_while_in_bed_with_a_safety_cap(tmp_path):
    # 2026-11-15: the old 45-minute cap turned the side off while its sleeper was still asleep
    n, e, end, _ = await _to_end(tmp_path)
    await n.until(iso(end + 2 * 3600), dt=120)
    assert e.s.state == "rhythm" and e.s.lie_in and n.side("left").on
    await n.until(iso(end + 4 * 3600 + 120), dt=120)
    assert e.s.state == "done" and len(n.events("night_done")) == 1


async def test_not_in_bed_at_end_is_done_on_time(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    n.present("left", False)
    await n.until(iso(end - 600))
    await n.until(iso(end + 120))
    assert e.s.state == "done" and not n.events("lie_in_started")
    n.present("left", True)                                   # back in later: no lie-in for a finished night
    await n.until(iso(end + 600))
    assert e.s.state == "done"


async def test_snooze_extends_lie_in_through_flicker(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    await n.until(iso(end - 60))
    alarm = end - 15 * 60  # the followed alarm rang before the end
    e.s.wake_override = e.s.wake_from_alarm = alarm
    later = alarm + 25 * 60
    assert not e.follow_alarm(n.clock.now_ts(), later)        # snooze: wake unchanged
    assert e.s.snoozed_until == later
    await n.step(1)
    assert n.events("alarm_snoozed")
    await n.until(iso(end + 120))
    n.present("left", False)                                  # a brief flicker (5 min, longer than the usual 3)
    await n.step(10)
    n.present("left", True)
    await n.until(iso(end + 46 * 60))
    assert e.s.state == "rhythm" and e.s.lie_in                # still in bed: carries on
    n.present("left", False)
    await n.until(iso(end + 46 * 60 + 300))
    assert not n.side("left").on and not n.events("night_done")   # the snooze is past: off after the usual 3 minutes
    await n.until(iso(end + 46 * 60 + 19 * 60))
    assert e.s.state == "done" and len(n.events("night_done")) == 1


async def test_skipped_night_has_no_lie_in(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    e.s.skip = True
    await n.until(iso(end + 600))
    # switched off: no lie-in, and the night still finishes at its end (night_done, morning summary)
    assert e.s.state == "done" and not n.events("lie_in_started")


async def test_noon_rollover_waits_for_lie_in_to_finish(tmp_path):
    from embertide.seed import default_household

    hh = default_household()
    hh.people[0].rhythms[0].schedule.bedtime = "23:00"
    hh.people[0].rhythms[0].schedule.window_start = "22:00"
    hh.people[0].rhythms[0].schedule.wake = "11:30"
    hh.people[0].rhythms[0].schedule.after_wake_min = 0
    n = Night(tmp_path, "2026-11-05T22:55", household=hh)
    n.present("left", True)
    await n.until("2026-11-06T11:45", dt=300)
    e = n.e(n.p1)
    assert e.s.key == "2026-11-05" and e.s.lie_in and n.side("left").on
    await n.until("2026-11-06T12:05", dt=60)
    assert e.s.key == "2026-11-05" and e.s.started and e.s.lie_in and e.s.state == "rhythm" and n.side("left").on
    n.present("left", False)
    await n.until("2026-11-06T12:12", dt=60)
    assert e.s.key == "2026-11-05" and not n.side("left").on                 # off, and it may still carry on
    await n.until("2026-11-06T12:25", dt=60)
    assert e.s.key == "2026-11-06" and not e.s.started and not n.side("left").on


def _dropouts(e, spans):
    """The live evidence (the strip reporting, or their watch or phone) missing during these stretches: the controller
    sets `live_in_bed` just before each tick."""
    tick = e.tick

    def ticked(now, *a, **k):
        if any(a_ <= now < b_ for a_, b_ in spans):
            e.live_in_bed = False
        return tick(now, *a, **k)
    e.tick = ticked


async def test_a_reading_that_drops_out_for_seconds_does_not_end_the_lie_in(tmp_path):
    # reported: a lie-in ended at 9:17 with "cap" on a dropout of a few seconds, and the side went off under its sleeper
    n, e, end, _ = await _to_end(tmp_path)
    _dropouts(e, [(end + 50 * 60, end + 50 * 60 + 45), (end + 70 * 60, end + 70 * 60 + 240)])
    await n.until(iso(end + 2 * 3600))
    assert e.s.lie_in and n.side("left").on and not n.events("lie_in_ended")


async def test_live_evidence_gone_for_minutes_still_ends_the_lie_in(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    gone = end + 50 * 60
    _dropouts(e, [(gone, gone + 3600)])
    await n.until(iso(gone + 4 * 60))
    assert e.s.lie_in and n.side("left").on                                  # not yet: it may come back
    await n.until(iso(gone + 6 * 60))
    assert e.s.state == "done" and not n.side("left").on
    ended = n.events("lie_in_ended")
    assert len(ended) == 1 and gone + 5 * 60 <= ended[0]["ts"] <= gone + 6 * 60


async def test_nothing_live_since_the_night_ended_stops_at_the_first_stretch(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    _dropouts(e, [(end - 600, end + 4 * 3600)])                              # a broker down, the pad dead
    await n.until(iso(end + 44 * 60))
    assert e.s.lie_in and n.side("left").on
    await n.until(iso(end + 46 * 60))
    assert e.s.state == "done" and len(n.events("lie_in_ended")) == 1



async def test_a_wake_moved_later_while_up_does_not_leave_the_side_off(tmp_path):
    # up during the lie-in (side off), then the wake moves later (a new alarm): the night runs on, and back in bed
    # the side must be on, not held off by the lie-in that is no longer running
    n, e, end, _ = await _to_end(tmp_path)
    await n.until(iso(end + 600))
    n.present("left", False)
    up = n.clock.now_ts()
    await n.until(iso(up + 5 * 60))
    assert not n.side("left").on and e.s.lie_in
    e.s.wake_override = up + 2 * 3600
    n.present("left", True)
    await n.step(6)
    assert n.side("left").on and e.s.state == "rhythm"


async def test_a_snooze_running_out_while_up_keeps_the_full_time_to_come_back(tmp_path):
    n, e, end, _ = await _to_end(tmp_path)
    await n.until(iso(end - 60))
    alarm = end - 15 * 60
    e.s.wake_override = e.s.wake_from_alarm = alarm
    later = alarm + 25 * 60                                    # snoozed to 10 min past the end: it counts until end + 25
    assert not e.follow_alarm(n.clock.now_ts(), later)
    await n.until(iso(end + 12 * 60))
    n.present("left", False)
    up = n.clock.now_ts()
    await n.until(iso(up + 9 * 60))
    assert n.side("left").on                                   # a snooze to come: on through 10 minutes out of bed
    await n.until(iso(up + 11 * 60))
    assert not n.side("left").on and e.s.lie_in                # off at end + 22
    await n.until(iso(up + 21 * 60))                           # 10 minutes after it went off (the snooze window is past)
    assert e.s.lie_in and not n.events("night_done")
    n.present("left", True)
    await n.step(3)
    assert n.side("left").on and len(n.events("lie_in_resumed")) == 1
