"""A fan speed for each phase, for beds that blow air (BedJet): the rhythm keeps it, the night says which one runs,
and the controller sends it to a driver that can set it, and only to such a driver."""

from datetime import datetime

import pytest
from pydantic import ValidationError

from embertide.drivers.base import Cap
from embertide.drivers.sim import SimBed
from embertide.engine.controller import Controller
from embertide.engine.night import NightEngine
from embertide.engine.rhythm import night_date, resolve
from embertide.models import Anchor, Phase, load_household
from embertide.seed import default_household
from test_api import client
from test_engine import TZ, person, ts
from test_scenarios import Night

FANS = {"wind_down": 60, "fall_asleep": 50, "deep": 100, "late": 40, "wake": None}


def with_fans(p, fans=FANS):
    for rh in p.rhythms:
        for ph in rh.phases:
            ph.fan_pct = fans.get(ph.id)
    return p


# ───────── the rhythm keeps it ─────────
def test_a_phase_takes_5_to_100_or_nothing():
    mk = lambda v: Phase(id="deep", name="Deep", temp_c=30.0, start=Anchor(kind="in_bed"), fan_pct=v)  # noqa: E731
    assert Phase(id="deep", name="Deep", temp_c=30.0, start=Anchor(kind="in_bed")).fan_pct is None
    assert [mk(v).fan_pct for v in (None, 5, 35, 100)] == [None, 5, 35, 100]
    for bad in (0, 4, 101, -10):
        with pytest.raises(ValidationError):
            mk(bad)


def test_a_rhythm_saved_before_fan_speeds_loads():
    saved = default_household().model_dump()
    for p in saved["people"]:
        for rh in p["rhythms"]:
            for ph in rh["phases"]:
                assert ph.pop("fan_pct") is None             # the default rhythms set none
    hh = load_household(saved)
    assert all(ph.fan_pct is None for p in hh.people for rh in p.rhythms for ph in rh.phases)
    saved["people"][0]["rhythms"][0]["phases"][2]["fan_pct"] = 40
    assert load_household(saved).people[0].rhythms[0].phases[2].fan_pct == 40


def test_the_resolved_night_carries_each_phases_fan():
    rh = with_fans(person()).rhythms[0]
    n = resolve(rh, night_date(datetime(2026, 11, 5, 23, tzinfo=TZ)), TZ, in_bed=ts("2026-11-05T22:24"))
    assert {ph.id: ph.fan_pct for ph in n.phases} == FANS


def test_saving_a_rhythm_keeps_the_fan_speed(tmp_path):
    with client(tmp_path) as c:
        rh = c.get("/api/people/p1/rhythms").json()[0]
        assert all(ph["fan_pct"] is None for ph in rh["phases"])
        rh["phases"][2]["fan_pct"] = 35
        assert c.put(f"/api/people/p1/rhythms/{rh['id']}", json=rh).status_code == 200
        assert [ph["fan_pct"] for ph in c.get("/api/people/p1/rhythms").json()[0]["phases"]] == [None, None, 35, None, None]
        rh["phases"][2]["fan_pct"] = 3
        assert c.put(f"/api/people/p1/rhythms/{rh['id']}", json=rh).status_code == 422
        del rh["phases"][2]["fan_pct"]                       # an app from before fan speeds sends none
        assert c.put(f"/api/people/p1/rhythms/{rh['id']}", json=rh).status_code == 200


# ───────── the night says which one runs ─────────
def running(fans=FANS):
    e = NightEngine(with_fans(person(), fans), TZ)
    e.s.started, e.s.in_bed, e.s.key = True, ts("2026-11-05T22:24"), "2026-11-05"
    return e


def test_the_fan_follows_the_running_phase():
    e = running()
    for at, phase, fan in (("2026-11-05T22:30", "fall_asleep", 50), ("2026-11-06T01:30", "deep", 100),
                           ("2026-11-06T03:10", "late", 40), ("2026-11-06T06:10", "wake", None)):
        assert e.tick(ts(at), True) is not None
        assert (e.s.state, e.s.phase_id, e.s.fan_pct) == ("rhythm", phase, fan)


def test_the_first_phases_fan_while_the_side_gets_ready():
    e = NightEngine(with_fans(person()), TZ)
    t = ts("2026-11-05T20:30")
    assert e.tick(t, False) is None and e.s.state == "day" and e.s.fan_pct is None
    t = ts("2026-11-05T21:40")
    e.tick(t, False)
    assert e.s.state == "waiting" and e.s.target_c is not None and e.s.fan_pct == 60
    e.tick(t + 60, True)
    e.tick(t + 60 + 181, True)
    assert e.s.started and e.s.phase_id == "fall_asleep" and e.s.fan_pct == 50


def test_no_fan_speed_during_a_flash():
    e = running()
    t = ts("2026-11-06T01:30")
    e.tick(t, True)
    assert e.s.fan_pct == 100
    e.flash("hot", t)
    assert e.tick(t + 60, True) == pytest.approx(12.8) and e.s.fan_pct is None
    e.tick(t + 15 * 60 + 150, True)                                  # easing back: still the flash's
    assert e.s.flash is not None and e.s.fan_pct is None
    e.tick(t + 21 * 60, True)
    assert e.s.flash is None and e.s.fan_pct == 100


def test_no_fan_speed_when_the_side_is_off():
    e = running()
    t = ts("2026-11-06T01:30")
    e.tick(t, True)
    e.tonight(t, "skip")
    assert e.tick(t + 60, True) is None and e.s.state == "skipped" and e.s.fan_pct is None
    e.tonight(t + 120, "resume")
    e.tick(t + 180, True)
    assert e.s.fan_pct == 100
    e.tick(t + 3600, False)
    assert e.s.state == "out_of_bed_hold" and e.s.fan_pct == 100     # up for a moment: the phase runs on
    e.tick(t + 3600 + 31 * 60, False)
    assert e.s.state == "out_of_bed" and e.s.target_c is None and e.s.fan_pct is None
    e.tick(ts("2026-11-06T07:30"), False)
    assert e.s.state == "done" and e.s.fan_pct is None


def test_a_side_kept_ready_after_a_short_start_has_the_getting_in_fan():
    e = NightEngine(with_fans(person()), TZ)
    t = ts("2026-11-05T21:40")
    e.tick(t, True)
    e.tick(t + 200, True)
    assert e.s.started
    e.tick(t + 600, False)                                           # up again ten minutes later
    e.tick(t + 600 + 35 * 60, False)
    assert e.s.state == "out_of_bed_hold" and e.s.phase_id is None and e.s.target_c is not None
    assert e.s.fan_pct == 50                                         # "Fall asleep", what getting in feels like


def test_no_fan_speed_for_a_side_turned_on_by_hand():
    e = NightEngine(with_fans(person()), TZ)
    t = ts("2026-11-06T14:00")                                       # afternoon: the rhythm has the side off
    assert e.tick(t, False) is None
    e.adjust(t, temp_c=20.0, minutes=45)
    assert e.tick(t + 60, True) == pytest.approx(20.0) and e.s.fan_pct is None


def test_a_change_made_tonight_keeps_the_phases_fan():
    e = running()
    t = ts("2026-11-06T01:30")
    base = e.tick(t, True)
    e.adjust(t, delta_c=-1)
    assert e.tick(t + 60, True) == pytest.approx(base - 1, abs=0.01) and e.s.fan_pct == 100


def test_rhythms_without_a_fan_speed_never_ask_for_one():
    e = NightEngine(person(), TZ)
    t = ts("2026-11-05T21:40")
    e.tick(t, False)
    assert e.s.state == "waiting" and e.s.fan_pct is None
    e.s.started, e.s.in_bed = True, ts("2026-11-05T22:24")
    for at in ("2026-11-05T22:30", "2026-11-06T01:30", "2026-11-06T03:10", "2026-11-06T06:10"):
        assert e.tick(ts(at), True) is not None and e.s.fan_pct is None


def test_no_rhythm_no_fan_speed():
    p = person()
    p.rhythms = []
    e = NightEngine(p, TZ)
    e.s.fan_pct = 70                                                 # left over from a rhythm that was deleted
    assert e.tick(ts("2026-11-06T01:30"), True) is None and e.s.state == "no_rhythm" and e.s.fan_pct is None


# ───────── the controller sends it ─────────
class FanBed(SimBed):
    """The simulated bed with a fan that can be set, the way a BedJet's driver takes it."""
    capabilities = SimBed.capabilities | {Cap.FAN_SPEED}

    def __init__(self, clock) -> None:
        super().__init__(clock)
        self.sent: list[tuple] = []

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None, fan_pct: int | None = None) -> bool:
        self.sent.append((zone, on, temp_c, fan_pct))
        return await super().set_zone(zone, on=on, temp_c=temp_c)


class PlainBed(SimBed):
    """A bed without a fan to set: its set_zone has no such keyword, and it notes every keyword it is called with."""

    def __init__(self, clock) -> None:
        super().__init__(clock)
        self.keywords: list[dict] = []

    async def set_zone(self, zone: str, **kw) -> bool:
        self.keywords.append(kw)
        return await super().set_zone(zone, **kw)


def night(tmp_path, start: str, make=FanBed, warm: bool = True) -> Night:
    """A night on such a bed. `warm`: the left sleeper's "Deep" and "Late night" are both 30 °C, the fan at 100 % and
    then at 40 %."""
    hh = default_household()
    with_fans(hh.people[0])
    if warm:
        for rh in hh.people[0].rhythms:
            for ph in rh.phases:
                if ph.id in ("deep", "late"):
                    ph.temp_c = 30.0
    n = Night(tmp_path, start, household=hh)
    n.bed = make(n.clock)
    n.bed.scripted, n.bed.blips = False, False
    n.c = Controller(hh, n.bed, n.store, n.clock)
    return n


def left(n) -> list[tuple]:
    return [x[1:] for x in n.bed.sent if x[0] == "left"]


async def test_a_phase_that_only_changes_the_fan_sends_one_command(tmp_path):
    n = night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    n.present("right", True)
    await n.until("2026-11-06T02:50")
    assert n.e(n.p1).s.phase_id == "deep" and left(n)[-1] == (True, 30.0, 100)
    k = len(left(n))
    await n.until("2026-11-06T02:59")
    assert len(left(n)) == k                                         # confirmed: nothing is sent again
    await n.until("2026-11-06T03:05")
    assert n.e(n.p1).s.phase_id == "late" and left(n)[k:] == [(True, 30.0, 40)]
    await n.until("2026-11-06T03:40")
    assert left(n)[k:] == [(True, 30.0, 40)]                         # ticking on sends nothing more
    assert n.side("left").on and n.side("left").setpoint == 30.0
    # the other sleeper's rhythm sets no fan speed: the bed keeps choosing it
    right = [x for x in n.bed.sent if x[0] == "right"]
    assert right and all(x[3] is None for x in right)


async def test_the_fan_goes_with_every_command_of_its_phase(tmp_path):
    n = night(tmp_path, "2026-11-05T21:35", warm=False)
    await n.until("2026-11-05T21:50")
    assert n.e(n.p1).s.state == "waiting" and left(n)[-1][0] is True and left(n)[-1][2] == 60     # getting ready
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    assert n.e(n.p1).s.phase_id == "deep" and left(n)[-1][2] == 100
    assert {x[2] for x in left(n) if x[0]} == {60, 50, 100}          # the ramps between them carry the phase's own
    await n.until("2026-11-06T06:20")
    assert n.e(n.p1).s.phase_id == "wake" and left(n)[-1][0] is True and left(n)[-1][2] is None    # "Automatic" again
    k = len(left(n))
    n.present("left", False)
    await n.until("2026-11-06T08:00")
    assert left(n)[k:] and left(n)[-1] == (False, None, None) and "left" not in n.c._fan_sent


async def test_a_flash_and_a_guest_carry_no_fan_speed(tmp_path):
    n = night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T01:00")
    assert left(n)[-1] == (True, 30.0, 100)
    n.e(n.p1).flash("hot", n.clock.now_ts())
    await n.step(2)
    assert left(n)[-1][0] is True and left(n)[-1][1] < 15 and left(n)[-1][2] is None
    await n.until("2026-11-06T01:30")                                # the flash and its ease are over
    assert left(n)[-1] == (True, 30.0, 100)
    n.c.guest_start(["left"], 24.0, None, None)
    await n.step(2)
    assert left(n)[-1] == (True, 24.0, None)


async def test_water_in_the_bed_turns_it_off_without_a_fan_speed(tmp_path):
    n = night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T01:00")
    assert left(n)[-1] == (True, 30.0, 100)
    n.c.leak_hold = {"since": n.clock.now_ts(), "wet": True}
    await n.step(2)
    assert left(n)[-1] == (False, None, None) and not n.side("left").on


async def test_the_whole_bed_gets_the_sleepers_fan_on_both_sides(tmp_path):
    n = night(tmp_path, "2026-11-05T22:20")
    n.c.layout_set("app", usual="whole", sleeper="p1")
    n.present("left", True)
    await n.until("2026-11-06T01:00")
    last = {z: next(x[1:] for x in reversed(n.bed.sent) if x[0] == z) for z in ("left", "right")}
    assert last == {"left": (True, 30.0, 100), "right": (True, 30.0, 100)}


async def test_a_command_the_bed_did_not_take_is_sent_again_with_its_fan(tmp_path):
    n = night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T02:55")
    k = len(left(n))
    took = n.bed.set_zone

    async def deaf(zone, **kw):
        n.bed.sent.append((zone, kw["on"], kw.get("temp_c"), kw.get("fan_pct")))
        return False
    n.bed.set_zone = deaf
    await n.until("2026-11-06T03:03")
    assert left(n)[k:] and set(left(n)[k:]) == {(True, 30.0, 40)} and n.c._fan_sent["left"] == 100
    n.bed.set_zone = took
    await n.until("2026-11-06T03:10")
    assert n.c._fan_sent["left"] == 40
    k = len(left(n))
    await n.until("2026-11-06T03:30")
    assert len(left(n)) == k


async def test_a_bed_without_a_fan_to_set_is_never_given_one(tmp_path):
    n = night(tmp_path, "2026-11-05T22:20", make=PlainBed)
    assert Cap.FAN_SPEED not in n.bed.capabilities
    n.present("left", True)
    await n.until("2026-11-06T03:30")
    assert n.e(n.p1).s.phase_id == "late" and n.e(n.p1).s.fan_pct == 40          # the rhythm has one all the same
    assert n.bed.keywords and all("fan_pct" not in kw for kw in n.bed.keywords)
    assert n.side("left").on and n.side("left").setpoint == 30.0
    k = len(n.bed.keywords)
    await n.until("2026-11-06T03:40")
    assert len(n.bed.keywords) == k                                  # and the fan in the plan is no reason to send anything
