"""The connected bed's own temperature range is the only limit (0.1.44): every driver reports it, everything is held
to it, and nothing narrower (the old 12-35 °C everyday cap) is applied quietly."""

import pytest

from embertide.drivers.free_sleep import FreeSleepBed
from embertide.drivers.ha_climate import HaClimateBed
from embertide.drivers.orion_cloud import OrionCloud
from embertide.drivers.orion_mqtt import OrionMqtt
from embertide.drivers.sim import SimBed
from embertide.drivers.sleepme import SleepmeBed
from embertide.models import DEFAULT_BED_RANGE, HARD_MAX_C, HARD_MIN_C, bed_range, clamp_phase_temp, clamp_to_bed, set_bed_range

from test_scenarios import Night


@pytest.mark.parametrize("rng", [None, ("a", 3), (float("nan"), 40), (20, 21), (30, 20), ()])
def test_nonsense_from_a_driver_means_the_default(rng):
    assert set_bed_range(rng) == DEFAULT_BED_RANGE


def test_a_range_past_the_hard_bounds_is_cut_to_them():
    assert set_bed_range((-5, 99)) == (HARD_MIN_C, HARD_MAX_C)


def test_clamp_follows_the_bed():
    set_bed_range((13, 48))
    assert clamp_to_bed(47) == 47 and clamp_to_bed(11) == 13 and clamp_phase_temp(47.5) == 47.5
    set_bed_range(None)
    assert clamp_to_bed(47) == 45 and clamp_to_bed(11) == 11
    assert clamp_to_bed(float("nan")) == 21.0


def _bare(cls):
    return object.__new__(cls)


def test_each_driver_reports_its_bed():
    assert OrionMqtt.temp_range_c(_bare(OrionMqtt)) == (10.0, 45.0)
    assert SimBed.temp_range_c(_bare(SimBed)) == (10.0, 45.0)
    assert SleepmeBed.temp_range_c(_bare(SleepmeBed)) == (13.0, 48.0)
    lo, hi = FreeSleepBed.temp_range_c(_bare(FreeSleepBed))          # 55-110 °F, inside the edges
    assert 12.77 < lo < 12.79 and 43.33 <= hi < 43.34
    oc = _bare(OrionCloud)
    oc._range = (12.0, 40.0)                                          # the device's own temperature_range
    assert oc.temp_range_c() == (12.0, 40.0)


def _ha(unit, attrs):
    d = _bare(HaClimateBed)
    d._unit, d._attrs, d.zones = unit, attrs, list(attrs)
    d._entities, d._kind = {s: f"climate.{s}" for s in attrs}, "auto"
    return d


def test_a_bed_through_home_assistant_reports_its_climate_entities_range():
    assert _ha(None, {"left": {}}).temp_range_c() is None             # not read yet
    assert _ha("°C", {"left": {"min_temp": 13, "max_temp": 46}, "right": {"min_temp": 12, "max_temp": 44}}
               ).temp_range_c() == (13.0, 44.0)                        # both sides: the overlap
    lo, hi = _ha("°F", {"left": {"min_temp": 55, "max_temp": 115}}).temp_range_c()
    assert lo == pytest.approx(12.78, abs=0.01) and hi == pytest.approx(46.11, abs=0.01)
    assert _ha("°C", {"left": {"min_temp": None, "max_temp": 40}}).temp_range_c() is None
    jet = {"friendly_name": "BedJet", "min_temp": 19, "max_temp": 25.5}                    # its limits while cooling
    assert _ha("°C", {"left": jet}).temp_range_c() == (16.0, 40.0)


async def test_a_wider_bed_runs_past_the_old_cap(tmp_path):
    """A Sleepme-like bed (13-48 °C): 47 °C by hand runs 47, not 35 (the old everyday cap) or 45 (the Orion's)."""
    n = Night(tmp_path, "2026-11-05T22:20")
    n.bed.temp_range_c = lambda: (13.0, 48.0)
    n.present("left", True)
    await n.until("2026-11-05T22:40")
    e = n.e(n.p1)
    assert bed_range() == (13.0, 48.0)
    e.adjust(n.clock.now_ts(), temp_c=47)
    await n.step(2)
    assert n.side("left").setpoint == pytest.approx(47) and e.s.target_c == pytest.approx(47)
    e.adjust(n.clock.now_ts(), temp_c=11)
    await n.step(2)
    assert n.side("left").setpoint == pytest.approx(13) and e.s.target_c == pytest.approx(13)
    snap = n.c.snapshot()
    assert snap["household"]["min_c"] == 13.0 and snap["household"]["max_c"] == 48.0


async def test_a_narrower_bed_holds_everything_to_its_range(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.bed.temp_range_c = lambda: (15.0, 30.0)
    n.present("left", True)
    await n.until("2026-11-05T22:40")
    e = n.e(n.p1)
    e.adjust(n.clock.now_ts(), temp_c=40)
    await n.step(2)
    assert n.side("left").setpoint == pytest.approx(30) and e.s.target_c == pytest.approx(30)
