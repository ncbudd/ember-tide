"""The app without a server with beds other than Orion: whole nights in which the phone moves the bed itself, and for a Pod
also nights in which the phone isn't there. What isn't covered by a bed's own abilities (a dead phone on a Sleepme) is
checked for what it is, so nothing is promised that doesn't happen."""

import asyncio
import json
import random

import pytest

from embertide.drivers.base import CommandError
from embertide.solo import beds
from embertide.solo import setup as S
from otherbeds import LiveWorld, PretendBedJetHome, PretendHome, PretendPod, PretendRadio, PretendSleepme
from solokit import ts

D = "2026-12-22"
ble_command = "00002004-bed0-0080-aa55-4265644a6574"
KEY = {"bed": "sleepme", "key": PretendSleepme.TOKEN}
POD = {"bed": "free-sleep", "url": "http://192.168.1.60:3000"}


async def sleepme(tmp_path, mp, start=f"{D}T19:00", **kw):
    make = kw.pop("make", lambda c, s: PretendSleepme(c, s))
    w = LiveWorld(tmp_path, mp, start, make)
    await w.connect(KEY, units={"left": "dock-left"}, **kw)
    return w


async def pod(tmp_path, mp, start=f"{D}T19:00", **kw):
    w = LiveWorld(tmp_path, mp, start, PretendPod)
    await w.connect(POD, **kw)
    return w


async def home(tmp_path, mp, start=f"{D}T19:00", unit="°F", **kw):
    w = LiveWorld(tmp_path, mp, start, lambda c, s: PretendHome(c, s, unit))
    choice = {"bed": "ha-climate", "url": "http://homeassistant.local:8123"}
    url = w.phone.ha.begin(choice["url"], w.phone.ha_redirect())
    from urllib.parse import parse_qs, urlsplit
    await w.phone.ha.finish({k: v[0] for k, v in parse_qs(urlsplit(w.maker.allow(url)).query).items()})
    await w.connect(choice, units={"left": "climate.bed_left"}, **kw)
    return w


async def bedjet(tmp_path, mp, start=f"{D}T19:00", **kw):
    w = LiveWorld(tmp_path, mp, start, lambda c, s: PretendRadio(c, s, "bedjet"))
    await w.connect({"bed": "bedjet"}, units={"left": "AA:00:00:00:00:00"}, **kw)
    return w


async def ooler(tmp_path, mp, start=f"{D}T19:00", **kw):
    w = LiveWorld(tmp_path, mp, start, lambda c, s: PretendRadio(c, s, "ooler"))
    await w.connect({"bed": "ooler"}, units={"left": "AA:00:00:00:00:00"}, **kw)
    return w


ALL = [sleepme, pod, home, bedjet, ooler]


def left(w):
    z = w.sim.z["left"]
    return bool(z.on), round(z.setpoint, 1)


# ---------- ordinary nights ----------
@pytest.mark.parametrize("which", ALL)
@pytest.mark.parametrize("feel", ["hot", "cold", "between"])
async def test_a_normal_night(tmp_path, monkeypatch, which, feel):
    w = await which(tmp_path, monkeypatch, feel=feel)
    t0 = w.now()
    await w.run("22:00")
    assert left(w)[0]                                               # ready before bed
    await w.run("06:29")
    assert w.e.s.started and w.e.s.started_by == "schedule"
    await w.run("09:00")
    assert left(w)[0] is False
    assert not w.misses(t0 + 300, w.now())
    assert not [d for _, d in w.trace if d["right"][0]]            # the other side is never touched
    assert not [x for x in w.maker.log if x[4] >= 400]


@pytest.mark.parametrize("which", ALL)
async def test_set_up_in_the_morning(tmp_path, monkeypatch, which):
    """No night is due for hours: the app shows the coming one, not an empty plan, and nothing is moved."""
    w = await which(tmp_path, monkeypatch, start=f"{D}T09:10")
    await w.run("09:40")
    v = w.k.view(w.now())
    assert v["now_c"] is None and w.hm(v["tonight"][0]["at"]) == "21:30" and v["tonight"][-1]["temp_c"] is None
    assert v["tonight"][-1]["at"] - v["tonight"][0]["at"] < 12 * 3600       # one night only
    assert not w.e.s.started                                          # nor is last night one that this phone ran
    assert not left(w)[0]
    await w.run("22:00")
    assert left(w)[0]


async def test_a_sleep_tracker_starts_the_night(tmp_path, monkeypatch):
    w = await sleepme(tmp_path, monkeypatch, make=lambda c, s: PretendSleepme(c, s, tracker="left"), start_by="in_bed", tracker="tracker")
    assert w.phone.setup["feels_you"] and w.seen["trackers"] == [{"id": "tracker", "name": "Tracker"}]
    await w.run("23:40")
    assert not w.e.s.started                                        # late tonight: the bed waits
    w.lie(True)
    await w.run("23:55")
    assert w.e.s.started and w.e.s.started_by == "presence" and abs(w.e.s.in_bed - ts(f"{D}T23:41")) < 150
    await w.run("06:31")
    w.lie(False)
    await w.run("07:30")
    assert left(w)[0] is False and not [x for x in w.maker.log if x[4] >= 400]


async def test_never_more_than_sleepme_allows(tmp_path, monkeypatch):
    """Ten requests a minute for the whole account, with two docks, a tracker and someone pressing buttons."""
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T21:30", lambda c, s: PretendSleepme(c, s, docks=("left", "right"), tracker="left"))
    await w.connect(KEY, units={"left": "dock-left", "right": "dock-right"}, sides=["left", "right"])
    for i in range(30):
        await w.press(lambda e, now, i=i: e.adjust(now, delta_c=0.5 if i % 2 else -0.5) if e.s.base_c is not None else None)
        await w.run(1)
    assert not [x for x in w.maker.log if x[4] == 429]
    assert w.sim.z["left"].on and w.sim.z["right"].on and w.sim.z["left"].setpoint == w.sim.z["right"].setpoint


@pytest.mark.parametrize("which", ALL)
async def test_flash_off_and_back(tmp_path, monkeypatch, which):
    w = await which(tmp_path, monkeypatch)
    await w.run("23:30")
    before = left(w)
    await w.press(lambda e, now: e.flash("hot", now))
    assert left(w)[1] < before[1] - 1
    await w.run("00:10")
    assert abs(left(w)[1] - before[1]) < 1.2
    await w.press(lambda e, now: e.tonight(now, "skip"))
    assert left(w)[0] is False
    await w.run("01:00")
    assert left(w)[0] is False
    await w.press(lambda e, now: e.tonight(now, "resume"))
    assert left(w)[0] is True
    await w.run("08:00")
    assert left(w)[0] is False and not w.misses(ts(f"{D}T23:40"), w.now())


@pytest.mark.parametrize("which", ALL)
async def test_the_phone_restarts_or_loses_wifi_in_the_night(tmp_path, monkeypatch, which):
    w = await which(tmp_path, monkeypatch)
    await w.run("23:50")
    w.crash()
    await w.run("00:20")
    w.boot()
    await w.run("00:25")
    assert not w.misses(ts("2026-12-23T00:23"), w.now()) and w.e.s.started
    w.net = False
    if which in (bedjet, ooler):                                    # Bluetooth needs no Wi-Fi: walk out of its reach instead
        await w.run("01:00")
        assert "reach" not in w.k.phone_view(w.now())["line"] and not w.misses(ts("2026-12-23T00:23"), w.now())
        w.maker.online = False
    await w.run("03:30")
    assert "reach" in w.k.phone_view(w.now())["line"]
    w.net = w.maker.online = True
    await w.run("03:36")
    assert not w.misses(ts("2026-12-23T03:33"), w.now())
    await w.run("07:30")
    assert left(w)[0] is False


# ---------- the phone on the charger ----------
@pytest.mark.parametrize(("plug", "starts"), [("21:20", True), ("22:40", True), ("00:50", True), ("19:30", False), ("03:00", False)])
async def test_the_charger_starts_the_night(tmp_path, monkeypatch, plug, starts):
    w = await sleepme(tmp_path, monkeypatch, start_by="charger")
    w.phone.charger(False)
    await w.run(plug)
    w.phone.charger(True)
    await w.run(2)
    assert (abs((w.e.s.in_bed or 0) - (w.now() - 120)) < 60) is starts
    if starts:
        began = w.e.s.in_bed
        w.phone.charger(False)                                      # a look at the phone at night, and back on the charger
        await w.run(30)
        w.phone.charger(True)
        await w.run(5)
        assert w.e.s.in_bed == began


async def test_the_charger_means_nothing_when_not_chosen(tmp_path, monkeypatch):
    w = await sleepme(tmp_path, monkeypatch)
    w.phone.charger(False)
    await w.run("21:40")
    w.phone.charger(True)
    await w.run(3)
    assert not w.e.s.started


# ---------- a Pod keeps the plan itself ----------
async def test_the_pod_carries_on_without_the_phone(tmp_path, monkeypatch):
    w = await pod(tmp_path, monkeypatch)
    await w.run("20:00")
    curve = {}
    w.crash()                                                       # the phone is off for four nights
    for night in range(4):
        await w.run("22:30")
        assert left(w)[0], night
        await w.run("03:00")
        curve[night] = left(w)
        await w.run("06:29")
        assert left(w)[0] and left(w)[1] > curve[night][1]          # warmer to wake up
        await w.run("08:00")
        assert left(w)[0] is False
    assert len({v for v in curve.values()}) == 1
    assert not [d for _, d in w.trace if d["right"][0]]


async def test_the_phone_dies_in_the_middle_of_the_night(tmp_path, monkeypatch):
    w = await pod(tmp_path, monkeypatch)
    await w.run("01:00")
    await w.press(lambda e, now: e.adjust(now, delta_c=1.0, until="morning"))
    await w.run("01:02")
    want = list(w.k.steps)
    w.crash()
    await w.run("08:00")
    from embertide.solo.plan import value_at
    off = [(w.hm(t), d["left"], value_at(want, t)) for t, d in w.trace if t > ts("2026-12-23T01:05") and
           (value_at(want, t - 120) is None) != (not d["left"][0]) and (value_at(want, t + 120) is None) != (not d["left"][0])
           or t > ts("2026-12-23T01:05") and d["left"][0] and isinstance(value_at(want, t), float)
           and min(abs(d["left"][1] - value_at(want, t + x)) for x in (-120, 0, 120) if isinstance(value_at(want, t + x), float)) > 0.4]
    assert not off, off[:3]


async def test_off_tonight_means_off_even_when_the_phone_dies(tmp_path, monkeypatch):
    """Next week's plan for this weekday must not switch the Pod on tonight."""
    w = await pod(tmp_path, monkeypatch)
    await w.run("19:30")
    await w.press(lambda e, now: e.tonight(now, "skip"))
    w.crash()
    await w.run("08:00")
    assert not [d for _, d in w.trace if d["left"][0]]
    await w.run("22:30")
    assert left(w)[0]                                               # and tomorrow it runs


async def test_the_pod_is_not_written_all_the_time(tmp_path, monkeypatch):
    w = await pod(tmp_path, monkeypatch)
    n = w.maker.writes
    await w.run("08:00")
    assert w.maker.writes - n <= 6


async def test_giving_the_pod_back(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendPod)
    w.maker.week["left"]["monday"]["power"].update(enabled=True, on="21:30", off="07:15", onTemperature=70)
    w.maker.week["left"]["monday"]["temperatures"] = {"02:00": 66}
    w.maker.week["left"]["friday"]["alarm"]["enabled"] = True
    own = json.loads(json.dumps(w.maker.week))
    await w.connect(POD)
    await w.run("22:00")
    assert w.maker.week != own and w.maker.week["right"] == own["right"]
    assert w.maker.week["left"]["friday"]["alarm"] == own["left"]["friday"]["alarm"]
    async with w.k.turn:
        await w.phone.turn_off()
        await w.k.let_go()
    assert w.maker.week == own and left(w)[0] is False
    assert not w.phone.setup["on"] and "pod_schedule" not in w.phone.setup


@pytest.mark.parametrize("since", ["untouched", "changed in its own app"])
@pytest.mark.parametrize("kind", ["pod", "ooler"])
async def test_let_go_of_while_away_and_set_up_again(tmp_path, monkeypatch, kind, since):
    """"Stop anyway" can't change a bed out of reach, so it still holds our plan. That isn't what it gets back later,
    unless the person made it their own since."""
    if kind == "pod":
        w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendPod)
        w.maker.week["left"]["monday"]["power"].update(enabled=True, on="21:30", off="07:15", onTemperature=70)
        read, give = lambda: json.loads(json.dumps(w.maker.week)), (POD, {})
    else:
        w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "ooler"))
        o = box(w).o
        box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS] = o.pack([(1320, 66), (1320 + 480, 0)])
        read, give = lambda: [box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS]], ({"bed": "ooler"}, {"units": {"left": "AA:00:00:00:00:00"}})
    own = read()
    await w.connect(give[0], **give[1])
    await w.run("19:30")
    assert read() != own
    async with w.k.turn:
        w.k.forget()
    await w.phone.drop_bed()
    assert not w.phone.setup.get("on") and w.phone.choice is None and read() != own
    if since != "untouched":
        if kind == "pod":
            w.maker.week["left"]["tuesday"]["temperatures"] = {"01:00": 71}
        else:
            box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS] = o.pack([(1300, 70), (1300 + 480, 0)])
        own = read()
    await w.connect(give[0], **give[1])
    await w.run("20:00")
    assert "own_of" not in w.phone.setup and "ours" not in w.phone.setup and read() != own
    async with w.k.turn:
        await w.phone.turn_off()
        await w.k.let_go()
    assert read() == own
    await w.phone.drop_bed()
    assert not w.phone.setup.get("own_of")                                # it has everything back: nothing left to remember


async def test_a_pod_in_another_time_zone(tmp_path, monkeypatch):
    """The Pod's clock is set to Chicago: the plan is written in the Pod's own time."""
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendPod(c, s, "America/Chicago"))
    await w.connect(POD)
    await w.run("19:03")
    w.crash()
    await w.run("22:14")
    assert left(w)[0]
    await w.run("08:00")
    assert left(w)[0] is False


# ---------- Bluetooth ----------
def box(w):
    return next(iter(w.maker.units.values()))


async def test_the_ooler_carries_on_without_the_phone(tmp_path, monkeypatch):
    w = await ooler(tmp_path, monkeypatch, late_bed="23:45", late_wake="08:30")
    await w.run("19:05")
    w.crash()                                                       # Tuesday; the phone is off for more than a week
    for night in range(9):
        await w.run("22:30")
        late = (1 + night) % 7 in (4, 5)
        assert left(w)[0] is True or late, night
        await w.run("23:50")
        assert left(w)[0], night
        await w.run("03:00")
        deep = left(w)[1]
        await w.run("06:29")
        assert left(w)[0], night
        if not late:
            assert left(w)[1] > deep
        await w.run("09:30")
        assert left(w)[0] is False, night


async def test_the_ooler_is_not_written_all_the_time(tmp_path, monkeypatch):
    w = await ooler(tmp_path, monkeypatch)
    await w.run("19:05")
    n = box(w).plans
    await w.run("08:00")
    assert box(w).plans - n <= 6


async def test_the_ooler_off_tonight_and_given_back(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "ooler"))
    o = box(w).o
    box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS] = o.pack([(1320, 66), (1320 + 480, 0), (2 * 1440 + 1320, 68), (3 * 1440 + 400, 0)])
    own = [box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS]]
    await w.connect({"bed": "ooler"}, units={"left": "AA:00:00:00:00:00"})
    await w.run("19:30")
    assert [box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS]] != own
    await w.press(lambda e, now: e.tonight(now, "skip"))
    w.crash()
    await w.run("08:00")
    assert not [d for _, d in w.trace if d["left"][0]]              # off tonight, also without the phone
    w.boot()
    await w.run("08:10")
    async with w.k.turn:
        await w.phone.turn_off()
        await w.k.let_go()
    assert [box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS]] == own


async def deaf_ooler(tmp_path, mp):
    """One that ignores everything but its power button while it is off."""
    w = LiveWorld(tmp_path, mp, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "ooler"))
    box(w).deaf_when_off = True
    return w


async def test_the_ooler_turns_off_even_when_its_plan_cannot_be_written_first(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "ooler"))
    await w.connect({"bed": "ooler"}, units={"left": "AA:00:00:00:00:00"})
    await w.run("22:30")
    assert left(w)[0]
    real, failed = w.k.sync, []

    async def broken(now):
        failed.append(now)
        raise RuntimeError("something nobody thought of")
    monkeypatch.setattr(w.k, "sync", broken)
    assert await w.phone.driver.set_zone("left", on=False)
    monkeypatch.setattr(w.k, "sync", real)
    assert failed and left(w)[0] is False


async def test_an_ooler_that_takes_nothing_while_off(tmp_path, monkeypatch):
    """It is switched on for a moment to take the plan, and off again."""
    w = await deaf_ooler(tmp_path, monkeypatch)
    await w.connect({"bed": "ooler"}, units={"left": "AA:00:00:00:00:00"})
    await w.run("19:05")
    assert w.k.kept_ok and not w.k.view(w.now())["error"] and not left(w)[0]
    assert len(box(w).power_log) <= 4
    w.crash()
    await w.run("22:30")
    assert left(w)[0]
    await w.run("08:00")
    assert left(w)[0] is False


async def test_off_tonight_and_given_back_on_an_ooler_that_takes_nothing_while_off(tmp_path, monkeypatch):
    w = await deaf_ooler(tmp_path, monkeypatch)
    o = box(w).o
    box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS] = o.pack([(1320 + 1440, 66), (1320 + 1920, 0)])
    own = [box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS]]
    await w.connect({"bed": "ooler"}, units={"left": "AA:00:00:00:00:00"})
    await w.run("22:30")
    assert left(w)[0]
    n = len(box(w).power_log)
    await w.press(lambda e, now: e.tonight(now, "skip"))
    assert left(w)[0] is False and w.k.kept_ok
    assert box(w).power_log[n:] == [b"\0"]                          # written while still on: no switching on again
    w.crash()
    await w.run("08:00")
    assert not [d for t, d in w.trace if t > ts(f"{D}T22:31") and d["left"][0]]
    w.boot()
    await w.run("08:10")
    async with w.k.turn:
        await w.phone.turn_off()
        await w.k.let_go()
    assert [box(w).v[o.PLAN_TIMES], box(w).v[o.PLAN_TEMPS]] == own and not left(w)[0]


async def test_an_ooler_that_never_takes_the_schedule_is_moved_by_the_phone(tmp_path, monkeypatch):
    """Nothing is called saved unless it can be read back, and it isn't switched on again and again for it."""
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "ooler"))
    b = box(w)
    took = b.write
    b.write = lambda char, d: None if char in (b.o.PLAN_TIMES, b.o.PLAN_TEMPS, b.o.PLAN_NO) else took(char, d)
    await w.connect({"bed": "ooler"}, units={"left": "AA:00:00:00:00:00"})
    await w.run("21:00")
    assert not w.k.kept_ok and w.k.view(w.now())["error"] and w.k.view(w.now())["missing"]
    assert b.power_log.count(b"\1") == 1 and not left(w)[0]
    await w.run("23:00")
    assert left(w)[0] and not w.k.kept_ok


@pytest.mark.parametrize("what", ["CLOCK", "ZONE"])
async def test_an_ooler_that_drops_the_clock(tmp_path, monkeypatch, what):
    """Its plan goes by its own clock: unless that and the time zone read back right, the plan isn't called saved."""
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "ooler"))
    b = box(w)
    took = b.write
    b.write = lambda char, d: None if char == getattr(b.o, what) else took(char, d)
    await w.connect({"bed": "ooler"}, units={"left": "AA:00:00:00:00:00"})
    await w.run("19:10")
    assert not w.k.kept_ok and w.k.view(w.now())["error"]


async def test_an_ooler_cleaning_is_left_alone(tmp_path, monkeypatch):
    w = await ooler(tmp_path, monkeypatch)
    await w.run("19:05")
    b = box(w)
    b.clean(True)
    n = len(w.maker.log)
    await w.run("19:45")
    assert w.phone.driver.status()["detail"] == "Cleaning"
    assert not [x for x in w.maker.log[n:] if x[2] in (b.o.POWER, b.o.SET_F)]
    assert b.v[b.o.SET_F] == bytes([75]) and b.v[b.o.POWER] == b"\1"
    b.clean(False)
    await w.run("22:30")
    assert left(w)[0] and w.phone.driver.status()["detail"] == "connected" and not w.misses(ts(f"{D}T22:00"), w.now())


async def test_the_bedjet_ends_the_night_by_itself(tmp_path, monkeypatch):
    """The phone dies at 2 AM: the BedJet can't follow the plan, but its timer still turns it off after the night."""
    w = await bedjet(tmp_path, monkeypatch)
    await w.run("02:00")
    w.crash()
    await w.run("06:00")
    assert left(w)[0]
    await w.run("07:15")
    assert left(w)[0] is False


async def test_a_bedjet_warms_someone_who_gets_cold(tmp_path, monkeypatch):
    """It blows air: the temperatures of a water bed would leave them under a fan all night."""
    w = await bedjet(tmp_path, monkeypatch, feel="cold")
    await w.run("22:30")
    seen = set()
    for t in ("23:30", "01:00", "03:00", "05:00", "06:20"):
        await w.run(t)
        seen.add(box(w).mode)
        assert 29 <= left(w)[1] <= 36
    assert seen <= {1, 3}
    await w.press(lambda e, now: e.flash("cold", now))
    assert left(w)[1] >= 38 and box(w).mode == 1


async def test_a_bedjet_that_ends_its_heat_is_started_again(tmp_path, monkeypatch):
    w = await bedjet(tmp_path, monkeypatch, feel="cold", bed="20:30", wake="07:30")
    await w.run("22:00")
    assert box(w).mode in (1, 3)
    box(w).mode = 0                                                 # its own limit, or someone leaning on the remote
    await w.run(4)
    assert box(w).mode in (1, 3) and not w.misses(w.now() - 30, w.now())


@pytest.mark.parametrize("which", [bedjet, ooler])
async def test_a_change_on_the_remote_is_noticed(tmp_path, monkeypatch, which):
    w = await which(tmp_path, monkeypatch)
    await w.run("23:30")
    want = left(w)[1]
    b = box(w)
    if which is bedjet:
        b.write(ble_command, bytes([7, 2]))
    else:
        b.write(b.o.SET_F, bytes([90]))
    assert abs(left(w)[1] - want) > 3
    await w.run(3)
    assert abs(left(w)[1] - want) < 0.7


async def test_an_ooler_is_paired_while_it_lets_a_phone_in(tmp_path, monkeypatch):
    """It takes a new phone for about a minute only: that has to be used right away, not after all the questions."""
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "ooler"))
    at = {"left": "AA:00:00:00:00:00"}
    w.maker.lets_in = w.now() - 1
    with pytest.raises(CommandError, match="Hold its power button"):
        await beds.look({"bed": "ooler"}, w.phone)
    w.maker.lets_in = w.now() + 60
    assert [x["id"] for x in (await beds.look({"bed": "ooler"}, w.phone))["beds"]] == [at["left"]]
    w.maker.lets_in = w.now() - 600                                  # ten minutes of questions later
    w.phone.store.put(beds.CHOICE, {"bed": "ooler"})
    await S.start_live(w.phone, units=at, sides=["left"], feel="hot", bed="22:15", wake="06:30")
    await w.run("23:30")
    assert left(w)[0] and not w.misses(w.now() - 1800, w.now())


async def test_an_ooler_that_forgot_this_phone(tmp_path, monkeypatch):
    """The phone still has the old pairing, the OOLER doesn't: holding the button alone won't help, so it says what does."""
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "ooler"))
    at = "AA:00:00:00:00:00"
    w.maker.lets_in, w.maker.remembered = w.now() - 1, {at}
    with pytest.raises(CommandError, match="Bluetooth settings, forget the OOLER"):
        await beds.look({"bed": "ooler"}, w.phone)
    w.maker.lets_in, w.maker.remembered = w.now() + 60, set()        # forgotten on the phone, button held
    assert [x["id"] for x in (await beds.look({"bed": "ooler"}, w.phone))["beds"]] == [at]


async def test_a_bedjet_whose_link_went_dead(tmp_path, monkeypatch):
    """The phone still calls the link open but nothing comes through any more: it is dropped and made again, and the night goes on."""
    w = await bedjet(tmp_path, monkeypatch)
    await w.run("23:30")
    w.maker.go_silent()
    await w.run(3)
    assert not w.maker.silent and w.phone.driver.status()["online"]
    await w.run("06:20")
    assert not w.misses(w.now() - 6 * 3600, w.now())


async def test_a_bedjet_is_never_asked_for_more_heat_than_it_has(tmp_path, monkeypatch):
    w = await bedjet(tmp_path, monkeypatch, feel="cold")
    await w.run("23:30")
    assert w.phone.driver.temp_range_c() == (16.0, 40.0)
    await w.press(lambda e, now: e.flash("cold", now))
    assert box(w).mode == 1 and box(w).target == 80 and left(w)[1] == 40.0
    n = len(w.maker.log)
    await w.run(3)
    assert len(w.maker.log) == n                                    # confirmed: not asked again and again


# a fan speed of its own (each phase of a rhythm can have one)
def jet(monkeypatch):
    """A BedJet's driver alone, with the unit it talks to."""
    from embertide.clock import FixedClock
    from embertide.drivers import bedjet_ble, ble
    from embertide.drivers.sim import SimBed
    clock = FixedClock(ts(f"{D}T21:00"), "America/New_York")
    radio = PretendRadio(clock, SimBed(clock), "bedjet")
    for m in (ble, bedjet_ble):
        monkeypatch.setattr(m, "_now", clock.now_ts)
    return clock, radio, bedjet_ble.BedJetBle({"left": "AA:00:00:00:00:00"}, radio)


def said(radio) -> list[tuple]:
    out = [tuple(x[3]) for x in radio.log]
    radio.log.clear()
    return out


async def test_a_bedjet_fan_speed_in_heat(monkeypatch):
    from embertide.drivers.base import Cap
    clock, radio, d = jet(monkeypatch)
    b = next(iter(radio.units.values()))
    assert Cap.FAN_SPEED in d.capabilities and Cap.FAN_SPEED in d.untried
    assert await d.set_zone("left", on=True, temp_c=32.0, fan_pct=70) is True
    assert said(radio) == [(1, 6), (3, 64), (7, 13)]                # the mode, the temperature, then the fan: 70 %
    assert (b.mode, b.target, b.fan) == (3, 64, 13)
    clock.advance(120)
    await d._poll_once()
    assert d.latest().zones["left"].setpoint_c == 32.0
    assert await d.set_zone("left", on=True, temp_c=31.0) is True   # none given: only the temperature, the fan stays
    assert said(radio) == [(3, 62)] and b.fan == 13
    assert await d.set_zone("left", on=True, temp_c=31.0, fan_pct=100) is True
    assert said(radio) == [(3, 62), (7, 19)]
    assert await d.set_zone("left", on=True, temp_c=31.0, fan_pct=5) is True
    assert said(radio) == [(3, 62), (7, 0)]


async def test_a_bedjet_fan_speed_in_cooling_is_not_taken_for_its_temperature(monkeypatch):
    clock, radio, d = jet(monkeypatch)
    b = next(iter(radio.units.values()))
    assert await d.set_zone("left", on=True, temp_c=20.0) is True   # none given: the fan the temperature stands for
    assert said(radio) == [(1, 2), (7, 13)]
    assert await d.set_zone("left", on=True, temp_c=20.0, fan_pct=30) is True
    assert said(radio) == [(7, 5)] and b.fan == 5                   # 30 %, in its place
    for _ in range(3):
        clock.advance(120)                                          # long past the time a new setting may take to show
        await d._poll_once()
        # cooling shows the fan as a temperature (30 % = 26 °C): the side still says what was asked for, so the core has
        # nothing to send again
        assert d.latest().zones["left"].setpoint_c == 20.0
    b.write(ble_command, bytes([1, 3]))                             # heat pressed on its remote: that is still seen
    clock.advance(120)
    await d._poll_once()
    assert d.latest().zones["left"].setpoint_c == 34.0
    assert await d.set_zone("left", on=True, temp_c=20.0, fan_pct=30) is True
    assert said(radio) == [(1, 2), (7, 5)]
    assert await d.set_zone("left", on=True, temp_c=20.0) is True   # without one again: as it always was
    assert said(radio) == [(7, 13)]
    b.write(ble_command, bytes([7, 2]))                             # the fan turned down on the remote
    clock.advance(120)
    await d._poll_once()
    assert d.latest().zones["left"].setpoint_c > 25
    assert await d.set_zone("left", on=True, temp_c=20.0, fan_pct=30) is True
    assert await d.set_zone("left", on=False) is True
    assert not d._fan_chosen and d.latest().zones["left"].on is False


@pytest.mark.parametrize("feel", ["hot", "cold"])
async def test_a_bedjet_blows_as_hard_as_each_phase_says(tmp_path, monkeypatch, feel):
    """A whole night, cooling or heating: each phase's fan speed reaches the BedJet, and it isn't asked again and again."""
    w = await bedjet(tmp_path, monkeypatch, feel=feel)
    for rh in w.k.person().rhythms:
        for ph in rh.phases:
            ph.fan_pct = {"deep": 35, "late": None}.get(ph.id, 80)
    w.c.reload_household(w.c.household)
    await w.run("22:00")
    assert left(w)[0] and box(w).mode in ((4,) if feel == "hot" else (1, 3)) and box(w).fan == 15      # 80 %, getting ready
    await w.run("01:00")
    assert w.e.s.phase_id == "deep" and w.e.s.fan_pct == 35 and box(w).fan == 6
    n = len([x for x in w.maker.log if x[3][0] != 2])               # (its timer is another matter)
    await w.run(30)
    assert len([x for x in w.maker.log if x[3][0] != 2]) == n       # confirmed: nothing is sent again
    assert w.phone.driver.latest().zones["left"].setpoint_c == pytest.approx(w.e.s.target_c, abs=0.26)
    await w.run("04:30")
    assert w.e.s.phase_id == "late" and w.e.s.fan_pct is None       # "Automatic": the BedJet's own way again
    if feel == "hot":
        assert box(w).fan == w.phone.driver.inner._fan(w.e.s.target_c) and not w.misses(w.now() - 1800, w.now())
    else:
        assert box(w).fan == 6                                      # in heat the fan is left as it is
    await w.run("08:00")
    assert not left(w)[0]


async def quiet(tmp_path, mp, **kw):
    """A BedJet that sends no status while it is off."""
    def make(c, s):
        r = PretendRadio(c, s, "bedjet")
        next(iter(r.units.values())).quiet_when_off = True
        return r
    w = LiveWorld(tmp_path, mp, f"{D}T19:00", make)
    await w.connect({"bed": "bedjet"}, units={"left": "AA:00:00:00:00:00"}, **kw)
    return w


@pytest.mark.parametrize("feel", ["hot", "cold"])
async def test_a_bedjet_that_says_nothing_while_off(tmp_path, monkeypatch, feel):
    w = await quiet(tmp_path, monkeypatch, feel=feel)
    assert w.phone.driver.status()["online"] and not left(w)[0]
    t0 = w.now()
    await w.run("19:30")
    assert w.phone.driver.status()["online"] and "reach" not in w.k.phone_view(w.now())["line"]
    await w.run("22:00")
    assert left(w)[0] and box(w).mode
    await w.run("09:00")
    assert not left(w)[0] and not box(w).mode and not w.misses(t0 + 300, w.now())
    assert w.phone.driver.status()["online"]
    n = len(w.maker.log)
    await w.run("10:00")
    assert len(w.maker.log) == n                                    # off and silent: nothing is pressed
    w.maker.online = False
    await w.run("10:20")
    assert not w.phone.driver.status()["online"]                    # silent is not the same as out of reach


async def test_a_quiet_bedjet_turned_off_at_night_stays_off(tmp_path, monkeypatch):
    w = await quiet(tmp_path, monkeypatch)
    await w.run("23:30")
    await w.press(lambda e, now: e.tonight(now, "skip"))
    assert not box(w).mode
    n = len(w.maker.log)
    await w.run("23:50")
    assert not box(w).mode and len(w.maker.log) - n <= 1
    await w.press(lambda e, now: e.tonight(now, "resume"))
    assert box(w).mode


async def test_a_bedjet_with_a_shorter_timer_is_not_set_over_and_over(tmp_path, monkeypatch):
    w = await bedjet(tmp_path, monkeypatch, feel="cold")
    box(w).most[1] = box(w).most[3] = 2 * 3600                      # both heats run two hours here, no more
    await w.run("22:30")
    assert box(w).mode in (1, 3)
    n = box(w).runtimes
    await w.run("23:30")
    assert box(w).runtimes - n <= 8


async def test_a_bedjet_that_ignores_a_longer_timer_is_not_asked_all_the_time(tmp_path, monkeypatch):
    w = await bedjet(tmp_path, monkeypatch, feel="cold")
    b = box(w)
    took = b.write
    b.write = lambda char, d: None if d[0] == 2 else took(char, d)
    await w.run("22:30")
    n = len([x for x in w.maker.log if x[3][0] == 2])
    await w.run("23:30")
    assert len([x for x in w.maker.log if x[3][0] == 2]) - n <= 14


async def test_a_bedjet_v2_is_told_apart(tmp_path, monkeypatch):
    """The older one advertises as plain BEDJET and speaks another language."""
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "bedjet"))
    b = box(w)
    b.name = "BEDJET"

    def read(char):
        from embertide.drivers.ble import BleError
        raise BleError("That isn't the bed this app knows")
    b.read = read
    with pytest.raises(CommandError, match="Only the BedJet 3 works here.*V2.*Home Assistant"):
        await beds.look({"bed": "bedjet"}, w.phone)


async def test_two_bedjets_for_the_whole_bed(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendRadio(c, s, "bedjet", ("left", "right")))
    await w.connect({"bed": "bedjet"}, units={"left": "AA:00:00:00:00:00", "right": "AA:00:00:00:00:01"}, sides=["left", "right"])
    assert [x["name"] for x in w.seen["beds"]] == ["Bedroom", "Bedroom"]
    await w.run("23:00")
    assert w.sim.z["left"].on and w.sim.z["right"].on and abs(w.sim.z["left"].setpoint - w.sim.z["right"].setpoint) < 0.6
    await w.run("08:00")
    assert not w.sim.z["left"].on and not w.sim.z["right"].on


async def test_bluetooth_that_comes_later(tmp_path, monkeypatch):
    """After a restart the app hands its Bluetooth in a moment later: the setup stays, and the night goes on then."""
    w = await bedjet(tmp_path, monkeypatch)
    await w.run("23:00")
    w.crash()
    w.boot()
    w.phone.ble = None
    await w.run(10)
    assert w.phone.kind == "bedjet" and w.k.on()
    w.phone.ble = w.maker
    await w.run(3)
    assert not w.misses(w.now() - 30, w.now())


# ---------- Home Assistant ----------
async def test_home_assistant_signs_the_phone_out(tmp_path, monkeypatch):
    w = await home(tmp_path, monkeypatch, unit="°C")
    await w.run("22:00")
    assert [x["id"] for x in w.seen["beds"]][:2] == ["climate.bed_left", "climate.bed_right"]     # beds first, not the hallway
    w.maker.refresh.clear()                                         # taken away in Home Assistant
    await w.run("23:30")
    assert not w.phone.ha.saved and "reach" in w.k.phone_view(w.now())["line"]


# ---------- what free-sleep does that the plan has to know ----------
async def test_a_pod_side_that_is_away_is_not_set_up(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendPod)
    w.maker.settings["left"]["awayMode"] = True
    with pytest.raises(S.SetupError, match="Away mode is on for your side"):
        await w.connect(POD)
    assert w.maker.writes == 0 and not w.phone.setup.get("on") and w.maker.settings["left"]["awayMode"]


async def test_away_mode_switched_on_later_is_said(tmp_path, monkeypatch):
    w = await pod(tmp_path, monkeypatch)
    await w.run("19:30")
    assert w.k.view(w.now())["error"] is None and w.k.view(w.now())["note"] is None
    w.maker.settings["left"]["awayMode"] = True
    await w.run("19:45")
    v = w.k.view(w.now())
    assert "Away mode is on for your side" in v["error"] and v["note"] == v["error"] and v["missing"]
    assert "Away mode" in w.k.phone_view(w.now())["line"]
    await w.run("23:00")
    assert left(w)[0]                                               # the phone still moves it
    w.maker.settings["left"]["awayMode"] = False
    await w.run("23:30")
    assert w.k.view(w.now())["error"] is None and not w.k.view(w.now())["missing"]


async def test_the_other_side_away_is_warned_about(tmp_path, monkeypatch, caplog):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendPod)
    w.maker.settings["right"]["awayMode"] = True
    await w.connect(POD)
    await w.run("23:00")
    v = w.k.view(w.now())
    assert "both sides together" in v["note"] and v["error"] is None and not v["missing"]
    assert len([r for r in caplog.records if r.name == "embertide.solo" and "both sides" in r.getMessage()]) == 1


@pytest.mark.parametrize("off", [False, True])
async def test_an_alarm_changed_meanwhile_survives_giving_the_pod_back(tmp_path, monkeypatch, off):
    w = await pod(tmp_path, monkeypatch)
    await w.run("22:00")
    w.maker.week["left"]["friday"]["alarm"].update(time="07:40", enabled=True)
    async with w.k.turn:
        await w.k.let_go(for_server=off)
    assert w.maker.week["left"]["friday"]["alarm"]["time"] == "07:40" and w.maker.week["left"]["friday"]["alarm"]["enabled"]
    assert not [b for _, m, p, b, _ in w.maker.log if p == "/api/schedules" and m == "POST" and "alarm" in json.dumps(b)]


async def test_handing_the_pod_to_a_server_stops_its_own_temperatures(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendPod)
    w.maker.week["left"]["monday"]["power"].update(enabled=True, on="21:30", off="07:15", onTemperature=70)
    w.maker.week["left"]["monday"]["temperatures"] = {"02:00": 66}
    own = json.loads(json.dumps(w.maker.week))
    await w.connect(POD)
    await w.run("22:00")
    from embertide.solo import leave
    w.phone.store.put(leave.MOVED, {"url": "http://192.168.1.20:8790", "at": w.now(), "say": {}, "left": False})
    assert await leave.let_go(w.phone)
    assert all(not d["temperatures"] and not d["power"]["enabled"] for d in w.maker.week["left"].values())
    await leave.stay(w.phone)                                       # later: this phone takes the bed again, then gives it back
    await w.connect(POD)
    await w.run("23:00")
    async with w.k.turn:
        await w.phone.turn_off()
        await w.k.let_go()
    assert w.maker.week == own


async def test_a_night_longer_than_the_pod_stays_on(tmp_path, monkeypatch):
    w = await pod(tmp_path, monkeypatch, bed="19:30", wake="10:00")
    await w.run("19:10")
    assert "12 hours" in w.k.view(w.now())["note"]
    for t in ("21:00", "03:00", "07:30", "09:30"):
        await w.run(t)
        assert left(w)[0], t                                        # with the phone there it is turned on again


async def test_an_old_free_sleep_is_to_be_updated_first(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendPod)
    w.maker.version = "2.1.5"
    with pytest.raises(CommandError, match="Update free-sleep on the Pod first"):
        await w.connect(POD)
    w.maker.version = "3.0.1"
    await w.connect(POD)


async def test_sleepme_asking_for_a_break_during_setup(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendSleepme)
    w.phone.store.put(beds.CHOICE, KEY)
    w.maker.minute = [w.now()] * 10
    with pytest.raises(S.SetupError, match="short break"):
        await S.start_live(w.phone, units={"left": "dock-left"}, sides=["left"], feel="hot", bed="22:15", wake="06:30")
    w.maker.minute = [w.now()] * 10
    with pytest.raises(CommandError, match="short break"):
        await beds.look(KEY, w.phone)


@pytest.mark.parametrize("shape", ["ha-bedjet", "esphome"])
@pytest.mark.parametrize("unit", ["°F", "°C"])
async def test_a_bedjet_in_home_assistant_cools_then_warms(tmp_path, monkeypatch, shape, unit):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", lambda c, s: PretendBedJetHome(c, s, shape, unit))
    choice = {"bed": "ha-climate", "url": "http://homeassistant.local:8123"}
    from urllib.parse import parse_qs, urlsplit
    url = w.phone.ha.begin(choice["url"], w.phone.ha_redirect())
    await w.phone.ha.finish({k: v[0] for k, v in parse_qs(urlsplit(w.maker.allow(url)).query).items()})
    await w.connect(choice, units={"left": "climate.bed_left"}, feel="hot")
    jet = w.maker.jets["climate.bed_left"]
    assert w.phone.driver._kind_for("left") == "bedjet"             # known by its shape: it is called "Air left"
    await w.run("23:30")
    assert jet.mode in ("cool", "fan_only")
    await w.press(lambda e, now: e.flash("cold", now))
    assert jet.mode == "heat" and abs(jet.target - 40.0) < 0.3 and not jet.refused
    await w.run("00:30")
    assert jet.mode in ("cool", "fan_only") and not jet.refused
    await w.press(lambda e, now: e.flash("cold", now))
    assert jet.mode == "heat" and abs(jet.target - 40.0) < 0.3
    await w.run("09:00")
    assert jet.mode == "off" and not jet.refused


# ---------- what the person gets wrong ----------
async def test_setup_says_what_is_wrong(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendPod)
    w.maker.online = False
    with pytest.raises(Exception, match="Can't find the Pod there"):
        await w.connect(POD)
    w.maker.online = True
    with pytest.raises(S.SetupError, match="during the day"):
        await w.connect(POD, bed="09:00", wake="17:00")
    assert not w.phone.setup.get("on") and w.phone.kind == "orion"
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendSleepme)
    with pytest.raises(Exception, match="accept that token"):
        await w.connect({"bed": "sleepme", "key": "wrong-token"}, units={"left": "dock-left"})


async def test_other_hours_at_the_weekend(tmp_path, monkeypatch):
    w = await pod(tmp_path, monkeypatch, late_bed="23:45", late_wake="09:00")
    assert sorted(len(r.days) for r in w.k.person().rhythms) == [2, 5]
    await w.run("19:03")
    week = w.maker.week["left"]
    assert week["friday"]["power"]["off"] > "09:00" and week["thursday"]["power"]["off"] < "07:30"


# ---------- anything can happen ----------
@pytest.mark.parametrize("seed", range(25))
async def test_random_nights(tmp_path, monkeypatch, seed):
    r = random.Random(seed)
    which = ALL[seed % 5]
    w = await which(tmp_path, monkeypatch, feel=r.choice(["hot", "cold", "between"]), start_by=r.choice(["bedtime", "charger"]))
    calm, end = w.now() + 300, w.now() + 40 * 3600
    w.phone.charger(False)
    while w.now() < end:
        await w.run(r.choice([4, 9, 17, 33, 61]))
        do = r.choice(["plug", "flash", "adjust", "skip", "resume", "crash", "net", "bed", "none", "none", "none"])
        if do == "plug":
            w.phone.charger(not w.k.charging)
        elif do in ("flash", "adjust", "skip", "resume"):
            await w.press({"flash": lambda e, now: e.flash(r.choice(["hot", "cold"]), now),
                           "adjust": lambda e, now: e.adjust(now, delta_c=r.choice([-1.0, 1.0])) if e.s.base_c is not None else None,
                           "skip": lambda e, now: e.tonight(now, "skip"), "resume": lambda e, now: e.tonight(now, "resume")}[do])
        elif do == "crash":
            w.crash()
            await w.run(r.choice([2, 20, 90]))
            w.boot()
            w.phone.charger(False)
        elif do == "net":
            w.net = False
            await w.run(r.choice([3, 30, 120]))
            w.net = True
        elif do == "bed":
            w.maker.online = False
            await w.run(r.choice([3, 25, 70]))
            w.maker.online = True
        if do in ("crash", "net", "bed"):
            calm = w.now() + 600
        elif w.now() > calm:
            bad = w.misses(calm, w.now())
            assert not bad, (do, bad[:3])
    assert not [d for _, d in w.trace if d["right"][0]]
    assert not [x for x in w.maker.log if x[4] in (400, 429)]


async def test_autopilot_goes_by_what_was_pressed(tmp_path, monkeypatch):
    """A bed that can't tell who is in it has no nights to learn from: Autopilot doesn't wait for them forever."""
    from embertide.autopilot_api import _release, _suggest
    w = await pod(tmp_path, monkeypatch)
    p = w.k.person()
    assert p.settings.autopilot.learn_skip and w.c.autopilot.learning(p, w.now())["done"]
    for _ in range(3):
        await w.run("02:00")
        await w.press(lambda e, now: e.flash("hot", now))
        w.c.store.event(w.now(), "hot_flash", p.id, "app")            # (as the button in the app does)
        await w.run("09:00")
    out = _release(w.c, p, _suggest(w.c, p))["items"]
    assert [x["direction"] for x in out] == ["cooler"]


async def test_autopilot_learns_from_a_tracker(tmp_path, monkeypatch):
    w = await sleepme(tmp_path, monkeypatch, make=lambda c, s: PretendSleepme(c, s, tracker="left"), start_by="in_bed", tracker="tracker")
    assert not w.k.person().settings.autopilot.learn_skip


async def test_the_morning_after_off_tonight(tmp_path, monkeypatch):
    """A change and then Off tonight, both for a night that is over by now: the phone may rest, and says what comes next."""
    w = await bedjet(tmp_path, monkeypatch)
    await w.run("23:30")
    await w.press(lambda e, now: e.adjust(now, delta_c=1.0))
    assert w.k.phone_view(w.now())["awake"]
    await w.press(lambda e, now: e.tonight(now, "skip"))
    v = w.k.phone_view(w.now())
    assert v["line"] == "Your side is off tonight"
    await w.run("08:00")
    v = w.k.phone_view(w.now())
    assert v["line"] == "All set for the next night" and not v["awake"]


async def test_opening_the_app_asks_the_bed_at_once():
    """Set up, put away, opened again: the first look doesn't wait out the long daytime pause, and a bed that only wasn't
    asked for a while is never called unreachable."""
    from types import SimpleNamespace
    from embertide.solo.live import CALM_S, PhoneBed

    class Bed:
        poll_s, looks, slow = 10.0, 0, 0.0
        def latest(self): return SimpleNamespace(online=True)
        async def stop(self): pass
        async def _poll_once(self): await asyncio.sleep(self.slow); self.looks += 1
    inner = Bed()
    b = PhoneBed(inner)
    await b.start()                                       # set up a moment ago, so it was read just now
    b.set_calm(True)                                      # and the app was put away before anything else happened
    await asyncio.sleep(.02)
    assert inner.looks == 0 and inner.poll_s == CALM_S
    inner.slow = .05
    b.set_calm(False)
    await asyncio.sleep(.02)
    assert inner.looks == 0 and inner.poll_s == CALM_S    # being asked: the last reading isn't out of date yet
    await asyncio.sleep(.08)
    assert inner.looks == 1 and inner.poll_s == 10.0
    b.set_calm(True); b.set_calm(False); b.set_calm(True)
    await asyncio.sleep(.08)
    assert inner.poll_s == CALM_S
    b.set_calm(False)
    await asyncio.sleep(.08)
    assert inner.poll_s == 10.0
    await b.stop()


def test_a_night_that_never_ran_is_no_night_to_look_back_at(tmp_path):
    """Set up in the morning, or off for the night: the bed was seen, but there is nothing to show or to ask about."""
    from datetime import date, datetime
    from types import SimpleNamespace
    from zoneinfo import ZoneInfo

    from embertide.engine.morning import review_page
    from embertide.engine.summary import summarize
    from embertide.seed import default_household
    from embertide.store import Store
    st, p, tz = Store(tmp_path / "x.db"), default_household().people[0], ZoneInfo("America/New_York")
    d = date(2026, 12, 22)
    t0, now = datetime(2026, 12, 22, 22, 0, tzinfo=tz).timestamp(), datetime(2026, 12, 23, 9, 0, tzinfo=tz).timestamp()

    def rows(on, target, occ=0, minutes=500):
        st._db.execute("DELETE FROM telemetry")
        st.telemetry([(t0 + i * 60, p.zone, on * (i < minutes), 21.0, 21.0, occ, None, None, 1, target if i < minutes else None, None, occ, p.id) for i in range(500)])
        return summarize(st, p, d, tz, now, series=True)
    page = review_page(SimpleNamespace(store=st, clock=SimpleNamespace(tz=tz)), p, d, now)
    assert rows(0, None)["idle"] and not page["has_data"] and page["basis"] == []     # and no review is based on it
    assert rows(1, 20.0, minutes=10)["idle"]                          # "off tonight" while it was getting ready
    assert not rows(1, 20.0)["idle"]                                  # it ran, though this bed can't tell who was in it
    assert not rows(0, None, occ=1)["idle"]                           # someone slept there with the bed off
