"""A night's temperatures in the two forms Orion's cloud can run by itself (pure functions, no network, no state).

- steps: "at 23:05 set 18.4 °C", at least five minutes apart: Orion's timeline events
- phases: the four phases of Orion's weekly schedule (bedtime, night, dawn, alarm)
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from datetime import date, datetime
from zoneinfo import ZoneInfo

from ..engine.rhythm import ResolvedNight, pick_rhythm, resolve, target_at

GAP_S = 300            # Orion: events on one side at least five minutes apart
TOL_C = 0.5            # a ramp is followed in steps this close to it (1 °F)
FLAT_C = 0.05          # a steady stretch is met exactly
DAYS = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")

Curve = Callable[[float], float | None]      # time -> temperature, or None = off


@dataclass(frozen=True)
class Step:
    at: int                     # whole minute
    temp: float | None          # None = turn the side off

    def key(self) -> str:
        return f"{self.at}:{'off' if self.temp is None else format(self.temp, '.1f')}"


def _up(t: float) -> int:
    return int(-(-t // 60) * 60)


def staircase(f: Curve, start: float, end: float, *, tol: float = TOL_C, last: float | None | str = "none") -> list[Step]:
    """The curve from `start` to `end` as few steps, never closer together than GAP_S. `last`: what the side is at just
    before ("none" = unknown, so the first minute always gets a step; None = off)."""
    out: list[Step] = []
    t, stop = _up(start), _up(end)
    free = t                                        # the next step may not come before this
    while t < stop:
        v = f(t)
        if v is None:
            if last is not None and t >= free:
                out.append(Step(t, None))
                last, free = None, t + GAP_S
        elif t >= free:
            ahead = [x for k in range(GAP_S // 60) if (x := f(t + 60 * k)) is not None] or [v]
            lo, hi = min(ahead), max(ahead)
            flat = hi - lo < FLAT_C
            off = last is None or isinstance(last, str)
            if off or abs(v - last) > tol or (flat and abs(v - last) > FLAT_C):
                w = round(v if flat else (lo + hi) / 2, 1)      # on a ramp: the middle of what this step covers
                if off or w != last:
                    out.append(Step(t, w))
                    last, free = w, t + GAP_S
        t += 60
    if last is not None and not isinstance(last, str) and f(stop) is None:
        at = max(stop, free)                        # the end of the night: off
        out.append(Step(at, None))
    return out


def value_at(steps: list[Step], t: float) -> float | None | str:
    """What the steps have set at `t`: a temperature, None (off), or "none" before the first one."""
    v: float | None | str = "none"
    for s in steps:
        if s.at > t:
            break
        v = s.temp
    return v


def follows(steps: list[Step], f: Curve, start: float, end: float, *, tol: float = TOL_C + 0.15, slop_s: int = 360) -> bool:
    """Do these steps still match the curve from `start` to `end`, give or take a few minutes?"""
    t = _up(start)
    while t < end:
        v = f(t)
        near = [value_at(steps, x) for x in (t, t - slop_s, t + slop_s, t - slop_s // 2, t + slop_s // 2)]
        if v is None:
            if all(x is not None for x in near):
                return False
        elif not any(isinstance(x, (int, float)) and abs(x - v) <= tol for x in near):
            return False
        t += 300
    return f(end + 60) is not None or any(value_at(steps, end + k * 60) is None for k in (-6, -3, 0, 3, 6, 10))


def night_curve(n: ResolvedNight) -> Curve:
    """A coming night as the rhythm has it: ready from the pre-conditioning time, off at its end."""
    first = n.phases[0] if n.phases else None

    def f(t: float) -> float | None:
        if first is None or t < min(n.precool, first.start) or t >= n.end:
            return None
        return first.temp_c if t < first.start else target_at(n, t)[0]
    return f


# ---------- the weekly Orion schedule ----------

def phases_of(n: ResolvedNight, tz: ZoneInfo) -> list[dict]:
    """The four phases of Orion's schedule nearest to this night: getting in, the main stretch, the warm-up, waking."""
    f = night_curve(n)
    bed = n.in_bed or n.bedtime
    wake = n.wake

    def temp(t: float) -> float:
        v = f(min(max(t, n.phases[0].start), n.end - 1))
        return round(v if v is not None else n.phases[0].temp_c, 1)

    def hm(t: float) -> str:
        return datetime.fromtimestamp(round(t / 60) * 60, tz).strftime("%H:%M")

    inside = [p for p in n.phases if bed + 900 < p.start < wake - 600]
    ends = {p.id: (n.phases[i + 1].start if i + 1 < len(n.phases) else n.end) for i, p in enumerate(n.phases)}
    out = [{"phase": "bedtime", "time": hm(bed), "temp_c": temp(bed + 900)}]
    dawn = inside[-1] if len(inside) >= 2 else None
    rest = inside[:-1] if dawn else inside
    main = max(rest, key=lambda p: ends[p.id] - p.start, default=None)
    for name, p in (("night", main), ("dawn", dawn)):
        if p is None:
            out.append({"phase": name, "remove": True})
        else:
            out.append({"phase": name, "time": hm(p.start), "temp_c": temp(p.start + p.ramp_s)})
    out.append({"phase": "alarm", "time": hm(wake), "temp_c": temp(wake)})
    return out


def week_of(rhythms, tz: ZoneInfo, today: date) -> list[dict]:
    """Orion's weekly schedule from the rhythms: one entry per day. The alarm itself is never switched on or off."""
    from datetime import timedelta
    out = []
    for i in range(7):
        d = today + timedelta(days=i)
        r = pick_rhythm(rhythms, d)
        if r is None:
            continue
        out.append({"day": DAYS[d.weekday()], "enabled": True, "phases": phases_of(resolve(r, d, tz), tz)})
    return sorted(out, key=lambda w: DAYS.index(w["day"]))
