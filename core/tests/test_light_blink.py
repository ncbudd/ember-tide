"""The bedroom light as a sign of sleep (engine/sleepsign.py). Alex (p1) sleeps on the left. Work-night rhythm:
bed 22:30, earliest start 21:00, wake 07:00."""

from simnight import Plan, Sim, hm


def anchors(r, pid="p1"):
    return [(hm(e["at"]), e["why"]) for e in r.events("sleep_anchor", pid)]


async def test_a_light_that_only_blinked_off_is_not_lights_out(tmp_path):
    """In bed early and reading. The lamp goes off for a minute and comes back on (a switch pressed by mistake, one
    lamp swapped for another): that is not the sign of sleep the night waits for."""
    r = Sim(tmp_path, "2026-11-05T21:00")
    light = r.add("light", None, role="light")
    plan = Plan().sleep("left", "21:10", "06:50")
    plan.at("21:10", lambda x: x.bed.reading.update({"left": True})).at("23:00", lambda x: x.bed.reading.pop("left", None))
    plan.at("21:00", lambda x: light.set(1.0)).at("21:35", lambda x: light.set(0.0)).at("21:36", lambda x: light.set(1.0))
    await r.run("2026-11-05T21:30", script=plan)
    await r.run("2026-11-05T21:45", dt=15, script=plan)     # (fine steps, so the minute it is off is seen)
    assert not anchors(r), anchors(r)
    await r.run("2026-11-06T00:30", script=plan)
    assert anchors(r) == [("22:30", "bedtime")], anchors(r)


async def test_a_light_that_goes_off_and_stays_off_counts_from_when_it_went_off(tmp_path):
    r = Sim(tmp_path, "2026-11-05T21:00")
    light = r.add("light", None, role="light")
    plan = Plan().sleep("left", "21:10", "06:50")
    plan.at("21:00", lambda x: light.set(1.0)).at("21:35", lambda x: light.set(0.0)).at("21:36", lambda x: light.set(1.0))
    plan.at("21:50", lambda x: light.set(0.0))
    await r.run("2026-11-06T00:30", script=plan)
    a = anchors(r)
    assert len(a) == 1 and a[0][1] == "lights_off" and "21:50" <= a[0][0] <= "21:52", a
