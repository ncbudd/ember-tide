"""No readings for a while (the bed, the server or, without a server, the phone was off): the last reading before the hole
stands for no more than the ones before it did. Seen on a phone without a server that was switched off at 2:30:
"In bed 1:37 AM to 2:30 AM, 1 h 2 min in all", nine minutes more than there are between the two."""
from datetime import date

import pytest

from embertide.engine.summary import summarize
from embertide.store import Store
from test_engine import TZ, person, ts

D = date(2026, 11, 5)
NOW = ts("2026-11-06T11:00")


def _summary(tmp_path, *stretches, step=15):
    """Readings every `step` seconds over each (from, to, someone there)."""
    store, p = Store(tmp_path / "n.db"), person()
    for a, b, there in stretches:
        store.telemetry([(t, p.zone, 1, 30.0, 30.0, there, 60 if there else None, 14 if there else None, 0, 19.0, "deep", 1, p.id)
                         for t in range(int(ts(a)), int(ts(b)) + 1, step)])
    return summarize(store, p, D, TZ, NOW)


def _between(s):
    return round((s["out_at"] - s["in_bed_at"]) / 60)


def test_switched_off_while_in_bed(tmp_path):
    s = _summary(tmp_path, ("2026-11-06T01:37", "2026-11-06T02:30", 1), ("2026-11-06T09:00", "2026-11-06T10:00", 0))
    assert s["in_bed_min"] == _between(s) == 53
    assert s["settled_min"] <= 53


def test_a_power_cut_in_the_middle_counts_what_was_seen(tmp_path):
    s = _summary(tmp_path, ("2026-11-05T23:00", "2026-11-06T01:00", 1), ("2026-11-06T03:00", "2026-11-06T06:00", 1),
                 ("2026-11-06T06:01", "2026-11-06T07:00", 0))
    assert 300 <= s["in_bed_min"] <= 301 and s["outage_min"] == 120


@pytest.mark.parametrize("step", [120, 300])
def test_older_history_is_thinned_and_still_adds_up(tmp_path, step):
    """A reading every few minutes: each stands for the time to the next, and the last one before a hole for as much."""
    s = _summary(tmp_path, ("2026-11-05T23:00", "2026-11-06T02:00", 1), ("2026-11-06T04:00", "2026-11-06T06:00", 1),
                 ("2026-11-06T06:05", "2026-11-06T07:00", 0), step=step)
    assert s["in_bed_min"] == 300 + step / 60 + 5                            # up between 6:00 and 6:05: not known closer


def test_a_night_without_a_hole_is_as_before(tmp_path):
    s = _summary(tmp_path, ("2026-11-05T23:00", "2026-11-06T06:00", 1), ("2026-11-06T06:01", "2026-11-06T07:00", 0))
    assert s["in_bed_min"] in (420, 421) and s["outage_min"] is None
