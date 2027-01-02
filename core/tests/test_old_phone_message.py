"""The phone's last report is from before its owner got up.

Reported: someone got up with their phone, the dog stayed in the warm bed. The strip read empty at once, but the bed radar
saw the dog and the phone's last report still said "on the charger by the bed". Together they weigh as much as the strip,
so the app said "in bed" until the phone reported again, which by day can take hours. In two weeks of real nights the
strip lost a sleeper who was still there 16 times for more than three minutes: unless it found them again before that,
their phone reported within about ten minutes, still on the charger."""
import types

import pytest

from embertide.engine import phone_context as PC
from embertide.models import Pet
from test_lie_in_strip_loses_you import _Radar, iso
from test_scenarios import Night, ts

BY_THE_DIAL = {"charging": True, "dials": [{"minor": 1, "rssi": -45}]}
MIN = 60


class _Bed(_Radar):
    """The radar's real weight: together with the phone by the bed it weighs as much as the strip."""

    def __init__(self):
        super().__init__()
        self.calibration = types.SimpleNamespace(weights={"bed": 0.5, "presence": 0.35}, person_kg={})


def _reports(n, **what):
    PC.update(n.store, n.p1.id, what or dict(BY_THE_DIAL), n.clock.now_ts())


async def _lying_in(tmp_path):
    """Asleep since the evening, the phone reporting from the charger every 15 min; an hour into the lie-in, a dog about."""
    n = Night(tmp_path, "2026-11-05T22:20")
    n.hh.pets = [Pet(name="Rex", kind="dog", weight_kg=30)]
    n.c.sources = _Bed()
    n.present("left", True)
    _reports(n)
    e, end = n.e(n.p1), ts("2026-11-06T06:00")
    while n.clock.now_ts() < end:
        await n.until(iso(n.clock.now_ts() + 15 * MIN))
        _reports(n)
        if e.night is not None and e.s.started:
            end = e.night.end + 3600
    assert e.s.lie_in and n.side("left").on
    await n.step(4)
    return n, e


async def _strip_empty(n, minutes):
    """The strip reads empty from now on; the radar goes on seeing someone."""
    n.present("left", False)
    t = n.clock.now_ts()
    await n.until(iso(t + minutes * MIN))
    return t


def _votes(n):
    return {v["signal"]: v["value"] for v in n.c.fused["left"]["votes"]}


async def test_a_phone_that_said_nothing_since_stops_vouching(tmp_path):
    n, e = await _lying_in(tmp_path)
    up = await _strip_empty(n, 15)
    assert _votes(n).get("phone:bedside") == 1.0 and n.c.fused["left"]["present"] is True     # a late check-in is normal
    await n.until(iso(up + 22 * MIN))
    assert "phone:bedside" not in _votes(n) and n.c.fused["left"]["present"] is False


async def test_the_side_stays_warm_for_what_the_radar_sees_as_before(tmp_path):
    """Only the phone's old word goes: the radar still gets its half hour, then the side goes off and the night closes."""
    n, e = await _lying_in(tmp_path)
    up = await _strip_empty(n, 45)
    assert n.side("left").on and e.s.lie_in
    await n.until(iso(up + 55 * MIN))
    assert not n.side("left").on                                                 # was on until the lie-in's 4 h limit
    await n.until(iso(up + 70 * MIN))
    assert e.s.state == "done" and n.events("lie_in_ended")[0]["reason"] == "got up"


async def test_still_reporting_from_the_charger_is_still_in_bed(tmp_path):
    """The strip lost them, they are still asleep (a scan often misses the dial next to the phone)."""
    n, e = await _lying_in(tmp_path)
    up = await _strip_empty(n, 10)
    _reports(n, charging=True, dials=[])
    await n.until(iso(up + 25 * MIN))
    _reports(n, charging=True, dials=[])
    await n.until(iso(up + 32 * MIN))
    assert n.c.fused["left"]["present"] is True and n.side("left").on and not n.events("lie_in_paused")


async def test_a_check_in_while_they_were_getting_up_does_not_count(tmp_path):
    n, e = await _lying_in(tmp_path)
    up = await _strip_empty(n, 1)
    _reports(n, charging=True)                                                   # a minute later: still lying there
    await n.until(iso(up + 22 * MIN))
    assert "phone:bedside" not in _votes(n) and n.c.fused["left"]["present"] is False


@pytest.mark.parametrize("seen, empty, now, silent", [
    (0, 180, 180 + 19 * MIN, False),                     # not long enough yet
    (0, 180, 180 + 20 * MIN, True),
    (180 + 90, 180, 180 + 30 * MIN, True),               # the phone still lay there while they were getting up
    (180 + 5 * MIN, 180, 180 + 30 * MIN, False),         # said it since
    (0, None, 5 * 3600, False),                          # the strip sees someone: silence is no evidence
])
def test_when_silence_counts(seen, empty, now, silent):
    assert PC.silent_since({"seen": seen}, empty, now) is silent
    assert PC.silent_since(None, empty, now) is False
