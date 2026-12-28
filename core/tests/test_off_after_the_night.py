"""Off pressed after the night is over is for the coming night. It must be seen, be undone by turning the side back
on, and never come from a plain "off" sent by Home Assistant to a side that is already off."""
from embertide.ha_bridge import HaBridge
from test_scenarios import Night


async def _morning_after(tmp_path):
    """A full night, up at six, the night done before ten."""
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    n.present("left", False)
    await n.until("2026-11-06T09:48")
    e = n.e(n.p1)
    assert e.s.state == "done" and not n.side("left").on
    return n, e


def _night(n):
    return next(x for x in n.c.snapshot()["people"] if x["id"] == "p1")["night"]


async def test_off_in_the_morning_shows_as_off_tonight_and_resume_takes_it_back(tmp_path):
    n, e = await _morning_after(tmp_path)
    assert _night(n)["skip_next"] is False and _night(n)["off_tonight"] is False
    e.tonight(n.clock.now_ts(), "skip")
    await n.step(2)
    v = _night(n)
    assert v["skip_next"] is True and v["off_tonight"] is True and v["skip"] is False
    e.tonight(n.clock.now_ts(), "resume")
    await n.step(2)
    v = _night(n)
    assert v["skip_next"] is False and v["off_tonight"] is False


async def test_turning_the_side_back_on_after_a_morning_off_brings_the_coming_night_back(tmp_path):
    """Reported: Off at 10:10 after the night was done, the side turned back on, later empty and off by itself. The
    coming night never ran: no pre-conditioning, and getting into bed did not start it."""
    n, e = await _morning_after(tmp_path)
    e.tonight(n.clock.now_ts(), "skip")
    await n.step(2)
    assert e.s.skip_next is True
    n.present("left", True)
    e.adjust(n.clock.now_ts(), temp_c=27.0)             # "Turn on" in the app
    await n.step(2)
    assert n.side("left").on and e.s.skip_next is False
    assert [x.get("coming") for x in n.events("tonight_resume")] == [True]
    n.present("left", False)
    await n.until("2026-11-06T22:25")                   # the evening: it gets ready as on any other day
    e = n.e(n.p1)
    assert e.s.skip is False and e.s.state == "waiting" and n.side("left").on
    n.present("left", True)
    await n.until("2026-11-06T23:20")
    assert e.s.started and e.s.state == "rhythm"


async def test_a_morning_off_left_alone_still_skips_the_coming_night(tmp_path):
    n, e = await _morning_after(tmp_path)
    e.tonight(n.clock.now_ts(), "skip")
    await n.until("2026-11-06T23:20")
    e = n.e(n.p1)
    assert e.s.skip is True and e.s.state == "skipped" and not n.side("left").on
    assert _night(n)["off_tonight"] is True and _night(n)["skip_next"] is False


async def test_off_sent_again_is_noted_once(tmp_path):
    """Reported: one press logged four "off tonight" entries within a fifth of a second."""
    n, e = await _morning_after(tmp_path)
    for _ in range(4):
        e.tonight(n.clock.now_ts(), "skip")
    await n.step(2)
    assert len(n.events("tonight_skip")) == 1 and e.s.skip_next is True
    # ... and the same in the evening, for the night that is coming up
    n2 = Night(tmp_path / "b", "2026-11-05T21:00")
    e2 = n2.e(n2.p1)
    await n2.step(2)
    for _ in range(4):
        e2.tonight(n2.clock.now_ts(), "skip")
    await n2.step(2)
    assert len(n2.events("tonight_skip")) == 1 and e2.s.skip is True


async def test_a_repeated_off_still_stops_a_flash(tmp_path):
    n, e = await _morning_after(tmp_path)
    e.tonight(n.clock.now_ts(), "skip")
    await n.step(2)
    e.flash("hot", n.clock.now_ts())                    # back in bed for a while, a flash by hand
    await n.step(2)
    assert n.side("left").on
    e.tonight(n.clock.now_ts(), "skip")
    await n.step(2)
    assert not n.side("left").on and e.s.flash is None and len(n.events("tonight_skip")) == 2


async def test_home_assistant_off_on_a_side_that_is_already_off_leaves_the_coming_night_alone(tmp_path):
    """A morning automation or a voice assistant sending "off" to a side whose night is over."""
    n, e = await _morning_after(tmp_path)
    b = HaBridge(n.c, "mqtt://x")
    assert await b.handle("embertide/p1/set/mode", "off") == "side off"
    assert await b.handle("embertide/p1/set/mode", "off") == "side off"
    await n.step(2)
    assert e.s.skip_next is False and e.s.skip is False and not n.events("tonight_skip")
    assert b.states(n.c.snapshot())["embertide/p1/phase"] == "Off"
    await n.until("2026-11-06T22:25")
    assert n.e(n.p1).s.state == "waiting" and n.side("left").on


async def test_home_assistant_off_tonight_button_still_skips_and_says_so(tmp_path):
    n, e = await _morning_after(tmp_path)
    b = HaBridge(n.c, "mqtt://x")
    assert await b.handle("embertide/p1/set/tonight", "skip") == "tonight skip"
    await n.step(2)
    assert e.s.skip_next is True
    assert b.states(n.c.snapshot())["embertide/p1/phase"] == "Off tonight"
    assert await b.handle("embertide/p1/set/tonight", "resume") == "tonight resume"
    await n.step(2)
    assert e.s.skip_next is False and b.states(n.c.snapshot())["embertide/p1/phase"] == "Off"


async def test_home_assistant_off_during_the_evening_is_still_off_for_tonight(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:50")
    await n.step(2)
    e = n.e(n.p1)
    assert e.s.state == "waiting"
    b = HaBridge(n.c, "mqtt://x")
    assert await b.handle("embertide/p1/set/mode", "off") == "side off tonight"
    await n.step(2)
    assert e.s.skip is True and not n.side("left").on


async def test_a_temperature_set_while_paused_brings_the_side_back_at_that_temperature(tmp_path):
    """A dial's knob or "set my side to 82" while the side is paused in the night: it comes back, at that temperature,
    until the next phase (it used to come back at the plan's temperature, the one asked for dropped)."""
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T01:00")
    e = n.e(n.p1)
    assert e.s.state == "rhythm"
    phase = e.s.phase_id
    e.tonight(n.clock.now_ts(), "pause", 60)
    await n.step(2)
    assert e.s.state == "paused" and not n.side("left").on
    b = HaBridge(n.c, "mqtt://x")
    assert await b.handle("embertide/p1/set/target", "82")
    await n.step(4)
    o = e.s.override
    assert e.s.state == "rhythm" and o is not None and not o.manual and o.phase_id == phase
    assert abs(e.s.target_c - (82 - 32) / 1.8) < 0.3 and n.side("left").on
    assert not n.events("adjust_ended")


async def test_a_step_while_off_tonight_ends_with_the_phase_it_was_made_in(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T01:00")
    e = n.e(n.p1)
    phase = e.s.phase_id
    e.tonight(n.clock.now_ts(), "skip")
    await n.step(2)
    assert e.s.state == "skipped"
    e.adjust(n.clock.now_ts(), delta_c=1.0, until="next_phase")
    await n.step(2)
    assert e.s.state == "rhythm" and e.s.override is not None and e.s.override.phase_id == phase
    await n.until("2026-11-06T06:20")                   # phases later: the step is over
    assert e.s.phase_id != phase and e.s.override is None


async def test_turn_on_in_the_afternoon_after_off_tonight_is_still_a_session_by_hand(tmp_path):
    n = Night(tmp_path, "2026-11-05T15:00")
    await n.step(2)
    e = n.e(n.p1)
    e.tonight(n.clock.now_ts(), "skip")
    await n.step(2)
    assert e.s.state == "skipped"
    e.adjust(n.clock.now_ts(), temp_c=27.0, minutes=60)
    await n.step(2)
    assert e.s.override is not None and e.s.override.manual and n.side("left").on and not e.s.skip


async def test_start_pressed_after_a_morning_off_brings_the_coming_night_back(tmp_path):
    n, e = await _morning_after(tmp_path)
    e.tonight(n.clock.now_ts(), "skip")
    assert e.s.skip_next
    e.tonight(n.clock.now_ts(), "start_now", source="dial")
    await n.step(2)
    assert not e.s.skip_next and not e.off_tonight
    await n.until("2026-11-06T22:30")                     # the coming night gets ready as usual
    assert e.s.state == "waiting" and n.side("left").on
