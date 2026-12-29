"""Per-side presence from the topper's own sensors, with the known quirks filtered out.

Rules (from community captures on firmware 2.6.2):
- occupied must hold for `confirm_s` (default 3 s) before it counts; clearing is immediate
- codes 1 (initializing) and 255 (invalid) mean unknown, never occupied
- a sensor whose clock token stops changing for `stale_s` (15 s) is stale → unknown
- one sleeper often shows on BOTH pads with identical HR/BR ("echo"). When both pads report the same
  readings for `echo_s` seconds, the side that became occupied later is marked as an echo.
- the echo isn't always identical: the other pad can pick up the sleeper's heartbeat through the mattress and report
  it a beat or two off (seen 2026-11-07: right pad 66/16, 70/13, 72/16 vs left 67/16, 69/15, 71/13). So both pads'
  readings are also compared over a few minutes: close readings on a pad that keeps dropping out (flickering)
  while the other is steady mark the flickering side as the echo. A steady echo is caught from 10 minutes of 30 s
  averages: breathing within 1/min, heart rates within 2 bpm moving together; the pad with the weaker signal (more
  "breathing pause") is the echo. It is dropped as soon as the two drift apart, or when the echo side is really empty for 2 minutes.
Extra sensors (radar, load cells) plug in later through the same output shape.
"""

from __future__ import annotations

import math
from collections import deque
from dataclasses import dataclass, field

from ..drivers.base import SensorFrame

OCCUPIED_CODES = {0, 2, 3, 4, 6, 7}
STATUS_TEXT = {0: "in bed", 1: "initializing", 2: "breathing pause", 3: "heart signal lost", 4: "moving",
               5: "empty", 6: "turned over", 7: "moving briefly", 255: "invalid"}


@dataclass
class SideState:
    raw_occupied: bool | None = None
    pending_since: float | None = None
    occupied: bool | None = None
    since: float | None = None            # when the current confirmed state began
    last_clock: tuple | None = None
    clock_changed_at: float | None = None
    echo: bool = False
    hr: int | None = None
    br: int | None = None
    status: int | None = None
    stale: bool = False
    faint: tuple | None = None            # what the strip still measures while it says "empty" (for the night trace only)


@dataclass
class PresenceFilter:
    confirm_s: float = 3.0
    stale_s: float = 15.0
    echo_s: float = 20.0
    # the app without a server (solo/): the one side this phone looks after. When both pads come on in the same reading
    # and nothing says whose it is, it is taken as theirs: a night that doesn't start is worse than one that starts early
    own: str | None = None
    bin_min: int = 10           # paired readings a 30 s average needs (fewer when the bed is read every few seconds)
    sides: dict[str, SideState] = field(default_factory=lambda: {"left": SideState(), "right": SideState()})
    _same_since: float | None = None
    # near-copy ("follower") echo: paired readings while both pads say occupied, and each pad's raw occupancy history
    follow_window_s: float = 240.0
    follow_min_s: float = 90.0
    _pairs: deque = field(default_factory=deque)
    _occ_hist: dict = field(default_factory=lambda: {"left": deque(), "right": deque()})
    _follower: str | None = None
    _f_empty_since: float | None = None
    # a steady echo (no flicker): 30 s averages of both pads over 10 min; breathing is the clearest copy
    _bin: list | None = None
    _bins: deque = field(default_factory=lambda: deque(maxlen=20))
    _together_streak: int = 0
    _echo_pair: bool = False
    _weak: dict = field(default_factory=lambda: {"left": deque(), "right": deque()})
    # sides whose sleeper's night is running in bed (set by the controller each tick): breaks a tie when both pads
    # start at once with identical readings (after a restart or a bed reboot)
    prefer: set = field(default_factory=set)
    # an "active, not sleeping yet" stretch is on (engine/active.py): no new near-copy echo is decided from it
    active: bool = False
    # hints from the controller (set each tick, from the last fusion): sides held by a suspected pet, sides whose
    # sleeper is away, and whether a side's own radar zone sees someone (True / False; absent = no radar or unknown).
    # A pad is never an echo of a pet's side (2026-11-12: the dog on the away side, the owner in 15 s later, his pad was
    # taken for the dog's echo). Nor is it the echo of an AWAY person's side: nobody is there, so when the two pads
    # agree the away side is the follower (the present person's heartbeat bleeding across), never the other way round
    # (2026-11-12 night: his right pad was marked the echo of the empty left from 03:20 and his night went out of bed).
    pet_sides: set = field(default_factory=set)
    away_sides: set = field(default_factory=set)
    radar: dict = field(default_factory=dict)
    # crosstalk on an away side: its heart rate tracks the other pad's (within XT_BPM for most of XT_WINDOW_S).
    # Also used for a non-away side whose own radar has been empty continuously for RADAR_EMPTY_S (2026-12-08).
    XT_BPM = 5
    XT_WINDOW_S = 600.0
    XT_MIN_PAIRS = 12
    XT_SHARE = 0.7
    RADAR_EMPTY_S = 300.0
    # 2026-12-18 "unseen" crosstalk: a pad that came on while its radar zone hasn't seen anyone since (see _unseen_rule)
    UNSEEN_S = 90.0             # decided this soon: before a night can start (3 min lying down, the default)
    UNSEEN_RESET_S = 180.0      # the pad empty this long = whoever was there left; a shorter blip keeps the start
    UNSEEN_APART_BPM = 10       # a heartbeat this far from the other pad's, for most of the readings, is someone else's
    # her radar zone "has seen someone" only after this long on without a break (its vote, with the radar's own 45 s
    # hold): him moving next to her zone lit it for at most ~75 s, her getting into bed for at least ~150 s
    SEEN_S = 120.0
    SEEN_TOTAL_S = 180.0        # or on this long in all since the pad came on (a radar flickering on its sleeper)
    _radar_on_since: dict[str, float] = field(default_factory=dict)
    _radar_on_total: dict[str, float] = field(default_factory=dict)
    _unseen_ts: float | None = None
    _xt: deque = field(default_factory=deque)
    _pad_on: dict[str, float] = field(default_factory=dict)
    _pad_off: dict[str, float] = field(default_factory=dict)
    _seen: dict[str, bool] = field(default_factory=dict)
    _unseen: set = field(default_factory=set)
    _radar_empty_since: dict[str, float] = field(default_factory=dict)
    _pair_xt: str = "unknown"
    _radar_xt_side: str | None = None

    def _vetoed(self, name: str) -> bool:
        other = "right" if name == "left" else "left"
        if other in self.away_sides and name not in self.away_sides:
            return True
        return other in self.pet_sides and name not in self.pet_sides

    # what the away side's pad is doing next to the present person's: "tracks" (heart rates within XT_BPM for most of
    # the last 10 min; enters at XT_SHARE, leaves below XT_LEAVE), "apart", or "unknown" (not enough readings yet)
    xt: str = "unknown"
    XT_LEAVE = 0.4

    def _tracks_state(self, cur: str, *, lean_half: bool) -> str:
        xs = list(self._xt)
        if len(xs) < self.XT_MIN_PAIRS:
            return "unknown"
        share = sum(1 for _, a, b in xs if abs(a - b) <= self.XT_BPM) / len(xs)
        if share >= self.XT_SHARE:
            return "tracks"
        if share < self.XT_LEAVE:
            return "apart"
        if lean_half and cur == "unknown":
            return "apart" if share < 0.5 else "tracks"      # in between: keeps what it was; a first verdict leans on the half
        return cur

    def _tracks(self) -> None:
        self.xt = self._tracks_state(self.xt, lean_half=True)

    def _crosstalk(self, ts: float) -> None:
        for name in ("left", "right"):
            if self.radar.get(name) is False:
                self._radar_empty_since.setdefault(name, ts)
            else:
                self._radar_empty_since.pop(name, None)
        l, r = self.sides.get("left"), self.sides.get("right")
        if not l or not r:
            return
        if l.raw_occupied and r.raw_occupied and l.hr and r.hr and (not self._xt or ts - self._xt[-1][0] >= 10):
            self._xt.append((ts, l.hr, r.hr))
        while self._xt and ts - self._xt[0][0] > self.XT_WINDOW_S:
            self._xt.popleft()
        self._pair_xt = self._tracks_state(self._pair_xt, lean_half=False)
        if len(self.away_sides) == 1:
            away = next(iter(self.away_sides))
            other = "right" if away == "left" else "left"
            self._tracks()
            if (self.sides[away].raw_occupied and self.sides[other].raw_occupied
                    and self.radar.get(away) is False and self.radar.get(other) is not False and self.xt == "tracks"):
                self.sides[away].echo = True        # the present person's own heartbeat on the empty side, not a pet
        else:
            self.xt = "unknown"
        # 2026-12-08: partner was away but not marked away; both pads lit the same minute with tracking HR while her
        # radar zone stayed empty all night. With sustained empty radar on one side and tracking HR, mark it echo
        # independently of away_sides (never when the side is a suspected pet).
        hit: str | None = None
        if l.raw_occupied and r.raw_occupied and self._pair_xt == "tracks":
            for side, other in (("left", "right"), ("right", "left")):
                # never against a side whose night is already running (prefer): a radar dropout under a real sleeper
                # whose heart rate happens to match the partner's must not turn their side off. This only keeps a
                # night from being credited or started by someone else's heartbeat
                if side in self.away_sides or side in self.pet_sides or side in self.prefer or self._vetoed(side):
                    continue
                empty_since = self._radar_empty_since.get(side)
                if (empty_since is not None and ts - empty_since >= self.RADAR_EMPTY_S
                        and self.radar.get(other) is not False):
                    self.sides[side].echo = True
                    hit = side
                    break
        # when it stops holding (the radar sees someone again, or the rates drift apart), drop the echo it set at once,
        # even on a few seconds of identical readings, unless the near-copy or identical-copy rules hold it themselves
        prev = self._radar_xt_side
        if prev is not None and prev != hit:
            sd = self.sides.get(prev)
            if (sd is not None and sd.echo and self._follower != prev
                    and not (self._same_since is not None and ts - self._same_since >= self.echo_s)):
                sd.echo = False
        self._radar_xt_side = hit
        self._unseen_rule(ts)

    def _unseen_rule(self, ts: float) -> None:
        """2026-12-18: one person lies down and the other pad feels them through the mattress. It reads "in bed", with
        no heartbeat of its own or with theirs a few beats off (too far apart for the rules above: their heart rates
        can't tell two sleepers from one anyway, a month of nights showed), while that side's radar zone sees nobody.
        What tells them apart is the radar at the START: on every night the partner really went to bed, her radar zone
        saw her within a minute of her pad coming on, though later in the night it loses her for long stretches.
        So a pad that has been on for UNSEEN_S while its radar has seen nobody since it came on, next to an occupied
        side whose radar doesn't say empty, is the echo. "Seen" means its radar on for SEEN_S without a break, or for
        SEEN_TOTAL_S in all since the pad came on: a short blip (him moving beside her zone) doesn't count. It holds until that radar sees someone, the pad empties for
        UNSEEN_RESET_S, or the two heartbeats are clearly apart. Never on a side whose night is running (her radar
        losing her mid-night must not turn her side off), an away side, or a suspected pet."""
        dt = max(0.0, min(ts - self._unseen_ts, 30.0)) if self._unseen_ts is not None else 0.0
        self._unseen_ts = ts
        for side, other in (("left", "right"), ("right", "left")):
            sd, od = self.sides[side], self.sides[other]
            if sd.raw_occupied:
                self._pad_off.pop(side, None)
                if side not in self._pad_on:
                    self._pad_on[side], self._seen[side], self._radar_on_total[side] = ts, False, 0.0
            elif side in self._pad_on:
                if ts - self._pad_off.setdefault(side, ts) >= self.UNSEEN_RESET_S:
                    self._pad_on.pop(side, None)
                    self._seen.pop(side, None)
            if self.radar.get(side) is True:
                since = self._radar_on_since.setdefault(side, ts)
                if side in self._pad_on:
                    self._radar_on_total[side] = self._radar_on_total.get(side, 0.0) + dt
                    if ts - since >= self.SEEN_S or self._radar_on_total[side] >= self.SEEN_TOTAL_S:
                        self._seen[side] = True
            else:
                self._radar_on_since.pop(side, None)
            on = self._pad_on.get(side)
            empty = self._radar_empty_since.get(side)
            # a radar blip shorter than SEEN_S keeps it (but never starts it); no radar reading at all ends it
            hold = (on is not None and not self._seen.get(side) and self.radar.get(side) is not None
                    and not (side in self.away_sides or side in self.pet_sides or side in self.prefer
                             or self._vetoed(side) or self._apart()))
            # starts only after its radar has said empty for UNSEEN_S without a break, and never on both sides
            start = (hold and ts - on >= self.UNSEEN_S and empty is not None and ts - empty >= self.UNSEEN_S
                     and other not in self._unseen and od.occupied and self.radar.get(other) is not False
                     and (not od.echo or self.radar.get(other) is True))
            if start or (hold and side in self._unseen):
                self._unseen.add(side)
                sd.echo = True
                if od.echo and self.radar.get(other) is True:
                    # the older rules had it the wrong way round (seen Nov: his pad, without a heartbeat, taken for the
                    # copy of hers carrying his): the radars say he's there and nobody is here, so his is the real one
                    od.echo = False
            elif side in self._unseen:
                self._unseen.discard(side)
                if (self._radar_xt_side != side and self._follower != side
                        and not (self._same_since is not None and ts - self._same_since >= self.echo_s)):
                    sd.echo = False

    def _apart(self) -> bool:
        """Both pads have had a heartbeat for a while and they're clearly two different people's."""
        xs = list(self._xt)
        return len(xs) >= self.XT_MIN_PAIRS and sum(1 for _, a, b in xs if abs(a - b) > self.UNSEEN_APART_BPM) / len(xs) >= 0.6

    def partner_near(self, away: str) -> bool:
        """Someone is on the other side (its pad, or its radar, says so) and this side's own radar sees nobody. Without
        a radar on the away side nothing tells a pet from crosstalk (a dog's heart rate is no different from an adult's),
        so the pet guard's old behaviour stands."""
        if self.radar.get(away) is not False:
            return False
        other = "right" if away == "left" else "left"
        o = self.sides.get(other)
        return bool(o and o.raw_occupied) or self.radar.get(other) is True

    def update(self, ts: float, frames: dict[str, SensorFrame]) -> dict[str, SideState]:
        for name, f in frames.items():
            s = self.sides.setdefault(name, SideState())
            if f.clock is not None and f.clock != s.last_clock:
                s.last_clock, s.clock_changed_at = f.clock, ts
            elif s.clock_changed_at is None:
                s.clock_changed_at = ts
            s.stale = s.clock_changed_at is not None and ts - s.clock_changed_at > self.stale_s
            s.status = f.status
            s.faint = getattr(f, "faint", None)
            raw = None if (s.stale or f.status is None or f.status in (1, 255)) else (f.status in OCCUPIED_CODES)
            s.raw_occupied = raw
            s.hr, s.br = (f.hr, f.br) if raw else (None, None)
            if raw is None:
                s.pending_since = None
                if s.occupied is not None:
                    s.occupied, s.since = None, ts
            elif raw is False:
                s.pending_since = None
                if s.occupied is not False:
                    s.occupied, s.since = False, ts
            else:
                if s.occupied is True:
                    pass
                elif not self._vetoed(name) and self._copies_other(name, frames):
                    s.pending_since = None          # identical to a side that is already occupied: an echo, not a person
                    if s.occupied is None:
                        s.occupied, s.since = False, ts
                elif s.pending_since is None:
                    s.pending_since = ts
                elif ts - s.pending_since >= self.confirm_s:
                    s.occupied, s.since = True, s.pending_since
        self._echo(ts)
        self._follow(ts)
        for name, sd in self.sides.items():
            if sd.echo and self._vetoed(name):
                sd.echo = False
        self._crosstalk(ts)
        return self.sides

    def _follow(self, ts: float) -> None:
        l, r = self.sides.get("left"), self.sides.get("right")
        if not l or not r:
            return
        for name, sd in (("left", l), ("right", r)):          # sampled every ~5 s, kept 10 min
            # when each pad came on, ignoring short blips: a pad that reads empty for a few seconds (it does, a dozen
            # times a night) keeps its time; only 3 min of empty means its person really left
            on = self.__dict__.setdefault("_on_since", {})
            off = self.__dict__.setdefault("_off_since", {})
            if sd.raw_occupied and sd.occupied:          # confirmed: a half-second blip isn't anyone coming on
                on.setdefault(name, sd.since or ts)
                off.pop(name, None)
            elif sd.raw_occupied:
                off.pop(name, None)
            else:
                off.setdefault(name, ts)
                if ts - off[name] >= 180:
                    on.pop(name, None)
            h = self._occ_hist[name]
            if not h or ts - h[-1][0] >= 5:
                h.append((ts, 1 if sd.raw_occupied else 0))
            while h and ts - h[0][0] > 600:
                h.popleft()
        both = l.raw_occupied and r.raw_occupied and None not in (l.hr, l.br, r.hr, r.br)
        self._steady(ts, l, r, both)
        if both and (not self._pairs or ts - self._pairs[-1][0] >= 5):
            self._pairs.append((ts, l.hr, l.br, r.hr, r.br))
        while self._pairs and ts - self._pairs[0][0] > self.follow_window_s:
            self._pairs.popleft()
        # a pad really empty for 2 min (the echo stopped, or someone got up): forget the echo, so a person who gets in
        # later is judged afresh and not held back by old readings
        if l.raw_occupied is False or r.raw_occupied is False:
            self._f_empty_since = self._f_empty_since or ts
            if ts - self._f_empty_since >= 120:
                self._follower, self._echo_pair, self._together_streak = None, False, 0
                self._pairs.clear()
                self._bins.clear()
        else:
            self._f_empty_since = None
        if not (l.raw_occupied and r.raw_occupied):
            if self._follower and not (l.raw_occupied or r.raw_occupied):
                self._follower = None
            self._apply_follower()
            return
        ps = list(self._pairs)
        self._onset_hold(ts, l, r, ps)
        if len(ps) < 12 or ps[-1][0] - ps[0][0] < self.follow_min_s:
            self._apply_follower()
            return
        dh = sum(abs(a[1] - a[3]) for a in ps) / len(ps)
        db = sum(abs(a[2] - a[4]) for a in ps) / len(ps)
        fl = sum(x[1] for x in self._occ_hist["left"]) / max(1, len(self._occ_hist["left"]))
        fr = sum(x[1] for x in self._occ_hist["right"]) / max(1, len(self._occ_hist["right"]))
        def ons(h) -> int:                                   # times the pad came back on in the last 10 min
            v = [x[1] for x in h]
            return sum(1 for a, b in zip(v, v[1:]) if not a and b)
        flaky = "left" if fl < fr else "right"
        # one pad kept dropping out and coming back (3+ times in 10 min) while the other stayed put. A person getting
        # up once (bathroom) is one gap, not a flicker.
        flicker = abs(fl - fr) >= 0.15 and ons(self._occ_hist[flaky]) >= 3
        # an echo: close readings on a pad that has been flickering, or very close readings held for the whole window
        # close readings alone aren't enough (two real sleepers can match for minutes by chance); the echo pad also
        # keeps dropping out while the real one is steady. Without that, other sensors (radar, scale) decide.
        together = flicker and dh <= 2.5 and db <= 3.0
        # the echo pad's heart-rate estimate can wander 5-6 bpm off while its breathing still matches (2026-11-07 log),
        # so it's let go when the breathing differs, or the heart rates are far apart
        apart = db > 2.5 or dh > 10.0
        if self._follower is None and together and not self.active:
            self._follower = flaky
        elif self._follower is not None and apart:
            self._follower = None
        self._apply_follower()

    def _steady(self, ts: float, l: SideState, r: SideState, both: bool) -> None:
        """A steady echo: 10 min of 30 s averages where the breathing matches (within 1/min), the heart rates are
        within 2 bpm and move together. The pad whose signal is weaker (more "breathing pause" / "heart signal lost")
        is the echo. Calibrated on the 2026-11-07 log; a pad paired with the same sleeper 15-50 min later never
        matched."""
        b = self._bin
        if b is None or ts - b[0] >= 30:
            if b is not None and b[5] >= self.bin_min:
                prev = self._bins[-1][0] if self._bins else None
                if prev is not None and b[0] - prev > 75:
                    self._bins.clear()                         # a gap of more than a bin: start the 10 min again
                self._bins.append((b[0], b[1] / b[5], b[2] / b[5], b[3] / b[5], b[4] / b[5], b[6], b[7]))
                self._judge_steady(l, r)
            b = self._bin = [ts, 0.0, 0.0, 0.0, 0.0, 0, 0, 0]  # a bin with too few paired readings is just skipped
        if not (l.raw_occupied and r.raw_occupied):
            return
        b[6] += 1 if l.status in (2, 3) else 0
        b[7] += 1 if r.status in (2, 3) else 0
        # weak-signal frames ("breathing pause", "heart signal lost") while both pads say occupied, kept for the hour:
        # the echo pad has far more of them (2026-11-07: 269 vs 0). This is the only thing that decides WHICH pad is
        # the echo; without a clear difference nothing is dropped.
        for name, sd in (("left", l), ("right", r)):
            if sd.status in (2, 3):
                self._weak[name].append(ts)
            while self._weak[name] and ts - self._weak[name][0] > 3600:
                self._weak[name].popleft()
        if both:
            b[1] += l.hr; b[2] += l.br; b[3] += r.hr; b[4] += r.br; b[5] += 1

    def _judge_steady(self, l: SideState, r: SideState) -> None:
        w = list(self._bins)
        if len(w) < self._bins.maxlen:
            return
        lh, lb, rh, rb = [x[1] for x in w], [x[2] for x in w], [x[3] for x in w], [x[4] for x in w]
        dh = sum(abs(a - b) for a, b in zip(lh, rh)) / len(w)
        db = sum(abs(a - b) for a, b in zip(lb, rb)) / len(w)
        lc = _corr(lh, rh)
        dc = _corr([b - a for a, b in zip(lh, lh[1:])], [b - a for a, b in zip(rh, rh[1:])])
        together = dh <= 2.0 and db <= 0.8 and (lc or 0) >= 0.6 and (dc or 0) >= 0.4
        self._together_streak = self._together_streak + 1 if together else 0
        if self._together_streak >= 6 and not self.active:
            self._echo_pair = True               # one sleeper on both pads; which pad is the copy may show later
        if db > 2.0 or dh > 10.0:                # the two have drifted apart: two people (or the echo stopped)
            self._echo_pair = False
            self._follower = None
        if self._echo_pair and self._follower is None:
            wl, wr = len(self._weak["left"]), len(self._weak["right"])
            if max(wl, wr) >= 20 and max(wl, wr) >= 4 * min(wl, wr):
                cand = "left" if wl > wr else "right"
                # a copy starts when someone lies down on the OTHER side: only a pad that came on within 2 min after
                # the other one can be its echo. The pad that was on first (e.g. one sleeper in at 00:55, the other
                # 14 min later: the first pad was taken for the echo and its side went "out of bed") never is.
                if self.echo_onset_ok(cand):
                    self._follower = cand

    ECHO_ONSET_S = 120
    ECHO_TIE_S = 5.0
    ONSET_HOLD_S = 600

    def _onset_hold(self, ts: float, l: SideState, r: SideState, ps: list) -> None:
        """A pad that lit up within 2 min after the other one, reading like it: probably the copy of the person who
        just lay down (2026-11-09: the empty side came on 15 s after hers and her readings showed on it until he got
        in 14 min later, so his night started early). It doesn't count as someone until its readings stay apart for
        3 min, the other side empties, or 10 min pass (other signals, like a watch, can still say it's a person)."""
        on = self.__dict__.get("_on_since", {})
        for cand, other, sd in (("left", "right", l), ("right", "left", r)):
            a, b = on.get(cand), on.get(other)
            if a is None or b is None or not self.echo_onset_ok(cand) or ts - a >= self.ONSET_HOLD_S:
                continue
            recent = [x for x in ps if ts - x[0] <= 180]
            if len(recent) >= 12:
                dh = sum(abs(x[1] - x[3]) for x in recent) / len(recent)
                db = sum(abs(x[2] - x[4]) for x in recent) / len(recent)
                if db > 1.5 or dh > 6.0:
                    continue                              # its own readings: a second person
            sd.echo = True

    def echo_onset_ok(self, cand: str) -> bool:
        on = self.__dict__.get("_on_since", {})
        other = "right" if cand == "left" else "left"
        a, b = on.get(cand), on.get(other)
        if a is None or b is None or cand in self.prefer:
            # (never a side whose night is already running in bed: after a restart or a bed reboot both pads come back
            # within seconds of each other, and the one read a moment later is still its sleeper, not a copy)
            return False
        if abs(a - b) <= self.ECHO_TIE_S:
            # 2026-12-08: both pads lit at the same moment; an empty radar zone on one side breaks the tie
            if self.radar.get(cand) is False and self.radar.get(other) is not False:
                return True
            if self.radar.get(other) is False and self.radar.get(cand) is not False:
                return False
        return 0 < a - b <= self.ECHO_ONSET_S

    def _apply_follower(self) -> None:
        if self._follower is None:
            return
        f = self.sides[self._follower]
        other = self.sides["right" if self._follower == "left" else "left"]
        if f.raw_occupied and other.raw_occupied:
            f.echo, other.echo = True, False

    def _copies_other(self, name: str, frames: dict[str, SensorFrame]) -> bool:
        other = "right" if name == "left" else "left"
        o, f = self.sides.get(other), frames.get(name)
        of = frames.get(other)
        if not (o and o.occupied is True and f and of and f.hr is not None and f.hr == of.hr and f.br == of.br):
            return False
        me = self.sides.get(name)
        if me is not None and me.pending_since is not None and o.since is not None and abs(o.since - me.pending_since) <= 1.0:
            # both pads started at the same moment (restart, bed reboot): the other side only confirmed first because
            # it is looked at first, which says nothing about who is really there
            return self._tie_echo(self.sides["left"], self.sides["right"]) is me
        return True

    def _echo(self, ts: float) -> None:
        l, r = self.sides.get("left"), self.sides.get("right")
        if not l or not r:
            return
        same = (l.raw_occupied and r.raw_occupied and l.hr is not None and l.hr == r.hr and l.br == r.br)
        if same:
            self._same_since = self._same_since or ts
        else:
            self._same_since = None
            l.echo = r.echo = False             # _follow() re-applies a near-copy echo right after
            return
        on = self.__dict__.get("_on_since", {})
        if (l.occupied is True and r.occupied is True and on.get("left") is not None and on.get("right") is not None
                and abs(on["left"] - on["right"]) > self.ECHO_ONSET_S):
            # two pads that came on minutes (or hours) apart: two people who got in separately. Identical readings for
            # a minute are their signals bleeding across (2026-11-09: 03:36, 06:21 a sleeper was briefly dropped),
            # not a copy; a real copy starts within seconds of the person who lay down
            l.echo = r.echo = False
            return
        if ts - self._same_since >= self.echo_s:
            # if only one side is confirmed occupied, the other is the echo; otherwise the later one is
            if l.occupied is True and r.occupied is not True:
                later = r
            elif r.occupied is True and l.occupied is not True:
                later = l
            elif abs((l.since or 0) - (r.since or 0)) > 1.0:
                later = l if (l.since or 0) > (r.since or 0) else r
            else:
                later = self._tie_echo(l, r)
            other = r if later is l else l
            later.echo, other.echo = True, False

    def _tie_echo(self, l: SideState, r: SideState) -> SideState:
        """Both pads became occupied at the same moment with the same readings (after a server restart or a bed
        reboot both are already lying there, so neither "got in first"). Which one is the copy:
        - the side whose sleeper's night is already running in bed (the controller's `prefer` hint) is the real one;
        - else the pad with clearly more weak-signal frames ("breathing pause" / "heart signal lost") is the echo;
        - else the echo already decided before, if any; else the right pad (an arbitrary but stable choice)."""
        pl, pr = "left" in self.prefer, "right" in self.prefer
        if pl != pr:
            return r if pl else l
        wl, wr = len(self._weak["left"]), len(self._weak["right"])
        if max(wl, wr) >= 5 and max(wl, wr) >= 2 * min(wl, wr):
            return l if wl > wr else r
        if l.echo != r.echo:
            return l if l.echo else r
        return l if self.own == "right" else r

    def present(self, side: str) -> bool | None:
        s = self.sides.get(side)
        if not s or s.occupied is None:
            return None
        return bool(s.occupied and not s.echo)


def _sd(xs: list) -> float:
    m = sum(xs) / len(xs)
    return math.sqrt(sum((x - m) ** 2 for x in xs) / len(xs))


def _corr(a: list, b: list) -> float | None:
    sa, sb = _sd(a), _sd(b)
    if sa == 0 or sb == 0:
        return None
    ma, mb = sum(a) / len(a), sum(b) / len(b)
    return sum((x - ma) * (y - mb) for x, y in zip(a, b)) / (len(a) * sa * sb)
