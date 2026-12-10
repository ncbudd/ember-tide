"""A night started by hand while the side is empty ("Start anyway" on the away notification, Start now from the app
before getting in) gets the side ready, and the night counts from getting in, not from the button (2026-12-09: started
from the away notification at 22:15 while still out, got in at 00:27, and the app said "In bed 2 h 13 min" with the
night already in its deep phase)."""
from test_scenarios import Night, ts


async def test_hand_start_while_empty_counts_from_getting_in(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:30")
    n.present("left", False)
    await n.until("2026-11-05T22:15")
    e = n.e(n.p1)
    e.tonight(n.clock.now_ts(), "start_now")
    assert e.s.hand_wait is not None
    await n.until("2026-11-05T22:50")
    assert e.s.in_bed >= n.clock.now_ts() - 60        # nobody there yet: the night waits at its start
    await n.until("2026-11-06T00:27")
    n.present("left", True)
    await n.until("2026-11-06T00:40")
    assert e.s.hand_wait is None
    started = [x for x in n.events("rhythm_started") if x.get("person") == n.p1.id and x.get("after_hand")]
    assert len(started) == 1
    assert e.s.phase_id == "fall_asleep"              # just got in: the getting-in phase, not hours along


async def test_arrival_time_is_the_night_start(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:30")
    n.present("left", False)
    await n.until("2026-11-05T22:15")
    e = n.e(n.p1)
    e.tonight(n.clock.now_ts(), "start_now")
    await n.until("2026-11-06T00:27")
    n.present("left", True)
    arrive = n.clock.now_ts()
    await n.until("2026-11-06T00:45")
    assert e.s.hand_wait is None
    assert arrive - 60 <= e.s.in_bed <= arrive + 60
    assert e.s.in_bed > ts("2026-11-06T00:00")


async def test_a_short_blip_does_not_start_the_count(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:30")
    n.present("left", False)
    await n.until("2026-11-05T22:15")
    e = n.e(n.p1)
    e.tonight(n.clock.now_ts(), "start_now")
    await n.until("2026-11-05T23:37")
    n.present("left", True)                           # a minute of movement from the other side
    await n.until("2026-11-05T23:38")
    n.present("left", False)
    await n.until("2026-11-05T23:50")
    assert e.s.hand_wait is not None
    assert not [x for x in n.events("rhythm_started") if x.get("after_hand")]


async def test_hand_start_while_in_bed_counts_from_the_button(tmp_path):
    n = Night(tmp_path, "2026-11-05T20:00")
    n.present("left", True)
    await n.until("2026-11-05T20:30")
    e = n.e(n.p1)
    if e.s.started:
        e.tonight(n.clock.now_ts(), "skip")
        await n.step(2)
    pressed = n.clock.now_ts()
    e.tonight(pressed, "start_now")
    assert e.s.hand_wait is None
    await n.until("2026-11-05T21:00")
    assert e.s.in_bed == pressed


async def test_getting_in_soon_after_the_button_counts_from_the_button(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:30")
    n.present("left", False)
    await n.until("2026-11-05T22:15")
    e = n.e(n.p1)
    pressed = n.clock.now_ts()
    e.tonight(pressed, "start_now")
    await n.until("2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-05T22:40")
    assert e.s.hand_wait is None and e.s.in_bed == pressed
    assert not [x for x in n.events("rhythm_started") if x.get("after_hand")]
