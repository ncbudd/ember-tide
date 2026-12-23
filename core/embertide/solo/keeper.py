"""Keeps the rest of the night, and the coming week, uploaded at Orion.

`plan()` is local and quick: does what is uploaded still match what the engine would do? If not, the rest of the night
is laid out again from now. `sync()` then brings Orion in line: planned events that no longer fit are cancelled, new
ones added (soonest first), tonight's Orion schedule and the weekly one are kept in step. Orion's own list is the truth:
it is read again at the start and every half hour, so a phone that died halfway picks up cleanly.

Nothing is re-uploaded for small differences: only when the bed would be off by more than about 1 °F for more than a few
minutes, or when the person changed something."""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import secrets
from dataclasses import asdict
from datetime import date, datetime, timedelta

import httpx

from ..drivers.base import CommandError
from ..engine.rhythm import local_ts, night_date, pick_rhythm, resolve
from .bed import EVENT_LATE_S, SoloBed, _RateLimited, _why
from .plan import FLAT_C, TOL_C, Step, _up, follows, night_curve, phases_of, staircase, value_at, week_of
from .signin import SignInNeeded

log = logging.getLogger("embertide.solo")
KEY = "solo_plan"
SETUP = "solo_setup"
AHEAD_S = 6.9 * 86400          # Orion takes events up to 7 days ahead
AUDIT_S = 1800
LEASE_S = 1500                 # not in bed yet / still in bed past the end: the next change is kept this far ahead
LEASE_MIN_S = 480
PACE_EMPTY_S = 3               # how often the bed is read: around bedtime while it is empty (one sleeper shows on both
PACE_WAITING_S = 5             # pads within seconds: only the order tells whose side it is), once someone is in it and
PACE_NIGHT_S = 20              # this side waits, during the night, by day, and with the app open
PACE_DAY_S = 60
PACE_OPEN_S = 5
PER_SYNC = 8                   # new events per round
BUSY = 60                      # Orion takes 120 requests a minute for the whole account: the coming nights are added only
                               # below this many, so tonight, the bed's own readings and the Orion app always have room
OFF_STATES = ("done", "missed", "away", "no_rhythm", "whole_bed")


def _sig(*parts) -> str:
    return hashlib.sha256(json.dumps(parts, sort_keys=True, default=str).encode()).hexdigest()[:16]


def new_label(now: float) -> str:
    """The name on this phone's steps at Orion. It says when this phone took the side over: the latest one is in charge."""
    return f"ember_tide_{int(now):x}_{secrets.token_hex(2)}"


def since(label: str) -> float:
    try:
        return float(int(label.split("_")[2], 16)) if label.count("_") == 3 else 0.0
    except ValueError:
        return 0.0


class Keeper:
    def __init__(self, controller, bed: SoloBed) -> None:
        self.c, self.bed = controller, bed
        self.store, self.clock = controller.store, controller.clock
        bed.keeper = self
        self.turn = asyncio.Lock()                  # one round, or giving the bed back, at a time
        d = self.store.get(KEY) or {}
        self.steps = [Step(int(a), t) for a, t in d.get("steps", [])]        # tonight
        self.key: str | None = d.get("key")
        self.sig: str | None = d.get("sig")
        self.later: dict[str, dict] = d.get("later", {})                     # coming nights: date -> {"sig", "steps"}
        self.events: dict[str, str] = d.get("events", {})                    # step key -> Orion's event id
        self.night_sent: dict | None = d.get("night_sent")                   # tonight's own values in Orion's schedule
        self.week_sig: str | None = d.get("week_sig")
        self.label: str = d.get("label") or new_label(self.clock.now_ts())
        self.fresh = "label" not in d                                        # the first time on this phone
        self.rival = bool(d.get("rival"))
        self.audited = 0.0
        self.retry_at = 0.0
        self.fails = 0
        self.refused: dict[str, str] = {}
        self.error: str | None = None
        self.orion_away = False
        self.uploads = 0
        self.lease: dict[str, float] = {}
        self.was: tuple | None = None                                        # the side as last read: (ts, on, temp)
        self.offline_at = 0.0
        self.adopted: tuple[float, bool] | None = None                       # the last change made elsewhere: (when, side on)
        self.saved = None
        self.open_until = 0.0                                                # someone is looking at the app until then
        controller.presence.stale_s = 3.0 * PACE_DAY_S                       # a reading is as old as the pace allows
        controller.presence.bin_min = 4

    # ---------- the setup ----------
    @property
    def setup(self) -> dict:
        return self.store.get(SETUP) or {}

    def on(self) -> bool:
        return bool(self.setup.get("on") and self.bed.sides)

    def person(self):
        pid = self.setup.get("person")
        return next((p for p in self.c.household.people if p.id == pid), self.c.household.people[0])

    def pace(self, now: float) -> float:
        """Seconds until the bed is read again. Orion allows 120 requests a minute for the whole account."""
        e = self.c.engines[self.person().id]
        n, s = e.night, e.s
        if now < self.open_until:
            return PACE_OPEN_S
        if n is None or not self.on():
            return PACE_NIGHT_S
        if not s.started and n.window_start - 600 <= now <= n.window_end + 3600 and not s.skip:
            return PACE_WAITING_S if any(x.raw_occupied for x in self.c.presence.sides.values()) else PACE_EMPTY_S
        if (s.started and s.state != "done") or now < self.offline_at + 900 or s.override or s.flash or n.precool - 600 <= now < n.wake:
            return PACE_NIGHT_S
        return PACE_DAY_S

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
            if r is not None and start > n.bedtime:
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

    def wanted(self, now: float) -> dict[str, Step]:
        """Every step that should be waiting at Orion, soonest first."""
        out = {s.key(): s for s in self.steps if s.at > now + 45}
        for d in sorted(self.later):
            for a, t in self.later[d]["steps"]:
                s = Step(int(a), t)
                if now + 45 < s.at <= now + AHEAD_S:
                    out.setdefault(s.key(), s)
        return out

    # ---------- what the driver asks ----------
    def want(self, zone: str, on: bool, temp: float | None):
        """What to set right now for the engine's (on, temp): the plan's own value when it is close enough, "leave" when
        the plan's step is on its way or Orion's own max heat / cool is running."""
        now = self.clock.now_ts()
        if not self.on() or self.rival:                             # another phone has the side: this one never touches it
            return "leave"
        if self.observe(now):
            return "leave"                                          # set somewhere else just now: the engine takes it in first
        self.plan(now)
        if self.bed.relief_until > now:
            return "leave"
        cur = value_at(self.steps, now)
        due = next((s for s in reversed(self.steps) if s.at <= now), None)
        z = self.bed._frame.zones[zone] if self.bed._frame else None
        if due is not None and now - due.at < EVENT_LATE_S and due.key() in self.events and z is not None:
            before = value_at(self.steps, due.at - 1)
            if (before is None and not z.on) or (isinstance(before, float) and z.on and z.setpoint_c is not None and abs(z.setpoint_c - before) < 0.05):
                return "leave"
        if on and isinstance(cur, float) and temp is not None and abs(cur - temp) <= TOL_C + 0.15:
            return True, cur
        return on, temp

    # ---------- changes made somewhere else (the Orion app, the bed's own buttons) ----------
    def observe(self, now: float) -> bool:
        """The side changed and it wasn't us, the plan or Orion's schedule: the person did it. Go along with it, the
        same as if they had done it here. True when that just happened."""
        f = self.bed.latest()
        if f is None or not f.online or not self.on():
            self.was, self.offline_at = None, now
            return False
        if self.rival:                                              # the other phone moves the side, not the person
            self.was = None
            return False
        z = f.zones[self.bed.sides[0]]
        prev, self.was = self.was, (f.ts, bool(z.on), z.setpoint_c)
        booting = z.sensor.status in (1, 255)
        if booting:
            self.offline_at = now
        if prev is None or prev[1:] == self.was[1:] or f.ts - prev[0] > 300 or now - self.offline_at < 300 or self.bed.relief_until > now - 120:
            return False
        e = self.c.engines[self.person().id]
        on, temp = self.was[1], self.was[2]
        ours = [value_at(self.steps, now + d) for d in (0, -60, -EVENT_LATE_S, 60)]
        mine = self.bed.seen.get(self.bed.sides[0])
        if mine:
            ours.append(mine[1] if mine[0] else None)
        if any((v is None and not on) or (isinstance(v, (int, float)) and on and temp is not None and abs(v - temp) < 0.06) for v in ours):
            return False
        if any(0 <= now - t < 240 for t in self._orion_steps(now)):
            return False                                            # a step of Orion's schedule: the plan takes over again
        running = e.s.state in ("rhythm", "out_of_bed_hold", "waiting")
        if on and temp is not None:
            e.adjust(now, temp_c=temp, until="next_phase", source="orion")
        elif not on and running:
            e.tonight(now, "skip", source="orion")
        elif not on and e.s.override is not None and e.s.override.manual:
            e.clear_override(now, "orion")
        else:
            return False
        self.bed.seen[self.bed.sides[0]] = (on, temp)
        self.adopted = (now, on)
        self.audited = 0.0                                          # ... unless another phone did it: look at once
        return True

    def _orion_steps(self, now: float) -> list[float]:
        """When Orion's own schedule changes something today."""
        d = night_date(datetime.fromtimestamp(now, self.clock.tz))
        ph = (self.night_sent or {}).get("phases") or []
        if not ph:
            r = pick_rhythm(self.person().rhythms, d)
            ph = phases_of(resolve(r, d, self.clock.tz), self.clock.tz) if r else []
        return [local_ts(d, p["time"], self.clock.tz) + x for p in ph if p.get("time") for x in ((0, 600) if p["phase"] == "alarm" else (0,))]

    # ---------- Orion (network) ----------
    async def sync(self, now: float) -> None:
        """One round: plan, then a few requests to bring Orion in line. Never raises for Orion or the network."""
        async with self.turn:
            await self._sync(now)

    async def _sync(self, now: float) -> None:
        if not self.on() or self.rival:
            return
        self.c.presence.own = self.bed.sides[0] if len(self.bed.sides) == 1 else None
        self.bed.pace = self.pace(now)
        self.observe(now)
        self.plan(now)
        if now < self.retry_at or not self.bed.device_id:
            return
        try:
            # always right before sending something: another phone may have taken the side over since the last look
            if not self.audited or now - self.audited >= AUDIT_S or now - self.audited > 60 and self._pending(now):
                await self._audit(now)
            if self.orion_away or self.rival:
                return
            await self._week()
            await self._events(now)
            await self._night(now)
            self.error, self.fails, self.retry_at = None, 0, 0.0
        except SignInNeeded as ex:
            self.error = str(ex)
            self.retry_at = now + 15
        except _RateLimited as ex:
            self.error, self.retry_at = "Orion asked to slow down", now + ex.after
        except (httpx.HTTPError, CommandError) as ex:
            self.fails += 1
            self.error, self.retry_at = f"Couldn't update Orion ({_why(ex)})", now + min(120, 10 * 2 ** min(self.fails, 4))
        finally:
            self.persist()

    async def _audit(self, now: float) -> None:
        conf = (await self.bed.call("GET", "/v1/sleep-configuration")).get("configuration") or {}
        self.orion_away = bool((conf.get("away") or {}).get("is_away"))
        listed, other, newest = {}, [], 0.0
        for ev in await self.bed.events():
            lab = str(ev.get("label") or "")
            if lab == self.label:
                listed[str(ev["id"])] = ev
            elif lab.startswith("ember_tide"):
                other.append(str(ev["id"]))
                newest = max(newest, since(lab))
        if newest >= since(self.label):
            if not self.fresh:
                self.rival = True                                   # another phone took over this side after this one did
                log.warning("another phone now looks after this side of the bed")
                if self.adopted and now - self.adopted[0] < 120:    # that change was the other phone, not the person
                    e = self.c.engines[self.person().id]
                    if self.adopted[1]:
                        e.clear_override(now, "orion")
                    else:
                        e.tonight(now, "resume")
                return
            self.label = new_label(newest + 1)                      # just set up here (and the other phone's clock is ahead)
            other += list(listed)
            listed = {}
        if other:
            await self.bed.cancel_events(other)                     # from an earlier install, or the phone before this one
        known = {i: k for k, i in self.events.items()}
        lost = [i for i in listed if i not in known]
        if lost:
            await self.bed.cancel_events(lost)                      # added just before the app was closed: added again below
        self.events = {k: i for k, i in self.events.items() if i in listed or int(k.split(":")[0]) <= now}
        self.refused.clear()
        self.fresh, self.audited = False, now

    def _pending(self, now: float) -> bool:
        """Is there anything to add at Orion, or to take away?"""
        want = self.wanted(now)
        soon = {s.key() for s in self.steps if s.at > now}
        return any(k not in self.events and k not in self.refused for k in want) \
            or any(k not in want and k not in soon and int(k.split(":")[0]) > now for k in self.events)

    async def _events(self, now: float) -> None:
        want = self.wanted(now)
        soon = {s.key() for s in self.steps if s.at > now}         # one due within the minute stays as it is
        old = {k: i for k, i in self.events.items() if k not in want and k not in soon and int(k.split(":")[0]) > now}
        self.events = {k: i for k, i in self.events.items() if int(k.split(":")[0]) > now - 1800}
        self.refused = {k: v for k, v in self.refused.items() if k in want}
        new = [s for k, s in want.items() if k not in self.events and k not in self.refused]
        new.sort(key=lambda s: s.at)
        off = next((s for s in new if s.temp is None), None)
        if old and off is not None and self.steps and off in self.steps and all(abs(int(k.split(":")[0]) - off.at) >= 300 for k in self.events):
            await self._add(off, now)                               # the switch-off first: it must never be missing
            new.remove(off)
        if old:
            await self.bed.cancel_events(list(old.values()))
            for k in old:
                self.events.pop(k, None)
        tonight = set(self.steps)
        for s in new[:PER_SYNC]:
            if s not in tonight and self.bed.busy() >= BUSY:
                break
            await self._add(s, now)
        if old or new:
            self.uploads += 1

    async def _add(self, s: Step, now: float) -> None:
        # one of ours that was due just now may still be waiting there (the bed was offline): the same step again would be
        # refused, and a different one has to take its place
        near = {k: i for k, i in self.events.items() if abs(int(k.split(":")[0]) - s.at) < 300 and k != s.key()}
        if near and all(k.split(":")[1] == s.key().split(":")[1] for k in near):
            self.refused[s.key()] = "already there"
            return
        if near:
            await self.bed.cancel_events(list(near.values()))
            for k in near:
                self.events.pop(k, None)
        try:
            self.events[s.key()] = await self.bed.add_event(datetime.fromtimestamp(s.at, self.clock.tz).isoformat(), s.temp, self.label)
        except httpx.HTTPStatusError as ex:
            if ex.response.status_code != 400:
                raise
            self.refused[s.key()] = _why(ex)                        # e.g. too close to an event made in the Orion app
            if now - self.audited > 120:
                self.audited = 0.0                                  # ... or by another phone: look again next round
            log.warning("Orion refused %s: %s", s.key(), _why(ex))

    async def _night(self, now: float) -> None:
        """Orion's own schedule for tonight: the same values at its four moments, or off when the night is off."""
        e = self.c.engines[self.person().id]
        n = e.night
        if n is None:
            return
        day = n.date.isoformat()
        if n.date < night_date(datetime.fromtimestamp(now, self.clock.tz)):
            return                                                  # past noon: Orion only takes tonight and later
        if self.night_sent and self.night_sent["day"] != day:
            self.night_sent = None
        if e.s.state == "done" or e.s.skip or e.s.ended or not any(s.temp is not None for s in self.steps if s.at > now) and e.s.state != "rhythm":
            want = {"day": day, "enabled": False}
        else:
            r = next((x for x in e.person.rhythms if x.id == n.rhythm_id), None)
            shown = resolve(r, n.date, e.tz, in_bed=self.lease["start"], wake=e.s.wake_override) \
                if r is not None and not e.s.started and now >= n.bedtime - 300 and self.lease.get("start", 0) > n.bedtime else n
            ph = []
            for p in phases_of(shown, self.clock.tz):
                if p.get("time"):
                    v = value_at(self.steps, max(now, local_ts(n.date, p["time"], self.clock.tz)) + 30)
                    if isinstance(v, (int, float)):
                        p = {**p, "temp_c": v}
                ph.append(p)
            want = {"day": day, "enabled": True, "phases": ph}
        if want == self.night_sent:
            return
        if now >= n.end + 3600 * 3 and not want["enabled"]:
            return                                                  # this night is long over
        if self.night_sent and self.night_sent.get("enabled") and want["enabled"]:
            ahead = [i for i, p in enumerate(want["phases"]) if not p.get("time") or local_ts(n.date, p["time"], self.clock.tz) > now]
            before = self.night_sent["phases"]
            if len(before) == len(want["phases"]) and _close([before[i] for i in ahead], [want["phases"][i] for i in ahead]):
                return                                              # what is still to come is right (what has been doesn't matter)
        await self.bed.call("PUT", "/v1/schedules/nights", json={"sleep_day": day, "enabled": want["enabled"],
                                                                 **({"phases": want["phases"]} if want["enabled"] else {})})
        self.night_sent = want

    async def _week(self) -> None:
        p = self.person()
        week = week_of(p.rhythms, self.clock.tz, datetime.fromtimestamp(self.clock.now_ts(), self.clock.tz).date())
        sig = _sig(week)
        if sig == self.week_sig or not self.setup.get("orion_week"):       # never before the original week was kept
            return
        await self.bed.call("PUT", "/v1/schedules", json={"week": week})
        self.week_sig = sig

    def take_over(self) -> None:
        """This phone looks after the side from now on, whichever did before."""
        self.was = None
        self.label, self.fresh, self.rival = new_label(self.clock.now_ts()), True, False
        self.sig = self.week_sig = None
        self.audited = self.retry_at = 0.0

    async def let_go(self) -> None:
        """Take everything of ours away from Orion (giving the bed back). Raises when Orion can't be reached.
        Called with `turn` held, so no round adds anything while or after this takes it away."""
        mine = [str(ev["id"]) for ev in await self.bed.events() if str(ev.get("label") or "").startswith("ember_tide")]
        if mine:
            await self.bed.cancel_events(mine)
        self.events.clear()
        if self.night_sent:
            await self.bed.call("DELETE", "/v1/schedules/nights", json={"sleep_day": self.night_sent["day"]})
        self.night_sent = self.week_sig = self.sig = None
        self.steps, self.later = [], {}
        self.persist()

    def forget(self) -> None:
        """Stop here, without asking Orion for anything (the practice bed). Called with `turn` held."""
        self.events.clear()
        self.night_sent = self.week_sig = self.sig = None
        self.steps, self.later = [], {}
        self.persist()
        self.store.put(SETUP, {**self.setup, "on": False, "orion_week": None})
        self.bed.sides = []

    def persist(self) -> None:
        d = {"steps": [[s.at, s.temp] for s in self.steps], "key": self.key, "sig": self.sig, "later": self.later, "events": self.events,
             "night_sent": self.night_sent, "week_sig": self.week_sig, "label": self.label, "rival": self.rival}
        if d != self.saved:
            self.store.put(KEY, d)
            self.saved = json.loads(json.dumps(d))

    def phone_view(self, now: float) -> dict:
        """For the phone itself: one line for its notification, whether it has to stay awake now, and when to look again."""
        if not self.on():
            return {"on": False, "awake": False, "next_look_s": 3600}
        e = self.c.engines[self.person().id]
        n, s = e.night, e.s
        missing = [x for x in self.steps if x.at > now + 45 and x.key() not in self.events and x.key() not in self.refused]
        evening = n is not None and n.precool - 5400 <= now < n.end
        awake = bool(evening and s.state not in ("missed", "done") and not s.skip) or (s.started and s.state != "done") or bool(missing) or bool(s.flash or s.override)

        def at(t: float) -> str:
            d = datetime.fromtimestamp(t, self.clock.tz)
            return d.strftime("%H:%M") if self.person().settings.units == "C" else d.strftime("%I:%M %p").lstrip("0")
        if self.bed._token.how() is None:
            line = "Sign in with Orion again to keep going"
        elif self.rival:
            line = "Another phone now looks after your side"
        elif self.orion_away:
            line = "You're away in the Orion app"
        elif missing and self.error:
            line = f"{self.error}. Trying again"
        elif s.skip:
            line = "Your side is off tonight"
        elif s.started and s.state != "done" and n is not None:
            line = f"Your night is running until {at(n.wake)}" if now < n.wake else "Good morning"
        elif n is not None and now < n.end and s.state not in ("done", "missed", "away"):
            ready = min(n.precool, n.phases[0].start) + 900
            line = f"Tonight is planned. Your side is ready at {at(ready)}" if now < ready else "Your side is ready for bed"
        else:
            line = "All set for the next night"
        look = 1800.0
        if n is not None and now < n.precool - 5400:
            look = min(look, max(60.0, n.precool - 5400 - now))
        return {"on": True, "awake": awake, "next_look_s": look, "line": line}

    def view(self, now: float) -> dict:
        """What is waiting at Orion, for the app."""
        want = self.wanted(now)
        have = [k for k in want if k in self.events]
        tonight = {s.key() for s in self.steps}
        nights = sorted({datetime.fromtimestamp(int(k.split(":")[0]) - 43200, self.clock.tz).date().isoformat() for k in have})
        return {"on": self.on(), "waiting": len(have), "missing": len(want) - len(have),
                "tonight": [{"at": s.at, "temp_c": s.temp, "sent": s.key() in self.events} for s in want.values() if s.key() in tonight],
                "nights": nights, "away_in_orion": self.orion_away, "other_phone": self.rival, "error": self.error}


def _close(a: list[dict], b: list[dict]) -> bool:
    """The same phases, give or take ten minutes and half a degree."""
    def m(hm: str) -> int:
        h, x = map(int, hm.split(":"))
        return h * 60 + x
    if [(p["phase"], bool(p.get("time"))) for p in a] != [(p["phase"], bool(p.get("time"))) for p in b]:
        return False
    return all(not p.get("time") or ((abs(m(p["time"]) - m(q["time"])) + 720) % 1440 - 720 <= 10 and abs(p["temp_c"] - q["temp_c"]) <= 0.6)
               for p, q in zip(a, b))
