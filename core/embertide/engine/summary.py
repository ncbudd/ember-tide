"""Night summaries for the Sleep screen: what a person actually wants to know the next morning,
computed from 15-second telemetry and the event log. Sleep is *estimated* from the bed sensors and labeled so."""

from __future__ import annotations

import copy
import json
from datetime import date, datetime, timedelta
from statistics import median
from zoneinfo import ZoneInfo

from ..models import Person
from ..store import Store
from .active import TEXT as ACTIVE_TEXT, inside, windows as active_windows
from .rhythm import pick_rhythm, resolve
from ..units import clock_style, fmt_clock

ROW_S = 15.0
HOLE_S = 600.0                  # no row for longer than this: nothing was seen in between
LATE_S = 2 * 3600          # in bed this long after the usual bedtime: a late night
PET_SPAN_SLACK_S = 60.0    # slack around confirmed pet / held away-pet spans when clearing history rows
START_KINDS = ("rhythm_started", "rhythm_restarted", "tonight_start_now")


def night_window(person: Person, d: date, tz: ZoneInfo, now: float) -> tuple[float, float] | None:
    rh = pick_rhythm(person.rhythms, d)
    if not rh:
        return None
    n = resolve(rh, d, tz)
    start = n.precool - 3600
    end = max(n.end, n.wake + 3 * 3600)      # allow lie-ins
    return start, min(end, now)


EARLY_REACH_S = 6 * 3600      # how far before the window a night can have begun (the earliest start is set in the evening)


def night_bounds(store: Store, person: Person, d: date, tz: ZoneInfo, now: float) -> tuple[float, float] | None:
    """night_window(), begun where the night did. Getting in starts a night from the earliest start on (21:00 unless
    changed), and with a late bedtime that is before the window opens: the first part was cut off, "settled in" counted
    from the window's edge, and the event of the start, which "got up" and the night's end hang on, was never seen.
    Only for someone who was still in bed when the window opened; up again before it, nothing changes."""
    win = night_window(person, d, tz, now)
    if not win:
        return None
    start, end = win
    ev = without_taken_back(store.events_between(start - EARLY_REACH_S, start + EARLY_REACH_S, person=person.id))
    began = max((e["in_bed"] for e in ev if e["kind"] in ("rhythm_started", "rhythm_restarted") and e.get("person") == person.id
                 and e.get("in_bed") and start - EARLY_REACH_S <= e["in_bed"] < start), default=None)
    if began is None or any(e["kind"] == "night_done" and e.get("person") == person.id and began < e["ts"] <= start for e in ev):
        return win
    seen = [r["occupied"] for r in store.history(person.zone, start - 600, start + 60, person=person.id) if r["occupied"] is not None]
    return (float(began), end) if seen and sum(seen) >= 0.5 * len(seen) else win


LIE_IN_REACH_S = 4.5 * 3600   # how far past the window a lie-in can still run (its 4 h limit counts from the night's end)


def _with_lie_in(store: Store, person: Person, start: float, end: float, now: float) -> float:
    """The window's end, moved to where a lie-in that was still going at that point ended (or to now, while it is still
    going). Lying in for more than 3 hours past the wake time left the night "in progress" for good: the window had
    closed before the night was done, so its end was never seen, and the time in bed stopped at the window's edge."""
    if end >= now:
        return end
    ev = store.events_between(start, end + LIE_IN_REACH_S, person=person.id)
    began = max((e["ts"] for e in ev if e["kind"] == "lie_in_started" and e["ts"] <= end), default=None)
    if began is None or any(e["kind"] == "night_done" and began <= e["ts"] <= end for e in ev):
        return end
    done = min((e["ts"] for e in ev if e["kind"] == "night_done" and e["ts"] > end), default=None)
    return min(now, done + 1 if done is not None else end + LIE_IN_REACH_S)


PET_KINDS = ("pet_suspected", "pet_cleared")
ACTIVE_KINDS = ("active_started", "active_ended")
# What a person does to the bed themselves (a tap in the app, on the watch, a widget or a dial, a word to a voice
# assistant): they were awake then. What Ember & Tide does on its own (Autopilot, a pet, away, a schedule) says nothing.
BY_HAND_KINDS = ("adjust", "adjust_cleared", "hot_flash", "cold_flash", "flash_extended", "flash_stopped", "tonight_skip",
                 "tonight_resume", "tonight_pause", "tonight_start_now", "tonight_end")
NOT_BY_HAND = frozenset(("autopilot", "system", "pet", "away", "guest", "partner", "schedule", "leak", "alarm", "charger",
                         "calendar", "demo", "env", "maker"))
AWAKE_AFTER_S = 5 * 60       # asleep no sooner than this after doing something
AWAKE_BEFORE_S = 30 * 60     # ... and not in the half hour before it: lying still and then reaching for the bed is not
                             # having slept (the reported night: 21 minutes still, then 36 taps)


def awake_moments(events: list[dict], person_id: str) -> list[float]:
    """When this person showed they were awake: they changed the bed themselves, switched the bedroom light off or put
    their phone on the charger by the bed (the "lights went off" and "charger" signs, engine/sleepsign.py: until then
    the light was on, the phone in their hand)."""
    out = []
    for e in events:
        if e.get("person") != person_id:
            continue
        if e["kind"] in BY_HAND_KINDS and e.get("source") and e["source"] not in NOT_BY_HAND:
            out.append(e["ts"])
        elif e["kind"] == "sleep_anchor" and e.get("why") in ("lights_off", "charger") and e.get("at"):
            out.append(float(e["at"]))
    return sorted(out)


def _pet_label(e: dict, zone: str, pets: list[dict]) -> str | None:
    """The pet's name when only one pet on this side could have been it (same kind; for a heart-rate reading, any
    fast-hearted pet), otherwise None ("a pet"). Pets as stored in the household (dicts)."""
    here = [p for p in pets if p.get("sleeps_on_bed") != "no" and p.get("side", "either") in ("either", "both", zone)]
    named = next((p for p in here if p.get("name") == e.get("pet")), None)
    if not named:
        return None
    if e.get("evidence") == "heart" or "heart rate" in (e.get("why") or ""):
        same = [p for p in here if p.get("kind") == "cat" or float(p.get("weight_kg") or 99) < 12]
    else:
        same = [p for p in here if p.get("kind") == named.get("kind")]
    return named["name"] if len(same) == 1 else None


def pet_moments(events: list[dict], zone: str, pets: list[dict], until: float) -> list[dict]:
    """Pet appear/leave events on one side (stored without a person) as moments for that side's sleeper:
    "Looked like Biscuit on your side, ignored"."""
    out: list[dict] = []
    open_: dict | None = None
    for e in sorted((x for x in events if x.get("kind") in PET_KINDS and x.get("zone") == zone), key=lambda x: x["ts"]):
        if e["kind"] == "pet_suspected" and open_ is None:
            name = _pet_label(e, zone, pets)
            who = name or "a pet"
            # the story belongs to whoever sleeps on this side, so "your side" (no left/right: beds name sides differently)
            text = (f"Looked like {who} joined you" if e.get("with_person")
                    else f"Looked like {who} on your side, ignored")
            open_ = {"kind": "pet", "ts": e["ts"], "pet": name, "zone": zone, "with_person": bool(e.get("with_person")),
                     "ignored": True, "text": text, "source": "pets"}
            out.append(open_)
        elif e["kind"] == "pet_cleared" and open_ is not None:
            open_["end"] = e["ts"]
            open_["minutes"] = max(1, round((e["ts"] - open_["ts"]) / 60))
            open_ = None
    if open_ is not None:
        open_["minutes"] = max(1, round((until - open_["ts"]) / 60)) if until > open_["ts"] else None
    return out


def sleep_text(why: str | None, at: float, tz: ZoneInfo, clock: str = "24") -> str:
    """The story line for when a night moved on from "Fall asleep" (in bed early, or late and still awake)."""
    clk = fmt_clock(at, clock, tz)
    return {"settled": f"You settled around {clk}, so the night moved on",
            "bedtime_mode": f"Your phone's bedtime mode came on around {clk}, so the night moved on",
            "charger": f"Your phone went on the charger by the bed around {clk}, so the night moved on",
            "watch": f"Your watch said you were asleep around {clk}, so the night moved on",
            "lights_off": f"The lights went off around {clk}, so the night moved on",
            "quiet": f"You were still awake, so the night waited until {clk} to move on",
            "held_long": f"You were still awake, so the night waited until {clk} to move on",
            }.get(why or "", f"In bed early: the night moved on at your usual bedtime, {clk}")


def _moments(events: list[dict], tz: ZoneInfo, phase_names: dict[str, str] | None = None,
             zone: str | None = None, pets: list[dict] | None = None, until: float | None = None,
             clock: str = "24") -> list[dict]:
    """Collapse the raw log into a short story: flashes, grouped adjustments, starts, skips, and (with a zone) pets
    seen on that side."""
    out: list[dict] = []
    evs = sorted(events, key=lambda e: e["ts"])
    if zone:
        pm = pet_moments(evs, zone, pets or [], until if until is not None else (evs[-1]["ts"] if evs else 0))
        evs = [e for e in evs if e["kind"] not in PET_KINDS]
    else:
        pm = []
    burst: dict | None = None
    # the night was given up early and started again (engine/night.py): the start that was given up isn't the
    # night's start; the story says when it started again and since when they'd been up
    restart = max((e for e in evs if e["kind"] == "rhythm_restarted" and e.get("in_bed")), key=lambda e: e["ts"], default=None)
    for e in evs:
        k = e["kind"]
        if restart is not None:
            if k == "rhythm_started" and (e.get("restarted") or e["ts"] < restart["ts"]):
                continue
            if k == "rhythm_restarted" and e is not restart:
                continue
        if k == "rhythm_restarted":
            up = e.get("up_since")
            clk = fmt_clock(up, clock, tz) if up else None
            out.append({"kind": k, "ts": e["in_bed"], "source": e.get("source"), "in_bed": e["in_bed"],
                        "was_in_bed": e.get("was_in_bed"), "up_since": up,
                        "text": f"Started again from the beginning (you'd been up since {clk})" if clk
                        else "Started again from the beginning"})
            continue
        if k == "adjust":
            if (burst and e["ts"] - burst["end"] <= 600 and burst.get("phase") == e.get("phase")
                    and (burst.get("source") == "autopilot") == (e.get("source") == "autopilot")):
                burst["end"] = e["ts"]
                burst["count"] += 1
                burst["delta_c"] += e.get("delta_c") or 0
                if e.get("temp_c") is not None:
                    burst["temp_c"] = e["temp_c"]
            else:
                burst = {"kind": "adjust", "ts": e["ts"], "end": e["ts"], "count": 1, "delta_c": e.get("delta_c") or 0,
                         "temp_c": e.get("temp_c"), "source": e.get("source"), "phase": e.get("phase"),
                         "phase_name": (phase_names or {}).get(e.get("phase") or "")}
                out.append(burst)
            continue
        if k in ("hot_flash", "cold_flash"):
            out.append({"kind": k, "ts": e["ts"], "minutes": e.get("minutes"), "extended": 0, "source": e.get("source")})
        elif k == "flash_extended":
            last = next((m for m in reversed(out) if m["kind"] in ("hot_flash", "cold_flash")), None)
            if last:
                last["extended"] += 1
        elif k == "flash_stopped":
            last = next((m for m in reversed(out) if m["kind"] in ("hot_flash", "cold_flash")), None)
            if last:
                last["stopped_at"] = e["ts"]
        elif k == "rhythm_changed" and out and out[-1]["kind"] == k and e["ts"] - out[-1].get("end", out[-1]["ts"]) <= 900:
            out[-1]["count"] = out[-1].get("count", 1) + 1
            out[-1]["end"] = e["ts"]
        elif k == "rhythm_started" and any(m["kind"] == k for m in out):
            out.append({"kind": "rhythm_restarted", "ts": e["ts"], "source": e.get("source")})
        elif k == "home_changed" and e.get("home") is not None:
            m = {"kind": "home_changed", "ts": e["ts"], "home": e.get("home"), "why": e.get("why"), "source": e.get("source")}
            prev = next((x for x in reversed(out) if x["kind"] == "home_changed"), None)
            if prev and prev["home"] == m["home"]:
                continue                                  # no change worth telling
            if prev and e["ts"] - prev["ts"] <= 600:
                out.remove(prev)                          # a flicker (phone napping, GPS jitter) cancels out
                continue
            out.append(m)
        elif k == "rhythm_started":
            # placed at when they got in (the start is confirmed a few minutes later): so getting in a little before
            # bedtime reads "got into bed 11:54" then "in bed early ... moved on at 12:00", not the other way round
            m = {"kind": k, "ts": e.get("in_bed") or e["ts"], "source": e.get("source")}
            if e.get("fitted"):
                m["fitted"] = True                        # a late start: the rhythm was squeezed to fit before the wake
                m["text"] = "Later than usual: the rhythm was fitted into the time before your warm wake"
            out.append(m)
        elif k == "sleep_anchor" and e.get("at"):
            # in bed early: when (and why) the night moved on from "Fall asleep" (engine/night.py, engine/sleepsign.py)
            if restart is not None and e["ts"] < restart["ts"]:
                continue                                  # belonged to the start that was given up
            if e.get("late_min") is not None and e["late_min"] < 10:
                continue                                  # a normal bedtime: it hardly changed anything
            out.append({"kind": "sleep", "ts": e["at"], "why": e.get("why"), "source": "system",
                        "text": sleep_text(e.get("why"), e["at"], tz, clock)})
        elif k == "room_cold":
            if not any(m["kind"] == k and m.get("text") == e.get("text") for m in out):
                out.append({"kind": k, "ts": e["ts"], "text": e.get("text"), "phase": e.get("phase"), "source": "system"})
        elif k in ("tonight_skip", "tonight_end", "tonight_resume", "tonight_start_now", "tonight_pause", "rhythm_changed", "adjust_cleared"):
            out.append({"kind": k, "ts": e["ts"], "source": e.get("source")})
    return sorted(out + pm, key=lambda m: (m["ts"], 1 if m["kind"] == "sleep" else 0))


def without_taken_back(events: list[dict]) -> list[dict]:
    """Leave out a start that turned out to be a pet's and was taken back (engine/night.py take_back): nobody got in."""
    gone = [(e["ts"], e.get("in_bed")) for e in events if e["kind"] == "start_taken_back"]
    return [e for e in events if not (e["kind"] in ("rhythm_started", "rhythm_restarted", "sleep_anchor")
                                      and any(e["ts"] <= ts and e.get("in_bed") == b for ts, b in gone))]


def household_pets(store: Store) -> list[dict]:
    return list((store.get("household") or {}).get("pets") or [])


def _pet_spans(store: Store, person: Person, start: float, end: float) -> list[tuple[float, float]]:
    """Spans confirmed as a pet (answered 'yes' to a pet question, or held on an away side) overlapping [start, end],
    each widened by PET_SPAN_SLACK_S so edge rows around the episode boundaries are cleared too (2026-12-08)."""
    from . import away, petq
    out: list[tuple[float, float]] = []
    for q in petq.questions(store):
        if q.get("person") != person.id or q.get("zone") != person.zone or q.get("answer") != "yes":
            continue
        for s in q.get("spans") or []:
            a, b = s.get("start"), s.get("end")
            if a is not None and b is not None and b + PET_SPAN_SLACK_S >= start and a - PET_SPAN_SLACK_S <= end:
                out.append((float(a) - PET_SPAN_SLACK_S, float(b) + PET_SPAN_SLACK_S))
    for s in store.get(away._spans_key(person.id)) or []:
        if not isinstance(s, dict) or (s.get("zone") and s.get("zone") != person.zone):
            continue
        a, b = s.get("start"), s.get("end")
        if a is not None and b is not None and b + PET_SPAN_SLACK_S >= start and a - PET_SPAN_SLACK_S <= end:
            out.append((float(a) - PET_SPAN_SLACK_S, float(b) + PET_SPAN_SLACK_S))
    return out


def mask_pet_rows(store: Store, person: Person, rows: list[dict], start: float, end: float) -> list[dict]:
    """Treat history rows inside confirmed pet / held away-pet spans as empty with no HR/BR."""
    spans = _pet_spans(store, person, start, end)
    if not spans:
        return rows
    return [{**r, "occupied": 0, "hr": None, "br": None}
            if any(a <= r["ts"] <= b for a, b in spans) else r
            for r in rows]


def _wearable_sleep(store: Store, person: Person, start: float, end: float) -> tuple[dict | None, dict | None]:
    """The wearable's stage timeline and/or sleep period for this night window."""
    from . import compare, sleeps
    wear = compare.wearable_night(store, person, start - 2 * 3600, end + 2 * 3600)
    nights = [x for x in sleeps.all_for(store, person.id)
              if x.get("kind") == "night" and x.get("start") is not None and x.get("end") is not None
              and x["start"] < end and x["end"] > start]
    rec = max(nights, key=lambda x: x["end"] - x["start"]) if nights else None
    return wear, rec


def _wear_version(store: Store, person: Person, start: float, end: float) -> tuple:
    """Cheap fingerprint of wearable sleep/stages/HR for a night so late imports invalidate cached summaries."""
    wear, rec = _wearable_sleep(store, person, start, end)
    if wear is None and rec is None:
        return ()
    return (
        (wear["source"], wear["start"], wear["end"], len(wear["segments"])) if wear else None,
        (rec.get("id"), rec.get("start"), rec.get("end"), rec.get("asleep_min"),
         rec.get("hr_avg"), rec.get("hr_low"), rec.get("breath")) if rec else None,
    )


_CACHE: dict[tuple, dict] = {}


def _store_token(store) -> str:
    """A key that's unique per store for its whole life (id() can be reused once a store is freed: tests make many)."""
    t = getattr(store, "_cache_token", None)
    if t is None:
        import uuid
        t = store._cache_token = uuid.uuid4().hex
    return t
_CACHE_MAX = 600


def summarize(store: Store, person: Person, d: date, tz: ZoneInfo, now: float, series: bool = False,
              raw: bool = False) -> dict | None:
    """One night. The person's own corrections ("Fix this night", engine/compare.py) are laid over the bed's numbers
    unless raw=True."""
    out = _summarize_cached(store, person, d, tz, now, series)
    if out is not None and not raw:
        from .compare import apply_fix, get_fix
        apply_fix(out, get_fix(store, person.id, d.isoformat()))
    return out


def _finished_key(store: Store, person: Person, d: date, tz: ZoneInfo, start: float, end: float) -> tuple:
    """A finished night only changes if something is recorded inside it (an import, a late check-in) or its rhythm
    changes: a fingerprint of exactly that."""
    rh = pick_rhythm(person.rhythms, d)
    in_bed_min = getattr(person.settings, "in_bed_after_min", None)
    return (_store_token(store), person.id, person.zone, d.isoformat(), str(tz), rh.model_dump_json() if rh else None,
            json.dumps(store.get(f"feedback:{person.id}:{d.isoformat()}"), sort_keys=True),
            store.window_version(person.zone, person.id, start, end),
            json.dumps(household_pets(store), sort_keys=True), getattr(person.settings, "up_after_min", None),
            clock_style(person.settings), tuple(person.settings.work_days), in_bed_min,
            tuple(_pet_spans(store, person, start, end)), _wear_version(store, person, start, end))


def night_version(store: Store, person: Person, d: date, tz: ZoneInfo, now: float) -> tuple | None:
    """The fingerprint a finished night's summary is kept on, for whoever keeps something worked out from that summary
    (engine/health_export.py). None while the night's window is still open, or with no rhythm: nothing to keep yet."""
    win = night_bounds(store, person, d, tz, now)
    if not win:
        return None
    start, end = win
    end = _with_lie_in(store, person, start, end, now)
    return _finished_key(store, person, d, tz, start, end) if end < now else None


def _summarize_cached(store: Store, person: Person, d: date, tz: ZoneInfo, now: float, series: bool) -> dict | None:
    win = night_bounds(store, person, d, tz, now)
    if not win:
        return None
    start, end = win
    end = _with_lie_in(store, person, start, end, now)
    key = None
    if not series and end < now:
        key = _finished_key(store, person, d, tz, start, end)
        hit = _CACHE.get(key)
        if hit is not None:
            return copy.deepcopy(hit)
    out = _summarize(store, person, d, tz, now, series, start, end)
    if key is not None and out is not None and not out.get("in_progress"):
        if len(_CACHE) >= _CACHE_MAX:
            _CACHE.pop(next(iter(_CACHE)))
        _CACHE[key] = copy.deepcopy(out)
    return out


def _lying_in(events: list[dict]) -> bool:
    """Past the usual end but still in bed: a lie-in started and the night isn't done yet."""
    last = max((e["ts"] for e in events if e["kind"] == "lie_in_started"), default=None)
    return last is not None and not any(e["kind"] == "night_done" and e["ts"] >= last for e in events)


def _ended_early(events: list[dict]) -> bool:
    """The engine already ended this night (an alarm-led wake, getting up after the alarm, ending it by hand) before the
    schedule's end. 2026-11-23: the morning review went out at 8:53 but Sleep → Review kept showing the night before
    until the rhythm's 9:45 end, because the night still counted as in progress."""
    done = max((e["ts"] for e in events if e["kind"] == "night_done"), default=None)
    if done is None:
        return False
    started = max((e["ts"] for e in events if e["kind"] in ("rhythm_started", "rhythm_restarted")), default=None)
    return started is None or done > started


def _slept_away_summary(store: Store, person: Person, base: dict, events: list[dict], tz: ZoneInfo, end: float,
                        rh, pets: list[dict], wear: dict | None, rec: dict | None, series: bool) -> dict:
    """Side never started and no occupied bed rows remain, but a wearable recorded sleep (2026-12-08): return a
    wearable-only night marked slept_away=True, with bed_times=None and no bed claims."""
    from . import compare, stages
    w_start = float(wear["start"] if wear else rec["start"])
    w_end = float(wear["end"] if wear else rec["end"])
    if wear:
        w_asleep = float(wear["asleep_at"])
        w_woke = float(wear["woke_at"])
        tot = stages.totals(wear["segments"])
        settled_min = sum(tot.get(k) or 0 for k in ("light", "deep", "rem"))
        times_up = int(wear["wake_ups"])
        up_s = sum(g["end"] - g["start"] for g in wear["segments"]
                   if g["stage"] == "awake" and w_asleep < g["start"] and g["end"] < w_woke
                   and g["end"] - g["start"] >= compare.WAKE_UP_S)
        up_minutes = round(up_s / 60)
    else:
        lat = rec.get("latency_min") if rec else None
        w_asleep = w_start + float(lat) * 60 if lat is not None else w_start
        w_woke = w_end
        if rec and rec.get("asleep_min") is not None:
            settled_min = round(rec["asleep_min"])
        elif rec:
            settled_min = round(sum(rec.get(f"{k}_min") or 0 for k in ("light", "deep", "rem")))
        else:
            settled_min = 0
        times_up, up_minutes = 0, 0
    whr = [v for src in store.sample_sources(f"wear:{person.id}:hr:") for _, v in store.samples(src, w_start, w_end)]
    wbr = [v for src in store.sample_sources(f"wear:{person.id}:resp_rate:") for _, v in store.samples(src, w_start, w_end)]
    hr_avg = round(sum(whr) / len(whr)) if whr else (round(rec["hr_avg"]) if rec and rec.get("hr_avg") is not None else None)
    hr_low = round(min(whr)) if whr else (round(rec["hr_low"]) if rec and rec.get("hr_low") is not None else None)
    br_avg = round(sum(wbr) / len(wbr), 1) if wbr else (round(rec["breath"], 1) if rec and rec.get("breath") is not None else None)
    moments = _moments(events, tz, {ph.id: ph.name for ph in rh.phases} if rh else None, zone=person.zone, pets=pets,
                       until=end, clock=clock_style(person.settings))
    out = {
        **base, "has_data": True, "slept_away": True, "bed_times": None, "times_from": "watch",
        "in_bed_at": w_start, "out_at": w_end, "woke_at": w_woke,
        "in_bed_min": max(0, round((w_end - w_start) / 60)),
        "earlier_in_bed": None, "late_by_min": None,
        "settled_min": settled_min, "fell_asleep_est": w_asleep,
        "time_to_settle_min": max(0, round((w_asleep - w_start) / 60)),
        "active_min": None, "outage_min": None,
        "awake_moving_min": None, "awake_moving_share": None,
        "times_up": times_up, "up_minutes": up_minutes,
        "hr_avg": hr_avg, "hr_low": hr_low, "br_avg": br_avg,
        "tracking_c": None, "coolest_c": None, "warmest_c": None,
        "hot_flashes": 0, "cold_flashes": 0, "adjustments": 0,
        "moments": moments,
    }
    if series:
        out["series"] = []
    return out


def _summarize(store: Store, person: Person, d: date, tz: ZoneInfo, now: float, series: bool, start: float, end: float) -> dict | None:
    rows = mask_pet_rows(store, person, store.history(person.zone, start, end, person=person.id), start, end)
    # the person's own events, plus pets seen on their side (stored without a person)
    allev = store.events_between(start - 3 * 3600, end, person=person.id)
    events = [e for e in allev if e["ts"] >= start and (e.get("person") == person.id
              or (e["kind"] in PET_KINDS and e.get("zone") == person.zone)
              or (e["kind"] in ACTIVE_KINDS and person.zone in (e.get("zones") or [])))]
    events = without_taken_back(events)
    # awake and moving, not sleeping yet (engine/active.py): counted as time before sleep, not restless sleep
    act = [(max(a, start), b) for a, b in active_windows([e for e in allev if e["kind"] in ACTIVE_KINDS], person.zone, end)
           if b >= start]
    pets = household_pets(store)
    fb = store.get(f"feedback:{person.id}:{d.isoformat()}")
    rh = pick_rhythm(person.rhythms, d)
    usual = resolve(rh, d, tz) if rh else None
    full_end = usual.end if usual else 0
    usual_bed = usual.bedtime if usual else None
    base = {"date": d.isoformat(), "label": datetime(d.year, d.month, d.day).strftime("%a, %b ") + str(d.day),
            "in_progress": (now < full_end and not _ended_early(events)) or _lying_in(events), "feedback": fb,
            # the night before a work day or a day off, by this person's own work days (someone may work weekends)
            "before": "work" if (d.weekday() + 1) % 7 in person.settings.work_days else "off"}
    occ = [r for r in rows if r["occupied"] == 1]
    side_started = any(e["kind"] in START_KINDS and e.get("person") == person.id for e in events)
    # the bed was reporting this side as empty (not an outage: rows with a known occupancy for most of the window)
    known = [r for r in rows if r.get("occupied") is not None]
    bed_saw_empty = bool(rows) and len(known) >= 0.5 * len(rows)
    if not occ and not side_started and bed_saw_empty:
        wear, rec = _wearable_sleep(store, person, start, end)
        if wear or rec:
            return _slept_away_summary(store, person, base, events, tz, end, rh, pets, wear, rec, series)
    # nobody there and the bed not on since bedtime (off for the night, or set up the morning after): no night to look back at
    idle = not (base["in_progress"] or occ or side_started) and not any((r["on"] or r["target"] is not None) and r["ts"] >= (usual_bed or 0) for r in rows)
    if not rows:
        return {**base, "has_data": False, "slept_away": False,
                "moments": _moments(events, tz, zone=person.zone, pets=pets, until=end,
                                    clock=clock_style(person.settings))}
    # each row stands for the time until the next row, so sparse or dense sampling both add up right; before a hole (the
    # bed, the server or the phone was off) and at the end, for as long as the row before it did
    dur, step = {}, ROW_S
    for i, r in enumerate(rows):
        gap = rows[i + 1]["ts"] - r["ts"] if i + 1 < len(rows) else HOLE_S + 1
        step = max(0.0, gap) if gap <= HOLE_S else step
        dur[id(r)] = step
    # in bed = stretches of at least a few minutes (the person's "lying down before the night starts", default 3):
    # someone sitting on the edge for 30 s, or the dog hopping up, isn't getting into bed (2026-11-09: 30 s at
    # 11:21 PM made "in bed 11:21" for a night that began at 12:55)
    in_bed_min = getattr(person.settings, "in_bed_after_min", None)
    min_run = (3 if in_bed_min is None else in_bed_min) * 60
    runs, cur = [], []
    for r in occ:
        if cur and r["ts"] - cur[-1]["ts"] > 360:          # a gap of 6+ min ends a stretch (rows can be minutes apart)
            runs.append(cur)
            cur = []
        cur.append(r)
    if cur:
        runs.append(cur)
    real = [x for x in runs if x[-1]["ts"] - x[0]["ts"] >= min_run] or runs
    # a night given up early and started again (engine/night.py, event rhythm_restarted): the stretch(es) before it
    # aren't the night. In bed counts from the new start; the earlier time is kept only as a short note
    earlier = None
    restart = max((e for e in events if e["kind"] == "rhythm_restarted" and e.get("in_bed")), key=lambda e: e["ts"], default=None)
    if restart is not None:
        before = [x for x in real if x[-1]["ts"] < restart["in_bed"] - 120]
        if len(before) < len(real):
            ids = {id(x) for x in before}
            real = [x for x in real if id(x) not in ids]
        was, up = restart.get("was_in_bed"), restart.get("up_since")
        if was and up and up > was:                   # (often before this summary's window: from the event itself)
            earlier = {"at": was, "minutes": round((up - was) / 60)}
    # "up" only counts while the night was running: from the engine's start (event rhythm_started) to the schedule's end
    # (when the engine goes to "done"; it records no event for that). Before the start, lying down and getting up again
    # isn't getting up in the night: the in-bed stretches before it are kept as the short "earlier in bed" note.
    # With no start event (older data) every gap between first in and last out counts as before.
    started = max((e["ts"] for e in events if e["kind"] == "rhythm_started"), default=None)
    # the engine's own "night_done" (an alarm can end the night before the schedule's end) wins over the schedule
    done_at = min((e["ts"] for e in events if e["kind"] == "night_done" and started is not None and e["ts"] > started),
                  default=None)
    cut_end = done_at or full_end
    if started is not None and earlier is None:
        pre = [x for x in real if x[-1]["ts"] < started - 120]
        if pre and len(pre) < len(real):
            earlier = {"at": pre[0][0]["ts"], "minutes": round(sum(x[-1]["ts"] - x[0]["ts"] for x in pre) / 60)}
    occ = [r for x in real for r in x]
    in_bed_s = sum(dur[id(r)] for r in occ)
    first_in = occ[0]["ts"] if occ else None
    last_out = occ[-1]["ts"] if occ else None
    # out-of-bed gaps of 3+ minutes (or the person's own "counts as getting up after") between first in and last out;
    # ignore brief occupied blips (< min_run) so a sensor flicker mid-trip doesn't split one trip or drop it
    occ_runs, ocur = [], []
    for r in rows:
        if r["occupied"] == 1:
            if ocur and r["ts"] - ocur[-1]["ts"] > 360:
                occ_runs.append(ocur)
                ocur = []
            ocur.append(r)
        elif r["occupied"] == 0 and ocur:
            occ_runs.append(ocur)
            ocur = []
    if ocur:
        occ_runs.append(ocur)
    long_occ = {id(r) for grp in occ_runs if grp[-1]["ts"] - grp[0]["ts"] >= min_run for r in grp}
    if not long_occ:
        long_occ = {id(r) for grp in occ_runs for r in grp}
    up_s = (getattr(person.settings, "up_after_min", None) or 3) * 60
    gaps, run_start, last_empty = [], None, None
    for r in rows:
        if first_in is None or r["ts"] < first_in or r["ts"] > (last_out or 0):
            continue
        if r["occupied"] == 0:
            run_start = run_start or r["ts"]
            last_empty = r["ts"]
        elif r["occupied"] is None or id(r) not in long_occ:
            continue                                  # not known or brief occupied blip: neither starts nor closes a gap
        else:
            # no rows for a while (the bed or the server was off): the time out of bed is only what was seen
            to = r["ts"] if last_empty is None or r["ts"] - last_empty <= 120 else last_empty + ROW_S
            # (a hold during which the person's own radar still saw them was a misread, not getting up: up_misread)
            if run_start and to - run_start >= up_s and not any(a <= to and run_start <= b for a, b in act)                     and not any(m["kind"] == "up_misread" and run_start - 120 <= m.get("since", 0) <= to for m in events):
                # (a trip that began after the night started and before it ended counts whole, even if it ran past either end)
                if started is None or (started <= run_start and (not cut_end or run_start < cut_end)):
                    gaps.append({"from": run_start, "to": to, "minutes": round((to - run_start) / 60)})
            run_start = last_empty = None
    occ_calm = [r for r in occ if not inside(r["ts"], act)]
    hrs = [r["hr"] for r in occ_calm if r["hr"]]
    brs = [r["br"] for r in occ_calm if r["br"]]
    med = median(hrs) if hrs else None
    settled = [r for r in occ_calm if r["status"] == 0 and r["hr"] and med and r["hr"] <= med + 2]
    # fell asleep (est.): first 10-minute window after getting in with ≥ 85% settled rows (after any active
    # stretch: that was before sleep). Lying still and awake looks the same to the bed, so what they did themselves
    # counts too: no such window near a moment they changed the bed, switched the light off or put the phone on its
    # charger (reported: 1 minute to drift off on a night with the side turned off and on and 36 taps warmer twenty
    # minutes after getting in; 0 minutes on one with the phone going on the charger nineteen minutes after)
    hand = awake_moments(events, person.id)
    fell = None
    if occ_calm and med:
        good = [1 if (x["status"] == 0 and x["hr"] and x["hr"] <= med + 2) else 0 for x in occ_calm]
        j, acc = 0, 0
        for i, r in enumerate(occ_calm):            # sliding 10-minute window
            while j < len(occ_calm) and occ_calm[j]["ts"] < r["ts"] + 600:
                acc += good[j]
                j += 1
            n = j - i
            span = occ_calm[j - 1]["ts"] - r["ts"] if j > i else 0
            if (n >= 3 and span >= 480 and acc / n >= 0.85 and not any(a <= r["ts"] + 600 and r["ts"] <= b for a, b in act)
                    and not any(r["ts"] - AWAKE_AFTER_S <= t <= r["ts"] + AWAKE_BEFORE_S for t in hand)):
                fell = r["ts"]
                break
            acc -= good[i]
    # asleep (about): the settled time from then on. The still minutes before it were spent awake
    settled_s = sum(dur[id(r)] for r in settled if fell is None or r["ts"] >= fell)
    # settling is counted from the end of an active stretch that came before falling asleep
    settle_from = first_in
    for a, b in act:
        if first_in is not None and fell is not None and b <= fell and b > (settle_from or 0):
            settle_from = b
    act_min = round(sum(max(0.0, min(b, end) - a) for a, b in act) / 60)
    # no rows at all for a while between getting in and getting up: the bed or the server was off (a power cut, a hub
    # or server outage). Rows come every 15 s while the bed reports; a hole longer than 10 min is counted whole.
    # Autopilot leaves a night with an hour or more of it out of its learning.
    outage_s = 0.0
    if first_in is not None:
        inside_rows = [r["ts"] for r in rows if first_in <= r["ts"] <= (last_out or first_in)]
        outage_s = sum(b - a for a, b in zip(inside_rows, inside_rows[1:]) if b - a > HOLE_S)
    # awake and moving while in bed, in 10-minute steps, by the same signs as engine/active.py (moving in 35%+ of the
    # readings with a heart rate of 90+). Unlike the active period this has no 2-hour limit: a fever night counts whole.
    # (Older history is thinned to a few rows per step, so two readings are enough to judge a step.)
    from .active import MOVING as _MV, START_HR, START_MOVE
    bins: dict[int, list[dict]] = {}
    for r in occ:
        bins.setdefault(int(r["ts"] // 600), []).append(r)
    awake_bins = 0
    for b_ in bins.values():
        st = [x["status"] for x in b_ if x["status"] is not None]
        hh = [x["hr"] for x in b_ if x["hr"]]
        if len(st) >= 2 and len(hh) >= 2 and sum(1 for s_ in st if s_ in _MV) / len(st) >= START_MOVE and median(hh) >= START_HR:
            awake_bins += 1
    on = [r for r in rows if r["on"] and r["measured"] is not None and r["target"] is not None]
    track = median(abs(r["measured"] - r["target"]) for r in on) if on else None   # median: flashes deliberately jump the target
    lows = [r["measured"] for r in occ if r["measured"] is not None]
    moments = _moments(events, tz, {ph.id: ph.name for ph in rh.phases} if rh else None, zone=person.zone, pets=pets, until=end,
                      clock=clock_style(person.settings))
    for g in gaps:
        moments.append({"kind": "out_of_bed", "ts": g["from"], "minutes": g["minutes"]})
    for a, b in act:
        moments.append({"kind": "active", "ts": a, "end": b, "minutes": max(1, round((b - a) / 60)), "text": ACTIVE_TEXT})
    moments.sort(key=lambda m: (m["ts"], 1 if m["kind"] == "sleep" else 0))
    out = {
        **base, "has_data": True, "idle": idle, "slept_away": False,
        "in_bed_at": first_in, "out_at": last_out, "in_bed_min": round(in_bed_s / 60),
        "earlier_in_bed": earlier,                # {"at", "minutes"}: in bed earlier, before the night started again
        # got in 2 h or more after the usual bedtime: an unusual night (Autopilot doesn't learn your normal from it)
        "late_by_min": (round((first_in - usual_bed) / 60) if first_in and usual_bed and first_in - usual_bed >= LATE_S else None),
        "settled_min": round(settled_s / 60), "fell_asleep_est": fell,
        "time_to_settle_min": round((fell - settle_from) / 60) if fell and settle_from else None,
        "active_min": act_min or None,
        "outage_min": round(outage_s / 60) or None,           # the bed or server off while in bed (no readings)
        "awake_moving_min": awake_bins * 10 or None,          # awake and moving in bed (fast heart), whole night
        "awake_moving_share": round(awake_bins / len(bins), 2) if bins else None,
        "times_up": len(gaps), "up_minutes": sum(g["minutes"] for g in gaps),
        "hr_avg": round(sum(hrs) / len(hrs)) if hrs else None, "hr_low": min(hrs) if hrs else None,
        "br_avg": round(sum(brs) / len(brs), 1) if brs else None,
        "tracking_c": round(track, 2) if track is not None else None,
        "coolest_c": round(min(lows), 1) if lows else None, "warmest_c": round(max(lows), 1) if lows else None,
        "hot_flashes": sum(1 for m in moments if m["kind"] == "hot_flash"),
        "cold_flashes": sum(1 for m in moments if m["kind"] == "cold_flash"),
        "adjustments": sum(m["count"] for m in moments if m["kind"] == "adjust" and m.get("source") != "autopilot"),   # their own
        "moments": moments,
    }
    if series:
        buckets: dict[int, list[dict]] = {}
        for r in rows:
            buckets.setdefault(int((r["ts"] - start) // 300), []).append(r)
        pts = []
        for k in sorted(buckets):
            b = buckets[k]
            avg = lambda key: (lambda v: round(sum(v) / len(v), 2) if v else None)([x[key] for x in b if x[key] is not None])  # noqa: E731
            pts.append({"ts": start + k * 300 + 150, "target": avg("target"), "measured": avg("measured"),
                        "hr": avg("hr"), "occupied": round(sum(1 for x in b if x["occupied"] == 1) / len(b), 2)})
        out["series"] = pts
    return out


def recent(store: Store, person: Person, tz: ZoneInfo, now: float, count: int = 7, hide_away: bool = True) -> list[dict]:
    """The last `count` nights. A night that mostly fell while the person was marked away isn't theirs (a pet, a guest
    lay there): it comes back as a plain "away" marker with no numbers, the same as the Sleep screen shows, so
    insights, the tuning guide and the assistant never learn from it (2026-11-15: a dog's nights on an away partner's
    side turned into "settling takes 158 minutes" and "you get into bed 162 min late"). Autopilot passes
    hide_away=False: it leaves those nights out itself and lists them as "you were away"."""
    today = datetime.fromtimestamp(now, tz)
    d0 = (today - timedelta(days=1)).date() if today.hour < 12 else today.date()
    out = []
    if hide_away:
        from .away import hide_away_night
    for i in range(count):
        s = summarize(store, person, d0 - timedelta(days=i), tz, now)
        if s and hide_away:
            s = hide_away_night(store, person.id, s, now, tz)
        if s and (s.get("has_data") or s.get("away") or i == 0):     # an away marker stays (the Sleep week shows it)
            out.append(s)
    return out
