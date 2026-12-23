"""The app without a server with beds other than Orion: whole nights in which the phone moves the bed itself, and for a Pod
also nights in which the phone isn't there. What isn't covered by a bed's own abilities (a dead phone on a Sleepme) is
checked for what it is, so nothing is promised that doesn't happen."""

import json
import random

import pytest

from embertide.solo import setup as S
from otherbeds import LiveWorld, PretendHome, PretendPod, PretendSleepme
from solokit import ts

D = "2026-12-22"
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


def left(w):
    z = w.sim.z["left"]
    return bool(z.on), round(z.setpoint, 1)


# ---------- ordinary nights ----------
@pytest.mark.parametrize("which", [sleepme, pod, home])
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


@pytest.mark.parametrize("which", [sleepme, pod, home])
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


@pytest.mark.parametrize("which", [sleepme, pod, home])
async def test_the_phone_restarts_or_loses_wifi_in_the_night(tmp_path, monkeypatch, which):
    w = await which(tmp_path, monkeypatch)
    await w.run("23:50")
    w.crash()
    await w.run("00:20")
    w.boot()
    await w.run("00:25")
    assert not w.misses(ts("2026-12-23T00:23"), w.now()) and w.e.s.started
    w.net = False
    await w.run("03:30")
    assert "reach" in w.k.phone_view(w.now())["line"]
    w.net = True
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


# ---------- Home Assistant ----------
async def test_home_assistant_signs_the_phone_out(tmp_path, monkeypatch):
    w = await home(tmp_path, monkeypatch, unit="°C")
    await w.run("22:00")
    assert [x["id"] for x in w.seen["beds"]][:2] == ["climate.bed_left", "climate.bed_right"]     # beds first, not the hallway
    w.maker.refresh.clear()                                         # taken away in Home Assistant
    await w.run("23:30")
    assert not w.phone.ha.saved and "reach" in w.k.phone_view(w.now())["line"]


# ---------- what the person gets wrong ----------
async def test_setup_says_what_is_wrong(tmp_path, monkeypatch):
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendPod)
    w.maker.online = False
    with pytest.raises(Exception, match="Can't reach the Pod"):
        await w.connect(POD)
    w.maker.online = True
    with pytest.raises(S.SetupError, match="during the day"):
        await w.connect(POD, bed="09:00", wake="17:00")
    assert not w.phone.setup.get("on") and w.phone.kind == "orion"
    w = LiveWorld(tmp_path, monkeypatch, f"{D}T19:00", PretendSleepme)
    with pytest.raises(Exception, match="refused that token"):
        await w.connect({"bed": "sleepme", "key": "wrong-token"}, units={"left": "dock-left"})


async def test_other_hours_at_the_weekend(tmp_path, monkeypatch):
    w = await pod(tmp_path, monkeypatch, late_bed="23:45", late_wake="09:00")
    assert sorted(len(r.days) for r in w.k.person().rhythms) == [2, 5]
    await w.run("19:03")
    week = w.maker.week["left"]
    assert week["friday"]["power"]["off"] > "09:00" and week["thursday"]["power"]["off"] < "07:30"


# ---------- anything can happen ----------
@pytest.mark.parametrize("seed", range(18))
async def test_random_nights(tmp_path, monkeypatch, seed):
    r = random.Random(seed)
    which = [sleepme, pod, home][seed % 3]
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
