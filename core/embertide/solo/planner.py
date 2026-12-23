"""Lays tonight and the coming week out as steps ("at 23:05 set 18.4 °C"), exactly as the engine would run them, and
notices when they no longer fit. Purely local: where the steps are kept (Orion's cloud, the bed itself, or nowhere but
this phone) is up to the keepers built on it."""

from __future__ import annotations

import asyncio
import hashlib
import json
from dataclasses import asdict
from datetime import date, datetime, timedelta

from ..engine.rhythm import pick_rhythm, resolve
from .plan import FLAT_C, TOL_C, Step, follows, night_curve, staircase, value_at

OWN = ("pod_schedule", "ooler_schedule")        # in the setup: what such a bed had before our first change, for giving it back
SETUP = "solo_setup"
LEASE_S = 1500                 # not in bed yet / still in bed past the end: the next change is kept this far ahead
LEASE_MIN_S = 480
EVENING_S = 5400               # the phone stays awake from this long before the side gets ready
OFF_STATES = ("done", "missed", "away", "no_rhythm", "whole_bed")


def _sig(*parts) -> str:
    return hashlib.sha256(json.dumps(parts, sort_keys=True, default=str).encode()).hexdigest()[:16]


class Planner:
    rival = False                                   # another phone looks after this side

    def __init__(self, controller, bed) -> None:
        self.c, self.bed = controller, bed
        self.store, self.clock = controller.store, controller.clock
        self.turn = asyncio.Lock()                  # one round, or giving the bed back, at a time
        self.steps: list[Step] = []                 # tonight
        self.later: dict[str, dict] = {}            # coming nights: date -> {"sig", "steps"}
        self.key: str | None = None
        self.sig: str | None = None
        self.lease: dict[str, float] = {}
        self.error: str | None = None
        self.open_until = 0.0                       # someone is looking at the app until then

    # ---------- the setup ----------
    @property
    def setup(self) -> dict:
        return self.store.get(SETUP) or {}

    def on(self) -> bool:
        return bool(self.setup.get("on") and self.bed.sides)

    def now_c(self, now: float) -> float | None:
        """What tonight's plan has the bed at right now, None while it hasn't begun."""
        cur = [s for s in self.steps if s.at <= now]
        return cur[-1].temp if cur and self.on() else None

    def person(self):
        pid = self.setup.get("person")
        return next((p for p in self.c.household.people if p.id == pid), self.c.household.people[0])

    # ---------- the plan (local) ----------
    def _hold(self, name: str, now: float, latest: float) -> float:
        """A moment that keeps moving ahead of now in steps, so waiting doesn't mean a new upload every minute."""
        v = self.lease.get(name, 0.0)
        if not now + LEASE_MIN_S <= v <= now + LEASE_S + 600:
            v = self.lease[name] = float(int((now + LEASE_S) // 300) * 300)
        return min(v, latest)

    def _tonight(self, e, now: float):
        """(curve, end) of the rest of tonight as the engine would run it."""
        n, s = e.night, e.s
        if n is None or s.state in ("no_rhythm", "whole_bed"):
            return (lambda t: None), now + 60
        end, past_end = n.end, None
        if not s.started and s.state in ("waiting", "day") and now >= n.bedtime - 300 and s.home is not False:
            r = next((x for x in e.person.rhythms if x.id == n.rhythm_id), None)
            start = self._hold("start", now, n.wake - 3600)
            if r is not None and r.schedule.start_on_presence and start > n.bedtime:
                n = resolve(r, n.date, e.tz, in_bed=start, wake=s.wake_override)
        elif s.started and not s.ended and s.state != "done" and now > n.end - 900 and e.last_present:
            end = past_end = max(n.end, self._hold("end", now, n.end + e.LIE_IN_MAX_S))      # still in bed: not off yet
        base = night_curve(n)
        dead = s.ended or s.state in OFF_STATES or s.skip or s.empty_off or s.state == "out_of_bed" or s.home is False

        def f(t: float) -> float | None:
            b = None
            if not dead and not (s.pause_until and t < s.pause_until):
                b = base(min(t, n.end - 1)) if past_end and t < past_end else base(t)
            return e.adjusted_at(n, t, b)
        o = s.override
        if o is not None and o.manual:
            end = max(end, e.override_end(n) or end)
        return f, end

    def _signature(self, e) -> str:
        s, o, fl = e.s, e.s.override, e.s.flash
        o = o and {k: v for k, v in asdict(o).items() if k not in ("source", "phase_id")}
        return _sig(o, fl and asdict(fl), s.skip, s.ended, s.pause_until, s.wake_override, s.started, s.in_bed, s.empty_off,
                    s.state == "out_of_bed", self.clock.tz.key, [r.model_dump() for r in e.person.rhythms])

    def plan(self, now: float) -> bool:
        """Lay tonight and the coming nights out again where needed. True when something changed."""
        e = self.c.engines[self.person().id]
        f, end = self._tonight(e, now)
        sig, tgt = self._signature(e), e.s.target_c
        changed = False
        if sig != self.sig or e.s.key != self.key or not self._fits(f, now, end, tgt):
            first = Step(int(now), None if tgt is None else round(tgt, 1))
            last = first.temp
            self.steps = [first, *staircase(lambda t: f(t), now + 90, max(end, now + 120), last=last)]
            self.key, self.sig, changed = e.s.key, sig, True
        return self._plan_later(e, now) or changed

    def _fits(self, f, now: float, end: float, tgt: float | None) -> bool:
        cur = value_at(self.steps, now)
        if cur == "none" or (cur is None) != (tgt is None):
            # a planned on or off within a couple of minutes is on time
            near = [value_at(self.steps, now + d) for d in (-150, 150)]
            if not any((x is None) == (tgt is None) and x != "none" for x in near):
                return False
        elif tgt is not None:
            if abs(cur - tgt) > TOL_C + 0.15:
                return False
            a, b = f(now + 60), f(now + 600)
            if None not in (a, b) and abs(a - b) < FLAT_C and abs(a - tgt) < FLAT_C:
                soon = value_at(self.steps, now + 330)
                if abs(cur - tgt) > 0.1 and not (isinstance(soon, float) and abs(soon - tgt) <= 0.1):
                    return False
        return now + 120 >= end or follows(self.steps, f, now + 120, end)

    def _plan_later(self, e, now: float) -> bool:
        if not e.s.key:
            return False
        first, out, changed = date.fromisoformat(e.s.key), {}, False
        away = bool(getattr(e, "away", False))
        for i in range(1, 8):
            d = first + timedelta(days=i)
            r = pick_rhythm(e.person.rhythms, d)
            if r is None or away or (i == 1 and e.s.skip_next):
                continue
            sig = _sig(r.model_dump(), self.clock.tz.key)
            k = d.isoformat()
            if (self.later.get(k) or {}).get("sig") == sig:
                out[k] = self.later[k]
                continue
            n = resolve(r, d, e.tz)
            out[k] = {"sig": sig, "steps": [[s.at, s.temp] for s in staircase(night_curve(n), min(n.precool, n.phases[0].start), n.end)]}
            changed = True
        changed = changed or set(out) != set(self.later)
        self.later = out
        return changed

    def coming(self, now: float) -> list[Step]:
        """What is still to come of tonight, or all of the next night when nothing is (set up in the morning, or the night is over)."""
        ahead = [s for s in self.steps if s.at > now + 45]
        nights = [[Step(int(a), t) for a, t in self.later[d]["steps"]] for d in sorted(self.later)]
        return ahead or next((x for x in nights if x and x[0].at > now), [])

    # ---------- for the phone itself ----------
    def _hm(self, t: float) -> str:
        d = datetime.fromtimestamp(t, self.clock.tz)
        return d.strftime("%H:%M") if self.person().settings.units == "C" else d.strftime("%I:%M %p").lstrip("0")

    def trouble(self, now: float) -> str | None:
        """What the notification says instead of how the night goes, when something is wrong."""
        return None

    def unsent(self, now: float) -> bool:
        """Is there something the phone must stay awake for, to send it?"""
        return False

    def phone_view(self, now: float) -> dict:
        """One line for the phone's notification, whether it has to stay awake now, and when to look again."""
        if not self.on():
            return {"on": False, "awake": False, "next_look_s": 3600}
        e = self.c.engines[self.person().id]
        n, s = e.night, e.s
        evening = n is not None and n.precool - EVENING_S <= now < n.end
        awake = bool(evening and s.state not in ("missed", "done") and not s.skip) or (s.started and s.state != "done") \
            or self.unsent(now) or bool(s.flash or s.override and (s.override.manual or not s.skip and s.state not in ("missed", "done")))
        if line := self.trouble(now):
            pass
        elif s.skip and (n is None or now < n.end):
            line = "Your side is off tonight"
        elif s.started and s.state != "done" and n is not None:
            line = f"Your night is running until {self._hm(n.wake)}" if now < n.wake else "Good morning"
        elif n is not None and now < n.end and s.state not in ("done", "missed", "away"):
            ready = min(n.precool, n.phases[0].start) + 900
            line = f"Tonight is planned. Your side is ready at {self._hm(ready)}" if now < ready else "Your side is ready for bed"
        else:
            line = "All set for the next night"
        look = 1800.0
        if n is not None and now < n.precool - EVENING_S:
            look = min(look, max(60.0, n.precool - EVENING_S - now))
        return {"on": True, "awake": awake, "next_look_s": look, "line": line}
