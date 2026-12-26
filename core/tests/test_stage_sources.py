"""Which sleep stages Sleep shows: a watch, a ring or the bed maker's own staging first; the bed's rough estimate only
when there is nothing better, and not at all when the person turned it off. With the maker's staging and no watch,
the night's "fell asleep" and "asleep" come from it too."""
from datetime import date

from embertide.engine import compare as C
from embertide.engine.stages import collect, shown
from embertide.engine.summary import night_window, summarize
from test_autopilot_suite import ts
from test_notify_review import morning

D = date(2026, 11, 5)
ORION = [{"start": ts("2026-11-05T22:25"), "end": ts("2026-11-05T23:40"), "stage": "awake"},
         {"start": ts("2026-11-05T23:40"), "end": ts("2026-11-06T02:00"), "stage": "light"},
         {"start": ts("2026-11-06T02:00"), "end": ts("2026-11-06T03:00"), "stage": "deep"},
         {"start": ts("2026-11-06T03:00"), "end": ts("2026-11-06T06:10"), "stage": "rem"},
         {"start": ts("2026-11-06T06:10"), "end": ts("2026-11-06T06:25"), "stage": "awake"}]


def _kinds(n):
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    return [x["kind"] for x in shown(collect(n.store, n.p1, *win), n.p1)]


def _orion(n):
    n.store.put_stages("p1", "orion", "Orion · cloud sleep staging", ORION, ORION[0]["start"], ORION[-1]["end"])


async def test_the_bed_estimate_shows_when_there_is_nothing_better(tmp_path):
    n = await morning(tmp_path)
    assert _kinds(n) == ["estimate"]


async def test_the_bed_estimate_steps_aside_for_the_makers_staging(tmp_path):
    n = await morning(tmp_path)
    _orion(n)
    assert _kinds(n) == ["orion"]


async def test_a_watch_comes_first_and_the_estimate_is_left_out(tmp_path):
    n = await morning(tmp_path)
    _orion(n)
    n.store.put_stages("p1", "hc", "Watch", ORION, ORION[0]["start"], ORION[-1]["end"])
    assert _kinds(n) == ["wearable", "orion"]


async def test_trusting_the_bed_more_keeps_its_estimate(tmp_path):
    n = await morning(tmp_path)
    _orion(n)
    n.p1.settings.autopilot.trust_more = "bed"
    assert _kinds(n) == ["orion", "estimate"]


async def test_the_bed_estimate_can_be_turned_off(tmp_path):
    n = await morning(tmp_path)
    n.p1.settings.bed_stage_estimate = False
    assert _kinds(n) == []                                # nothing better that night: no stages rather than a guess
    _orion(n)
    assert _kinds(n) == ["orion"]
    n.p1.settings.autopilot.trust_more = "bed"
    assert _kinds(n) == ["orion"]                         # off is off


async def test_totals_without_a_timeline_do_not_replace_the_estimate(tmp_path):
    n = await morning(tmp_path)
    src = [{"id": "whoop", "label": "WHOOP", "kind": "summary", "segments": [], "totals": {"light": 200}},
           {"id": "estimate", "label": "x", "kind": "estimate", "segments": [{"start": 0, "end": 300, "stage": "light"}], "totals": {}}]
    assert [x["kind"] for x in shown(src, n.p1)] == ["summary", "estimate"]


async def test_the_makers_staging_leads_the_nights_numbers(tmp_path):
    n = await morning(tmp_path)
    now, tz = n.clock.now_ts(), n.c.clock.tz
    bed = summarize(n.store, n.p1, D, tz, now)
    _orion(n)
    got = C.lean_summary(n.store, n.p1, summarize(n.store, n.p1, D, tz, now), tz, now)
    assert got["times_from"] == "orion"
    assert got["fell_asleep_est"] == ts("2026-11-05T23:40")
    assert got["settled_min"] == 140 + 60 + 190            # light + deep + REM, as the maker scored it
    assert got["time_to_settle_min"] == round((ts("2026-11-05T23:40") - bed["in_bed_at"]) / 60)
    assert got["in_bed_at"] == bed["in_bed_at"] and got["out_at"] == bed["out_at"]      # in and out stay the bed's
    assert got["bed_times"]["fell_asleep_est"] == bed["fell_asleep_est"]


async def test_trusting_the_bed_or_a_correction_keeps_their_numbers(tmp_path):
    n = await morning(tmp_path)
    now, tz = n.clock.now_ts(), n.c.clock.tz
    bed = summarize(n.store, n.p1, D, tz, now)
    _orion(n)
    n.p1.settings.autopilot.trust_more = "bed"
    got = C.lean_summary(n.store, n.p1, summarize(n.store, n.p1, D, tz, now), tz, now)
    assert got.get("times_from") != "orion" and got["fell_asleep_est"] == bed["fell_asleep_est"]
    n.p1.settings.autopilot.trust_more = "wearable"
    mine = ts("2026-11-05T23:05")
    n.store.put(f"night_fix:{n.p1.id}:{D.isoformat()}", {"asleep_at": mine})          # "Fix this night"
    got = C.lean_summary(n.store, n.p1, summarize(n.store, n.p1, D, tz, now), tz, now)
    assert got["fell_asleep_est"] == mine and got["settled_min"] == 390


async def test_a_few_minutes_of_staging_are_not_a_night(tmp_path):
    n = await morning(tmp_path)
    now, tz = n.clock.now_ts(), n.c.clock.tz
    bed = summarize(n.store, n.p1, D, tz, now)
    short = [{"start": ts("2026-11-06T01:00"), "end": ts("2026-11-06T01:20"), "stage": "light"}]
    n.store.put_stages("p1", "orion", "Orion · cloud sleep staging", short, short[0]["start"], short[-1]["end"])
    got = C.lean_summary(n.store, n.p1, summarize(n.store, n.p1, D, tz, now), tz, now)
    assert got.get("times_from") != "orion" and got["settled_min"] == bed["settled_min"]
    # ... and neither is the second half alone, while the maker hasn't scored the first yet
    half = [{"start": ts("2026-11-06T04:30"), "end": ts("2026-11-06T06:20"), "stage": "light"}]
    n.store.put_stages("p1", "orion", "Orion · cloud sleep staging", half, half[0]["start"], half[-1]["end"])
    assert bed["settled_min"] > 220
    got = C.lean_summary(n.store, n.p1, summarize(n.store, n.p1, D, tz, now), tz, now)
    assert got.get("times_from") != "orion" and got["fell_asleep_est"] == bed["fell_asleep_est"]


def test_the_sleep_screen_gets_the_makers_night_and_the_setting(tmp_path):
    """Through the API, as the Sleep screen asks: Orion's staging alone is offered and leads the numbers; the week's
    bar agrees; with nothing better the estimate shows until it is turned off in the person's settings."""
    from datetime import datetime, timedelta

    from test_api import client

    with client(tmp_path) as c:
        ctl = c.app.state.et_state.controller
        tz = ctl.clock.tz
        c.post("/api/sim", json={"jump_to": "2026-11-06T14:00"})
        p1 = ctl.household.people[0]
        base = datetime(2026, 11, 5, 23, 20, tzinfo=tz)
        ctl.store.telemetry([((base + timedelta(minutes=m)).timestamp(), p1.zone, 1, 19.0, 19.0, 1, 60, 14, 0, 19.0, "deep", 1, p1.id)
                             for m in range(7 * 60 + 11)])
        ctl.store.event((base + timedelta(minutes=1)).timestamp(), "rhythm_started", person=p1.id)
        night = c.get("/api/people/p1/night?date=2026-11-05").json()
        assert night["stages"]["kind"] == "estimate" and night.get("times_from") != "orion"
        assert "Using the bed for stages" in night["compare"]["using"]
        assert [x["kind"] for x in c.get("/api/people/p1/stages?date=2026-11-05").json()] == ["estimate"]

        asleep = (base + timedelta(minutes=95)).timestamp()                     # 00:55, as the maker scored it
        end = (base + timedelta(minutes=425)).timestamp()
        ctl.store.put_stages(p1.id, "orion", "Orion · cloud sleep staging",
                             [{"start": base.timestamp(), "end": asleep, "stage": "awake"},
                              {"start": asleep, "end": end, "stage": "light"}], base.timestamp(), end)
        night = c.get("/api/people/p1/night?date=2026-11-05").json()
        assert night["stages"]["kind"] == "orion" and night["times_from"] == "orion"
        assert night["fell_asleep_est"] == asleep and night["settled_min"] == 330
        assert night["bed_times"]["fell_asleep_est"] != asleep
        assert [x["kind"] for x in c.get("/api/people/p1/stages?date=2026-11-05").json()] == ["orion"]
        assert "Using Orion's own sleep staging for sleep and stages" in night["compare"]["using"]
        bar = next(x for x in c.get("/api/people/p1/nights?count=7").json() if x["date"] == "2026-11-05")
        assert bar["settled_min"] == night["settled_min"]

        assert c.patch("/api/people/p1/settings", json={"bed_stage_estimate": False}).status_code == 200
        ctl.store.put_stages(p1.id, "orion", "Orion · cloud sleep staging", [], base.timestamp(), end)   # the maker has nothing
        night = c.get("/api/people/p1/night?date=2026-11-05").json()
        assert night["stages"] is None and c.get("/api/people/p1/stages?date=2026-11-05").json() == []
        assert not any("for stages" in u for u in night["compare"]["using"])
