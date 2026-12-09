"""Pet-confirmed stretches removed from summaries, cache invalidation, and slept-away wearable nights (2026-12-08)."""

from datetime import date
from zoneinfo import ZoneInfo

from embertide.engine import compare as C
from embertide.engine import petq
from embertide.engine.stages import collect as collect_stages
from embertide.engine.summary import summarize
from embertide.models import Pet
from embertide.notify import summary_line
from embertide.seed import default_household
from embertide.store import Store
from test_scenarios import Night, ts

TZ = ZoneInfo("America/New_York")
D = date(2026, 12, 8)
DS = "2026-12-08"


def _add_rows(store: Store, p, start_ts: float, minutes: int, *, occ: int = 1, hr: int | None = 60, br: int | None = 14) -> None:
    rows = [
        (start_ts + i * 60, p.zone, 0, None, 22.7, occ, hr if occ else None, br if occ else None, 0 if occ else 5, None, None, occ, p.id)
        for i in range(minutes)
    ]
    store.telemetry(rows)


def test_pet_yes_answer_strips_stretch_from_summary_and_invalidates_cache(tmp_path):
    """Answering 'yes, that was the pet' removes that stretch (plus 60 s slack) from in-bed, settled, HR/BR and
    series occupancy, and invalidates the cached summary."""
    n = Night(tmp_path, "2026-12-09T11:00")
    n.hh.pets = [Pet(id="pet1", name="Rex", kind="dog", weight_kg=28.0, sleeps_on_bed="yes", side="either")]
    p = n.p1
    # Sam in bed 22:30-01:30 (180 min, HR 56, BR 13), then Rex on that side 02:00-05:00 (180 min, HR 82, BR 24)
    t_sam = ts("2026-12-08T22:30")
    t_gap = ts("2026-12-09T01:30")
    t_rex = ts("2026-12-09T02:00")
    _add_rows(n.store, p, t_sam, 180, occ=1, hr=56, br=13)
    _add_rows(n.store, p, t_gap, 30, occ=0)
    _add_rows(n.store, p, t_rex, 180, occ=1, hr=82, br=24)
    n.store.event(t_sam + 180, "rhythm_started", p.id, "presence", in_bed=t_sam)
    now = ts("2026-12-09T11:00")

    before = summarize(n.store, p, D, TZ, now)
    assert before["has_data"] is True and before["slept_away"] is False
    assert before["in_bed_min"] > 300 and before["hr_avg"] > 65

    q = {
        "id": "q1", "person": p.id, "zone": p.zone, "group": DS, "kind": "pet", "created": t_rex + 3600,
        "pets": ["pet1"], "spans": [{"start": t_rex, "end": t_rex + 180 * 60, "readings": []}],
        "status": "open", "answer": None, "answered_at": None, "pushed": False,
    }
    n.store.put("pet_questions", [q])
    petq.answer(n.c, "q1", p.id, "yes", "pet1", now)

    after = summarize(n.store, p, D, TZ, now)
    assert after["has_data"] is True and after["slept_away"] is False
    assert 170 <= after["in_bed_min"] <= 190
    assert after["hr_avg"] == 56 and after["br_avg"] == 13.0
    assert abs(after["out_at"] - (t_sam + 179 * 60)) <= 60

    with_series = summarize(n.store, p, D, TZ, now, series=True)
    rex_pts = [pt for pt in with_series["series"] if t_rex + 300 <= pt["ts"] <= t_rex + 170 * 60]
    assert rex_pts and all(pt["occupied"] == 0.0 and pt["hr"] is None for pt in rex_pts)


def test_held_away_spans_are_also_cleared_from_summary(tmp_path):
    """Spans held in away_spans:<pid> are treated as unoccupied with no HR/BR and invalidate cached summaries."""
    store = Store(tmp_path / "s.db")
    p = default_household().people[0]
    t_rex = ts("2026-12-09T01:10")
    _add_rows(store, p, t_rex, 120, occ=1, hr=78, br=22)
    now = ts("2026-12-09T11:00")

    before = summarize(store, p, D, TZ, now)
    assert before["in_bed_min"] >= 115 and before["hr_avg"] == 78

    store.put(f"away_spans:{p.id}", [{"start": t_rex, "end": t_rex + 120 * 60, "zone": p.zone, "pet": "pet1", "readings": []}])
    after = summarize(store, p, D, TZ, now)
    assert after["in_bed_min"] == 0 and after["in_bed_at"] is None and after["hr_avg"] is None and after["br_avg"] is None


def test_slept_away_wearable_only_night_when_side_never_started(tmp_path):
    """2026-12-08: side never started, dog's stretch cleared by pet 'yes' answer, and ring recorded sleep:
    summary returns has_data=True, slept_away=True, bed_times=None, wearable times/stages/HR, and compare lines
    contain no 'Bed:' part."""
    n = Night(tmp_path, "2026-12-09T11:00")
    n.hh.pets = [Pet(id="pet1", name="Rex", kind="dog", weight_kg=28.0, sleeps_on_bed="yes", side="either")]
    p = n.p1
    t_dog = ts("2026-12-09T01:10")
    _add_rows(n.store, p, t_dog, 240, occ=1, hr=80, br=24)          # only Rex on the side; no rhythm_started
    n.store.put("pet_questions", [{
        "id": "q2", "person": p.id, "zone": p.zone, "group": DS, "kind": "pet", "created": t_dog + 3600,
        "pets": ["pet1"], "spans": [{"start": t_dog, "end": t_dog + 240 * 60}],
        "status": "answered", "answer": "yes", "answered_pet": "pet1", "answered_at": ts("2026-12-09T06:01"),
    }])
    # Oura ring recorded Alex sleeping away from 23:30 to 07:00
    w0 = ts("2026-12-08T23:30")
    segs = [
        {"start": w0, "end": w0 + 15 * 60, "stage": "awake"},
        {"start": w0 + 15 * 60, "end": w0 + 195 * 60, "stage": "deep"},
        {"start": w0 + 195 * 60, "end": w0 + 205 * 60, "stage": "awake"},
        {"start": w0 + 205 * 60, "end": w0 + 440 * 60, "stage": "light"},
        {"start": w0 + 440 * 60, "end": w0 + 450 * 60, "stage": "awake"},
    ]
    n.store.put_stages(p.id, "oura", "Oura Ring", segs, segs[0]["start"], segs[-1]["end"])
    n.store.samples_many([(w0 + i * 300, f"wear:{p.id}:hr:Oura", 54.0 + (i % 5)) for i in range(80)])
    now = ts("2026-12-09T11:00")

    s = summarize(n.store, p, D, TZ, now, series=True)
    assert s["has_data"] is True and s["slept_away"] is True
    assert s["bed_times"] is None
    assert s["in_bed_at"] == w0 and s["out_at"] == w0 + 450 * 60
    assert s["in_bed_min"] == 450 and s["settled_min"] == 180 + 235
    assert s["time_to_settle_min"] == 15 and s["times_up"] == 1 and s["up_minutes"] == 10
    assert s["hr_avg"] == 56 and s["hr_low"] == 54
    assert s["series"] == []
    assert "in bed" not in summary_line(s).lower() and "slept away" in summary_line(s).lower()

    # compare and lean_on must never claim the bed or populate bed_times
    cmp = C.compare_night(n.c, p, DS)
    assert cmp["slept_away"] is True and cmp["lines"]
    assert all("Bed:" not in line for line in cmp["lines"])
    assert cmp["times"]["in_bed_at"]["source"] == "watch"
    st = collect_stages(n.store, p, ts("2026-12-08T20:00"), ts("2026-12-09T11:00"))
    assert all(x["kind"] != "estimate" for x in st)                 # pet rows stripped -> no fake bed estimate
    merged = C.lean_on(dict(s), cmp, st[0], now)
    assert merged["bed_times"] is None and merged["slept_away"] is True


def test_normal_night_defaults_slept_away_false_even_with_wearable(tmp_path):
    """A night where the side ran has slept_away=False."""
    n = Night(tmp_path, "2026-12-09T11:00")
    p = n.p1
    t0 = ts("2026-12-08T23:00")
    _add_rows(n.store, p, t0, 420, occ=1, hr=58, br=14)
    n.store.event(t0 + 180, "rhythm_started", p.id, "presence", in_bed=t0)
    s = summarize(n.store, p, D, TZ, ts("2026-12-09T11:00"))
    assert s["has_data"] is True and s["slept_away"] is False


def test_side_started_by_hand_is_not_slept_away(tmp_path):
    """A night with tonight_start_now in the window is not treated as slept_away even without occupied rows."""
    store = Store(tmp_path / "s.db")
    p = default_household().people[0]
    w0 = ts("2026-12-08T23:30")
    store.event(w0, "tonight_start_now", p.id, "app")
    store.put(f"sleeps:{p.id}", [{"id": "oura:1", "source": "oura", "device": "Oura", "kind": "night",
                                  "start": w0, "end": w0 + 7 * 3600, "asleep_min": 400, "hr_avg": 55, "hr_low": 50}])
    s = summarize(store, p, D, TZ, ts("2026-12-09T11:00"))
    assert s["slept_away"] is False


def test_slept_away_from_summary_only_wearable_sleep_record(tmp_path):
    """A wearable night in sleeps:<pid> without a stage timeline still produces a slept_away night."""
    n = Night(tmp_path, "2026-12-09T11:00")
    p = n.p1
    w0 = ts("2026-12-08T23:30")
    n.store.put(f"sleeps:{p.id}", [{
        "id": "oura:2", "source": "oura", "device": "Oura", "kind": "night",
        "start": w0, "end": w0 + 7 * 3600, "asleep_min": 395, "hr_avg": 54, "hr_low": 49, "breath": 14.2,
    }])
    _add_rows(n.store, p, ts("2026-12-08T21:00"), 13 * 60, occ=0)        # the bed reported this side empty all night
    s = summarize(n.store, p, D, TZ, ts("2026-12-09T11:00"))
    assert s["has_data"] is True and s["slept_away"] is True and s["bed_times"] is None
    assert s["settled_min"] == 395 and s["hr_avg"] == 54 and s["hr_low"] == 49 and s["br_avg"] == 14.2
    cmp = C.compare_night(n.c, p, DS)
    assert cmp["slept_away"] is True and all("Bed:" not in line for line in cmp["lines"])



def test_a_bed_outage_is_not_slept_away(tmp_path):
    """No bed readings at all (the bed or the server was down): a ring night doesn't turn into "Slept away"."""
    n = Night(tmp_path, "2026-12-09T11:00")
    p = n.p1
    w0 = ts("2026-12-08T23:30")
    n.store.put(f"sleeps:{p.id}", [{"id": "oura:3", "source": "oura", "device": "Oura", "kind": "night",
                                    "start": w0, "end": w0 + 7 * 3600, "asleep_min": 395, "hr_avg": 54}])
    s = summarize(n.store, p, D, TZ, ts("2026-12-09T11:00"))
    assert not s.get("slept_away")
