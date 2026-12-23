"""The app without a server, whole nights against the pretend Orion cloud: people, the phone, the bed and the internet
behaving in every way we could think of. The bed must do what the engine wants, with the phone there or not."""

import asyncio
import json

import pytest

from embertide.engine import away as away_mod
from embertide.solo import setup as S
from solokit import World, misses, off_by, ts

D = "2026-12-22"


async def world(tmp_path, start=f"{D}T19:00", feel="hot", how="key", **kw) -> World:
    w = World(tmp_path, start, **kw)
    for p in w.phones:
        await p.set_up(how, feel=feel)
    return w


def left(w):
    z = w.sim.z["left"]
    return bool(z.on), z.setpoint


# ---------- ordinary nights ----------
async def test_a_normal_night_runs_at_orion(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:18")
    assert left(w) == (True, 20.0)                                  # ready before bed
    w.get_in()
    await w.run("06:28")
    worst, avg = off_by(w, p, p.e.s.in_bed + 300, w.now() - 60)
    assert worst < 0.6 and avg < 0.15
    w.get_up()
    await w.run("08:00")
    assert left(w)[0] is False
    assert not misses(w, p, ts(f"{D}T19:10"), w.now())
    assert len(p.bed.sent) <= 3                                     # the bed followed Orion, not the phone
    assert len([x for x in w.orion.ran if x[1].startswith("ember_tide")]) >= 10
    assert not p.k.refused and not [x for x in w.orion.log if x[4] != 200]


@pytest.mark.parametrize("feel", ["hot", "cold", "between", "keep"])
async def test_every_starting_point(tmp_path, feel):
    w = await world(tmp_path, feel=feel)
    await w.run("22:30")
    w.get_in()
    await w.run("07:30")
    w.get_up()
    await w.run("08:30")
    assert not misses(w, w.phone, ts(f"{D}T19:10"), w.now())
    assert left(w)[0] is False
    if feel == "keep":
        assert w.bed_at("left", "02:00") == (True, 18.0)            # the night temperature the person had in Orion


@pytest.mark.parametrize("bed", ["21:05", "21:50", "22:55", "23:45", "00:50", "02:40", "04:30"])
async def test_in_bed_early_or_late(tmp_path, bed):
    w = await world(tmp_path)
    await w.run(bed)
    w.get_in()
    await w.run("06:29")
    p = w.phone
    assert p.e.s.started and not misses(w, p, ts(f"{D}T19:10"), w.now())
    w.get_up()
    await w.run("07:30")
    assert left(w)[0] is False
    assert len(p.bed.sent) <= 9


async def test_nobody_comes_to_bed(tmp_path):
    w = await world(tmp_path)
    await w.run("01:00")
    assert left(w)[0] is True                                       # still waiting, still ready
    await w.run("03:00")
    assert w.phone.e.s.state == "missed" and left(w)[0] is False
    t = w.now()
    await w.run("10:00")
    assert left(w)[0] is False and not [x for x in w.orion.ran if x[0] > t and x[2] == "zone_a" and x[4]]
    await w.run("22:00")                                            # and tomorrow is a normal evening again
    assert left(w) == (True, 20.0)


async def test_a_bathroom_trip_changes_nothing(tmp_path):
    w = await world(tmp_path)
    await w.run("22:20")
    w.get_in()
    await w.run("02:00")
    n = len(w.requests("POST"))
    w.get_up()
    await w.run(7)
    w.get_in()
    await w.run("03:00")
    assert w.phone.e.s.state == "rhythm" and len(w.requests("POST")) - n <= 1
    assert not misses(w, w.phone, ts(f"{D}T19:10"), w.now())


async def test_up_for_an_hour_then_back(tmp_path):
    w = await world(tmp_path)
    await w.run("22:20")
    w.get_in()
    await w.run("02:50")
    w.get_up()
    await w.run("03:35")
    assert left(w)[0] is False                                      # off after half an hour, and no planned step turns it on
    await w.run("03:55")
    assert left(w)[0] is False
    w.get_in()
    await w.run("04:10")
    assert left(w)[0] is True and w.phone.e.s.state == "rhythm"
    await w.run("06:29")
    assert not misses(w, w.phone, ts(f"{D}T19:10"), w.now())


async def test_up_for_good_early(tmp_path):
    w = await world(tmp_path)
    await w.run("22:20")
    w.get_in()
    await w.run("05:10")
    w.get_up()
    await w.run("05:50")
    assert left(w)[0] is False
    t = w.now()
    await w.run("11:00")
    on_again = [x for x in w.trace if x[0] > t and x[1]["left"][0]]
    assert not on_again                                             # not the warm wake, not Orion's own morning step


async def test_lying_in_keeps_it_warm_until_they_get_up(tmp_path):
    w = await world(tmp_path)
    await w.run("22:20")
    w.get_in()
    await w.run("08:40")
    assert left(w)[0] is True and w.phone.e.s.lie_in
    w.get_up()
    await w.run("09:30")
    assert left(w)[0] is False
    assert not misses(w, w.phone, ts(f"{D}T19:10"), w.now())


async def test_a_week_of_nights(tmp_path):
    w = await world(tmp_path)
    for i in range(7):
        await w.run("22:25")
        w.get_in()
        await w.run("06:50")
        w.get_up()
        await w.run("12:30")
        assert left(w)[0] is False
    assert not misses(w, w.phone, ts(f"{D}T19:10"), w.now())
    v = w.phone.k.view(w.now())
    assert v["missing"] == 0 and len(v["nights"]) >= 6
    assert not [x for x in w.orion.log if x[4] != 200]


# ---------- the phone ----------
async def test_phone_dead_before_bed(tmp_path):
    w = await world(tmp_path)
    await w.run("19:40")
    w.phone.crash()
    await w.run("22:12")
    assert left(w) == (True, 20.0)
    await w.run("22:20")
    w.get_in()
    await w.run("06:29")
    assert off_by(w, w.phone, ts(f"{D}T22:20"), w.now() - 60)[0] < 0.7      # the usual night, by itself
    await w.run("07:00")
    assert left(w)[0] is False


async def test_phone_dies_after_a_late_start(tmp_path):
    w = await world(tmp_path)
    await w.run("23:50")
    w.get_in()
    await w.run("00:10")
    p = w.phone
    assert p.e.s.started
    p.crash()
    await w.run("06:29")
    assert off_by(w, p, p.e.s.in_bed + 600, w.now() - 60)[0] < 0.7          # the shifted night, not the usual one
    await w.run("07:00")
    assert left(w)[0] is False


async def test_phone_dies_while_waiting_past_bedtime(tmp_path):
    w = await world(tmp_path)
    await w.run("23:20")
    w.phone.crash()
    await w.run("02:00")
    assert left(w)[1] < 18.0                                        # the night went on by itself
    await w.run("07:00")
    assert left(w)[0] is False


async def test_phone_restarts_in_the_night(tmp_path):
    w = await world(tmp_path)
    await w.run("22:20")
    w.get_in()
    await w.run("01:00")
    w.phone.crash()
    await w.run("03:20")
    w.phone.boot()
    t = w.now()
    await w.run("06:29")
    p = w.phone
    assert p.e.s.started and p.e.s.state == "rhythm" and w.hm(p.e.s.in_bed) in ("22:20", "22:21")
    assert not misses(w, p, t, w.now())
    ids = [e["at"] for e in w.orion.events]
    assert len(ids) == len(set(ids))                                # nothing planned twice


async def test_phone_dead_for_five_days(tmp_path):
    w = await world(tmp_path, step=60)
    await w.run("20:00")
    w.phone.crash()
    for _ in range(5):
        await w.run("03:00")
        assert left(w)[0] is True and left(w)[1] < 19
        await w.run("10:00")
        assert left(w)[0] is False
    w.phone.boot()
    await w.run("22:20")
    w.get_in()
    t = w.now()
    await w.run("06:29")
    assert not misses(w, w.phone, t, w.now())


async def test_phone_gone_for_ten_days_the_weekly_schedule_still_runs(tmp_path):
    w = await world(tmp_path, step=60)
    await w.run("20:00")
    w.phone.crash()
    for _ in range(9):
        await w.run("12:30")
    await w.run("03:30")
    assert left(w)[0] is True and left(w)[1] < 19                   # the four phases Orion was left with
    await w.run("06:29")
    assert left(w)[1] > 22


async def test_phone_dozing_wakes_every_ten_minutes(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:10")
    w.get_in()
    await w.run("22:30")
    for _ in range(48):
        p.alive = False
        await w.run(9.5)
        p.alive = True
        await w.run(0.5)
    assert p.e.s.started and not misses(w, p, ts(f"{D}T22:35"), w.now())
    assert off_by(w, p, p.e.s.in_bed + 900, ts("2026-12-23T06:25"))[0] < 0.7


async def test_no_internet_for_hours(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("23:10")
    p.net = False
    await w.run("03:20")
    assert off_by(w, p, p.e.s.in_bed + 600, w.now())[0] < 0.7       # the bed went on with the plan
    await p.press(lambda e, now: e.adjust(now, delta_c=1.0))        # a tap without internet: applied once it is back
    await w.run(10)
    p.net = True
    await w.run(5)
    assert abs(left(w)[1] - p.e.s.target_c) <= 0.6
    await w.run("06:29")
    assert not misses(w, p, ts("2026-12-23T03:40"), w.now())


@pytest.mark.parametrize("after", [1, 3, 9, 14])
async def test_internet_drops_halfway_through_an_upload(tmp_path, after):
    w = await world(tmp_path)
    p = w.phone
    await w.run("23:40")
    w.get_in()
    n = [0]
    real = w.orion.handle_async_request

    async def flaky(req):
        n[0] += 1
        if n[0] > after and n[0] < after + 6:
            import httpx
            raise httpx.ReadTimeout("gone", request=req)
        return await real(req)
    await w.run("23:42")
    w.orion.handle_async_request = flaky
    await w.run("00:20")
    t = w.now()
    await w.run("06:29")
    assert not misses(w, p, t, w.now())
    assert {e["id"] for e in w.orion.events} == set(p.k.events[k] for k in p.k.events if int(k.split(":")[0]) > w.now())


async def test_answer_lost_after_orion_took_the_event(tmp_path):
    """The request arrived but its answer didn't: the event exists at Orion, and the phone doesn't know."""
    w = await world(tmp_path)
    p = w.phone
    real, lost = w.orion.handle_async_request, []

    async def deaf(req):
        r = await real(req)
        if req.method == "POST" and req.url.path == "/v1/timeline-events" and len(lost) < 5:
            lost.append(1)
            import httpx
            raise httpx.ReadTimeout("no answer", request=req)
        return r
    w.orion.handle_async_request = deaf
    await w.run("22:20")
    w.get_in()
    await w.run("06:29")
    assert len(lost) == 5 and not misses(w, p, ts(f"{D}T21:40"), w.now())
    keys = [(e["at"], str(e["zones"])) for e in w.orion.events]
    assert len(keys) == len(set(keys))


# ---------- the bed ----------
async def test_bed_offline_for_an_hour(tmp_path):
    w = await world(tmp_path)
    await w.run("22:20")
    w.get_in()
    await w.run("22:50")
    w.orion.bed_online = False
    await w.run("23:55")
    w.orion.bed_online = True
    await w.run("00:10")
    p = w.phone
    assert abs(left(w)[1] - p.e.s.target_c) <= 0.6
    await w.run("06:29")
    assert not misses(w, p, ts("2026-12-23T00:10"), w.now())
    assert not p.e.s.skip


async def test_bed_loses_power_and_comes_back_off(tmp_path):
    w = await world(tmp_path)
    await w.run("22:20")
    w.get_in()
    await w.run("01:00")
    w.sim.restart_now()                                             # back after a minute with both sides off
    w.orion.bed_online = False
    await w.run(4)
    w.orion.bed_online = True
    await w.run(6)
    assert left(w)[0] is True and not w.phone.e.s.skip              # not taken for someone switching it off
    await w.run("06:29")
    assert not misses(w, w.phone, ts("2026-12-23T01:15"), w.now())


# ---------- controls in the app ----------
async def test_hot_flash_over_planned_steps(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("23:12")                                            # in the middle of the ramp down
    await p.press(lambda e, now: e.flash("hot", now))
    assert left(w) == (True, 12.8)                                  # at once
    t = w.now()
    await w.run(14)
    assert all(d["left"] == (True, 12.8) for x, d in w.trace if x > t)      # no planned step cut it short
    await w.run(12)
    assert abs(left(w)[1] - 17.2) < 0.3
    await w.run("06:29")
    assert not misses(w, p, ts(f"{D}T19:10"), w.now())


async def test_phone_dies_during_a_flash(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("01:30")
    await p.press(lambda e, now: e.flash("hot", now))
    await w.run(1)
    p.crash()
    await w.run(25)
    assert abs(left(w)[1] - 17.2) < 0.3                             # it came back by itself
    await w.run("06:29")
    assert left(w)[1] > 22.5
    await w.run("07:00")
    assert left(w)[0] is False


@pytest.mark.parametrize("what", ["extend", "stop", "cold", "twice"])
async def test_flash_variants(tmp_path, what):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("02:55")
    await p.press(lambda e, now: e.flash("cold" if what == "cold" else "hot", now))
    assert left(w)[1] == (30.0 if what == "cold" else 12.8)
    await w.run(5)
    if what == "extend":
        await p.press(lambda e, now: e.extend_flash(now, 20))
        await w.run(24)
        assert left(w)[1] == 12.8
    if what == "stop":
        await p.press(lambda e, now: e.stop_flash(now))
        await w.run(8)
        assert left(w)[1] > 16
    if what == "twice":
        await w.run(20)
        await p.press(lambda e, now: e.flash("hot", now))
        assert left(w)[1] == 12.8
    await w.run("06:29")
    assert not misses(w, p, ts(f"{D}T19:10"), w.now())


async def test_a_small_change_is_exact_and_ends_with_the_phase(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("01:00")
    await p.press(lambda e, now: e.adjust(now, delta_c=0.3))
    assert left(w) == (True, 17.5)
    await p.press(lambda e, now: e.adjust(now, delta_c=0.3))
    assert left(w) == (True, 17.8)
    p.crash()                                                       # and it needs no phone to end
    await w.run("04:30")
    assert abs(left(w)[1] - 18.3) < 0.15


async def test_cooler_all_night(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("23:50")
    await p.press(lambda e, now: e.adjust(now, delta_c=-1.5, until="night"))
    p.crash()
    await w.run("05:00")
    assert abs(left(w)[1] - 16.8) < 0.2
    await w.run("06:40")
    assert abs(left(w)[1] - 21.8) < 0.3


async def test_off_tonight_and_back_tomorrow(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("20:30")
    await p.press(lambda e, now: e.tonight(now, "skip"))
    await w.run(3)
    p.crash()                                                       # Orion's own schedule must stay off too
    t = w.now()
    await w.run("11:00")
    assert not [1 for x, d in w.trace if x > t and d["left"][0]]
    await w.run("22:00")
    assert left(w)[0] is True


async def test_set_up_in_the_morning(tmp_path):
    """The coming night is shown, and is at Orion already."""
    w = await world(tmp_path, start=f"{D}T09:10")
    await w.run("09:40")
    v = w.phone.k.view(w.now())
    assert v["now_c"] is None and v["tonight"][0]["at"] > ts(f"{D}T20:00") and v["tonight"][-1]["temp_c"] is None
    assert v["tonight"][-1]["at"] < ts(f"{D}T20:00") + 14 * 3600 and all(s["sent"] for s in v["tonight"])


async def test_off_in_the_night_then_on_again(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("00:30")
    await p.press(lambda e, now: e.tonight(now, "skip"))
    assert left(w)[0] is False
    await w.run("03:30")
    assert left(w)[0] is False
    await p.press(lambda e, now: e.tonight(now, "resume"))
    assert left(w)[0] is True
    await w.run("06:29")
    assert not misses(w, p, ts(f"{D}T19:10"), w.now())


async def test_pause_for_an_hour_ends_without_the_phone(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("00:30")
    await p.press(lambda e, now: e.tonight(now, "pause", 60))
    assert left(w)[0] is False
    await w.run(1)
    p.crash()
    await w.run("01:20")
    assert left(w)[0] is False
    await w.run("01:40")
    assert left(w)[0] is True and abs(left(w)[1] - 17.2) < 0.3


async def test_a_nap_ends_without_the_phone(tmp_path):
    w = await world(tmp_path, start=f"{D}T13:00")
    p = w.phone
    await w.run("14:00")
    await p.press(lambda e, now: e.adjust(now, temp_c=24.0, minutes=40))
    assert left(w) == (True, 24.0)
    await w.run(1)
    p.crash()
    await w.run("14:35")
    assert left(w) == (True, 24.0)
    await w.run("14:50")
    assert left(w)[0] is False
    await w.run("22:00")
    assert left(w) == (True, 20.0)                                  # and the evening comes as planned


async def test_im_up_at_five(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("05:00")
    await p.press(lambda e, now: e.tonight(now, "end"))
    assert left(w)[0] is False
    await w.run(2)
    p.crash()
    t = w.now()
    await w.run("11:00")
    assert not [1 for x, d in w.trace if x > t and d["left"][0]]


@pytest.mark.parametrize("wake", ["05:15", "07:45"])
async def test_a_different_wake_time_tonight(tmp_path, wake):
    w = await world(tmp_path)
    p = w.phone
    await w.run("22:20")
    w.get_in()
    await w.run("23:30")

    def set_wake(e, now):
        e.s.wake_override, e.s.wake_by_hand = ts(f"2026-12-23T{wake}"), True
    await p.press(set_wake)
    await w.run(3)
    p.crash()
    await w.run(wake)
    assert left(w)[1] > 22.5                                        # warm at the new time
    await w.run(30)
    assert left(w)[0] is False


async def test_editing_the_rhythm_in_the_evening(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await w.run("21:00")
    hh = p.c.household.model_copy(deep=True)
    for ph in hh.people[0].rhythms[0].phases:
        if ph.id == "deep":
            ph.temp_c = 15.5
    p.c.reload_household(hh)
    await w.run(5)
    p.crash()
    await w.run("22:20")
    w.get_in()
    await w.run("01:00")
    assert left(w) == (True, 15.5)
    assert next(x for x in w.orion.week["user-a"] if x["day"] == "tuesday")["phases"][1]["temp_c"] == 15.5


async def test_away_in_the_app_and_back(tmp_path):
    w = await world(tmp_path, step=60)
    p = w.phone
    await w.run("20:00")
    away_mod.start(p.c, p.me.id, w.now(), "app", None)
    await w.run("21:00")
    t = w.now()
    await w.run("11:00")
    await w.run("11:00")
    assert not [1 for x, d in w.trace if x > t and d["left"][0]]
    away_mod.end(p.c, p.me.id, w.now(), "by hand", "app")
    await w.run("22:10")
    assert left(w) == (True, 20.0)


async def test_the_phones_own_line_and_when_it_must_stay_awake(tmp_path):
    w = await world(tmp_path, f"{D}T16:00")
    view = lambda: w.phone.k.phone_view(w.now())
    await w.run("16:10")
    v = view()
    assert v["line"] == "Tonight is planned. Your side is ready at 9:45 PM" and 60 <= v["next_look_s"] <= 1800
    assert not v["awake"]                                           # everything is at Orion: the phone may sleep
    await w.run("22:05")
    assert view()["line"] == "Your side is ready for bed" and view()["awake"]
    w.get_in()
    await w.run("23:30")
    assert view()["line"] == "Your night is running until 6:30 AM" and view()["awake"]
    w.get_up()
    await w.run("09:30")
    v = view()
    assert not v["awake"] and v["next_look_s"] <= 1800 and v["line"] == "All set for the next night"


async def test_giving_the_bed_back_while_the_plan_is_still_going_up(tmp_path):
    w = World(tmp_path, f"{D}T20:00")
    p = w.phone
    before = json.dumps(w.orion.week["user-a"])
    await p.set_up("key", feel="hot")
    for _ in range(6):                                              # a round is under way whenever the person taps
        await asyncio.gather(p.k.sync(w.now()), S.give_back(p.k, p.bed), p.k.sync(w.now()))
        assert w.orion.events == [] and w.orion.nights["user-a"] == {}
        assert json.loads(before) == w.orion.week["user-a"] and not p.k.on()
        await S.start(p.c, p.k, p.bed, feel="hot")
    await w.run("20:10")
    assert w.orion.events


async def test_two_rounds_never_add_the_same_step_twice(tmp_path):
    w = World(tmp_path, f"{D}T20:00")
    p = w.phone
    await p.set_up("key", feel="hot")
    await p.c.tick()                                                # tonight is worked out, nothing sent yet
    for _ in range(12):
        await asyncio.gather(*(p.k.sync(w.now()) for _ in range(3)))
    posted = [json.dumps(x[3], sort_keys=True) for x in w.requests("POST", "/v1/timeline-events")]
    assert posted and len(posted) == len(set(posted))


async def test_a_phone_used_before_can_take_the_side_back(tmp_path):
    """Phone 1 had the side and gave it back; phone 2 took it; setting phone 1 up again puts phone 1 in charge."""
    w = World(tmp_path, f"{D}T19:00", users=("user-a", "user-a"))
    one, two = w.phones
    await one.set_up("key", feel="hot")
    await w.run("19:05")
    await S.give_back(one.k, one.bed)
    await two.set_up("key", feel="cold")
    await w.run("19:10")
    assert two.k.on() and not two.k.rival and {e["label"] for e in w.orion.events} == {two.k.label}
    await one.set_up("key", feel="hot")
    await w.run("19:50")
    assert not one.k.rival and two.k.rival
    assert {e["label"] for e in w.orion.events} == {one.k.label}
    # the other way round while the bed is running: what changes under phone 1 is phone 2, not a wish of the person
    await w.run("22:00")
    async with two.k.turn:
        two.k.take_over()
    await two.k.sync(w.now())
    await w.run("22:12")
    assert one.k.rival and not two.k.rival and one.e.s.override is None and two.e.s.override is None
    async with one.k.turn:
        one.k.take_over()
    await w.run("22:30")
    assert not one.k.rival and one.e.s.override is None
    assert {e["label"] for e in w.orion.events} == {one.k.label}
    # someone still uses the old phone before it has noticed: its plan must not end up next to the other one
    await two.press(lambda e, now: e.flash("hot", now))
    assert two.k.rival and {e["label"] for e in w.orion.events} == {one.k.label}
    await w.run("22:50")
    w.get_in()
    await w.run("23:30")
    assert not misses(w, one, ts(f"{D}T22:52"), w.now())


async def test_a_step_that_waited_for_an_offline_bed_makes_room_for_the_next(tmp_path):
    """A switch-off is due while the bed is offline, so it still waits at Orion. The new time for it is less than five
    minutes later, which Orion refuses: the waiting one goes first, or stands for both."""
    w = await world(tmp_path)
    await w.run("23:30")
    w.get_in()
    await w.run("02:00")
    w.orion.bed_online = False
    p = w.phone
    await p.press(lambda e, now: e.tonight(now, "skip"))
    await w.run(12)
    w.orion.bed_online = True
    await w.run(12)
    assert left(w)[0] is False
    assert not [x for x in w.orion.log if x[4] == 400]
    k = p.k
    now = w.now()
    k.events, w.orion.events[:] = {}, []
    from embertide.solo.plan import Step
    at = int(now) // 60 * 60 + 600
    await k._add(Step(at, None), now)
    await k._add(Step(at + 120, None), now)                         # off again two minutes later: the first is enough
    assert [e["at"] for e in w.orion.events] == [at]
    await k._add(Step(at + 180, 21.0), now)                         # something else: it takes the place
    assert [(e["at"], e["zones"][0].get("temp")) for e in w.orion.events] == [(at + 180, 21.0)]
    assert set(k.events) == {Step(at + 180, 21.0).key()}
    assert not [x for x in w.orion.log if x[4] == 400]
