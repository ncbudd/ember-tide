"""Lying in, and the bed strip loses someone who is still there.

Reported: a lie-in ended with its sleeper still in bed. The strip read empty for eleven minutes, their bed radar saw
them all along, and neither their watch nor their phone spoke for them just then. A rule meant for a pet that takes
over the warm side ("your phone and watch left the bed") ended the night a minute or so into the gap, before the
minutes to come back that everyone else gets, and nothing brought the side back when the strip found them again."""
import types
from datetime import datetime

from test_scenarios import TZ, Night

SILENT = {"voting": False, "disagree": False}
VOUCHED = {"voting": True, "disagree": False}


def iso(t):
    return datetime.fromtimestamp(t, TZ).replace(tzinfo=None).isoformat()


class _Radar:
    """A stand-in for the source manager: one radar zone on the left side."""
    configs: list = []
    latest: dict = {}
    paused_zones: set = set()

    def __init__(self):
        self.calibration = types.SimpleNamespace(weights={"bed": 0.5}, person_kg={})
        self.sees: float | None = 1.0

    def zone_signals(self, zone):
        return {"presence:r1": self.sees} if zone == "left" and self.sees is not None else {}

    def get(self, i):
        return None

    def vote_value(self, c):
        return None


async def _lying_in(tmp_path, radar=False, pets=True, after=3600):
    n = Night(tmp_path, "2026-11-05T22:20")
    if not pets:
        n.hh.pets = []
    elif not n.hh.pets:
        from embertide.models import Pet
        n.hh.pets = [Pet(name="Rex", kind="dog", weight_kg=30)]
    r = None
    if radar:
        r = n.c.sources = _Radar()
    v = {"v": dict(VOUCHED)}
    n.c._personal_signals = lambda zone: v["v"]
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    e = n.e(n.p1)
    await n.until(iso(e.night.end + after))
    assert e.s.lie_in and e.s.personal_seen and n.side("left").on
    v["v"] = dict(SILENT)                                    # the phone in their hand, the watch between two batches
    return n, e, v, r


async def _empty(n, minutes):
    n.present("left", False)
    t = n.clock.now_ts()
    await n.until(iso(t + minutes * 60))
    return t


# ---------- the bed radar still sees them ----------
async def test_the_side_stays_on_while_their_radar_still_sees_them(tmp_path):
    n, e, v, r = await _lying_in(tmp_path, radar=True)
    await n.step(8)                                                          # 4 min: phone and watch gone, still in bed
    await _empty(n, 11)
    assert n.side("left").on and e.s.lie_in                                  # lost by the strip, not up
    assert not n.events("lie_in_paused") and not n.events("lie_in_ended") and not n.events("night_done")
    n.present("left", True)
    t = n.clock.now_ts()
    await n.until(iso(t + 40 * 60))
    assert n.side("left").on and e.s.lie_in and not n.events("lie_in_ended")


async def test_really_up_and_the_radar_agrees_goes_off_as_before(tmp_path):
    n, e, v, r = await _lying_in(tmp_path, radar=True)
    r.sees = 0.0
    up = await _empty(n, 5)
    assert not n.side("left").on and len(n.events("lie_in_paused")) == 1     # an empty bed isn't heated
    await n.until(iso(up + 19 * 60))
    assert e.s.state == "done" and n.events("lie_in_ended")[0]["reason"] == "got up"


async def test_the_radar_sees_them_leave_later(tmp_path):
    n, e, v, r = await _lying_in(tmp_path, radar=True)
    await _empty(n, 10)
    assert n.side("left").on
    r.sees = 0.0                                                             # now they get up
    await n.step(4)
    assert not n.side("left").on                                             # their minutes out of bed are long over


async def test_a_blink_of_the_radar_is_not_leaving(tmp_path):
    n, e, v, r = await _lying_in(tmp_path, radar=True)
    await _empty(n, 6)
    r.sees = 0.0
    await n.step(1)
    r.sees = 1.0
    await n.step(10)
    assert n.side("left").on and not n.events("lie_in_paused")


async def test_a_radar_stuck_on_someone_does_not_heat_an_empty_bed_for_long(tmp_path):
    n, e, v, r = await _lying_in(tmp_path, radar=True)
    up = await _empty(n, 29)
    assert n.side("left").on
    await n.until(iso(up + 32 * 60))
    assert not n.side("left").on
    await n.until(iso(up + 47 * 60))
    assert e.s.state == "done" and len(n.events("night_done")) == 1


async def test_lost_by_the_strip_as_the_night_ends_still_lies_in(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.c.sources = _Radar()
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    e = n.e(n.p1)
    end = e.night.end
    await n.until(iso(end - 6 * 60))
    n.present("left", False)
    await n.until(iso(end + 5 * 60))
    assert n.side("left").on and not n.events("night_done")
    n.present("left", True)
    await n.until(iso(end + 30 * 60))
    assert e.s.lie_in and n.side("left").on and not n.events("night_done")


# ---------- no radar: the usual minutes to come back count for everyone ----------
async def test_phone_and_watch_silent_still_leaves_the_minutes_to_come_back(tmp_path):
    n, e, v, _ = await _lying_in(tmp_path)
    await n.step(8)
    up = await _empty(n, 2)
    assert n.side("left").on and e.s.lie_in                                  # was over after one minute
    await n.until(iso(up + 11 * 60))
    assert not n.side("left").on and e.s.lie_in and not n.events("night_done")
    n.present("left", True)
    await n.step(4)
    assert n.side("left").on and len(n.events("lie_in_resumed")) == 1        # back from the bathroom, or found again
    v["v"] = dict(VOUCHED)                                                   # the watch's next batch
    await n.step(2)
    v["v"] = dict(SILENT)
    await n.step(2 * 40)
    assert n.side("left").on and e.s.lie_in


async def test_nobody_vouches_after_the_gap_and_there_is_a_pet(tmp_path):
    """What the rule is for: they got up, and a while later the dog lies down on the warm side."""
    n, e, v, r = await _lying_in(tmp_path, radar=True)
    r.sees = 0.0
    await _empty(n, 9)
    r.sees = 1.0                                                             # the radar sees the dog
    n.present("left", True)
    t = n.clock.now_ts()
    await n.until(iso(t + 12 * 60))
    assert n.events("lie_in_ended") and n.events("lie_in_ended")[0]["reason"] == "your phone and watch left the bed"
    assert e.s.state == "done" and not n.side("left").on


async def test_nobody_vouches_after_the_gap_and_there_is_no_pet(tmp_path):
    n, e, v, _ = await _lying_in(tmp_path, pets=False)
    await _empty(n, 5)
    n.present("left", True)                                                  # who else would it be
    await n.step(2 * 40)
    assert e.s.lie_in and n.side("left").on and not n.events("lie_in_ended")
