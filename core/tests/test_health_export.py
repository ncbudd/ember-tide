"""Nights for the phone's health store (engine/health_export.py and its two routes): what can be written, from which
source, and a fingerprint that changes exactly when the data does."""
import json
from datetime import date, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.config import Config
from embertide.engine import health_export as HX
from embertide.engine import summary as S
from embertide.store import Store
from test_autopilot_suite import ts
from test_notify_review import morning
from test_scenarios import Night

D = date(2026, 11, 5)
H = {"X-Embertide": "1"}
ORION = [{"start": ts("2026-11-05T22:25"), "end": ts("2026-11-05T23:40"), "stage": "awake"},
         {"start": ts("2026-11-05T23:40"), "end": ts("2026-11-06T02:00"), "stage": "light"},
         {"start": ts("2026-11-06T02:00"), "end": ts("2026-11-06T03:00"), "stage": "deep"},
         {"start": ts("2026-11-06T03:00"), "end": ts("2026-11-06T06:10"), "stage": "rem"},
         {"start": ts("2026-11-06T06:10"), "end": ts("2026-11-06T06:25"), "stage": "awake"}]


def bed_of(n) -> HX.Bed:
    return HX.bed_of(n.c.driver)


def night(n, d=D, bed=None):
    return HX.night(n.store, n.p1, d, n.c.clock.tz, n.clock.now_ts(), bed or bed_of(n))


def listing(n, days=3, bed=None):
    return HX.listing(n.store, n.p1, n.c.clock.tz, n.clock.now_ts(), days, bed or bed_of(n))


def orion(n, segs=ORION):
    n.store.put_stages("p1", "orion", "Orion · cloud sleep staging", segs, segs[0]["start"], segs[-1]["end"])


# ───────────── the pure pieces ─────────────

def test_segments_come_out_in_order_whole_seconds_and_never_overlap():
    segs = [{"start": 300.4, "end": 600.2, "stage": "deep"}, {"start": 0.2, "end": 320.0, "stage": "light"},
            {"start": 600.2, "end": 600.4, "stage": "rem"},                # nothing left of it in whole seconds
            {"start": 100.0, "end": 200.0, "stage": "awake"},              # wholly inside the first one
            {"start": 600.0, "end": 900.0, "stage": "snoring"},            # not a stage
            {"start": 900.0, "end": 1500.0, "stage": "rem"}]
    out = HX.clean_segments(segs, 0, 1200)
    assert out == [{"start": 0, "end": 320, "stage": "light"}, {"start": 320, "end": 600, "stage": "deep"},
                   {"start": 900, "end": 1200, "stage": "rem"}]            # the last one stops where the night's span does
    assert all(isinstance(g["start"], int) and isinstance(g["end"], int) for g in out)
    assert HX.clean_segments(segs, 5000, 6000) == []


def test_one_mean_a_minute_only_in_bed_and_only_plausible_readings():
    rows = [{"ts": 60.0, "occupied": 1, "hr": 60}, {"ts": 75.0, "occupied": 1, "hr": 63}, {"ts": 90.0, "occupied": 1, "hr": 250},
            {"ts": 120.0, "occupied": 0, "hr": 58},                         # not in bed: no reading
            {"ts": 180.0, "occupied": 1, "hr": None}, {"ts": 195.0, "occupied": 1, "hr": 20},
            {"ts": 240.0, "occupied": 1, "hr": 55}, {"ts": 300.0, "occupied": 1, "hr": 54}, {"ts": 420.0, "occupied": 1, "hr": 53}]
    got = HX.minute_means(rows, "hr", 0, 400, HX.HR_LIMITS, skip=[(290.0, 310.0)])
    assert got == [[60, 62], [240, 55]]                                    # 61.5 → 62; the pet stretch and what is past `hi` are left out
    br = HX.minute_means([{"ts": 61.0, "occupied": 1, "br": 14}, {"ts": 76.0, "occupied": 1, "br": 15},
                          {"ts": 91.0, "occupied": 1, "br": 55}], "br", 0, 400, HX.BR_LIMITS, digits=1)
    assert br == [[60, 14.5]]


def test_a_rev_follows_the_data_and_nothing_else():
    a = {"start": 10, "end": 20, "in_bed": None, "segments": [{"start": 10, "end": 20, "stage": "light"}]}
    same = {"segments": [{"stage": "light", "end": 20, "start": 10}], "in_bed": None, "end": 20, "start": 10,
            "label": "Another name", "rev": "whatever"}
    assert HX.rev_of(a) == HX.rev_of(same) and len(HX.rev_of(a)) == 12 and int(HX.rev_of(a), 16) >= 0
    assert HX.rev_of(a) == "810dd2d68df5"                                   # the same on every machine and after every restart
    assert HX.rev_of({**a, "end": 21}) != HX.rev_of(a)
    assert HX.rev_of({**a, "segments": [{"start": 10, "end": 20, "stage": "deep"}]}) != HX.rev_of(a)


# ───────────── one simulated night ─────────────

async def test_a_finished_night_has_the_beds_sleep_heart_rate_and_breathing(tmp_path):
    n = await morning(tmp_path)
    got = night(n)
    shown = __import__("embertide.engine.compare", fromlist=["x"]).shown_night(n.store, n.p1, D, n.c.clock.tz, n.clock.now_ts())
    assert got["over"] is True and got["date"] == "2026-11-05" and got["tz"] == "America/New_York" and got["utc_offset_s"] == -18000
    bed = got["sleep"]["bed"]
    assert bed["segments"] == [] and bed["label"] == "Your bed: when you slept, without stages"
    assert (bed["start"], bed["end"]) == (round(shown["fell_asleep_est"]), round(shown["out_at"]))   # asleep to out of bed, as Sleep shows
    assert bed["in_bed"] == {"start": round(shown["in_bed_at"]), "end": round(shown["out_at"])}
    assert got["sleep"]["estimate"]["segments"] and got["sleep"]["estimate"]["label"].startswith("Ember & Tide's estimate")
    hr, br = got["hr"]["bed"], got["resp_rate"]["bed"]
    assert hr["unit"] == "bpm" and br["unit"] == "breaths/min" and hr["label"] == "Your bed's sensors (simulated)"
    assert len(hr["points"]) > 100 and len(br["points"]) > 100
    for t, v in hr["points"]:
        assert isinstance(t, int) and t % 60 == 0 and isinstance(v, int) and 30 <= v <= 220
        assert bed["in_bed"]["start"] - 60 < t <= bed["in_bed"]["end"]      # nothing from outside the time in bed
    assert all(isinstance(v, float) and 5 <= v <= 40 and round(v, 1) == v for _, v in br["points"])
    assert [t for t, _ in hr["points"]] == sorted({t for t, _ in hr["points"]})
    lo, hi = got["span"]["start"], got["span"]["end"]
    assert lo <= bed["in_bed"]["start"] and bed["in_bed"]["end"] <= hi
    json.dumps(got)                                                         # plain JSON all the way down


async def test_the_list_and_the_night_give_the_same_revs(tmp_path):
    n = await morning(tmp_path)
    orion(n)
    one, many = night(n), listing(n)
    assert [x["date"] for x in many["nights"]] == ["2026-11-05", "2026-11-04", "2026-11-03"]
    first = many["nights"][0]
    assert first["over"] and first["revs"] == {k: {src: e["rev"] for src, e in one[k].items()} for k in HX.KINDS}
    assert set(first["revs"]["sleep"]) == {"orion", "estimate", "bed"} and set(first["revs"]["hr"]) == {"bed"}
    for k in HX.KINDS:
        for e in one[k].values():
            assert e["rev"] == HX.rev_of(e)
    assert all(x["over"] and x["revs"] == {} for x in many["nights"][1:])    # nights with nothing: no revs
    assert many["kinds"]["sleep"] == [
        {"id": "orion", "label": "Orion's sleep stages", "name": "Orion"},
        {"id": "estimate", "label": "Ember & Tide's estimate from your bed's sensors", "name": "Ember & Tide"},
        {"id": "bed", "label": "Your bed: when you slept, without stages", "name": "Simulated bed"}]
    assert many["kinds"]["hr"] == many["kinds"]["resp_rate"] == [
        {"id": "bed", "label": "Your bed's sensors (simulated)", "name": "Simulated bed"}]
    # the short name the phone puts on the health store's "device" line: on every entry, and never part of the rev
    assert {src: e["name"] for src, e in one["sleep"].items()} == {"orion": "Orion", "estimate": "Ember & Tide", "bed": "Simulated bed"}
    assert one["hr"]["bed"]["name"] == one["resp_rate"]["bed"]["name"] == "Simulated bed"
    assert HX.rev_of({**one["sleep"]["orion"], "name": "Another"}) == one["sleep"]["orion"]["rev"]


async def test_a_rev_stays_the_same_across_a_restart_and_changes_when_the_staging_is_read_again(tmp_path):
    n = await morning(tmp_path)
    orion(n)
    before = listing(n)["nights"][0]["revs"]
    assert listing(n)["nights"][0]["revs"] == before
    HX._KEPT.clear()
    S._CACHE.clear()
    again = Store(tmp_path / "s.db")                                        # the server started again: the same file, nothing kept
    assert HX.listing(again, n.p1, n.c.clock.tz, n.clock.now_ts(), 3, bed_of(n))["nights"][0]["revs"] == before
    longer = [*ORION[:-1], {"start": ts("2026-11-06T06:10"), "end": ts("2026-11-06T06:35"), "stage": "awake"}]
    orion(n, longer)                                                        # the maker scored a little more of the night
    after = listing(n)["nights"][0]["revs"]
    assert after["sleep"]["orion"] != before["sleep"]["orion"]
    assert {k: v for k, v in after["sleep"].items() if k != "orion"} == {k: v for k, v in before["sleep"].items() if k != "orion"}
    assert after["hr"] == before["hr"] and after["resp_rate"] == before["resp_rate"]
    assert night(n)["sleep"]["orion"]["end"] == round(ts("2026-11-06T06:35"))


async def test_the_makers_staging_is_a_sleep_with_stages(tmp_path):
    n = await morning(tmp_path)
    orion(n)
    e = night(n)["sleep"]["orion"]
    assert e["label"] == "Orion's sleep stages"
    assert (e["start"], e["end"]) == (round(ORION[0]["start"]), round(ORION[-1]["end"]))
    assert [g["stage"] for g in e["segments"]] == ["awake", "light", "deep", "rem", "awake"]
    assert all(a["end"] <= b["start"] for a, b in zip(e["segments"], e["segments"][1:]))


async def test_a_few_minutes_of_staging_are_not_the_night_yet(tmp_path):
    n = await morning(tmp_path)
    orion(n, [{"start": ts("2026-11-05T23:40"), "end": ts("2026-11-05T23:55"), "stage": "light"}])
    assert "orion" not in night(n)["sleep"]                                 # the maker is still scoring it: nothing to write yet
    assert "orion" not in listing(n)["nights"][0]["revs"]["sleep"]


# The ids the phones really post their health-store nights under: the Android app (HealthSync.kt), the native iPhone
# app, and the older iPhone app, which adds the last 30 characters of the watch's or the app's HealthKit bundle id.
HEALTH_STORE_IDS = ("health-connect", "apple-health",
                    "healthkit-" + "com.apple.health.A1B2C3D4-E5F6-7890-ABCD-EF1234567890"[-30:], "healthkit-com.ouraring.oura")
# A watch's night that differs from the bed's on every one of the four times, by less than the three hours within which
# "Which to trust more" lets a watch's time stand for the bed's.
WATCH = [{"start": ts("2026-11-05T22:50"), "end": ts("2026-11-05T23:35"), "stage": "awake"},
         {"start": ts("2026-11-05T23:35"), "end": ts("2026-11-06T02:10"), "stage": "light"},
         {"start": ts("2026-11-06T02:10"), "end": ts("2026-11-06T03:05"), "stage": "deep"},
         {"start": ts("2026-11-06T03:05"), "end": ts("2026-11-06T06:05"), "stage": "rem"},
         {"start": ts("2026-11-06T06:05"), "end": ts("2026-11-06T06:20"), "stage": "awake"}]


def test_every_health_store_id_is_known_as_one():
    assert all(HX.from_a_health_store(x) for x in HEALTH_STORE_IDS)
    assert not any(HX.from_a_health_store(x) for x in ("orion", "oura", "estimate", "bed", "healthkit", "my-healthkit-script"))


async def test_what_came_from_a_phones_health_store_is_never_offered_back(tmp_path):
    n = await morning(tmp_path)
    for src in HEALTH_STORE_IDS:
        n.store.put_stages("p1", src, "Watch · a phone's health store", ORION, ORION[0]["start"], ORION[-1]["end"])
    for src, label in (("oura", "Oura · cloud"),):
        n.store.put_stages("p1", src, label, ORION, ORION[0]["start"], ORION[-1]["end"])
    got, many = night(n), listing(n)
    assert set(got["sleep"]) == {"oura", "estimate", "bed"}
    assert got["sleep"]["oura"]["label"] == "Oura's sleep stages"
    assert [x["id"] for x in many["kinds"]["sleep"]] == ["oura", "estimate", "bed"]
    assert set(many["nights"][0]["revs"]["sleep"]) == {"oura", "estimate", "bed"}


@pytest.mark.parametrize("trust", ["wearable", "balanced", "bed"])
@pytest.mark.parametrize("src", HEALTH_STORE_IDS)
async def test_the_beds_own_night_never_takes_a_watchs_times(tmp_path, trust, src):
    """"Your bed" is the bed's own measurements and the person's corrections, whatever "Which to trust more" says: with
    a watch's night from a phone's health store beside it, nothing that is written moves by a second. (Sleep itself
    does lean on the watch then; that is what would otherwise go back into the health store it came from.)"""
    from embertide.engine import compare
    n = await morning(tmp_path)
    n.p1.settings.autopilot.trust_more = trust
    before = night(n)
    bed = S.summarize(n.store, n.p1, D, n.c.clock.tz, n.clock.now_ts())
    n.store.put_stages("p1", src, "Pixel Watch · a phone's health store", WATCH, WATCH[0]["start"], WATCH[-1]["end"])
    shown = compare.shown_night(n.store, n.p1, D, n.c.clock.tz, n.clock.now_ts())
    if trust == "wearable":                                                 # the Sleep tab did move to the watch's times
        assert shown["fell_asleep_est"] == round(WATCH[1]["start"]) != round(bed["fell_asleep_est"])
        assert shown["woke_at"] == round(WATCH[3]["end"])
    after = night(n)
    assert after == before
    got = after["sleep"]["bed"]
    assert (got["start"], got["end"]) == (round(bed["fell_asleep_est"]), round(bed["out_at"]))
    assert got["in_bed"] == {"start": round(bed["in_bed_at"]), "end": round(bed["out_at"])}
    assert all(e["in_bed"] == got["in_bed"] for e in after["sleep"].values())
    assert listing(n)["nights"][0]["revs"] == {k: {s_: e["rev"] for s_, e in before[k].items()} for k in HX.KINDS}


async def test_the_beds_own_night_follows_a_correction_but_not_a_watch(tmp_path):
    n = await morning(tmp_path)
    n.store.put_stages("p1", "health-connect", "Pixel Watch · Health Connect", WATCH, WATCH[0]["start"], WATCH[-1]["end"])
    asleep, up = round(ts("2026-11-05T22:45")), round(ts("2026-11-06T06:40"))
    n.store.put("night_fix:p1:2026-11-05", {"asleep_at": asleep, "out_at": up, "ups_wrong": [], "ups_added": [], "stretches": []})
    bed = S.summarize(n.store, n.p1, D, n.c.clock.tz, n.clock.now_ts(), raw=True)
    got = night(n)["sleep"]["bed"]
    assert (got["start"], got["end"]) == (asleep, up)
    assert got["in_bed"] == {"start": round(bed["in_bed_at"]), "end": up}      # got in: the bed's own; got up: theirs


async def test_the_estimate_is_only_there_while_its_switch_is_on(tmp_path):
    n = await morning(tmp_path)
    n.p1.settings.bed_stage_estimate = False
    assert "estimate" not in night(n)["sleep"] and "bed" in night(n)["sleep"]
    assert [x["id"] for x in listing(n)["kinds"]["sleep"]] == ["bed"]
    n.p1.settings.bed_stage_estimate = True
    assert "estimate" in night(n)["sleep"]


async def test_a_bed_without_heart_rate_offers_no_heart_rate_or_breathing(tmp_path):
    n = await morning(tmp_path)
    plain = HX.Bed()
    many, got = listing(n, bed=plain), night(n, bed=plain)
    assert many["kinds"]["hr"] == [] and many["kinds"]["resp_rate"] == []
    assert [x["id"] for x in many["kinds"]["sleep"]] == ["bed"]             # no estimate either: it is made from the heart rate
    assert got["hr"] == {} and got["resp_rate"] == {} and set(got["sleep"]) == {"bed"}
    named = HX.Bed(hr=True, br=True, maker_stages=True, maker="Orion")
    assert HX.sources(n.store, n.p1, named, n.clock.now_ts())["hr"] == [
        {"id": "bed", "label": "Your Orion bed's sensors", "name": "Orion bed"}]
    assert HX.sources(n.store, n.p1, named, n.clock.now_ts())["sleep"][0] == {
        "id": "orion", "label": "Orion's sleep stages", "name": "Orion"}        # before its first night
    assert HX.bed_name(HX.Bed()) == "Bed"


async def test_a_correction_changes_the_times_the_readings_and_the_rev(tmp_path):
    n = await morning(tmp_path)
    before = night(n)
    up = round(ts("2026-11-06T05:00"))
    n.store.put("night_fix:p1:2026-11-05", {"out_at": up, "ups_wrong": [], "ups_added": [], "stretches": []})
    after = night(n)
    assert after["sleep"]["bed"]["end"] == up and after["sleep"]["bed"]["in_bed"]["end"] == up
    assert max(t for t, _ in after["hr"]["bed"]["points"]) <= up < max(t for t, _ in before["hr"]["bed"]["points"])
    for k in ("sleep", "hr", "resp_rate"):
        assert after[k]["bed"]["rev"] != before[k]["bed"]["rev"]
    # "that was the pet" for an hour: its heart rate is not written as the person's
    a, b = round(ts("2026-11-06T01:00")), round(ts("2026-11-06T02:00"))
    n.store.put("night_fix:p1:2026-11-05", {"ups_wrong": [], "ups_added": [], "stretches": [{"start": a, "end": b, "who": "pet", "pet": None}]})
    pts = night(n)["hr"]["bed"]["points"]
    assert pts and not [t for t, _ in pts if a <= t <= b - 60]
    assert [t for t, _ in before["hr"]["bed"]["points"] if a <= t <= b - 60]


def test_segments_are_cut_to_the_time_in_bed_and_around_what_was_the_pet():
    segs = [{"start": 0, "end": 300, "stage": "awake"}, {"start": 300, "end": 900, "stage": "light"},
            {"start": 900, "end": 1500, "stage": "deep"}, {"start": 1500, "end": 2100, "stage": "light"}]
    assert HX.cut_segments(segs, 120, 2000) == [
        {"start": 120, "end": 300, "stage": "awake"}, {"start": 300, "end": 900, "stage": "light"},
        {"start": 900, "end": 1500, "stage": "deep"}, {"start": 1500, "end": 2000, "stage": "light"}]
    # a stretch that was the pet leaves a gap: a segment across its edge is cut there, one wholly inside it goes
    assert HX.cut_segments(segs, 0, 2100, [(600.0, 1000.0), (1400.4, 1600.0)]) == [
        {"start": 0, "end": 300, "stage": "awake"}, {"start": 300, "end": 600, "stage": "light"},
        {"start": 1000, "end": 1400, "stage": "deep"}, {"start": 1600, "end": 2100, "stage": "light"}]
    assert HX.cut_segments(segs, 0, 2100, [(0.0, 5000.0)]) == []
    assert HX.cut_segments(segs, 400, 400) == []
    assert HX.cut_segments(segs, 0, 2100) == segs and HX.cut_segments(segs, 0, 2100) is not segs


async def test_the_estimate_lies_inside_the_time_in_bed_also_a_corrected_one(tmp_path):
    n = await morning(tmp_path)
    orion(n)
    before = night(n)["sleep"]
    est = before["estimate"]
    # made from the bed's sensors in five-minute blocks: it never reaches past the time in bed
    assert est["in_bed"]["start"] <= est["start"] and est["end"] <= est["in_bed"]["end"]
    a, b = round(ts("2026-11-05T23:07")), round(ts("2026-11-06T05:03"))
    n.store.put("night_fix:p1:2026-11-05", {"in_bed_at": a, "out_at": b, "ups_wrong": [], "ups_added": [], "stretches": []})
    got = night(n)["sleep"]
    est = got["estimate"]
    assert est["in_bed"] == {"start": a, "end": b} and (est["start"], est["end"]) == (a, b)
    assert all(a <= g["start"] < g["end"] <= b for g in est["segments"])
    assert est["segments"] == HX.clean_segments(est["segments"], a, b) and est["rev"] != before["estimate"]["rev"]
    # like the bed's own sleep and its readings: all inside what they corrected it to
    assert (got["bed"]["start"], got["bed"]["end"]) == (a, b)
    hr = night(n)["hr"]["bed"]["points"]
    assert a - 60 < hr[0][0] and hr[-1][0] <= b
    # the maker's staging is not the bed's sensors: it stays whole, as Sleep shows it for that night
    assert got["orion"]["segments"] == before["orion"]["segments"] and len(got["orion"]["segments"]) == len(ORION)
    assert (got["orion"]["start"], got["orion"]["end"]) == (round(ORION[0]["start"]), round(ORION[-1]["end"]))
    assert got["orion"]["in_bed"] == {"start": a, "end": b}


async def test_the_estimate_claims_no_sleep_in_a_stretch_marked_as_the_pet(tmp_path):
    n = await morning(tmp_path)
    before = night(n)["sleep"]["estimate"]
    a, b = round(ts("2026-11-06T01:02")), round(ts("2026-11-06T02:01"))
    assert [g for g in before["segments"] if g["start"] < b and g["end"] > a and g["stage"] != "awake"]
    n.store.put("night_fix:p1:2026-11-05", {"ups_wrong": [], "ups_added": [], "stretches": [
        {"start": a, "end": b, "who": "pet", "pet": None}, {"start": round(ts("2026-11-06T03:00")), "end": round(ts("2026-11-06T03:30")), "who": "me", "pet": None}]})
    est = night(n)["sleep"]["estimate"]
    assert not [g for g in est["segments"] if g["start"] < b and g["end"] > a]
    assert [g for g in est["segments"] if g["end"] == a] and [g for g in est["segments"] if g["start"] == b]
    # "that was me" takes nothing away
    me0, me1 = round(ts("2026-11-06T03:00")), round(ts("2026-11-06T03:30"))
    assert [g for g in est["segments"] if g["start"] < me1 and g["end"] > me0]
    assert est["rev"] != before["rev"] and (est["start"], est["end"]) == (before["start"], before["end"])
    # a pet for the whole night: nothing of the estimate is left to write
    lo, hi = before["in_bed"]["start"], before["in_bed"]["end"]
    n.store.put("night_fix:p1:2026-11-05", {"ups_wrong": [], "ups_added": [], "stretches": [{"start": lo - 600, "end": hi + 600, "who": "pet", "pet": None}]})
    assert "estimate" not in night(n)["sleep"]


async def test_a_night_still_going_on_has_nothing_to_write(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:00")
    n.present("left", True)
    await n.until("2026-11-06T02:00", dt=120)
    got = night(n)
    assert got["over"] is False and got["sleep"] == {} and got["hr"] == {} and got["resp_rate"] == {}
    assert listing(n)["nights"][0] == {"date": "2026-11-05", "over": False, "revs": {}}


async def test_an_away_night_has_nothing_to_write(tmp_path):
    n = await morning(tmp_path)
    orion(n)
    n.store.put("away_log:p1", [[ts("2026-11-05T18:00"), ts("2026-11-06T10:00")]])
    got = night(n)
    assert got["over"] is True and got["sleep"] == {} and got["hr"] == {} and got["resp_rate"] == {}
    assert listing(n)["nights"][0]["revs"] == {}


async def test_slept_away_with_a_ring_has_its_stages_and_nothing_from_the_bed(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:00")
    await n.until("2026-11-06T08:30", dt=120)                               # nobody in the bed all night
    n.store.put_stages("p1", "oura", "Oura · cloud", ORION, ORION[0]["start"], ORION[-1]["end"])
    got = night(n)
    assert set(got["sleep"]) == {"oura"} and got["sleep"]["oura"]["in_bed"] is None
    assert got["hr"] == {} and got["resp_rate"] == {}


async def test_no_rhythm_for_that_date_is_no_night(tmp_path):
    n = await morning(tmp_path)
    n.p1.rhythms.clear()
    assert night(n) is None and listing(n)["nights"] == []


async def test_nights_never_share_a_second(tmp_path):
    n = await morning(tmp_path)
    now, tz = n.clock.now_ts(), n.c.clock.tz
    spans = [HX.night_span(n.p1, D + timedelta(days=i), tz, now) for i in range(-3, 4)]
    assert all(a[1] <= b[0] for a, b in zip(spans, spans[1:])) and all(a[0] < a[1] for a in spans)
    # staging that runs on into the next evening stops where the next night begins
    late = [*ORION, {"start": ts("2026-11-06T06:25"), "end": ts("2026-11-06T23:30"), "stage": "light"}]
    orion(n, late)
    n.clock.jump_to(ts("2026-11-07T12:30"))
    this, nxt = night(n), HX.night_span(n.p1, D + timedelta(days=1), tz, n.clock.now_ts())
    assert this["sleep"]["orion"]["end"] == this["span"]["end"] == nxt[0]


# ───────────── finished nights are kept, and never stale ─────────────

async def test_a_finished_night_is_worked_out_once_until_something_changes(tmp_path, monkeypatch):
    n = await morning(tmp_path)
    n.clock.jump_to(ts("2026-11-06T16:00"))                                 # the night's window is past
    calls, real = [], HX._night
    monkeypatch.setattr(HX, "_night", lambda *a, **k: calls.append(1) or real(*a, **k))

    def fresh() -> bool:
        calls.clear()
        night(n)
        return bool(calls)
    assert fresh()
    first = night(n)
    assert not fresh() and night(n) == first
    night(n)["sleep"].clear()                                               # a caller can't spoil what is kept
    assert night(n) == first
    orion(n)
    assert fresh() and not fresh()                                          # the maker's staging arrived
    n.store.put("night_fix:p1:2026-11-05", {"out_at": round(ts("2026-11-06T05:00")), "ups_wrong": [], "ups_added": [], "stretches": []})
    assert fresh() and not fresh()                                          # "Fix this night"
    n.p1.settings.bed_stage_estimate = False
    assert fresh() and not fresh()
    n.p1.settings.autopilot.trust_more = "bed"
    assert fresh() and not fresh()
    n.store.put("away_log:p1", [[ts("2026-11-05T18:00"), ts("2026-11-06T10:00")]])
    assert fresh() and not fresh()                                          # marked away afterwards
    n.store.event(ts("2026-11-06T02:00"), "hot_flash", "p1", "app", minutes=15)
    assert fresh() and not fresh()                                          # something recorded inside the night
    n.p1.rhythms[0].schedule.wake = "07:30"
    assert fresh() and not fresh()                                          # the rhythm
    calls.clear()
    night(n, bed=HX.Bed())
    assert calls                                                            # another bed


async def test_a_night_whose_window_is_still_open_is_never_kept(tmp_path, monkeypatch):
    n = await morning(tmp_path)                                             # 08:30: up, but the window runs on
    calls, real = [], HX._night
    monkeypatch.setattr(HX, "_night", lambda *a, **k: calls.append(1) or real(*a, **k))
    night(n)
    night(n)
    assert len(calls) == 2


async def test_a_nights_history_is_read_no_more_often_than_the_sleep_list_reads_it(tmp_path, monkeypatch):
    """The cost guard: the Sleep list reads a finished night's history twice (the chosen times, the stage estimate) once
    its summary is kept. The export reads it no more often, and not at all once the night itself is kept."""
    n = await morning(tmp_path)
    n.clock.jump_to(ts("2026-11-06T16:00"))
    reads, real = [], n.store.history
    monkeypatch.setattr(n.store, "history", lambda *a, **k: reads.append(1) or real(*a, **k))

    def cost() -> int:
        reads.clear()
        night(n)
        return len(reads)
    S._CACHE.clear()
    HX._KEPT.clear()
    assert cost() == 3                                                      # nothing kept yet: the summary's own read as well
    HX._KEPT.clear()
    assert cost() == 2
    assert cost() == 0


# ───────────── the two routes ─────────────

def _app(tmp_path):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, False
    return TestClient(create_app(cfg))


def _a_night(c, d="2026-11-05"):
    """A night in the app's own store: in bed 22:30 to 06:30, then the clock moved to the next afternoon."""
    ctl = c.app.state.notifier.c
    day = date.fromisoformat(d)
    t, end, rows = ts(f"{d}T22:30"), ts(f"{(day + timedelta(days=1)).isoformat()}T06:30"), []
    while t <= end:
        rows.append((t, "left", 1, 18.0, 18.1, 1, 55 + int(t // 600) % 5, 14, 0, 18.0, "deep", 1, "p1"))
        t += 15
    ctl.store.telemetry(rows)
    nxt = (day + timedelta(days=1)).isoformat()
    assert c.post("/api/sim", json={"jump_to": f"{nxt}T15:00", "scripted": False}, headers=H).status_code == 200
    return ctl


def test_both_routes_answer_with_the_same_revs(tmp_path):
    with _app(tmp_path) as c:
        _a_night(c)
        many = c.get("/api/people/p1/health-export?days=3").json()
        assert [x["date"] for x in many["nights"]] == ["2026-11-06", "2026-11-05", "2026-11-04"]
        assert many["nights"][0] == {"date": "2026-11-06", "over": False, "revs": {}}      # tonight hasn't happened yet
        revs = many["nights"][1]["revs"]
        assert set(revs) == {"sleep", "hr", "resp_rate"} and many["nights"][1]["over"] is True
        one = c.get("/api/people/p1/health-export/night?date=2026-11-05").json()
        assert {k: {s: e["rev"] for s, e in one[k].items()} for k in ("sleep", "hr", "resp_rate")} == revs
        assert one["hr"]["bed"]["points"][0][1] in range(55, 60) and one["resp_rate"]["bed"]["points"][0][1] == 14.0
        assert len(c.get("/api/people/p1/health-export?days=500").json()["nights"]) == 30   # at most 30 nights
        assert len(c.get("/api/people/p1/health-export?days=0").json()["nights"]) == 1
        assert len(c.get("/api/people/p1/health-export").json()["nights"]) == 7


def test_the_routes_fail_the_way_the_night_route_does(tmp_path):
    with _app(tmp_path) as c:
        for path in ("/api/people/p1/night", "/api/people/p1/health-export/night"):
            assert c.get(f"{path}?date=yesterday").status_code == 400
            assert c.get(f"{path.replace('p1', 'nobody')}?date=2026-11-05").status_code == 404
        assert c.get("/api/people/nobody/health-export").status_code == 404
        ctl = c.app.state.notifier.c
        ctl.person("p1").rhythms.clear()
        for path in ("/api/people/p1/night", "/api/people/p1/health-export/night"):
            r = c.get(f"{path}?date=2026-11-05")
            assert r.status_code == 404 and r.json()["detail"] == "no rhythm for that night"
        assert c.get("/api/people/p1/health-export").json()["nights"] == []


def test_the_routes_never_ask_the_bed_makers_cloud(tmp_path):
    with _app(tmp_path) as c:
        ctl = _a_night(c)
        asked = []

        async def fetch_stages(day, zone=None, window=None):
            asked.append(day)
            return []
        ctl.driver.fetch_stages = fetch_stages
        assert c.get("/api/people/p1/health-export?days=3").status_code == 200
        assert c.get("/api/people/p1/health-export/night?date=2026-11-05").status_code == 200
        assert asked == []
        assert [x["id"] for x in c.get("/api/people/p1/health-export").json()["kinds"]["sleep"]][0] == "orion"   # offered, though
        assert c.get("/api/people/p1/stages?date=2026-11-05").status_code == 200
        assert asked == ["2026-11-05"]                                      # (opening the night on Sleep does ask)


@pytest.mark.parametrize("path", ["/health-export", "/health-export?days=30", "/health-export/night", "/health-export/night?date=2026-11-05"])
def test_a_persons_export_is_theirs_and_the_owners_only(tmp_path, path):
    from test_device_tokens import PW, cfg_for, mint, session_for
    from embertide import auth_api
    with TestClient(create_app(cfg_for(tmp_path)), client=("127.0.0.1", 50000)) as c:
        code = auth_api.current_setup_code(c)
        assert c.post("/api/auth/setup", json={"username": "alex", "password": PW, "person": "p1", "setup_code": code}).status_code == 200
        for name, person, role in (("sam", "p2", "sleeper"), ("vic", "p2", "viewer"), ("val", None, "viewer")):
            code = c.post("/api/auth/invites", json={"person": person, "role": role}, headers=H).json()["code"]
            assert TestClient(c.app).post("/api/auth/accept", json={"code": code, "username": name, "password": PW}).status_code == 200
        s = {name: session_for(c, name) for name in ("alex", "sam", "vic", "val")}
        bare = TestClient(c.app)
        get = lambda who, pid: bare.get(f"/api/people/{pid}{path}", headers=who).status_code  # noqa: E731
        assert get(s["alex"], "p1") == 200 and get(s["alex"], "p2") == 200            # the owner: everyone's, as with /night
        assert get(s["sam"], "p2") == 200 and get(s["sam"], "p1") == 403              # a sleeper: their own only
        assert get(s["vic"], "p2") == 200 and get(s["vic"], "p1") == 403              # view-only on one side: that side only
        assert get(s["val"], "p1") == 403 and get(s["val"], "p2") == 403              # view-only for nobody: nobody's
        assert get({}, "p1") == 401
        for who in ("alex", "sam"):                                                    # device keys: never, not even the owner's
            for scope in ("phone", "watch"):
                k, _ = mint(c, s[who], scope)
                assert get(k, "p1") == 403 and get(k, "p2") == 403
        # exactly as the night itself
        night_path = "/night" if "night" in path else "/nights"
        for who, pid in ((s["sam"], "p1"), (s["sam"], "p2"), (s["vic"], "p1"), (s["val"], "p2")):
            assert bare.get(f"/api/people/{pid}{night_path}", headers=who).status_code == get(who, pid)


def test_the_time_zone_offset_is_the_nights_own(tmp_path):
    from zoneinfo import ZoneInfo
    from embertide.seed import default_household
    p = default_household().people[0]
    st = Store(tmp_path / "s.db")
    summer = HX.night(st, p, date(2026, 7, 1), ZoneInfo("America/New_York"), datetime(2026, 7, 3).timestamp(), HX.Bed())
    winter = HX.night(st, p, date(2026, 12, 1), ZoneInfo("America/New_York"), datetime(2026, 12, 3).timestamp(), HX.Bed())
    assert (summer["utc_offset_s"], winter["utc_offset_s"]) == (-4 * 3600, -5 * 3600)
