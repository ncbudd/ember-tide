"""Soak, mornings included: the soak's random life (test_soak.py) carried on through the morning and past noon, with
the planned truth to check the night against afterwards.

On top of test_soak.py: lie-ins of up to four and a half hours, very early risers, Off / "I'm up" / pause / resume /
Start / Turn on pressed around getting up, a temperature set while paused, a flash for a nap, and the noon rollover run
through in real steps (test_soak.py stops each night at 09:30).

Checked at every step, besides the soak's own invariants:
- a side is never on over an empty bed for more than 2 h (outside pre-conditioning);
- a pause is over when its time is up.
Checked at 12:40 the next day, after the rollover:
- nothing of the night is left on the engine (started, lie-in, ended by hand, a start by hand still waiting);
- tonight is only off if somebody turned it off; no side is on without a change or a flash;
- the night's summary is finished (not "in progress"), with getting in and getting up within 12 minutes of what
  really happened.

Default: seed 3, 14 nights. SOAK_MORNING_SEEDS="1 2 3" and SOAK_MORNING_NIGHTS=40 for the long run.
"""

from __future__ import annotations

import os
from datetime import datetime, timedelta

import pytest

from embertide.engine.night import NightEngine, NightNotRunning
from embertide.engine.summary import summarize
from test_scenarios import TZ
from test_soak import Soak

SEEDS = [int(x) for x in os.environ.get("SOAK_MORNING_SEEDS", "3").split()]
NIGHTS = int(os.environ.get("SOAK_MORNING_NIGHTS", "14"))


def hm(t: float | None) -> str | None:
    return datetime.fromtimestamp(t, TZ).strftime("%H:%M") if t else None


class MorningSoak(Soak):
    # with the partner in bed first, a pad is held as their copy for up to 10 minutes (presence.py ONSET_HOLD_S) and the
    # radar then watches for 7 more (controller.py SETTLE_MIN_S): later than the soak's 10 minutes, by design
    START_WITHIN_S = 18 * 60

    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.truth: dict[str, dict] = {}
        self.morning: dict[str, list] = {}
        self.on_empty: dict[str, float | None] = {"left": None, "right": None}
        self.was_off: dict[str, bool] = {}
        self.night_end: dict[str, float] = {}

    def make_plan(self, evening):
        super().make_plan(evening)
        r = self.rnd
        noon = (evening + timedelta(hours=18, minutes=20)).timestamp()     # 11:50: presses after noon are tonight's
        for p in self.hh.people:
            pl = self.plan[p.id]
            x = r.random()
            if x < 0.18:                                                   # a lie-in
                pl["out"] += r.uniform(40, 270) * 60
            elif x < 0.26:                                                 # up very early
                pl["out"] -= r.uniform(60, 150) * 60
                pl["getups"] = [g for g in pl["getups"] if g[1] < pl["out"] - 1800]
            acts = []
            if r.random() < 0.25:
                acts.append((pl["out"] + r.uniform(1, 90) * 60, r.choice(["off", "off", "end", "off_twice"])))
            if r.random() < 0.10:
                acts.append((pl["out"] - r.uniform(5, 50) * 60, r.choice(["end", "off", "pause"])))
            if r.random() < 0.10:
                acts.append((pl["out"] + r.uniform(100, 200) * 60, r.choice(["resume", "turn_on", "start_now"])))
            if r.random() < 0.06:
                acts.append((pl["in"] + r.uniform(30, 200) * 60, "pause_then_temp"))
            if r.random() < 0.05:
                acts.append((pl["out"] + r.uniform(20, 120) * 60, "nap"))
            self.morning[p.id] = sorted(a for a in acts if a[0] < noon)
            self.truth[p.id] = {"in": pl["in"], "out": pl["out"], "getups": list(pl["getups"]), "away": pl["away_all"],
                                "acts": [k for _, k in pl["actions"]] + [k for _, k in self.morning[p.id]]}

    def world(self, now: float):
        super().world(now)
        for p in self.hh.people:
            e: NightEngine = self.c.engine_for(p.id)
            acts = self.morning.get(p.id) or []
            while acts and acts[0][0] <= now:
                _, kind = acts.pop(0)
                self.stats["m_" + kind] += 1
                if kind in ("off", "off_twice"):
                    for _ in range(2 if kind == "off_twice" else 1):
                        e.tonight(now, "skip")
                elif kind == "end":
                    try:
                        e.tonight(now, "end")
                    except NightNotRunning:
                        pass
                elif kind == "pause":
                    e.tonight(now, "pause", 30)
                elif kind == "resume":
                    e.tonight(now, "resume")
                elif kind == "turn_on":
                    e.adjust(now, temp_c=27.0, minutes=45, source="app")
                elif kind == "start_now":
                    e.tonight(now, "start_now")
                elif kind == "pause_then_temp":
                    e.tonight(now, "pause", 60)
                    acts.append((now + 300, "temp"))
                    acts.sort()
                elif kind == "temp":
                    e.adjust(now, temp_c=26.0, until="next_phase", source="dial")
                elif kind == "nap":
                    e.flash("hot", now, source="app")

    def check(self, now: float):
        super().check(now)
        for p in self.hh.people:
            e = self.c.engine_for(p.id)
            z, n = self.bed.z[p.zone], e.night
            pre = n is not None and not e.s.started and n.precool - 600 <= now <= max(n.window_end, n.bedtime + 3 * 3600)
            if z.on and not z.occupied and not pre:
                since = self.on_empty[p.zone] = self.on_empty[p.zone] or now
                if now - since > 2.6 * 3600:
                    self.bad(f"{p.id} side on over an empty bed for {round((now - since) / 60)} min (state {e.s.state})")
                    self.on_empty[p.zone] = now
            else:
                self.on_empty[p.zone] = None
            if n is not None and e.s.started:
                self.night_end[p.id] = n.end
            if e.s.state == "paused" and e.s.pause_until and now > e.s.pause_until + 400:
                self.bad(f"{p.id} still paused {round((now - e.s.pause_until) / 60)} min after the pause ended")

    def end_of_night(self, evening):
        now = self.clock.now_ts()
        for p in self.hh.people:
            e = self.c.engine_for(p.id)
            s, tr = e.s, self.truth[p.id]
            tag = f"{p.id} [{','.join(tr['acts'])}]"
            if s.started or s.lie_in or s.ended or s.hand_wait is not None or s.lie_in_over or s.sleep_at is not None:
                self.bad(f"{tag} after noon: started={s.started} lie_in={s.lie_in} ended={s.ended} "
                         f"hand_wait={s.hand_wait} lie_in_over={s.lie_in_over} sleep_at={s.sleep_at} state={s.state}")
            if s.skip and not any(k in ("off", "off_twice", "skip", "end") for k in tr["acts"]):
                self.bad(f"{tag} after noon: tonight is off though nobody turned it off")
            if s.skip_next:
                self.bad(f"{tag} after noon: the off for the coming night was not carried over")
            if self.bed.z[p.zone].on and not (s.override or s.flash):
                self.bad(f"{tag} after noon: side on with no change or flash (state {s.state})")
            off = self.was_off.get(p.id, False) or "skip" in tr["acts"]        # switched off for this night
            self.was_off[p.id] = bool(s.skip)                                    # (an Off this morning: the coming one)
            if tr["away"] or off:
                continue
            sm = summarize(self.store, p, evening.date(), TZ, now) or {}
            if sm.get("in_progress") and tr["out"] < now - 25 * 60:             # (up for 25 min: the lie-in is over)
                self.bad(f"{tag} night still in progress at {hm(now)} the next day (truth {hm(tr['in'])}-{hm(tr['out'])})")
            if sm.get("in_bed_at") is None:
                self.bad(f"{tag} no in-bed time in the summary (truth {hm(tr['in'])}-{hm(tr['out'])})")
                continue
            if abs(sm["in_bed_at"] - tr["in"]) > 12 * 60:
                self.bad(f"{tag} in bed at {hm(sm['in_bed_at'])}, truth {hm(tr['in'])}")
            # getting up, as far as a night reaches: 4 h past its end (the lie-in's limit)
            n = e.night
            ended_by_hand = any(k in ("end", "off", "off_twice", "pause") for k in tr["acts"])
            if not ended_by_hand and tr["out"] < self.night_end.get(p.id, 0) + 4 * 3600 - 900:
                if sm.get("out_at") is None or abs(sm["out_at"] - tr["out"]) > 12 * 60:
                    self.bad(f"{tag} out at {hm(sm.get('out_at'))}, truth {hm(tr['out'])}")

    async def run(self, nights: int):
        for i in range(nights):
            day = datetime.fromtimestamp(self.clock.now_ts(), TZ)
            evening = day.replace(hour=17, minute=30, second=0, microsecond=0)
            if day >= evening + timedelta(hours=2):
                evening += timedelta(days=1)
            if i == nights // 2 and not self.swapped:
                self.clock.jump_to(evening.timestamp() - 3 * 3600)
                await self.step(60)
                self.swap_sides()
            self.clock.jump_to(evening.timestamp())
            self.make_plan(evening)
            restart_at = self.at(evening, self.rnd.uniform(5 * 60, 17 * 60)) if self.rnd.random() < 0.25 else None
            stop = self.at(evening, 19 * 60 + 10)                                  # 12:40 the next day
            while self.clock.now_ts() < stop:
                now = self.clock.now_ts()
                if restart_at and now >= restart_at:
                    restart_at = None
                    self.restart()
                near = any(abs(now - x) < 1800 for pl in self.plan.values() for x in (pl["in"], pl["out"]))
                await self.step(60 if near else 180)
            self.end_of_night(evening)


@pytest.mark.parametrize("seed", SEEDS)
async def test_soak_through_the_morning(tmp_path, seed):
    s = MorningSoak(tmp_path, "2026-09-01T12:00", seed=seed)
    await s.run(NIGHTS)
    print(f"\nMORNING SOAK seed={seed} nights={NIGHTS} restarts={s.restarts} stats={dict(s.stats)}")
    assert not s.violations, "\n".join(s.violations[:40])
