"""The bed's own stage estimate (engine/stages.py `estimate`): judged against the hours around each block, in
stretches, with deep sleep early and REM late."""

import json
import random
from pathlib import Path
from statistics import mean

from embertide.clock import FixedClock
from embertide.drivers.sim import SimBed
from embertide.engine import stages as ST
from embertide.engine.presence import OCCUPIED_CODES

T0 = 1793930000.0


def night(hr_at, hours=8.0, seed=1, moving=()):
    """Rows every 15 s: hr_at(minute) -> (bpm, jitter). `moving` = minutes (from, to) with the strip reading movement."""
    r = random.Random(seed)
    rows = []
    for i in range(int(hours * 240)):
        m = i / 4
        bpm, jit = hr_at(m)
        mv = any(a <= m < b for a, b in moving)
        rows.append({"ts": T0 + i * 15, "occupied": 1, "hr": round(bpm + r.uniform(-jit, jit)), "br": 14,
                     "status": 4 if mv and r.random() < 0.5 else 0})
    return rows


def at(segs, minute):
    t = T0 + minute * 60
    return next((g["stage"] for g in segs if g["start"] <= t < g["end"]), None)


def falling(m):
    """A heart rate that falls 12 bpm through the night, as it does: 66 at the start, 54 by the morning."""
    return 66 - 12 * m / 480


def test_deep_is_a_drop_against_the_hours_around_it_not_the_lowest_of_the_night():
    """A steady dip of 6 under the level around it at 40-70 min is deep sleep. The plain, lower heart rate of the early
    morning is not (against the night's low, "deep" landed there, and the real dip early on read as light)."""
    def hr(m):
        return (falling(m) - 6, 0.6) if 40 <= m < 70 else (falling(m), 1.6)
    segs = ST.estimate(night(hr))
    assert at(segs, 50) == "deep" and at(segs, 60) == "deep"
    assert all(at(segs, m) != "deep" for m in range(300, 475, 5)), [(g["stage"], (g["start"] - T0) / 60) for g in segs]


def test_rem_is_a_restless_rise_late_in_the_night_and_not_in_the_first_hour():
    def hr(m):
        if 20 <= m < 40 or 380 <= m < 410:
            return falling(m) + 4, 3.5
        return falling(m), 1.2
    segs = ST.estimate(night(hr))
    assert at(segs, 390) == "rem" and at(segs, 400) == "rem"
    assert at(segs, 25) != "rem" and at(segs, 35) != "rem"


def test_stages_come_in_stretches():
    """No deep or REM that lasted a single 5-minute block, on a noisy night and on the recorded real one."""
    r = random.Random(7)
    wob = [r.uniform(-4, 4) for _ in range(100)]
    noisy = ST.estimate(night(lambda m: (falling(m) + wob[int(m // 5)], 2.0)))
    d = json.loads((Path(__file__).parent / "fixtures" / "crosstalk_night.json").read_text())["rows"]
    real = ST.estimate([{"ts": x[0], "status": x[1], "hr": x[2], "br": x[3], "occupied": 1 if x[1] in OCCUPIED_CODES else 0}
                        for x in d])
    for segs in (noisy, real):
        assert segs
        assert all(g["end"] - g["start"] >= 600 for g in segs if g["stage"] in ("deep", "rem")), segs
    assert len(real) <= 25                              # (the same night read as 42 pieces before, most of them 5 minutes)


def test_moving_and_what_the_bed_cannot_see_are_awake():
    rows = night(lambda m: (falling(m), 1.2), moving=[(200, 215)])
    segs = ST.estimate(rows, awake_at=[T0 + 300 * 60 + 20], asleep_from=T0 + 22 * 60)
    assert at(segs, 5) == "awake" and at(segs, 15) == "awake"          # before they fell asleep
    assert at(segs, 205) == "awake"                                     # moving
    assert at(segs, 301) == "awake" and at(segs, 320) != "awake"        # the block in which they changed the bed


def test_against_the_simulated_sleeper():
    """The simulator's sleeper has real stages (drivers/sim.py `true_stage`): the estimate agrees with them for most
    of the night, and finds most of the deep sleep."""
    agree, deep = [], []
    for seed in (1, 2, 3, 4):
        for zone in ("left", "right"):
            bed = SimBed(FixedClock(T0, "America/New_York"), seed=seed)
            bed.scripted = False
            bed.set_presence(zone, True)
            rows, truth = [], []
            for i in range(8 * 240):
                t = T0 + i * 15
                f = bed._sensor(zone, t, {})
                rows.append({"ts": t, "status": f.status, "hr": f.hr, "br": f.br, "occupied": 1})
                st = bed.true_stage(zone, t)
                if truth and truth[-1]["stage"] == st:
                    truth[-1]["end"] = t + 15
                else:
                    truth.append({"start": t, "end": t + 15, "stage": st})
            est = ST.estimate(rows, (), truth[0]["end"] if truth[0]["stage"] == "awake" else None)
            agree.append(ST.agreement(est, truth))
            want = [(g["start"], g["end"]) for g in truth if g["stage"] == "deep"]
            got = sum(max(0, min(b, g["end"]) - max(a, g["start"])) for a, b in want for g in est if g["stage"] == "deep")
            deep.append(got / sum(b - a for a, b in want))
    assert mean(agree) >= 0.82 and min(agree) >= 0.72, agree
    assert mean(deep) >= 0.62, deep
