"""Lie-ins: one that runs on for more than three hours past the wake time (engine/summary.py), and one that begins
with the pad reading empty at the very moment the night ends (engine/night.py). Alex (p1) sleeps on the left.
Work-night rhythm: bed 22:30, wake 07:00, the side goes off at 07:15."""

from simnight import Plan, Sim, hm, ts


async def night(tmp_path, up: str):
    r = Sim(tmp_path, "2026-11-05T22:00")
    plan = Plan().sleep("left", "22:40", up)
    await r.run("2026-11-06T09:50", script=plan)
    return r, plan


async def test_a_lie_in_past_ten_is_a_finished_night_once_they_get_up(tmp_path):
    r, plan = await night(tmp_path, "10:40")
    await r.run("2026-11-06T10:20", script=plan)            # past the usual window, still lying in
    s = r.summary(r.p1, "2026-11-05")
    assert s["in_progress"] and "10:15" <= hm(s["out_at"]) <= "10:20", (s["in_progress"], hm(s["out_at"]))
    await r.run("2026-11-06T11:50", script=plan)
    done = [e for e in r.events("night_done", "p1")]
    assert len(done) == 1 and "10:40" <= hm(done[0]["ts"]) <= "11:05"
    s = r.summary(r.p1, "2026-11-05")
    assert s["in_progress"] is False
    assert "10:36" <= hm(s["out_at"]) <= "10:42", hm(s["out_at"])          # the whole time in bed, not cut at 10:00
    await r.run("2026-11-06T15:00", script=plan)
    again = r.summary(r.p1, "2026-11-05")
    assert again["in_progress"] is False and again["out_at"] == s["out_at"] and again["in_bed_min"] == s["in_bed_min"]


async def test_a_shorter_lie_in_reads_as_before(tmp_path):
    r, plan = await night(tmp_path, "09:00")
    await r.run("2026-11-06T11:50", script=plan)
    s = r.summary(r.p1, "2026-11-05")
    assert s["in_progress"] is False and "08:56" <= hm(s["out_at"]) <= "09:02", hm(s["out_at"])


async def test_back_in_bed_later_in_the_morning_after_a_night_that_ended_is_not_added(tmp_path):
    """Up at 07:05, the night is done; lying down again at 10:20 is past the window and stays out of the night."""
    r = Sim(tmp_path, "2026-11-05T22:00")
    plan = Plan().sleep("left", "22:40", "07:05").sleep("left", "10:20", "11:30")
    await r.run("2026-11-06T11:50", script=plan)
    s = r.summary(r.p1, "2026-11-05")
    assert s["in_progress"] is False and "07:00" <= hm(s["out_at"]) <= "07:08", hm(s["out_at"])


# ───────────────────────── the pad reads empty at the moment the night ends ─────────────────────────
def kinds(r):
    return [(hm(e["ts"]), e["kind"]) for e in r.events() if e.get("person") == "p1"
            and e["kind"] in ("lie_in_started", "lie_in_paused", "lie_in_resumed", "lie_in_ended", "night_done")]


async def test_a_pad_that_reads_empty_for_a_moment_as_the_night_ends_does_not_cost_the_lie_in(tmp_path):
    """Asleep until nine. At 07:15, the moment the night ends, the pad reads empty for a minute (it does that a dozen
    times a night). The lie-in still starts and the side stays on (it went off there, for the rest of the morning)."""
    r = Sim(tmp_path, "2026-11-05T22:00")
    plan = Plan().sleep("left", "22:40", "09:00", ups=[("07:14", "07:16")])
    await r.run("2026-11-06T08:00", script=plan)
    e = r.e(r.p1)
    assert e.s.lie_in and e.s.state == "rhythm" and r.bed.z["left"].on, (e.s.state, kinds(r))
    await r.run("2026-11-06T10:00", script=plan)
    k = kinds(r)
    assert [x[1] for x in k if x[1] in ("lie_in_started", "night_done")] == ["lie_in_started", "night_done"], k
    done = next(t for t, x in k if x == "night_done")
    assert "09:00" <= done <= "09:25", k
    s = r.summary(r.p1, "2026-11-05")
    assert s["in_progress"] is False and "08:56" <= hm(s["out_at"]) <= "09:02"


async def test_up_a_moment_before_the_end_and_gone_for_the_day_ends_the_night_with_no_lie_in(tmp_path):
    r = Sim(tmp_path, "2026-11-05T22:00")
    plan = Plan().sleep("left", "22:40", "07:14")
    await r.run("2026-11-06T08:30", script=plan)
    k = kinds(r)
    assert [x for _, x in k] == ["night_done"] and "07:15" <= k[0][0] <= "07:20", k       # (waits 3 minutes at most)
    assert not r.bed.z["left"].on and r.e(r.p1).s.state == "done"


async def test_up_ten_minutes_before_the_end_ends_the_night_on_time_as_before(tmp_path):
    r = Sim(tmp_path, "2026-11-05T22:00")
    plan = Plan().sleep("left", "22:40", "07:04")
    await r.run("2026-11-06T08:30", script=plan)
    k = kinds(r)
    assert [x for _, x in k] == ["night_done"] and "07:15" <= k[0][0] <= "07:18", k


# ───────────────────────── a lie-in that reaches its limit after noon ─────────────────────────
async def test_a_lie_in_that_runs_past_noon_to_its_limit_is_closed(tmp_path):
    """A day off: wake 09:00, the side goes off at 09:15, so the lie-in's 4 hours end at 13:15, after the day has
    turned at noon. The night is closed there like any other (it was dropped without a word, and its summary stayed
    "in progress" for good)."""
    r = Sim(tmp_path, "2026-11-06T22:30")                 # a Friday: the days-off rhythm
    def plan(x, now):                                     # in bed from 23:10 until 13:40 the next afternoon
        x.pad("left", ts("2026-11-06T23:10") <= now < ts("2026-11-07T13:40"))
    await r.run("2026-11-07T11:58", script=plan)
    e = r.e(r.p1)
    assert e.s.lie_in and e.night.date.isoformat() == "2026-11-06" and hm(e.night.end) == "09:15"
    await r.run("2026-11-07T12:10", script=plan)
    assert e.s.lie_in and e.s.key == "2026-11-06" and r.bed.z["left"].on      # past noon: still this night
    await r.run("2026-11-07T14:30", script=plan)
    k = kinds(r)
    assert sorted(x for _, x in k) == ["lie_in_ended", "lie_in_started", "night_done"], k
    assert all("13:15" <= t <= "13:20" for t, x in k if x != "lie_in_started"), k
    assert e.s.key == "2026-11-07" and not e.s.started and not e.s.lie_in
    s = r.summary(r.p1, "2026-11-06")
    assert s["in_progress"] is False


async def test_a_night_left_open_while_the_server_was_off_is_closed_at_its_own_time(tmp_path):
    """The server goes off during a lie-in and comes back the next evening. The old night is closed at the time its
    lie-in would have ended, not at the time the server came back (inside the coming night, where the end of a night
    means that one is over)."""
    r = Sim(tmp_path, "2026-11-05T22:00")
    await r.run("2026-11-06T08:00", script=Plan().sleep("left", "22:40", "09:30"))
    e = r.e(r.p1)
    assert e.s.lie_in and e.s.key == "2026-11-05"
    came_back_days_later = ts("2026-11-07T23:30")
    r.clock.jump_to(came_back_days_later)
    r.bed.set_presence("left", False)
    await r.run("2026-11-07T23:40")
    done = [x for x in r.events() if x.get("person") == "p1" and x["kind"] == "night_done"]
    assert len(done) == 1 and hm(done[0]["ts"]) == "11:15" and done[0]["ts"] < ts("2026-11-06T12:00"), done
    assert e.s.key == "2026-11-07" and not e.s.started and not e.s.lie_in
