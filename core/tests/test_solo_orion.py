"""The app without a server and the rest of the world: changes made in the Orion app, signing in, Orion's limits and
faults, two people, clock changes, first setup and giving the bed back."""

import asyncio
import os
import random
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest

from embertide.solo import setup as S
from embertide.solo.keeper import SETUP
from embertide.solo.signin import OrionSignIn, SignInNeeded
from solokit import BACK, World, misses, off_by, ts

D = "2026-12-22"
A = {"zone_a": "user-a", "zone_b": "user-b"}


async def world(tmp_path, start=f"{D}T19:00", feel="hot", how="key", **kw) -> World:
    w = World(tmp_path, start, **kw)
    for p in w.phones:
        await p.set_up(how, feel=feel)
    return w


def left(w):
    z = w.sim.z["left"]
    return bool(z.on), z.setpoint


async def elsewhere(w, method, path, body):
    """Something done in the Orion app by the same person."""
    w.orion.keys["os_orion_app"] = "user-a"
    r = await w.orion.handle_async_request(httpx.Request(method, "https://api.orionsleep.com" + path, json=body,
                                                         headers={"Authorization": "Bearer os_orion_app"}))
    assert r.status_code == 200, r.text
    return r.json()


async def in_bed(w, until="00:30"):
    await w.run("22:20")
    w.get_in()
    await w.run(until)


# ---------- changes made in the Orion app ----------
async def test_a_temperature_set_in_the_orion_app_is_kept_until_the_next_phase(tmp_path):
    w = await world(tmp_path)
    await in_bed(w)
    await elsewhere(w, "PUT", "/v1/devices/dev-practice/zones/zone_a", {"temp": 20.5})
    await w.run(60)
    assert left(w) == (True, 20.5) and w.phone.e.s.override.source == "orion"
    await w.run("04:30")
    assert abs(left(w)[1] - 18.3) < 0.2


async def test_turned_off_in_the_orion_app_stays_off(tmp_path):
    w = await world(tmp_path)
    await in_bed(w)
    await elsewhere(w, "PUT", "/v1/devices/dev-practice/zones/zone_a", {"on": False})
    await w.run("06:00")
    assert left(w)[0] is False and w.phone.e.s.skip
    await w.run("22:00")
    assert left(w)[0] is True


async def test_turned_on_in_the_afternoon_in_the_orion_app(tmp_path):
    w = await world(tmp_path, start=f"{D}T13:00")
    await w.run("14:00")
    await elsewhere(w, "PUT", "/v1/devices/dev-practice/zones/zone_a", {"temp": 25, "on": True})
    w.get_in()
    await w.run(45)
    w.get_up()
    assert left(w) == (True, 25.0)                                  # not switched off behind their back
    await w.run("22:00")
    assert left(w) == (True, 20.0)


async def test_orions_own_max_cool_is_left_alone(tmp_path):
    w = await world(tmp_path)
    await in_bed(w)
    await elsewhere(w, "POST", "/v1/devices/dev-practice/thermal-relief", {"type": "cool", "zones": ["zone_a"], "duration_minutes": 25})
    t = w.now()
    await w.run(24)
    assert all(d["left"] == (True, 10.0) for x, d in w.trace if x > t)
    await w.run(10)
    assert abs(left(w)[1] - 17.2) < 0.3 and w.phone.e.s.override is None


async def test_max_cool_over_planned_steps(tmp_path):
    w = await world(tmp_path)
    await in_bed(w, "23:05")
    await elsewhere(w, "POST", "/v1/devices/dev-practice/thermal-relief", {"type": "heat", "zones": ["zone_a"], "duration_minutes": 40})
    await w.run(50)
    assert abs(left(w)[1] - 17.2) < 0.3
    await w.run("06:29")
    assert not misses(w, w.phone, ts("2026-12-23T00:00"), w.now())


async def test_set_zone_also_moving_the_rest_of_orions_night(tmp_path):
    w = await world(tmp_path)
    w.orion.set_zone_moves_night = True
    await in_bed(w, "01:00")
    await w.phone.press(lambda e, now: e.flash("hot", now))
    await w.run("06:29")
    assert not misses(w, w.phone, ts(f"{D}T21:40"), w.now())


async def test_an_event_made_in_the_orion_app_is_never_cancelled(tmp_path):
    w = await world(tmp_path)
    ev = await elsewhere(w, "POST", "/v1/timeline-events", {"device_id": "dev-practice", "at": "2026-12-23T03:14:00-05:00",
                                                            "zones": [{"id": "zone_a", "temp": 19}], "label": "mine"})
    await in_bed(w, "02:00")
    assert ev["id"] in {e["id"] for e in w.orion.events}
    await w.run("06:29")
    assert w.phone.e.s.started and off_by(w, w.phone, ts("2026-12-23T03:40"), w.now() - 60)[0] < 0.7


async def test_the_orion_alarm_stays_the_persons_own(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    for d in w.orion.week["user-a"]:
        d["alarm_enabled"] = True
    await w.phone.set_up("key", feel="hot")
    await in_bed(w, "06:29")
    assert all(d["alarm_enabled"] for d in w.orion.week["user-a"])
    assert all(p["time"] == "06:30" for d in w.orion.week["user-a"] for p in d["phases"] if p["phase"] == "alarm")
    await w.run("08:00")                                            # Orion's alarm turns the bed off; still lying in: warm again
    assert left(w)[0] is True
    w.get_up()
    await w.run("09:00")
    assert left(w)[0] is False


async def test_set_to_away_in_the_orion_app(tmp_path):
    w = await world(tmp_path, step=60)
    await w.run("20:00")
    await elsewhere(w, "POST", "/v1/sleep-configuration/away", {"is_away": True})
    await w.run("20:45")
    assert w.phone.k.view(w.now())["away_in_orion"] and not w.orion.events
    await w.run("10:00")
    await elsewhere(w, "POST", "/v1/sleep-configuration/away", {"is_away": False})
    await w.run("22:10")
    assert left(w) == (True, 20.0) and w.phone.k.view(w.now())["missing"] == 0


# ---------- signing in ----------
async def test_signed_in_for_a_whole_night_with_one_hour_tokens(tmp_path):
    w = await world(tmp_path, how="sign_in")
    await in_bed(w, "06:29")
    assert not misses(w, w.phone, ts(f"{D}T19:10"), w.now())
    assert 9 <= len(w.orion.access) <= 16 and w.phone.auth.how() == "sign_in"
    assert not [x for x in w.orion.log if x[4] == 401]


def answer(url: str) -> dict:
    return {k: v[0] for k, v in parse_qs(urlsplit(url).query).items()}


async def test_sign_in_goes_wrong_in_every_way(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    a = w.phone.auth
    with pytest.raises(SignInNeeded, match="no longer valid"):
        await a.finish({"code": "x", "state": "y"})                 # never started
    q = answer(w.orion.allow(await a.begin(BACK)))
    with pytest.raises(SignInNeeded, match="no longer valid"):
        await a.finish({**q, "state": "other"})
    with pytest.raises(SignInNeeded, match="didn't come from Orion"):
        await a.finish({**q, "iss": "https://evil.example"})
    await a.finish(q)
    with pytest.raises(SignInNeeded, match="no longer valid"):
        await a.finish(q)                                           # the same answer again
    assert a.how() == "sign_in"
    b = OrionSignIn(w.phone.store, now=w.clock.now_ts, transport=w.orion)
    with pytest.raises(SignInNeeded, match="cancelled"):
        await b.finish(answer(w.orion.allow(await b.begin(BACK), allow=False)))
    q = answer(w.orion.allow(await b.begin(BACK)))
    w.clock.advance(1000)
    with pytest.raises(SignInNeeded, match="no longer valid"):
        await b.finish(q)                                           # took too long
    assert len(w.orion.clients) == 1                                # registered once, not every time


async def test_app_closed_while_the_browser_is_open(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    url = await w.phone.auth.begin(BACK)
    w.phone.crash()
    w.phone.boot()
    await w.phone.auth.finish(answer(w.orion.allow(url)))
    assert (await w.phone.auth.get()).startswith("at_")


async def test_two_requests_renew_the_token_once(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    await w.phone.sign_in()
    w.clock.advance(3500)
    got = await asyncio.gather(*(w.phone.auth.get() for _ in range(8)))
    assert len(set(got)) == 1 and len(w.orion.access) == 2 and w.phone.auth.how() == "sign_in"


async def test_signed_out_by_orion_in_the_night(tmp_path):
    w = await world(tmp_path, how="sign_in")
    p = w.phone
    await in_bed(w)
    w.orion.end_sessions()
    await w.run("06:29")
    assert p.auth.ended() and p.auth.how() is None and p.bed.status()["detail"] == "sign-in ended"
    assert off_by(w, p, ts("2026-12-23T00:30"), w.now() - 60)[0] < 0.7      # the night didn't notice
    await w.run("07:00")
    assert left(w)[0] is False
    w.get_up()
    await p.sign_in()
    await w.run("22:15")
    assert p.k.view(w.now())["missing"] == 0 and left(w) == (True, 20.0)


async def test_a_deleted_key(tmp_path):
    w = await world(tmp_path)
    await in_bed(w)
    w.orion.keys.clear()
    await w.run("06:29")
    assert "401" in w.phone.bed.status()["detail"] and off_by(w, w.phone, ts("2026-12-23T00:30"), w.now() - 60)[0] < 0.7


async def test_secrets_are_not_readable_in_the_database(tmp_path):
    w = await world(tmp_path, how="sign_in")
    w.phone.auth.use_key("os_very_secret")
    raw = " ".join(r[0] for r in w.phone.store._db.execute("SELECT value FROM kv"))
    assert "os_very_secret" not in raw
    assert not [t for t in (*w.orion.access, *w.orion.refresh) if t in raw]


async def test_signing_out(tmp_path):
    w = await world(tmp_path, how="sign_in")
    await w.phone.auth.sign_out()
    assert w.phone.auth.how() is None and not w.orion.refresh
    await w.run(5)
    assert w.phone.bed.status()["detail"] == "not signed in"


# ---------- Orion's limits and faults ----------
async def test_a_very_low_request_limit(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    await w.phone.set_up("key", feel="hot")
    w.orion.limit = 12
    await in_bed(w, "06:29")
    assert not misses(w, w.phone, ts(f"{D}T22:30"), w.now())
    assert w.phone.k.view(w.now())["missing"] == 0


@pytest.mark.parametrize("seed", range(4))
async def test_orion_failing_one_time_in_five(tmp_path, seed):
    w = await world(tmp_path)
    r, real = random.Random(seed), w.orion.handle_async_request

    async def flaky(req):
        x = r.random()
        if x < 0.08:
            raise httpx.ConnectTimeout("slow", request=req)
        if x < 0.2:
            return httpx.Response(r.choice([500, 502, 503]), json={"error": {"code": "x", "message": "x"}}, request=req)
        return await real(req)
    w.orion.handle_async_request = flaky
    await in_bed(w, "06:29")
    assert not misses(w, w.phone, ts(f"{D}T19:20"), w.now(), grace=420)


async def test_the_request_limit_is_never_reached(tmp_path):
    w = await world(tmp_path)
    p = w.phone
    await in_bed(w, "01:00")
    for _ in range(6):
        await p.press(lambda e, now: e.flash("hot", now))
        await w.run(3)
        await p.press(lambda e, now: e.stop_flash(now))
        await w.run(3)
    ts_ = [x[0] for x in w.orion.log]
    busiest = max(sum(1 for y in ts_ if t <= y < t + 60) for t in ts_[::3])
    assert busiest <= 70 and not [x for x in w.orion.log if x[4] == 429]


# ---------- two people ----------
async def test_two_phones_two_sides(tmp_path):
    w = World(tmp_path, f"{D}T19:00", users=("user-a", "user-b"))
    a, b = w.phones
    await a.set_up("sign_in", feel="hot")
    await b.set_up("key", feel="cold")
    assert (a.bed.sides, b.bed.sides) == (["left"], ["right"])
    await w.run("22:20")
    await w.lie_down("left", "23:25")
    await w.lie_down("right", "06:29")
    assert w.hm(a.e.s.in_bed) in ("22:20", "22:21") and w.hm(b.e.s.in_bed) in ("23:25", "23:26")
    assert not misses(w, a, ts(f"{D}T19:10"), w.now(), "left") and not misses(w, b, ts(f"{D}T19:10"), w.now(), "right")
    assert {s for _, s, _, _ in a.bed.sent} <= {"left"} and {s for _, s, _, _ in b.bed.sent} <= {"right"}


async def test_the_partner_alone_doesnt_start_my_night(tmp_path):
    """One sleeper shows up on both pads."""
    w = World(tmp_path, f"{D}T19:00", users=("user-a", "user-b"))
    for p, f in zip(w.phones, ("hot", "cold")):
        await p.set_up("key", feel=f)
    await w.run("22:20")
    await w.lie_down("right", "02:10")
    assert w.phones[1].e.s.started and not w.phones[0].e.s.started
    assert left(w)[0] is False                                      # nobody came to the left side


@pytest.mark.parametrize("side,who", [("left", 0), ("right", 1)])
async def test_getting_in_starts_my_night_on_either_side_even_when_both_pads_light_up_at_once(tmp_path, side, who):
    w = World(tmp_path, f"{D}T19:00", users=("user-a", "user-b"))
    for p in w.phones:
        await p.set_up("key", feel="hot")
    w.phones[1 - who].crash()
    await w.run("22:20")
    w.sim.set_presence(side, True)
    w.sim.z[side].in_since -= 60                                    # Orion's readings came late: both pads at once
    await w.run(10)
    assert w.phones[who].e.s.started


async def test_getting_in_second_by_second(tmp_path):
    """The real pace: the engine every second, the bed every five (every twenty once the night runs)."""
    w = await world(tmp_path, start=f"{D}T21:50")
    w.step = 1
    p = w.phone
    n0 = len(w.orion.log)
    await w.run("22:20")
    assert 500 <= len(w.orion.log) - n0 <= 720                      # every 3 s while the bed is empty: well under 120 a minute
    w.get_in()
    await w.run("22:26")
    assert p.e.s.started and p.e.s.absent_since is None and left(w)[1] <= 19.7
    t = w.now()
    await p.press(lambda e, now: e.flash("hot", now))
    await w.run("23:20")
    assert p.e.s.absent_since is None and p.e.s.state == "rhythm"
    assert not misses(w, p, t, w.now(), grace=200)
    assert not [x for x in p.store.events(since=t, limit=200) if x["kind"] in ("got_up", "lie_in_started", "rhythm_restarted")]


async def test_only_my_side_is_ever_touched(tmp_path):
    w = await world(tmp_path)
    w.orion.week["user-b"] = [{**d, "enabled": False} for d in w.orion.week["user-b"]]
    w.sim.z["right"].on, w.sim.z["right"].setpoint = True, 33.0
    before = str(w.orion.week["user-b"])
    await in_bed(w, "08:00")
    assert w.sim.z["right"].on and w.sim.z["right"].setpoint == 33.0 and str(w.orion.week["user-b"]) == before


async def test_one_person_with_the_whole_bed(tmp_path):
    w = World(tmp_path, f"{D}T19:00", owners={"zone_a": "user-a", "zone_b": "user-a"})
    p = w.phone
    await p.set_up("sign_in", feel="hot")
    assert p.bed.sides == ["left", "right"]
    await w.run("22:20")
    w.get_in("right")                                               # lies down on the other half
    await w.run("02:00")
    assert p.e.s.started and w.sim.z["left"].setpoint == w.sim.z["right"].setpoint == 17.2
    w.get_up("right")
    w.get_in("left")
    await w.run("06:29")
    assert not misses(w, p, ts(f"{D}T19:10"), w.now(), "left") and not misses(w, p, ts(f"{D}T19:10"), w.now(), "right")
    w.get_up("left")
    await w.run("08:00")
    assert not w.sim.z["left"].on and not w.sim.z["right"].on


async def test_a_new_phone_takes_over_and_the_old_one_steps_back(tmp_path):
    w = await world(tmp_path)
    await w.run("20:00")
    (tmp_path / "new").mkdir()
    from solokit import Phone
    new = Phone(w, tmp_path / "new", "user-a")
    w.phones.append(new)
    await new.set_up("sign_in", feel="cold")
    await w.run("21:00")
    old = w.phones[0]
    assert old.k.rival and not new.k.rival
    await w.run("22:20")
    w.get_in()
    await w.run("06:29")
    assert not misses(w, new, ts(f"{D}T21:50"), w.now())
    assert len({e["label"] for e in w.orion.events}) == 1
    # and the week kept for giving the bed back is still the person's own, not the first phone's
    assert old.k.setup["orion_week"][0]["phases"][1]["temp_c"] == 18.0


# ---------- clocks ----------
@pytest.mark.parametrize("day,wake", [("2026-10-31", "2026-11-01"), ("2027-03-13", "2027-03-14"), ("2026-12-31", "2027-01-01")])
async def test_clock_change_and_new_year_nights(tmp_path, day, wake):
    w = await world(tmp_path, start=f"{day}T19:00")
    await in_bed(w, "06:29")
    p = w.phone
    assert not misses(w, p, ts(f"{day}T19:10"), w.now())
    assert w.hm(p.e.night.wake) == "06:30" and p.e.night.wake == ts(f"{wake}T06:30")
    w.get_up()
    await w.run("08:00")
    assert left(w)[0] is False


async def test_events_uploaded_before_a_clock_change_still_run_at_the_right_time(tmp_path):
    w = await world(tmp_path, start="2027-03-11T19:00", step=60)
    await w.run("20:00")
    w.phone.crash()
    for _ in range(3):
        await w.run("12:30")
    await w.run("21:35")                                            # Sunday evening, summer time
    assert left(w)[0] is True
    assert w.bed_at("left", "21:28")[0] is False


@pytest.mark.parametrize("tz", ["Europe/Amsterdam", "Australia/Adelaide", "Asia/Kolkata", "America/St_Johns"])
async def test_beds_in_other_time_zones(tmp_path, tz):
    w = await world(tmp_path, tz=tz)
    await in_bed(w, "06:29")
    assert not misses(w, w.phone, ts(f"{D}T19:10", tz), w.now())


async def test_phone_in_another_time_zone_than_the_bed(tmp_path):
    from zoneinfo import ZoneInfo
    from solokit import _PhoneClock
    w = World(tmp_path, f"{D}T19:00")
    p = w.phone
    p.c.clock = p.k.clock = _PhoneClock(w, ZoneInfo("Europe/Amsterdam"))        # set up while travelling
    for e in p.c.engines.values():
        e.tz = p.c.clock.tz
    await p.set_up("key", feel="hot")
    assert p.c.clock.tz.key == "America/New_York"
    await in_bed(w, "06:29")
    assert not misses(w, p, ts(f"{D}T19:10"), w.now())


# ---------- setting up, giving back ----------
async def test_giving_the_bed_back_restores_everything(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    week = w.orion.week["user-a"]
    week[2]["enabled"] = False
    week[4]["phases"][2] = {"phase": "dawn", "time": None, "temp_c": None}
    week[5]["phases"][0]["time"], week[5]["alarm_enabled"] = "23:40", True
    before = str(week)
    p = w.phone
    await p.set_up("sign_in", feel="cold")
    await in_bed(w, "23:30")
    assert str(w.orion.week["user-a"]) != before and w.orion.events and w.orion.nights["user-a"]
    p.net = False
    with pytest.raises(httpx.HTTPError):
        await S.give_back(p.k, p.bed)
    assert p.k.setup["on"] and p.k.setup["orion_week"]              # nothing lost: try again later
    p.net = True
    await S.give_back(p.k, p.bed)
    assert str(w.orion.week["user-a"]) == before and not w.orion.events and not w.orion.nights["user-a"]
    n = len(w.requests("P"))
    await w.run("12:00")
    assert len(w.requests("P")) == n                                # and hands off from then on
    await p.set_up("sign_in", feel="hot")                           # changed their mind
    await w.run("22:00")
    assert left(w)[0] is True


@pytest.mark.parametrize("since", ["untouched", "changed in the Orion app"])
async def test_stopped_while_orion_was_away_and_set_up_again(tmp_path, since):
    """"Stop anyway" leaves our week at Orion. Set up again, it isn't taken for the person's own, unless they changed it."""
    w = World(tmp_path, f"{D}T19:00")
    before, p = str(w.orion.week["user-a"]), w.phone
    await p.set_up("sign_in", feel="cold")
    await in_bed(w, "23:30")
    p.net = False
    async with p.k.turn:
        p.k.forget()
    p.net = True
    assert not p.k.setup["on"] and str(w.orion.week["user-a"]) != before
    if since != "untouched":
        next(x for x in w.orion.week["user-a"][1]["phases"] if x["phase"] == "alarm")["time"] = "05:10"
        before = str(w.orion.week["user-a"])
    await p.set_up("sign_in", feel="hot")
    await w.run(30)
    assert str(w.orion.week["user-a"]) != before
    await S.give_back(p.k, p.bed)
    if since == "untouched":
        assert str(w.orion.week["user-a"]) == before
    else:
        assert "05:10" in str(w.orion.week["user-a"][1])


async def test_setting_up_twice_keeps_the_original_week(tmp_path):
    w = await world(tmp_path)
    await w.run(30)
    await p_again(w, "cold")
    await w.run(30)
    assert w.phone.k.setup["orion_week"][0]["phases"][1]["temp_c"] == 18.0
    await S.give_back(w.phone.k, w.phone.bed)
    assert w.orion.week["user-a"][0]["phases"][1]["temp_c"] == 18.0


async def p_again(w, feel):
    await S.start(w.phone.c, w.phone.k, w.phone.bed, feel=feel)


def odd(week, kind):
    for i, d in enumerate(week):
        ph = {p["phase"]: p for p in d["phases"]}
        if kind == "all different":
            ph["bedtime"]["time"], ph["alarm"]["time"] = f"2{i % 3 + 1}:{i % 6}5", f"0{6 + i % 3}:{i % 6}0"
        if kind == "no night or dawn":
            ph["night"].update(time=None, temp_c=None)
            ph["dawn"].update(time=None, temp_c=None)
        if kind == "after midnight":
            ph["bedtime"]["time"], ph["night"]["time"], ph["dawn"]["time"], ph["alarm"]["time"] = "01:30", "02:20", "08:30", "09:45"
        if kind == "nothing set":
            for p in ph.values():
                p.update(time=None, temp_c=None)
        if kind == "some days off" and i in (2, 5):
            d["enabled"] = False
        if kind == "very late":
            ph["bedtime"]["time"], ph["night"]["time"], ph["dawn"]["time"], ph["alarm"]["time"] = "04:00", "05:00", "11:00", "12:30"


@pytest.mark.parametrize("kind", ["all different", "no night or dawn", "after midnight", "nothing set", "some days off", "very late"])
@pytest.mark.parametrize("feel", ["keep", "hot"])
async def test_odd_orion_schedules(tmp_path, kind, feel):
    w = World(tmp_path, f"{D}T17:00")
    odd(w.orion.week["user-a"], kind)
    p = w.phone
    await p.set_up("key", feel=feel)
    r = p.me.rhythms
    assert sorted(d for x in r for d in x.days) == list(range(7))
    await w.run(60 * 2)
    n = p.e.night
    while w.now() < n.bedtime + 300:
        await w.run(10)
    w.get_in()
    while w.now() < n.end - 960:
        await w.run(10)
    assert p.e.s.started and not misses(w, p, ts(f"{D}T17:10"), w.now())
    w.get_up()
    await w.run(90)
    assert left(w)[0] is False and not [x for x in w.orion.log if x[4] != 200]


async def test_setup_says_what_is_wrong(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    p = w.phone
    await p.sign_in("key")
    odd_day = w.orion.week["user-a"]
    keep = [dict(x) for x in odd_day[0]["phases"]]
    for d in odd_day:
        d["phases"][0]["time"], d["phases"][3]["time"] = "08:30", "16:00"
    with pytest.raises(S.SetupError, match="during the day"):
        await S.start(p.c, p.k, p.bed)
    for d in odd_day:
        d["phases"] = [dict(x) for x in keep]
    w.orion.away["user-a"]["is_away"] = True
    with pytest.raises(S.SetupError, match="away"):
        await S.start(p.c, p.k, p.bed)
    w.orion.away["user-a"]["is_away"] = False
    with pytest.raises(S.SetupError, match="isn't on this"):
        await S.start(p.c, p.k, p.bed, serial="OTHER")
    assert not p.store.get(SETUP) and not w.orion.events and not w.requests("PUT")


async def test_nothing_is_changed_before_setup(tmp_path):
    w = World(tmp_path, f"{D}T19:00")
    await w.phone.sign_in()
    await w.run("08:00")
    assert not w.requests("PUT") and not w.requests("POST", "/v1/timeline") and not w.requests("DELETE")


# ---------- anything at all ----------
@pytest.mark.parametrize("seed", range(int(os.environ.get("ET_SOLO_NIGHTS", "12"))))      # ET_SOLO_NIGHTS=300 for a long run
async def test_random_nights(tmp_path, seed):
    """People, phone, bed and internet doing random things for two nights. Whenever the phone has been back for a few
    minutes, the bed is where the engine wants it, the other side is untouched and nothing is left behind."""
    r = random.Random(seed)
    w = await world(tmp_path, feel=r.choice(["hot", "cold", "between", "keep"]), how=r.choice(["key", "sign_in"]))
    w.orion.week["user-b"] = [{**d, "enabled": False} for d in w.orion.week["user-b"]]
    p, calm = w.phone, w.now()
    lying = False
    end = w.now() + 40 * 3600
    seen = []
    while w.now() < end:
        await w.run(r.choice([4, 9, 17, 33, 61]))
        hour = int(w.hm()[:2])
        night = hour >= 21 or hour < 9
        do = r.choice(["lie", "lie", "flash", "adjust", "skip", "resume", "crash", "net", "bed", "stop", "none", "none", "none"])
        if do == "lie" and (night or lying):
            lying = not lying
            (w.get_in if lying else w.get_up)()
        elif do in ("flash", "adjust", "skip", "resume", "stop") and p.alive:
            act = {"flash": lambda e, now: e.flash(r.choice(["hot", "cold"]), now),
                   "adjust": lambda e, now: e.adjust(now, delta_c=r.choice([-1.0, -0.3, 0.3, 1.0])) if e.s.base_c is not None else None,
                   "skip": lambda e, now: e.tonight(now, "skip"), "resume": lambda e, now: e.tonight(now, "resume"),
                   "stop": lambda e, now: e.stop_flash(now)}[do]
            await p.press(act)
        elif do == "crash":
            p.crash()
            await w.run(r.choice([2, 20, 90]))
            p.boot()
        elif do == "net":
            p.net = False
            await w.run(r.choice([3, 30, 120]))
            p.net = True
        elif do == "bed":
            w.orion.bed_online = False
            await w.run(r.choice([3, 25, 70]))
            w.orion.bed_online = True
        if do in ("crash", "net", "bed"):
            seen += misses(w, p, calm, w.now() - 1) if False else []
            calm = w.now() + 600
        elif w.now() > calm:
            bad = misses(w, p, calm, w.now())
            assert not bad, (do, bad[:3])
    await w.run(15)
    assert not [d for _, d in w.trace if d["right"][0]]
    planned = {i for k, i in p.k.events.items() if int(k.split(":")[0]) > w.now()}
    assert {e["id"] for e in w.orion.events} == planned
    assert not [x for x in w.orion.log if x[4] == 400]
