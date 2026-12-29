"""Seen in bed again after the bed read "empty" in the morning: the side comes back on.

Reported: a lie-in ended on 48 minutes of "empty" from the bed strip while its sleeper was still in bed, and nothing
brought the side back when the strip found them again. Getting up and being lost by the strip look the same to the
bed, so the side still goes off and the night still ends; it is just no longer final."""
from datetime import datetime

from test_scenarios import TZ, Night


def iso(t):
    return datetime.fromtimestamp(t, TZ).replace(tzinfo=None).isoformat()


async def _lost(tmp_path, lying_in=600):
    """A night, then a lie-in, then the strip reads empty until the night is done. Returns when it went empty."""
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    e = n.e(n.p1)
    await n.until(iso(e.night.end + lying_in))
    warm = n.side("left").setpoint
    n.present("left", False)
    up = n.clock.now_ts()
    await n.until(iso(up + 19 * 60))
    assert e.s.state == "done" and not n.side("left").on and len(n.events("night_done")) == 1
    return n, e, up, warm


async def test_seen_again_within_the_hour_brings_the_side_back(tmp_path):
    n, e, up, warm = await _lost(tmp_path)
    await n.until(iso(up + 40 * 60))
    n.present("left", True)                                                  # the strip has them again
    await n.until(iso(up + 43 * 60))
    assert not n.side("left").on                                             # not for a moment on the bed
    await n.until(iso(up + 47 * 60))
    assert n.side("left").on and n.side("left").setpoint == warm             # the wake temperature, as while lying in
    back = n.events("back_in_bed")
    assert len(back) == 1 and abs(back[0]["up_since"] - up) <= 60
    assert e.s.state == "done" and len(n.events("night_done")) == 1          # the night stays over: nothing is counted twice
    o = e.s.override
    assert o and o.manual and o.end_ts <= e.night.end + e.LIE_IN_MAX_S       # shows as "On until ..." with "Turn off"
    shown = n.c.snapshot()["people"][0]["night"]["override"]
    assert shown["manual"] and shown["back"] is True                         # ... and as "Back in bed", not "On by hand"
    await n.until(iso(up + 80 * 60))
    assert n.side("left").on                                                 # for as long as they stay
    n.present("left", False)
    gone = n.clock.now_ts()
    await n.until(iso(gone + 2 * 60))
    assert n.side("left").on
    await n.until(iso(gone + 5 * 60))
    assert not n.side("left").on and len(n.events("back_in_bed_ended")) == 1  # up: off after the lie-in's own minutes
    assert e.s.override is None and len(n.events("night_done")) == 1


async def test_and_again_if_the_strip_loses_them_twice(tmp_path):
    n, e, up, warm = await _lost(tmp_path)
    await n.until(iso(up + 30 * 60))
    n.present("left", True)
    await n.until(iso(up + 37 * 60))
    assert n.side("left").on
    n.present("left", False)
    await n.until(iso(up + 45 * 60))
    assert not n.side("left").on
    n.present("left", True)
    await n.until(iso(up + 52 * 60))
    assert n.side("left").on and len(n.events("back_in_bed")) == 2


async def test_not_when_they_come_back_later_than_that(tmp_path):
    n, e, up, _ = await _lost(tmp_path)
    await n.until(iso(up + 65 * 60))
    n.present("left", True)                                                  # making the bed, a nap before lunch
    await n.until(iso(up + 90 * 60))
    assert not n.side("left").on and not n.events("back_in_bed") and e.s.up_since is None


async def test_not_for_a_few_minutes_on_the_bed(tmp_path):
    n, e, up, _ = await _lost(tmp_path)
    await n.until(iso(up + 30 * 60))
    n.present("left", True)                                                  # sitting down to put socks on
    await n.until(iso(up + 33 * 60))
    n.present("left", False)
    await n.until(iso(up + 50 * 60))
    assert not n.side("left").on and not n.events("back_in_bed")


async def test_not_after_im_up(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    e = n.e(n.p1)
    await n.until(iso(e.night.end + 600))
    e.tonight(n.clock.now_ts(), "end")                                       # "I'm up", still on the bed
    await n.until(iso(e.night.end + 3600))
    assert e.s.state == "done" and not n.side("left").on and not n.events("back_in_bed")


async def test_not_after_off_was_pressed(tmp_path):
    n, e, up, _ = await _lost(tmp_path)
    e.tonight(n.clock.now_ts(), "skip")                                      # Off, pressed in bed after the side went off
    e.tonight(n.clock.now_ts(), "resume")                                    # ... and tonight taken back: this morning stays off
    n.present("left", True)
    await n.until(iso(up + 40 * 60))
    assert not n.side("left").on and not n.events("back_in_bed")


async def test_turned_off_by_hand_it_stays_off(tmp_path):
    n, e, up, _ = await _lost(tmp_path)
    await n.until(iso(up + 30 * 60))
    n.present("left", True)
    await n.until(iso(up + 37 * 60))
    assert n.side("left").on
    e.clear_override(n.clock.now_ts())                                       # "Turn off"
    await n.until(iso(up + 50 * 60))
    assert not n.side("left").on and len(n.events("back_in_bed")) == 1


async def test_warmer_keeps_it_theirs_and_it_still_goes_off_when_they_leave(tmp_path):
    n, e, up, warm = await _lost(tmp_path)
    await n.until(iso(up + 30 * 60))
    n.present("left", True)
    await n.until(iso(up + 37 * 60))
    e.adjust(n.clock.now_ts(), delta_c=0.5, until="next_phase")              # what the app's + sends while a side is on by hand
    await n.step(3)
    assert n.side("left").on and abs(n.side("left").setpoint - (warm + 0.5)) < 0.06
    n.present("left", False)
    await n.until(iso(n.clock.now_ts() + 5 * 60))
    assert not n.side("left").on and len(n.events("back_in_bed_ended")) == 1


async def test_empty_just_before_the_night_ended(tmp_path):
    """The strip lost them a few minutes before the end, so no lie-in began: the same way back."""
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    e = n.e(n.p1)
    await n.until(iso(e.night.end - 10 * 60))
    n.present("left", False)
    up = n.clock.now_ts()
    await n.until(iso(e.night.end + 10 * 60))
    assert e.s.state == "done" and not n.side("left").on and not n.events("lie_in_started")
    n.present("left", True)
    await n.until(iso(e.night.end + 17 * 60))
    assert n.side("left").on and len(n.events("back_in_bed")) == 1 and abs(n.events("back_in_bed")[0]["up_since"] - up) <= 60


async def test_a_restart_keeps_it(tmp_path):
    from embertide.engine.controller import Controller
    n, e, up, warm = await _lost(tmp_path)
    await n.until(iso(up + 30 * 60))
    n.present("left", True)
    await n.until(iso(up + 37 * 60))
    assert n.side("left").on
    n.c._persist()
    n.c = Controller(n.hh, n.bed, n.store, n.clock)                          # the server starts again
    e = n.e(n.p1)
    await n.step(4)
    assert n.side("left").on and e.s.back_on is not None
    n.present("left", False)
    await n.until(iso(n.clock.now_ts() + 5 * 60))
    assert not n.side("left").on


async def test_the_trace_asks_the_maker_only_when_an_empty_reading_matters(tmp_path):
    from embertide import trace
    n = Night(tmp_path, "2026-11-05T22:20")
    assert not trace.wants_maker(n.c)                                        # an empty bed in the evening: no
    n.present("left", True)
    await n.until("2026-11-06T03:00")
    assert not trace.wants_maker(n.c)                                        # asleep and seen: no
    n.present("left", False)
    await n.step(4)
    assert trace.wants_maker(n.c)                                            # reads empty in a running night: yes
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    e = n.e(n.p1)
    await n.until(iso(e.night.end + 600))
    n.present("left", False)
    await n.until(iso(n.clock.now_ts() + 19 * 60))
    assert e.s.state == "done" and trace.wants_maker(n.c)                    # ended on "empty": for the hour after
    await n.until(iso(n.clock.now_ts() + 70 * 60))
    assert not trace.wants_maker(n.c)
    n.c.driver.in_bed_said = {"in_bed": True, "side": "left", "phase": None, "at": __import__("time").time()}
    assert trace.frame(n.c)["maker"]["in_bed"] is True
