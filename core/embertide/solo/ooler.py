"""The plan on an OOLER: it has room for 70 steps in a week, each a minute of the week with a temperature or "off". Tonight
goes there step by step; the coming nights get a simpler shape of theirs, so all seven fit."""

from __future__ import annotations

from datetime import date, datetime, timedelta

from ..drivers.ooler_ble import SLOTS, to_f
from .plan import Step
from .planner import SETUP

WEEK = 7 * 1440
CLOCK_S = 86400                                         # its clock is set again at least this often


def thin(steps: list[tuple[int, int]], n: int) -> list[tuple[int, int]]:
    """At most n of these (minute, °F) steps, leaving out those that change the night least. The first and last stay."""
    s = [x for i, x in enumerate(steps) if i == 0 or x[1] != steps[i - 1][1]]
    while len(s) > max(2, n):
        i = min(range(1, len(s) - 1), key=lambda i: abs(s[i][1] - s[i - 1][1]) * (s[i + 1][0] - s[i][0]) + (1e6 if s[i][1] == 0 or s[i - 1][1] == 0 else 0))
        del s[i]
    return s


class OolerPlan:
    write_first = True            # it may ignore writes while off: a new plan goes to it before it is switched off

    def __init__(self, bed) -> None:
        self.bed = bed

    async def put(self, keeper, now: float) -> bool:
        setup, driver = keeper.setup, self.bed.inner
        if "ooler_schedule" not in setup or "ours" in setup:   # the person's own, from before our first change
            has = {s: [list(e) for e in await driver.read_plan(s)] for s in setup["sides"]}
            kept, ours = setup.get("ooler_schedule") or {}, (setup.pop("ours", None) or {}).get("events")
            setup["ooler_schedule"] = {s: kept[s] if s in kept and v == ours else v for s, v in has.items()}
            keeper.store.put(SETUP, setup)
        tz = keeper.clock.tz
        ahead, since = self.week(keeper, now, tz)
        at = self._minute(now, tz)
        kept = [tuple(e) for e in keeper.kept.get("events", [])]
        # what has passed of tonight stays there: it does nothing until next week, and a change would only mean more writing
        passed = [e for e in kept if (e[0] - since) % WEEK <= (at - since) % WEEK] if since is not None else []
        if sorted(set(kept) - set(passed)) == sorted(set(ahead)) and now - keeper.kept.get("clock", 0) < CLOCK_S:
            return False
        room = SLOTS - len(ahead)
        events = sorted({m: f for m, f in [*(passed[-room:] if room else []), *ahead]}.items())
        for s in setup["sides"]:
            await driver.write_plan(s, events, datetime.fromtimestamp(now, tz))
        keeper.kept = {"events": [list(e) for e in events], "clock": now}
        return True

    @staticmethod
    def _minute(t: float, tz) -> int:
        d = datetime.fromtimestamp(t, tz)
        return d.weekday() * 1440 + d.hour * 60 + d.minute

    def week(self, keeper, now: float, tz) -> tuple[list[tuple[int, int]], int | None]:
        """Every step from now on for a week, and the minute tonight began (None when no night is running)."""
        def pack(steps: list[Step]) -> list[tuple[int, int]]:
            return [(self._minute(s.at, tz), 0 if s.temp is None else to_f(s.temp)) for s in steps]
        n = keeper.c.engines[keeper.person().id].night
        running = [s for s in keeper.steps if s.at <= now]
        tonight = pack([s for s in keeper.steps if s.at > now])
        since = self._minute(running[0].at, tz) if running and n is not None and now < n.end else None
        last = (n.date + timedelta(days=7)).isoformat() if n is not None and now < n.end else None
        nights = [pack([Step(int(a), t) for a, t in keeper.later[d]["steps"]]) for d in sorted(keeper.later) if last is None or date.fromisoformat(d).isoformat() < last]
        each = (SLOTS - min(len(tonight), 34)) // max(1, len(nights))
        out: dict[int, int] = {}
        for steps in [thin(tonight, 34) if len(tonight) > 34 else tonight, *[self._night(x, each) for x in nights]]:
            for m, f in steps:
                out.setdefault(m, f)
        return sorted(out.items()), since

    @staticmethod
    def _night(steps: list[tuple[int, int]], n: int) -> list[tuple[int, int]]:
        """Thinned in time order: a night over Sunday midnight starts again at minute 0."""
        if not steps:
            return []
        base = steps[0][0]
        return [((m + base) % WEEK, f) for m, f in thin([((m - base) % WEEK, f) for m, f in steps], n)]

    async def give_back(self, keeper) -> None:
        own = keeper.setup.get("ooler_schedule")
        if own is not None:
            now = datetime.fromtimestamp(keeper.clock.now_ts(), keeper.clock.tz)
            for s, ev in own.items():
                await self.bed.inner.write_plan(s, [tuple(e) for e in ev], now)
            keeper.store.put(SETUP, {k: v for k, v in keeper.setup.items() if k != "ooler_schedule"})
