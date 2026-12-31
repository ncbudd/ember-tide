"""A night's sleep stages that arrive again replace what the same source said about that time before.

A watch app revises a sleep session after the fact, the phone picks another app's session for the night, a ring's
maker rescores it, the bed's maker moves where the session begins: the same night comes again a little shorter or a
little shifted. The first version's stages that began before the new ones and reached into them stayed in the table
under the new ones, so the night showed two stages at once and its totals counted that time twice.

What comes again takes the place of every stage of that source in the time it covers. A separate sleep of the same
source right next to it (a night and a nap, two halves of a broken night) is left alone: only the changed session is
sent again, so a neighbour that went would be gone for good."""
from datetime import date
from types import SimpleNamespace

import pytest

import embertide.bed_sleep as BS
from embertide.bed_sleep import BedSleep
from embertide.cloud.base import CloudData, store_data
from embertide.drivers.orion_cloud import Stages
from embertide.engine.stages import collect
from embertide.engine.summary import night_window
from embertide.store import Store
from test_api import client
from test_autopilot_suite import ts
from test_bed_sleep_auto import _night

D = date(2026, 11, 5)
HC = ("p1", "health-connect", "Watch · Health Connect")


def night(start: str, end: str, first: str = "awake", settle_min: int = 30) -> list[dict]:
    """A plain night: `settle_min` of `first`, light sleep, then deep for the last three hours."""
    a, b = ts(start), ts(end)
    return [{"start": a, "end": a + settle_min * 60, "stage": first},
            {"start": a + settle_min * 60, "end": b - 3 * 3600, "stage": "light"},
            {"start": b - 3 * 3600, "end": b, "stage": "deep"}]


def put(store: Store, segs: list[dict], margin: float = 0.0, who=HC) -> None:
    store.put_stages(*who, segs, segs[0]["start"] - margin, segs[-1]["end"] + margin)


def rows(store: Store, source: str = "health-connect") -> list[dict]:
    return store.get_stages("p1", 0, 4e9).get(source, {}).get("segments", [])


def overlapping(segs: list[dict]) -> list[tuple]:
    return [(x, y) for x, y in zip(segs, segs[1:]) if y["start"] < x["end"]]


def minutes(segs: list[dict]) -> int:
    return round(sum(g["end"] - g["start"] for g in segs) / 60)


def test_a_night_sent_again_starting_later_takes_the_place_of_the_first(tmp_path):
    store = Store(tmp_path / "s.db")
    put(store, night("2026-11-05T22:00", "2026-11-06T06:00"))
    again = night("2026-11-05T22:10", "2026-11-06T05:50")       # the watch decided the night began ten minutes later
    put(store, again)
    assert rows(store) == again                                 # not also the first version's 22:00 to 22:30


@pytest.mark.parametrize("start,end", [("22:10", "06:00"), ("22:20", "05:40"), ("21:50", "06:10"), ("22:29", "06:00")])
def test_however_a_night_comes_again_no_time_has_two_stages(tmp_path, start, end):
    store = Store(tmp_path / "s.db")
    put(store, night("2026-11-05T22:00", "2026-11-06T06:00"))
    again = night(f"2026-11-05T{start}", f"2026-11-06T{end}", first="light")
    put(store, again)
    got = rows(store)
    assert not overlapping(got)
    assert all(g in got for g in again)


def test_the_time_the_stages_cover_counts_even_when_the_range_given_is_narrower(tmp_path):
    """A caller that names a short range around the start still replaces what its segments lie over."""
    store = Store(tmp_path / "s.db")
    a = ts("2026-11-05T21:45")
    store.put_stages(*HC, [{"start": a, "end": a + 900, "stage": "light"}], a - 1, a + 1)
    longer = [{"start": a + 60, "end": a + 3600, "stage": "light"}]
    store.put_stages(*HC, longer, a + 3000, a + 3600)
    assert rows(store) == longer


def test_another_source_and_another_person_are_not_touched(tmp_path):
    store = Store(tmp_path / "s.db")
    first = night("2026-11-05T22:00", "2026-11-06T06:00")
    put(store, first, who=("p1", "oura", "Oura"))
    put(store, first, who=("p2", "health-connect", "Watch"))
    put(store, night("2026-11-05T22:10", "2026-11-06T05:50"))
    assert rows(store, "oura") == first
    assert store.get_stages("p2", 0, 4e9)["health-connect"]["segments"] == first


def test_a_separate_sleep_right_next_to_it_is_kept(tmp_path):
    """Two halves of a broken night half a minute apart, stored the way a ring's maker is (a minute's margin each way),
    and a nap whose stages are cleared the same way: the neighbour keeps every stage."""
    store = Store(tmp_path / "s.db")
    early = night("2026-11-05T22:00", "2026-11-06T02:00")
    late = [{"start": ts("2026-11-06T02:00") + 30, "end": ts("2026-11-06T06:00"), "stage": "light"}]
    put(store, early, margin=60)
    put(store, late, margin=60)
    assert rows(store) == early + late
    put(store, late, margin=60)                                 # only the later half is sent again
    assert rows(store) == early + late
    nap = (ts("2026-11-06T06:00") + 30, ts("2026-11-06T07:00"))
    store.put_stages(*HC, [], nap[0] - 60, nap[1] + 60)          # a nap right after: nothing of the night goes
    assert rows(store) == early + late


def test_the_sleep_screen_shows_the_night_once_after_the_phone_sends_it_again(tmp_path):
    with client(tmp_path) as c:
        c.post("/api/sim", json={"jump_to": "2026-11-06T07:30"})

        def send(segs):
            r = c.post("/api/people/p1/stages", json={"source": "health-connect", "label": "Watch · Health Connect", "segments": segs})
            assert r.status_code == 200 and r.json()["stored"] == len(segs)
            return next(x for x in c.get("/api/people/p1/stages?date=2026-11-05").json() if x["id"] == "health-connect")
        first = night("2026-11-05T22:30", "2026-11-06T06:30")
        assert send(first)["segments"] == first
        again = night("2026-11-05T22:45", "2026-11-06T06:20")   # the same session, revised: 7 h 35 min in all
        shown = send(again)
        assert shown["segments"] == again
        assert sum(shown["totals"].values()) == minutes(again) == 455
        assert shown["totals"]["awake"] == 30                    # not 30 + the first version's 30


def test_the_nights_totals_count_each_minute_once(tmp_path):
    """engine/stages.py collect(): what Sleep and the morning summary add up for the night."""
    store = Store(tmp_path / "s.db")
    put(store, night("2026-11-05T22:30", "2026-11-06T06:30"))
    again = night("2026-11-05T22:45", "2026-11-06T06:20")
    put(store, again)
    person = SimpleNamespace(id="p1", zone="left")
    hc = next(x for x in collect(store, person, ts("2026-11-05T20:00"), ts("2026-11-06T10:00")) if x["id"] == "health-connect")
    assert hc["segments"] == again and sum(hc["totals"].values()) == 455


def test_a_ring_makers_night_that_moved_is_stored_once(tmp_path):
    """cloud/base.py store_data: the maker rescored the night to begin ten minutes later (more than its minute's margin)."""
    c, p = SimpleNamespace(store=Store(tmp_path / "s.db")), SimpleNamespace(id="p1")
    now = ts("2026-11-06T12:00")
    for segs in (night("2026-11-05T22:00", "2026-11-06T06:00"), night("2026-11-05T22:10", "2026-11-06T06:00")):
        store_data(c, p, "Ring", CloudData(stages=[(segs[0]["start"], segs[-1]["end"], segs)]), "oura", "Ring · cloud", now)
    assert rows(c.store, "oura") == segs and not overlapping(rows(c.store, "oura"))


async def test_the_bed_makers_night_read_again_is_stored_once(tmp_path, monkeypatch):
    """bed_sleep.py: the first reading's session began before the night's window; read again, it begins inside it."""
    n = await _night(tmp_path, "2026-11-06T07:30")
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    readings = [[{"start": win[0] - 600, "end": win[0] + 600, "stage": "awake"}, {"start": win[0] + 600, "end": win[0] + 7200, "stage": "light"}],
                [{"start": win[0] + 300, "end": win[0] + 900, "stage": "awake"}, {"start": win[0] + 900, "end": win[0] + 7200, "stage": "light"}]]
    mono = [1000.0]

    async def fetch_stages(day, zone=None, window=None):
        return Stages(readings.pop(0))
    monkeypatch.setattr(n.c.driver, "fetch_stages", fetch_stages, raising=False)
    monkeypatch.setattr(BS.time, "monotonic", lambda: mono[0])
    bs = BedSleep(n.c)
    second = readings[1]
    await bs.fetch(n.p1, D, win)
    mono[0] += 24 * 3600
    await bs.fetch(n.p1, D, win)
    assert not readings                                         # both were read
    assert rows(n.store, "orion") == second
