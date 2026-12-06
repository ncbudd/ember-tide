"""The cat lies on its owner's side first, then the owner gets in (2026-12-05/06). Sam (p2) sleeps on the right; one
cat, Biscuit. The pet guard should catch the cat, then let go once it's the person: when the watch has gone still, when
the phone is put down by the dial, and without waiting for a watch that has stopped sending (engine/controller.py
_watch_vote / _watch_pending / _phone_down_now, engine/pets.py)."""

from embertide.engine import watch as WATCH
from embertide.models import Pet
from simnight import Sim, ts

CAT = Pet(name="Biscuit", kind="cat", weight_kg=5, sleeps_on_bed="yes", side="either")
CAT_HR = 95          # under the pet-fast heart threshold: only the watch can tell it's not Sam


def rig(tmp_path, start):
    r = Sim(tmp_path, start)
    r.hh.pets = [CAT]
    r.dt = 15.0
    return r


def steps(r, n):
    now = r.clock.now_ts()
    WATCH.record(r.store, r.p2.id, [], [(now, n)], now)


def flick(now, a, period=60, on_s=45):
    """Occupied most of each minute from `a`, with a short empty blip (the strip flickering)."""
    return (now - a) % period < on_s


def recorder(log):
    def rec(r, now):
        f = r.c.fused.get("right") or {}
        log.append((now, f.get("present"), bool((f.get("pet") or {}).get("suspected"))))
    return rec


def first_present(log, after):
    return next((t for t, present, _ in log if t >= after and present is True), None)


def sus_events(r, a=None, b=None):
    return [e for e in r.events("pet_suspected") if e.get("zone") == "right"
            and (a is None or e["ts"] >= a) and (b is None or e["ts"] < b)]


async def test_tonights_replay_the_cat_first_then_sam_without_waiting_for_a_silent_watch(tmp_path):
    """23:52-00:27 Biscuit on the right (flickering), Sam walking about (watch steps); 00:27-00:38 the side empty, so the
    watch is told to stop (its last reading 00:34:35); 00:38:30 Sam lies down (2 min of flicker, then steady)."""
    r = rig(tmp_path, "2026-11-05T23:40")
    cat_a, cat_b = ts("2026-11-05T23:52"), ts("2026-11-06T00:27")
    sam_in, steady = ts("2026-11-06T00:38:30"), ts("2026-11-06T00:40:30")
    walk = {ts(f"2026-11-0{d}T{hm}"): n for d, hm, n in [(5, "23:56", 70), (6, "00:00", 48), (6, "00:05", 27),
            (6, "00:10", 52), (6, "00:16", 132), (6, "00:20", 45), (6, "00:24", 83), (6, "00:30", 83)]}
    hr_until = ts("2026-11-06T00:34:35")
    last_hr = {"t": -1e18}
    done = set()

    def world(r, now):
        on_cat = cat_a <= now < cat_b and flick(now, cat_a)
        if on_cat:
            r.bed.pets["right"] = CAT_HR
        else:
            r.bed.pets.pop("right", None)
        sam = now >= sam_in and (now >= steady or flick(now, sam_in, period=30, on_s=15))
        r.pad("right", sam)
        r.pad("left", False)
        for t, n in walk.items():
            if now >= t and t not in done:
                done.add(t)
                steps(r, n)
        if now <= hr_until and now - last_hr["t"] >= 120:
            last_hr["t"] = now
            r.watch(r.p2, 76)

    log: list = []
    await r.run("2026-11-06T00:50", script=world, watch=recorder(log))
    assert sus_events(r, cat_a, cat_b), "Biscuit is caught while he lies there"
    got = first_present(log, steady)
    assert got is not None and got <= ts("2026-11-06T00:41:30"), got     # was 00:46:30: an 8-minute wait for the watch
    assert not sus_events(r, ts("2026-11-06T00:39")), sus_events(r)
    assert all(present is True for t, present, _ in log if t >= ts("2026-11-06T00:42"))


def handover_world(*, watch_after_hr=True, phone_from=None, phone=None):
    """Biscuit from 00:00, Sam walking about until 00:10 (steps), Biscuit off and Sam on at 00:11 within the same stretch
    (the strip never empty 120 s). The watch reads Sam's heart rate (the pad's, once he's in) every 30 s."""
    cat_a, swap = ts("2026-11-06T00:00"), ts("2026-11-06T00:11")
    walk = [ts(f"2026-11-06T00:{m:02d}") for m in (2, 4, 6, 8, 10)]
    done = set()
    last = {"hr": -1e18, "phone": -1e18}

    def world(r, now):
        if cat_a <= now < swap:
            r.bed.pets["right"] = CAT_HR
        else:
            r.bed.pets.pop("right", None)
        r.pad("right", now >= swap + 15)               # Sam lies down 15 s after Biscuit jumps off
        r.pad("left", False)
        for t in walk:
            if now >= t and t not in done:
                done.add(t)
                steps(r, 60)
        if now - last["hr"] >= 30 and (now < swap or watch_after_hr):
            last["hr"] = now
            side = r.c.presence.sides.get("right")
            bpm = side.hr if (now >= swap + 15 and side is not None and side.hr) else 78
            r.watch(r.p2, bpm)
        if phone and phone_from is not None and now >= phone_from and now - last["phone"] >= 300:
            last["phone"] = now
            phone(r)
    return world


async def test_same_stretch_handover_rechecks_once_the_watch_is_still(tmp_path):
    r = rig(tmp_path, "2026-11-05T23:50")
    log: list = []
    await r.run("2026-11-06T00:40", script=handover_world(), watch=recorder(log))
    swap = ts("2026-11-06T00:11")
    assert sus_events(r, ts("2026-11-06T00:00"), swap), "Biscuit is caught first"
    cleared = [e for e in r.events("pet_cleared") if e.get("zone") == "right" and e["ts"] >= swap]
    assert cleared, "the pet guess lets go once it's Sam"
    got = first_present(log, swap)
    assert got is not None and got <= swap + 9 * 60, got
    assert not sus_events(r, swap + 9 * 60)
    assert r.started_count(r.p2) >= 1


def phone_on_bedside_charger(r):
    r.phone(r.p2, wifi_home=True, charging=True, watch_connected=True,
            dials=[{"minor": 2, "rssi": -50, "seen_at": r.clock.now_ts()}])


async def test_phone_on_the_bedside_charger_beats_the_pet_guess(tmp_path):
    """As above, but the watch sends nothing after 00:11; the phone goes on the charger by the right dial at 00:12."""
    r = rig(tmp_path, "2026-11-05T23:50")
    log: list = []
    world = handover_world(watch_after_hr=False, phone_from=ts("2026-11-06T00:12"), phone=phone_on_bedside_charger)
    await r.run("2026-11-06T00:30", script=world, watch=recorder(log))
    assert sus_events(r, ts("2026-11-06T00:00"), ts("2026-11-06T00:11"))
    quiet = ts("2026-11-06T00:13")                     # three minutes after the last step
    got = first_present(log, ts("2026-11-06T00:12"))
    assert got is not None and got <= quiet + 60, got
    assert not any(sus for t, _, sus in log if t >= quiet + 60)
    assert r.started_count(r.p2) >= 1


async def test_phone_on_the_charger_does_not_clear_the_cat_while_sam_walks_about(tmp_path):
    """22:00-23:30 Biscuit on the right, Sam's phone already on the bedside charger, Sam walking about (steps every
    2 min, watch on): the phone alone is not Sam lying there."""
    r = rig(tmp_path, "2026-11-05T21:50")
    last = {"step": -1e18, "hr": -1e18, "phone": -1e18}
    a, b = ts("2026-11-05T22:00"), ts("2026-11-05T23:30")

    def world(r, now):
        if a <= now < b:
            r.bed.pets["right"] = CAT_HR
        else:
            r.bed.pets.pop("right", None)
        r.pad("right", False)
        r.pad("left", False)
        if now - last["step"] >= 120:
            last["step"] = now
            steps(r, 50)
        if now - last["hr"] >= 60:
            last["hr"] = now
            r.watch(r.p2, 82)
        if now - last["phone"] >= 300:
            last["phone"] = now
            phone_on_bedside_charger(r)

    log: list = []
    await r.run("2026-11-05T23:25", script=world, watch=recorder(log))
    assert sus_events(r, a, b), "Biscuit is caught"
    later = [sus for t, _, sus in log if t >= a + 15 * 60]
    assert later and all(later), "and stays caught while Sam's watch keeps counting steps"
    assert r.started_count(r.p2) == 0
