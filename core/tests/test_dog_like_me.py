"""A large dog that sleeps like its owner: the same heart rate and breathing, so the learned range and the dog's learned
signature can't tell them apart. The phone (not by the bed, not on a charger) and its step counter are all there is on an
evening when the watch is on its own charger: still "connected", sending nothing. engine/pets.py, engine/petq.py,
engine/controller.py. Sam (p2) sleeps on the right, which has a bed radar; it sees the dog too.
Rhythm here: earliest start 21:00, usual bedtime 23:00, wake 08:30."""

import random

from embertide.drivers.base import SensorFrame
from embertide.engine import petq
from embertide.engine import phone_context as PC
from embertide.models import Pet
from sim2kit import catch, hm
from simnight import GlitchBed, Plan, Sim, ts

DOG = Pet(name="Rufus", kind="dog", weight_kg=29.5, sleeps_on_bed="yes", side="either")
CAT = Pet(name="Biscuit", kind="cat", weight_kg=4.5, sleeps_on_bed="yes", side="either")
BAND = {"hr": [56.0, 70.0], "br": [15.0, 21.0], "restless": 0.2}
DAY = "2026-11-05T"


class LikeMeBed(GlitchBed):
    """A pet at 115 or less on this bed breathes like a sleeping person, its heart mostly 50-60, now and then up to 78."""

    def _sensor(self, name, t, done):
        f = super()._sensor(name, t, done)
        if name in self.pets and not self.z[name].occupied and self.pets[name] < 115:
            rr = self.__dict__.setdefault("_dog_rr", random.Random(4))
            hr = rr.randint(50, 60) if rr.random() < 0.8 else rr.randint(47, 78)
            return SensorFrame(status=rr.choice([0, 0, 0, 4]), hr=hr, br=rr.randint(13, 18), clock=f.clock)
        return f


def sig(hr, hr_sd, br, br_sd, n=4000):
    return {"n_hr": n, "hr_mean": hr, "hr_m2": hr_sd ** 2 * (n - 1), "n_br": n, "br_mean": br, "br_m2": br_sd ** 2 * (n - 1)}


def rig(tmp_path, start, pets=(DOG,), sigs=True, band=BAND, radar=True):
    r = Sim(tmp_path, start, bed_cls=LikeMeBed)
    r.hh.pets = list(pets)
    for p in r.hh.people:
        for rh in p.rhythms:
            rh.schedule.window_start, rh.schedule.bedtime, rh.schedule.wake = "21:00", "23:00", "08:30"
    if sigs:
        r.store.put("pet_sigs", {p.id: sig(62, 11.4, 16, 3.2) if p.kind == "dog" else sig(150, 12, 28, 4) for p in pets})
    if band:
        r.c.autopilot.baseline = lambda p, now: {"band": band}
        r.c.autopilot.learning = lambda p, now: {"need": 7, "have": 14, "done": True, "skipped": False}
    r.radar = r.add("radar", "right") if radar else None
    r.dt = 30.0
    return r


def phone(r, steps=None, *, charging=False, dials=()):
    now = r.clock.now_ts()
    f = {"home": True, "wifi_home": True, "charging": charging, "bedtime_mode": False, "watch_connected": True,
         "dials": [{**d, "seen_at": now} for d in dials]}
    if steps is not None:
        f.update(steps_total=float(steps), steps_at=now)
    PC.update(r.store, r.p2.id, f, now, sharing=["location", "wifi", "charging", "watch", "dial", "watch_hr", "steps"])


def world(plan=None, *, dog=None, reports=(), do=()):
    """The dog on the right while `dog` = (from, to); `reports` = [(HH:MM, steps or None or a function of the rig)], the
    phone's check-ins; `do` = [(HH:MM, function of the rig)]. The watch never sends anything."""
    plan = plan or Plan()
    for at, what in reports:
        plan.at(at, what if callable(what) else (lambda x, n=what: phone(x, n)))
    for at, fn in do:
        plan.at(at, fn)

    def step(r, now):
        if dog and ts(DAY + dog[0]) <= now < (ts(DAY + dog[1]) if dog[1] >= "12" else ts("2026-11-06T" + dog[1])):
            r.bed.pets["right"] = 60
        elif dog:
            r.bed.pets.pop("right", None)
        plan(r, now)
        if r.radar is not None:
            r.radar.set(1.0 if (r.bed.z["right"].occupied or "right" in r.bed.pets) else 0.0)
    return step


def sus(r):
    return [e for e in r.events("pet_suspected") if e.get("zone") == "right"]


def asked(r):
    return [e for e in r.events("pet_question", "p2") if e.get("about") == "live"]


def open_q(r):
    return petq.open_for(r.store, r.p2.id, r.clock.now_ts())


def starts(r):
    return r.events("rhythm_started", "p2")


async def test_the_evening_the_dog_started_the_owners_night(tmp_path):
    """2026-12-29: the dog lies down on the owner's side at 20:30, the owner walks about. The phone checks in at 20:58, 21:26
    and 22:15 (home, not charging, no dial heard, 91 steps by the last one); the watch is on its charger, "connected" and
    silent. The night started on the dog at 21:00 and heated the side for 75 minutes."""
    r = rig(tmp_path, DAY + "20:00")
    got = catch(r)
    assert not petq.distinct(petq.sig_view(petq.pet_sigs(r.store)[r.hh.pets[0].id]), BAND)      # they sleep alike
    step = world(dog=("20:30", "22:40"), reports=[("20:58", 4000), ("21:26", 4030), ("22:15", 4091)])
    await r.run(DAY + "22:20", script=step)
    assert not starts(r), f"the dog started the night at {hm(starts(r)[0]['ts'])}"
    assert sus(r) and sus(r)[0]["pet"] == "Rufus" and sus(r)[0]["evidence"] == "phone", sus(r)
    assert len(asked(r)) == 1 and hm(asked(r)[0]["ts"]) <= "21:05", asked(r)
    assert [n.kind for n in got if n.person == "p2"] == ["pet_live"]
    assert open_q(r)["kind"] == "live"


def say(ans, pet=False):
    def fn(r):
        q = open_q(r)
        assert q is not None and q["kind"] == "live"
        petq.answer(r.c, q["id"], "p2", ans, r.hh.pets[0].id if pet else None, r.clock.now_ts())
    return fn


def kinds_told(got):
    return [n.kind for n in got if n.person == "p2"]


# ---------- the question, and what the answers do ----------
async def test_its_me_starts_the_night_at_the_next_tick(tmp_path):
    """Sam really is in bed early, phone in hand, the watch on its charger: held, asked within minutes, and "It's me" starts
    the night at once, counted from when they lay down. Nothing in that stretch is called the dog again, or asked again."""
    r = rig(tmp_path, DAY + "20:50")
    got = catch(r)
    step = world(Plan().sleep("right", "21:10", "06:50"), reports=[(f"{h}:{m:02d}", 4000) for h in (20, 21, 22, 23) for m in (5, 20, 35, 50)],
                 do=[("21:20", say("me"))])
    await r.run(DAY + "21:19", script=step)
    assert not starts(r) and open_q(r)["why"] == "phone" and sus(r)[0]["evidence"] == "phone"
    await r.run(DAY + "21:21", script=step)
    assert len(starts(r)) == 1 and starts(r)[0]["ts"] <= ts(DAY + "21:20") + r.dt
    assert ts(DAY + "21:10") <= starts(r)[0]["in_bed"] <= ts(DAY + "21:11")
    assert r.e(r.p2).s.state == "rhythm" and r.c.fused["right"]["present"] is True
    n = len(sus(r))
    await r.run("2026-11-06T07:20", script=step)
    assert len(starts(r)) == 1 and len(sus(r)) == n and not r.events("start_taken_back")
    assert kinds_told(got)[:1] == ["pet_live"] and "pet_question" not in kinds_told(got) and len(asked(r)) == 1
    assert not [q for q in petq.questions(r.store) if q["person"] == "p2" and q["status"] == "open"]


async def test_its_me_beats_a_watch_that_says_it_isnt(tmp_path):
    """Asked because of the phone; then someone else's wrist (the watch lent, or a bad reading) says it isn't Sam either.
    "It's me" counts more, and the night starts at the next tick."""
    r = rig(tmp_path, DAY + "22:00")
    base = world(Plan().sleep("right", "22:15", "06:50"), reports=[("22:05", 4000), ("22:20", 4000), ("22:35", 4000), ("22:50", 4000)],
                 do=[("22:50", say("me"))])

    def step(x, now):
        base(x, now)
        if now >= ts(DAY + "22:28"):
            x.watch(x.p2, 95)
    await r.run(DAY + "22:49", script=step)
    assert not starts(r) and r.c.fused["right"]["pet"]["evidence"] == "watch" and open_q(r)["why"] == "phone"
    await r.run(DAY + "22:51", script=step)
    assert len(starts(r)) == 1
    await r.run(DAY + "23:40", script=step)
    assert r.e(r.p2).s.state == "rhythm" and r.c.fused["right"]["present"] is True and len(starts(r)) == 1


async def test_the_dog_first_then_its_me_counts_from_after_the_last_walk(tmp_path):
    """The dog from 22:20, Sam up and about until 23:20 (steps), then in bed at 23:22 with the dog shoved off, the strip
    never reading empty in between. "It's me" at 23:24: the night doesn't begin an hour along."""
    r = rig(tmp_path, DAY + "22:00")
    step = world(Plan().sleep("right", "23:22", "06:50"), dog=("22:20", "23:22"),
                 reports=[("22:21", 4000), ("22:35", 4050), ("22:50", 4100), ("23:05", 4150), ("23:20", 4200)], do=[("23:24", say("me"))])
    await r.run(DAY + "23:30", script=step)
    assert len(starts(r)) == 1
    assert ts(DAY + "23:19") <= starts(r)[0]["in_bed"] <= ts(DAY + "23:24"), hm(starts(r)[0]["in_bed"])


async def test_its_the_dog_holds_past_bedtime_and_isnt_asked_again(tmp_path):
    r = rig(tmp_path, DAY + "20:00")
    got = catch(r)
    step = world(dog=("20:30", "23:40"), reports=[("20:58", 4000), ("21:26", 4030)], do=[("21:10", say("yes", pet=True))])
    await r.run("2026-11-06T00:30", script=step)
    assert not starts(r)
    assert kinds_told(got).count("pet_live") == 1 and "pet_question" not in kinds_told(got)
    assert len(r.events("pet_question", "p2")) == 1 and open_q(r) is None


async def test_one_question_a_night_and_a_quick_hop_asks_nothing(tmp_path):
    r = rig(tmp_path, DAY + "20:50")
    plan = Plan()
    for a, b in (("21:10", "21:13"), ("21:30", "21:50"), ("22:10", "22:30")):
        plan.at(a, lambda x: x.bed.pets.update(right=60)).at(b, lambda x: x.bed.pets.pop("right", None))
    step = world(plan, reports=[(f"{h}:{m:02d}", 4000) for h in (20, 21, 22) for m in (5, 20, 35, 50)])
    await r.run(DAY + "21:29", script=step)
    assert not asked(r) and not starts(r)
    await r.run(DAY + "22:50", script=step)
    assert len(asked(r)) == 1 and not starts(r)


async def test_the_dog_first_and_named_then_the_owner_early_is_asked_once_more(tmp_path):
    """The dog lies there from 20:30 and Sam says so at 21:10. The dog leaves at 21:30; Sam gets in at 22:00, an hour before
    the usual bedtime, phone in hand and the watch on its charger. Without a second question that start would be held
    until 23:00 with nothing said: Sam is asked once more, and "It's me" starts the night. A third stretch asks nothing."""
    r = rig(tmp_path, DAY + "20:00")
    plan = Plan().sleep("right", "22:00", "06:50", ups=[("22:30", "22:40")])
    step = world(plan, dog=("20:30", "21:30"), reports=[(f"{h}:{m:02d}", 4000) for h in (20, 21, 22, 23) for m in (5, 20, 35, 50)],
                 do=[("21:10", say("yes", pet=True)), ("22:10", say("me"))])
    await r.run(DAY + "21:59", script=step)
    assert len(asked(r)) == 1 and not starts(r) and open_q(r) is None
    await r.run(DAY + "22:09", script=step)
    assert len(asked(r)) == 2 and hm(asked(r)[1]["ts"]) <= "22:07" and open_q(r)["why"] == "phone" and not starts(r)
    await r.run(DAY + "22:12", script=step)
    assert len(starts(r)) == 1 and hm(starts(r)[0]["in_bed"]) <= "22:01"
    await r.run("2026-11-06T07:20", script=step)
    assert len(asked(r)) == 2 and len(starts(r)) == 1 and not r.events("start_taken_back")


async def test_a_second_question_needs_an_answer_to_the_first(tmp_path):
    """The first question was never answered: the dog coming back, or Sam in bed early, asks nothing more that night."""
    r = rig(tmp_path, DAY + "20:00")
    step = world(Plan().sleep("right", "22:00", "06:50"), dog=("20:30", "21:30"),
                 reports=[(f"{h}:{m:02d}", 4000) for h in (20, 21, 22, 23) for m in (5, 20, 35, 50)])
    await r.run(DAY + "22:40", script=step)
    assert len(asked(r)) == 1 and not starts(r)
    await r.run(DAY + "23:10", script=step)
    assert len(starts(r)) == 1 and len(asked(r)) == 1            # and the night still comes at the usual bedtime


async def test_no_question_when_lying_there_would_start_nothing(tmp_path):
    """Off for tonight, paused, or a rhythm that starts on the clock: no start is being held, so there is nothing to ask."""
    def clock(x):
        for rh in x.p2.rhythms:
            rh.schedule.start_on_presence = False
    for name, do in (("off", lambda x: x.e(x.p2).tonight(x.clock.now_ts(), "skip")),
                     ("paused", lambda x: x.e(x.p2).tonight(x.clock.now_ts(), "pause", 180)), ("clock", clock)):
        (tmp_path / name).mkdir()
        r = rig(tmp_path / name, DAY + "20:50")
        got = catch(r)
        reports = [("20:58", 4000), ("21:13", 4000), ("21:28", 4000), ("21:43", 4000)]
        await r.run(DAY + "21:50", script=world(dog=("20:55", "23:00"), reports=reports, do=[("20:51", do)]))
        assert sus(r) and not asked(r) and "pet_live" not in kinds_told(got), name


# ---------- the owner gets their night ----------
async def test_an_unanswered_question_never_costs_the_night(tmp_path):
    """Sam in bed at 21:30 with the phone in hand (or left in the kitchen), asleep before the question: at the usual bedtime
    the night starts as always."""
    r = rig(tmp_path, DAY + "20:50")
    step = world(Plan().sleep("right", "21:30", "06:50"), reports=[(f"{h}:{m:02d}", 4000) for h in (20, 21, 22, 23) for m in (5, 20, 35, 50)])
    await r.run("2026-11-06T07:20", script=step)
    assert len(starts(r)) == 1 and ts(DAY + "23:00") <= starts(r)[0]["ts"] <= ts(DAY + "23:05"), hm(starts(r)[0]["ts"])
    assert "out_of_bed" not in r.states(r.p2, DAY + "23:10", "2026-11-06T06:30")


async def test_after_bedtime_the_phone_alone_never_holds_or_takes_back(tmp_path):
    r = rig(tmp_path, DAY + "22:50")
    got = catch(r)
    step = world(Plan().sleep("right", "23:10", "06:50"), reports=[("22:55", 4000), ("23:12", 4040), ("23:27", 4040), ("23:42", 4044), ("23:57", 4044)])
    await r.run("2026-11-06T00:30", script=step)
    assert len(starts(r)) == 1 and starts(r)[0]["ts"] <= ts(DAY + "23:20")
    assert not sus(r) and not r.events("start_taken_back") and "pet_live" not in kinds_told(got)


async def test_the_watch_agreeing_is_never_the_dog(tmp_path):
    r = rig(tmp_path, DAY + "20:50")
    got = catch(r)
    base = world(Plan().sleep("right", "21:10", "06:50"), reports=[(f"{h}:{m:02d}", 4000 + 60 * m) for h in (20, 21, 22) for m in (5, 20, 35, 50)])

    def step(x, now):
        base(x, now)
        s = x.c.presence.sides.get("right")
        if s is not None and s.hr:
            x.watch(x.p2, s.hr)
    await r.run(DAY + "22:40", script=step)
    assert not sus(r) and "pet_live" not in kinds_told(got)
    assert len(starts(r)) == 1 and starts(r)[0]["ts"] <= ts(DAY + "21:20")


async def test_the_phone_on_a_charger_is_never_the_dog(tmp_path):
    """By the dial, or on a charger with no dial in the house at all."""
    for i, dials in enumerate(([{"minor": 2, "rssi": -55}], [])):
        (tmp_path / str(i)).mkdir()
        r = rig(tmp_path / str(i), DAY + "20:50")
        got = catch(r)
        on = lambda x, d=dials: phone(x, 4000, charging=True, dials=d)  # noqa: E731
        step = world(Plan().sleep("right", "21:10", "06:50"), reports=[("20:55", 3900), ("21:09", on), ("21:24", on), ("21:39", on), ("21:54", on)])
        await r.run(DAY + "22:10", script=step)
        assert not sus(r) and "pet_live" not in kinds_told(got), dials
        assert len(starts(r)) == 1 and starts(r)[0]["ts"] <= ts(DAY + "21:20")


async def test_putting_the_phone_down_by_the_dial_ends_the_hold(tmp_path):
    r = rig(tmp_path, DAY + "20:50")
    down = lambda x: phone(x, 4000, charging=True, dials=[{"minor": 2, "rssi": -55}])  # noqa: E731
    step = world(Plan().sleep("right", "21:10", "06:50"), reports=[("21:08", 4000), ("21:23", 4000), ("21:40", down), ("21:55", down)])
    await r.run(DAY + "21:39", script=step)
    assert sus(r) and not starts(r)
    await r.run(DAY + "22:00", script=step)
    assert len(starts(r)) == 1 and starts(r)[0]["ts"] <= ts(DAY + "21:45")


async def test_a_cat_household_is_unchanged(tmp_path):
    """The cat's heart gives it away, so the phone is left out of it: Sam early in bed, phone in hand, starts as always and is
    asked nothing; and a cat on the side is still the cat by its heart rate."""
    (tmp_path / "a").mkdir()
    (tmp_path / "b").mkdir()
    r = rig(tmp_path / "a", DAY + "20:50", pets=(CAT,))
    got = catch(r)
    reports = [(f"{h}:{m:02d}", 4000) for h in (20, 21, 22) for m in (5, 20, 35, 50)]
    await r.run(DAY + "22:00", script=world(Plan().sleep("right", "21:10", "06:50"), reports=reports))
    assert len(starts(r)) == 1 and starts(r)[0]["ts"] <= ts(DAY + "21:20")
    assert not sus(r) and not kinds_told(got)
    r = rig(tmp_path / "b", DAY + "20:50", pets=(CAT,), radar=False)
    plan = Plan().at("21:10", lambda x: x.bed.pets.update(right=160))
    await r.run(DAY + "22:00", script=world(plan, reports=reports))
    assert not starts(r) and sus(r)


async def test_a_cat_household_with_nothing_learned_keeps_a_running_night(tmp_path):
    """No learned range yet and only a cat: the phone and its steps never undo a night that runs, before or after bedtime."""
    for name, lie, reports in (("early", "21:10", [("21:40", 4000), ("21:55", 4100), ("22:10", 4200)]),
                               ("late", "23:10", [("23:12", 4000), ("23:27", 4100), ("23:42", 4200)])):
        (tmp_path / name).mkdir()
        r = rig(tmp_path / name, DAY + "20:50", pets=(CAT,), sigs=False, band=None)
        await r.run("2026-11-06T00:10", script=world(Plan().sleep("right", lie, "06:50"), reports=reports))
        assert len(starts(r)) == 1 and r.e(r.p2).s.started and not r.events("start_taken_back"), name


# ---------- the dog, other evenings ----------
async def test_a_signature_a_hair_outside_the_owners_range_changes_nothing(tmp_path):
    """The dog's average breathing drifts just below the owner's range: on paper they can be told apart, in the evening not."""
    r = rig(tmp_path, DAY + "20:00")
    r.store.put("pet_sigs", {r.hh.pets[0].id: sig(61, 11.4, 14.6, 3.2)})
    assert petq.distinct(petq.sig_view(petq.pet_sigs(r.store)[r.hh.pets[0].id]), BAND)
    step = world(dog=("20:30", "22:40"), reports=[("20:58", 4000), ("21:26", 4030), ("22:15", 4091)])
    await r.run(DAY + "22:20", script=step)
    assert not starts(r) and len(asked(r)) == 1


async def test_a_dog_with_nothing_learned_yet_is_held_too(tmp_path):
    r = rig(tmp_path, DAY + "20:00", sigs=False)
    step = world(dog=("20:30", "22:40"), reports=[("20:58", 4000), ("21:26", 4030), ("22:15", 4091)])
    await r.run(DAY + "22:20", script=step)
    assert not starts(r) and len(asked(r)) == 1


async def test_a_dog_there_since_the_afternoon(tmp_path):
    """The strip's stretch is handed on in 4-hour pieces: the hold and the answer still belong to the same stay."""
    r = rig(tmp_path, DAY + "16:40")
    reports = [(f"{h}:{m:02d}", 4000) for h in range(16, 23) for m in (5, 20, 35, 50)]
    step = world(dog=("17:20", "22:45"), reports=reports)
    await r.run(DAY + "21:30", script=step)
    assert not starts(r) and len(asked(r)) == 1 and hm(asked(r)[0]["ts"]) <= "21:01"
    say("me")(r)                                       # (whoever it is: they said so)
    await r.run(DAY + "21:32", script=step)
    assert len(starts(r)) == 1


async def test_walking_about_after_bedtime_holds_the_start_and_asks(tmp_path):
    """The dog from 22:30 and Sam still up at 23:30: the phone, not by the bed, keeps counting steps. Then the steps stop: the
    phone may be lying in the kitchen with Sam in bed, so the night starts."""
    r = rig(tmp_path, DAY + "22:20")
    step = world(dog=("22:30", "02:00"), reports=[("22:25", 4000), ("22:35", 4010), ("22:50", 4080), ("23:05", 4140), ("23:20", 4180), ("23:35", 4200), ("23:50", 4200)])
    await r.run(DAY + "23:49", script=step)
    assert not starts(r) and len(asked(r)) == 1
    await r.run("2026-11-06T00:10", script=step)
    assert len(starts(r)) == 1 and ts(DAY + "23:50") <= starts(r)[0]["ts"] <= ts(DAY + "23:55")


async def test_steps_and_then_a_silent_phone_give_the_night_back(tmp_path):
    """The last word at 23:05 was "walking": it holds the start for as long as a check-in counts (20 minutes), no longer."""
    r = rig(tmp_path, DAY + "22:20")
    step = world(dog=("22:30", "02:00"), reports=[("22:35", 4010), ("22:50", 4080), ("23:05", 4140)])
    await r.run("2026-11-06T00:10", script=step)
    assert len(starts(r)) == 1 and ts(DAY + "23:25") <= starts(r)[0]["ts"] <= ts(DAY + "23:30"), hm(starts(r)[0]["ts"])


# ---------- a start that is minutes old ----------
async def test_a_start_made_while_the_phone_was_silent_is_taken_back(tmp_path):
    """The phone last reported at 20:00. The dog lies down at 21:30 and starts the night; at 21:55 the phone checks in: not by
    the bed. The start is taken back, the side stops, Sam is asked, and the night still starts when they come to bed."""
    r = rig(tmp_path, DAY + "19:50")
    step = world(Plan().sleep("right", "23:20", "06:50"), dog=("21:30", "22:50"),
                 reports=[("20:00", 4000), ("21:55", 4300), ("22:10", 4360), ("22:25", 4400), ("22:40", 4430), ("23:15", 4470)])
    await r.run(DAY + "21:50", script=step)
    assert len(starts(r)) == 1 and r.bed.z["right"].on and not sus(r)
    await r.run(DAY + "22:02", script=step)
    e = r.e(r.p2)
    back = r.events("start_taken_back", "p2")
    assert len(back) == 1 and back[0]["pet"] == "Rufus" and back[0]["in_bed"] == starts(r)[0]["in_bed"]
    assert ts(DAY + "22:00") <= back[0]["ts"] <= ts(DAY + "22:01")
    assert not e.s.started and e.s.in_bed is None and e.s.started_by is None and e.s.state == "day"
    assert not r.bed.z["right"].on, "the side stops heating"
    assert r.c.fused["right"]["pet"]["evidence"] == "phone" and len(asked(r)) == 1
    await r.run("2026-11-06T07:30", script=step)
    assert len(starts(r)) == 2 and len(r.events("start_taken_back")) == 1
    assert ts(DAY + "23:20") <= starts(r)[1]["in_bed"] <= ts(DAY + "23:25")
    s = r.summary(r.p2)
    began = [m for m in s["moments"] if m["kind"] in ("rhythm_started", "rhythm_restarted")]
    assert [hm(m["ts"]) for m in began] == [hm(starts(r)[1]["in_bed"])] and began[0]["kind"] == "rhythm_started"


async def test_its_me_after_a_start_was_taken_back(tmp_path):
    r = rig(tmp_path, DAY + "20:50")
    step = world(Plan().sleep("right", "21:30", "06:50"), reports=[("21:50", 4300), ("22:05", 4300)], do=[("22:01", say("me"))])
    await r.run(DAY + "22:00", script=step)
    assert len(r.events("start_taken_back")) == 1 and not r.e(r.p2).s.started
    await r.run(DAY + "22:40", script=step)
    assert r.e(r.p2).s.started and len(starts(r)) == 2 and starts(r)[1]["ts"] <= ts(DAY + "22:01") + r.dt
    assert ts(DAY + "21:30") <= r.e(r.p2).s.in_bed <= ts(DAY + "21:31")
    assert len(r.events("start_taken_back")) == 1


async def test_after_bedtime_a_start_is_taken_back_only_with_steps(tmp_path):
    r = rig(tmp_path, DAY + "22:50")
    step = world(dog=("23:05", "02:00"), reports=[("23:07", 4000), ("23:22", 4012), ("23:37", 4090)])
    await r.run(DAY + "23:36", script=step)
    assert len(starts(r)) == 1 and r.e(r.p2).s.started                       # home, not charging, 12 steps: not enough now
    await r.run(DAY + "23:40", script=step)
    assert len(asked(r)) == 1 and asked(r)[0]["why"] == "steps" and r.e(r.p2).s.started      # asked first ...
    await r.run(DAY + "23:45", script=step)
    assert len(r.events("start_taken_back")) == 1 and not r.e(r.p2).s.started               # ... and no answer in 5 minutes


async def test_a_start_someone_vouched_for_or_touched_is_never_taken_back(tmp_path):
    """The phone by the dial (or on a charger) when it started and picked up later, a start by hand, a change made by hand
    since, or a start more than an hour old: the phone away from the bed doesn't undo any of them."""
    dial = lambda x: phone(x, 4000, charging=True, dials=[{"minor": 2, "rssi": -55}])  # noqa: E731
    hand = lambda x: x.e(x.p2).tonight(x.clock.now_ts(), "start_now", source="app")  # noqa: E731
    warmer = lambda x: x.e(x.p2).adjust(x.clock.now_ts(), delta_c=0.5, source="dial")  # noqa: E731
    cases = {"dial": ([("21:28", dial), ("21:50", 4000), ("22:05", 4000), ("22:20", 4000), ("22:30", 4000)], []),
             "hand": ([("21:55", 4000), ("22:10", 4000), ("22:25", 4000)], [("21:31", hand)]),
             "changed": ([("21:55", 4000), ("22:10", 4000), ("22:25", 4000)], [("21:45", warmer)]),
             "old": ([("22:34", 4000), ("22:49", 4000)], [])}
    for name, (reports, do) in cases.items():
        (tmp_path / name).mkdir()
        r = rig(tmp_path / name, DAY + "20:50")
        await r.run(DAY + "22:55", script=world(Plan().sleep("right", "21:30", "06:50"), reports=reports, do=do))
        assert r.e(r.p2).s.started and not r.events("start_taken_back") and not sus(r), name


async def test_one_person_with_the_whole_bed_lying_on_the_other_side(tmp_path):
    """The dog is on Sam's usual side, Sam on the other one: the night is Sam's and isn't taken back."""
    r = rig(tmp_path, DAY + "20:50")
    r.c.layout_set(usual="whole", sleeper="p2")
    step = world(Plan().sleep("left", "21:35", "06:50"), dog=("21:30", "23:50"), reports=[("21:55", 4000), ("22:10", 4000), ("22:25", 4000)])
    await r.run(DAY + "22:40", script=step)
    assert r.e(r.p2).s.started and not r.events("start_taken_back")


# ---------- the parts ----------
def test_walking_since():
    t = 1_800_000_000.0

    def cur(*pts):
        return {"seen": t, "steps_hist": [[t + m * 60, n] for m, n in pts]}
    up = cur((-10, 100), (1, 300), (15, 360))
    assert PC.steps_since(up, t, t + 16 * 60) == 60 and PC.walking_since(up, t, t + 16 * 60) == 60       # not the 200 before
    assert PC.last_walk(up, t) == t + 15 * 60
    still = cur((1, 300), (15, 360), (30, 362))
    assert PC.steps_since(still, t, t + 31 * 60) == 62 and PC.walking_since(still, t, t + 31 * 60) is None
    glance = cur((1, 300), (15, 360), (16, 360))                       # the phone looked at a minute after the last walk
    assert PC.walking_since(glance, t, t + 17 * 60) == 60
    assert PC.walking_since(up, t, t + 15 * 60 + PC.PHONE_FRESH_S + 1) is None                             # gone quiet
    assert PC.walking_since(None, t, t) is None and PC.last_walk(cur((1, 5)), t) is None


def test_cannot_tell():
    rng = {"hr": [56.0, 70.0], "br": [15.0, 21.0]}
    like, unlike = {"hr": (62, 11.4), "br": (16, 3.2)}, {"hr": (95, 6), "br": (24, 3)}
    assert petq.cannot_tell([DOG], 58, 15, rng, {DOG.id: like})
    assert petq.cannot_tell([DOG], None, None, rng, {DOG.id: like})             # no reading tells nothing apart
    assert not petq.cannot_tell([DOG], 130, 30, rng, {DOG.id: like})           # out of the dog's reach
    assert not petq.cannot_tell([DOG], 58, 15, rng, {DOG.id: unlike})          # clearly the person, clearly not this dog
    near = {"hr": (75, 10), "br": (18, 3)}
    assert not petq.cannot_tell([DOG], 63, 17, rng, {DOG.id: near}) and petq.cannot_tell([DOG], 70, 18, rng, {DOG.id: near})
    assert petq.cannot_tell([DOG], 58, 15, rng, None)                           # nothing known about the dog yet
    assert not petq.cannot_tell([CAT], 58, 15, rng, None) and not petq.cannot_tell([], 58, 15, rng, None)
    assert petq.cannot_tell([CAT, DOG], 58, 15, rng, {CAT.id: {"hr": (150, 12)}, DOG.id: like})
