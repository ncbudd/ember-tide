"""In bed at or after the usual bedtime (engine/night.py `_late_tick`): "Deep" comes in-bed + 40 min as always, unless
- a sign of sleep comes first: then it counts from the sign;
- movement or a bedroom light shows they're still awake when it is due: then it waits, 40 more minutes at most.

Alex is on the left (p1). Work-night rhythm: bed 22:30, Deep = in bed + 40, Late night 03:00, wake 07:00 (warm from 06:30)."""

import random
from datetime import date

import pytest

from embertide.engine.rhythm import late_wait_room, pick_rhythm, resolve
from embertide.engine.sleepsign import awake_sign
from sim_edges import TZ, household
from simnight import Plan, Sim, hm, ts
from test_sim_night_sleepsign import anchors, deep_from, phase

NIGHT = date(2026, 11, 5)


def tossing(plan: Plan, a: str, b: str) -> Plan:
    """Awake and moving about in bed (sitting up, turning, talking): about half the readings show movement."""
    def on(r):
        real, rnd = r.bed._sensor, random.Random(5)

        def sensor(name, t, done):
            f = real(name, t, done)
            if r.tossing and name == "left" and r.bed.z["left"].occupied:
                f.status, f.hr = rnd.choice([0, 4]), 74
            return f
        r.tossing = True
        r.bed._sensor = sensor
    return plan.at(a, on).at(b, lambda r: setattr(r, "tossing", False))


def light(r, on: bool | None):
    if "lamp" not in r.devs:
        r.add("light", None, role="light", sid="lamp")
    r.devs["lamp"].set(None if on is None else float(on))


def in_bed(r):
    return r.events("rhythm_started", "p1")[0]["in_bed"]


async def run(tmp_path, plan, until="2026-11-06T01:30", start="2026-11-05T22:35", **kw):
    r = Sim(tmp_path, start, **kw)
    r.dt = 30.0
    await r.run(until, script=plan)
    return r


def mins(r, a="2026-11-05T22:40", b="2026-11-06T02:30"):
    """Minutes from getting in until Deep showed."""
    for t, row in r.rec:
        if ts(a) <= t < ts(b) and row["p1"][2] == "deep":
            return (t - in_bed(r)) / 60
    return None


# ───────────── the rule, over whole simulated nights ─────────────
async def test_nothing_known_is_as_always(tmp_path):
    r = await run(tmp_path, Plan().sleep("left", "23:00", "06:50"))
    assert 40 <= mins(r) <= 42 and anchors(r) == []


async def test_reading_quietly_says_nothing_so_deep_comes_as_always(tmp_path):
    plan = Plan().sleep("left", "23:00", "06:50").at("23:00", lambda r: r.bed.reading.update(left=True))
    r = await run(tmp_path, plan)
    assert 40 <= mins(r) <= 42


async def test_moving_about_holds_deep_until_they_lie_still(tmp_path):
    r = await run(tmp_path, tossing(Plan().sleep("left", "23:00", "06:50"), "23:05", "23:55"))
    assert 55 <= mins(r) <= 68                                    # not at 40; soon after they went quiet
    (_, why), = anchors(r)
    assert why == "quiet"


async def test_a_light_left_on_holds_it_40_more_minutes_at_most(tmp_path):
    r = await run(tmp_path, Plan().sleep("left", "23:00", "06:50").at("22:36", lambda r: light(r, True)))
    if anchors(r) and anchors(r)[0][1] == "settled":
        assert mins(r) <= 82
    else:
        assert 79 <= mins(r) <= 82 and [w for _, w in anchors(r)] == ["held_long"]


async def test_lights_off_before_deep_counts_the_wait_from_then(tmp_path):
    plan = Plan().sleep("left", "23:00", "06:50").at("22:36", lambda r: light(r, True)).at("23:20", lambda r: light(r, False))
    r = await run(tmp_path, plan)
    assert [w for _, w in anchors(r)] == ["lights_off"]
    assert 58 <= mins(r) <= 63                                    # 20 + the usual 40


async def test_lights_off_while_held_never_goes_past_the_limit(tmp_path):
    plan = Plan().sleep("left", "23:00", "06:50").at("22:36", lambda r: light(r, True)).at("23:50", lambda r: light(r, False))
    plan.at("23:00", lambda r: r.bed.reading.update(left=True))
    r = await run(tmp_path, plan)
    assert [w for _, w in anchors(r)] == ["lights_off"] and 79 <= mins(r) <= 82


async def test_a_deep_that_started_is_never_pulled_back(tmp_path):
    plan = tossing(Plan().sleep("left", "23:00", "06:50"), "23:45", "00:30")
    plan.at("23:50", lambda r: light(r, True)).at("00:00", lambda r: light(r, False))
    r = await run(tmp_path, plan)
    assert 40 <= mins(r) <= 42
    after = {row["p1"][2] for t, row in r.rec if ts("2026-11-05T23:44") <= t}
    assert after == {"deep"} and anchors(r) == []


async def test_the_setting_off_and_the_schedule_start_are_unchanged(tmp_path):
    r = Sim(tmp_path, "2026-11-05T22:35")
    r.dt = 30.0
    for rh in r.hh.people[0].rhythms:
        rh.schedule.wait_for_sleep = False
    await r.run("2026-11-06T00:30", script=tossing(Plan().sleep("left", "23:00", "06:50"), "23:05", "00:30"))
    assert 40 <= mins(r) <= 42 and anchors(r) == []


async def test_a_restart_while_held_keeps_waiting_and_the_limit(tmp_path):
    r = Sim(tmp_path, "2026-11-05T22:35")
    r.dt = 30.0
    plan = Plan().sleep("left", "23:00", "06:50").at("22:36", lambda r: light(r, True)).at("23:00", lambda r: r.bed.reading.update(left=True))
    await r.run("2026-11-05T23:50", script=plan)
    e = r.e(r.p1)
    assert e.waiting_for_sleep() and e.next_info(r.clock.now_ts())["when_settled"]
    assert next(p for p in r.c.snapshot()["people"] if p["id"] == "p1")["night"]["sleep"]["waiting"] is True
    r.crash()
    await r.run("2026-11-05T23:54", script=plan)
    r.boot()
    assert r.e(r.p1).s.late_wait == "held"
    await r.run("2026-11-06T00:30", script=plan)
    assert 79 <= mins(r) <= 83
    r.boot()
    await r.run("2026-11-06T00:40", script=plan)
    assert phase(r, "2026-11-06T00:35") == "deep"


async def test_before_it_is_due_the_plan_shows_the_usual_time(tmp_path):
    r = await run(tmp_path, Plan().sleep("left", "23:00", "06:50"), until="2026-11-05T23:20")
    e = r.e(r.p1)
    nx = e.next_info(r.clock.now_ts())
    assert nx["phase"] == "deep" and "when_settled" not in nx and nx["at"] == pytest.approx(in_bed(r) + 2400, abs=5)
    assert not e.waiting_for_sleep()


async def test_the_story_says_why_deep_came_later(tmp_path):
    r = await run(tmp_path, tossing(Plan().sleep("left", "23:00", "06:50"), "23:05", "23:55"))
    line, = [m["text"] for m in r.summary(r.p1)["moments"] if m["kind"] == "sleep"]
    assert "still awake" in line


async def test_a_sign_right_after_getting_in_is_not_worth_a_story_line(tmp_path):
    plan = Plan().sleep("left", "23:00", "06:50").at("22:36", lambda r: light(r, True)).at("23:07", lambda r: light(r, False))
    r = await run(tmp_path, plan)
    assert len(anchors(r)) == 1 and not [m for m in r.summary(r.p1)["moments"] if m["kind"] == "sleep"]


@pytest.mark.parametrize("get_in", ["22:40", "00:30", "02:00", "03:30"])
async def test_the_warm_wake_never_moves(tmp_path, get_in):
    plan = tossing(Plan().sleep("left", get_in, "06:55").at("22:36", lambda r: light(r, True)), get_in, "05:00")
    r = await run(tmp_path, plan, until="2026-11-06T06:45")
    assert phase(r, "2026-11-06T06:27") != "wake" and phase(r, "2026-11-06T06:32") == "wake"
    seen = [row["p1"][2] for t, row in r.rec if row["p1"][2] not in (None, "wind_down")]
    order = [p for i, p in enumerate(seen) if i == 0 or seen[i - 1] != p]
    assert order == ["fall_asleep", "deep", "late", "wake"], order


# ───────────── the layout ─────────────
def night(in_bed_at, extra=0.0, wake=None, **sched):
    rh = pick_rhythm(household().people[0].rhythms, NIGHT)
    for k, v in sched.items():
        setattr(rh.schedule, k, v)
    t = ts(in_bed_at)
    n = resolve(rh, NIGHT, TZ, in_bed=t, wake=wake, sleep_at=t + extra)
    return rh, n, {p.id: p.start for p in n.phases}


@pytest.mark.parametrize("get_in", ["2026-11-05T22:30", "2026-11-05T23:15", "2026-11-06T01:00", "2026-11-06T02:00",
                                     "2026-11-06T02:35", "2026-11-06T03:30", "2026-11-06T04:45", "2026-11-06T05:50"])
def test_deep_moves_smoothly_and_nothing_is_skipped(get_in):
    rh, _, s0 = night(get_in)
    due, room = late_wait_room(rh, NIGHT, TZ, ts(get_in))
    assert due == s0["deep"] and 0 <= room <= 2400
    for extra in range(0, 3000, 60):
        _, _, s = night(get_in, extra)
        assert s["deep"] == pytest.approx(due + min(extra, room), abs=1)
        assert s["fall_asleep"] == s0["fall_asleep"] and s["wake"] == s0["wake"]
        assert s["deep"] < s["late"] < s["wake"]


def test_the_wait_takes_at_most_a_third_of_a_short_night():
    rh, _, s = night("2026-11-06T03:30", 2400)
    assert s["deep"] <= ts("2026-11-06T03:30") + (s["wake"] - ts("2026-11-06T03:30")) / 3 + 1


def test_early_arrivals_are_laid_out_as_before():
    rh, _, s = night("2026-11-05T21:00", 5400)
    assert s["deep"] == ts("2026-11-05T22:30") + 2400
    assert late_wait_room(rh, NIGHT, TZ, ts("2026-11-05T21:00")) is None


# ───────────── what counts as awake ─────────────
def rows(share, n=40, now=10_000.0, occupied=1):
    k = round(n * share)
    return [{"ts": now - 15 * i, "occupied": occupied, "status": 4 if i < k else 0} for i in range(n)][::-1]


def test_what_counts_as_awake():
    now = 10_000.0
    assert awake_sign(rows(0.4), now, None) == "moving" and awake_sign([], now, True) == "light"
    assert awake_sign(rows(0.1), now, False) is None               # turning over now and then
    assert awake_sign(rows(0.5, n=6), now, None) is None           # too little to go on
    assert awake_sign(rows(0.5, occupied=0), now, None) is None    # nobody there
    assert awake_sign([dict(x, ts=x["ts"] - 900) for x in rows(0.5)], now, None) is None


async def test_a_dog_moving_on_the_side_is_not_them_being_awake(tmp_path):
    """A pet was suspected on this side this evening: movement there may be the dog's, so Deep comes as always."""
    from embertide.engine.controller import PET_RECENT_S
    r = Sim(tmp_path, "2026-11-05T22:35")
    r.dt = 30.0
    plan = tossing(Plan().sleep("left", "23:00", "06:50"), "23:05", "23:55")
    plan.at("22:50", lambda x: x.c.__dict__.setdefault("_pet_seen", {}).update(left=ts("2026-11-05T22:50")))
    await r.run("2026-11-06T01:30", script=plan)
    assert PET_RECENT_S >= 3600 and 40 <= mins(r) <= 42 and anchors(r) == []


async def test_a_light_left_on_still_counts_with_a_dog_there(tmp_path):
    r = Sim(tmp_path, "2026-11-05T22:35")
    r.dt = 30.0
    plan = Plan().sleep("left", "23:00", "06:50").at("22:36", lambda x: light(x, True))
    plan.at("22:50", lambda x: x.c.__dict__.setdefault("_pet_seen", {}).update(left=ts("2026-11-05T22:50")))
    await r.run("2026-11-06T01:30", script=plan)
    assert 78 <= mins(r) <= 82
