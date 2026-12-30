"""A person's finished nights in the shape a phone writes into its health store (Health Connect on Android; Apple
Health reads the same two answers).

Nothing here writes anywhere, and nothing here asks the bed maker's cloud for anything: it only reads what the server
already has. The phone decides what to write from two answers:

- `listing()`: which sources this person can choose for each kind of data, and for each recent night a short
  fingerprint ("rev") per kind and source that has data for it. Cheap enough to ask every few hours.
- `night()`: the data of one finished night, with the same revs.

Kinds and sources:
- `sleep`: one sleep per night. From any stage source that has a timeline (the bed maker's own staging, a ring's or
  watch's cloud account, sensors and scripts that post stages), or from the bed's own estimate, or `bed`: when they
  slept as the Sleep tab shows it, without stages. Never from `health-connect` or `apple-health`: those came out of a
  phone's health store, and what was read from there is not written back into one.
- `hr` and `resp_rate`: the bed's own readings (`bed`) while the person was in bed, one value a minute.

A rev is the first 12 hex characters of the sha256 of that entry's canonical JSON (without `rev` and `label`). Every
number in an entry is a whole second, a whole beat or a breathing rate with one decimal, so the same data always gives
the same rev, and any change to the data gives another.

Each night has a span, and the spans of different nights never overlap: everything exported for a night lies inside
its span. A phone can therefore replace a night by clearing its own records inside the span first.
"""

from __future__ import annotations

import copy
import hashlib
import json
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

from ..models import Person
from ..store import Store
from . import petq
from .stages import STAGES

KINDS = ("sleep", "hr", "resp_rate")
FROM_A_HEALTH_STORE = ("health-connect", "apple-health")   # read from a phone's health store: never written back to one
MAKER = "orion"                       # the stage source id of the bed maker's own staging (bed_sleep.py)
BED = "bed"
ESTIMATE = "estimate"
MIN_BED_SLEEP_S = 20 * 60             # the bed's times without stages: a shorter stretch is not written as a sleep
SOURCES_BACK_S = 60 * 86400           # a stage source seen in this time can be chosen
MAX_DAYS = 30
# The limits the code base already uses for the bed's heart rate (petq). Its breathing limit reaches up to a dog's
# 60 a minute; what is written into a person's health record stops at 40.
HR_LIMITS = petq.HR_BOUNDS
BR_LIMITS = (petq.BR_BOUNDS[0], 40.0)
UNITS = {"hr": "bpm", "resp_rate": "breaths/min"}


@dataclass(frozen=True)
class Bed:
    """What the connected bed can give, and what to call it."""
    hr: bool = False
    br: bool = False
    maker_stages: bool = False        # its maker scores each night itself (stage source `orion`)
    maker: str | None = None          # "Orion"
    simulated: bool = False


def bed_of(driver) -> Bed:
    from ..drivers.base import Cap
    caps = getattr(driver, "capabilities", ()) or ()
    profile = (getattr(driver, "profile", None) or {}).get("name")
    return Bed(hr=Cap.BIO_HR in caps, br=Cap.BIO_BR in caps, maker_stages=getattr(driver, "fetch_stages", None) is not None,
               maker="Orion" if profile == "orion" else None, simulated=getattr(driver, "id", "") == "sim")


# ---------- names people read ----------
def _name(label: str | None, src: str) -> str:
    """"Oura · cloud" → "Oura": the first part of a stage source's label, as the Sleep tab shows it."""
    return ((label or src).split(" · ")[0].strip() or src)[:40]


def stage_label(src: str, label: str | None) -> str:
    return f"{_name(label, src)}'s sleep stages"


def bed_label(kind: str, bed: Bed) -> str:
    if kind == "sleep":
        return "Your bed: when you slept, without stages"
    name = f"Your {bed.maker} bed's sensors" if bed.maker else "Your bed's sensors"
    return name + (" (simulated)" if bed.simulated else "")


ESTIMATE_LABEL = "Ember & Tide's estimate from your bed's sensors"


def sources(store: Store, person: Person, bed: Bed, now: float) -> dict[str, list[dict]]:
    """Per kind, the sources this person can choose at all, before any night has data."""
    stage: dict[str, str] = {}
    if bed.maker_stages:
        from ..bed_sleep import LABEL
        stage[MAKER] = LABEL
    for src, label in store.stage_sources(person.id, now - SOURCES_BACK_S).items():
        if src not in FROM_A_HEALTH_STORE and src != ESTIMATE and src != BED:
            stage.setdefault(src, label)
    sleep = [{"id": src, "label": stage_label(src, label)} for src, label in stage.items()]
    if getattr(person.settings, "bed_stage_estimate", True) and bed.hr:
        sleep.append({"id": ESTIMATE, "label": ESTIMATE_LABEL})
    sleep.append({"id": BED, "label": bed_label("sleep", bed)})
    return {"sleep": sleep,
            "hr": [{"id": BED, "label": bed_label("hr", bed)}] if bed.hr else [],
            "resp_rate": [{"id": BED, "label": bed_label("resp_rate", bed)}] if bed.br else []}


# ---------- revs ----------
def rev_of(entry: dict) -> str:
    body = {k: v for k, v in entry.items() if k not in ("rev", "label")}
    return hashlib.sha256(json.dumps(body, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()).hexdigest()[:12]


def _entry(label: str, body: dict) -> dict:
    return {"label": label, "rev": rev_of(body), **body}


# ---------- one night ----------
def night_span(person: Person, d: date, tz: ZoneInfo, now: float) -> tuple[int, int] | None:
    """The stretch of time that belongs to night `d` and to no other night: from where its own window opens to where
    the next night's opens (a day later when the next day has no rhythm, or an odd one)."""
    from .summary import night_window
    far = now + 400 * 86400                    # windows are cut at "now"; the span is about the calendar, not the clock
    win = night_window(person, d, tz, far)
    if not win:
        return None
    lo = int(win[0])
    nxt = night_window(person, d + timedelta(days=1), tz, far)
    hi = int(nxt[0]) if nxt and nxt[0] > lo else lo + 86400
    return lo, hi


def clean_segments(segs: list[dict], lo: int, hi: int) -> list[dict]:
    """Stage segments in whole seconds, in order, inside [lo, hi], never overlapping (a later one starts where the one
    before ended), none of zero length."""
    out: list[dict] = []
    for g in sorted(segs, key=lambda g: (g["start"], g["end"])):
        if g.get("stage") not in STAGES:
            continue
        a, b = max(lo, int(round(g["start"]))), min(hi, int(round(g["end"])))
        if out:
            a = max(a, out[-1]["end"])
        if b > a:
            out.append({"start": a, "end": b, "stage": g["stage"]})
    return out


def minute_means(rows: list[dict], key: str, lo: float, hi: float, limits: tuple[float, float],
                 skip: list[tuple[float, float]] = (), digits: int = 0) -> list[list]:
    """One mean a minute of the bed's readings while the person was in bed (`rows`: the night's rows with pet stretches
    already cleared), between lo and hi, readings outside `limits` left out. [[minute start, value], ...]."""
    buckets: dict[int, list[float]] = {}
    for r in rows:
        v = r.get(key)
        if r.get("occupied") != 1 or v is None or not (lo <= r["ts"] <= hi) or not (limits[0] <= v <= limits[1]):
            continue
        if any(a <= r["ts"] <= b for a, b in skip):
            continue
        buckets.setdefault(int(r["ts"] // 60), []).append(float(v))
    out = []
    for k in sorted(buckets):
        m = sum(buckets[k]) / len(buckets[k])
        out.append([k * 60, int(round(m)) if digits == 0 else round(m, digits)])
    return out


def _clip(a, b, lo: int, hi: int) -> tuple[int, int] | None:
    if a is None or b is None:
        return None
    a, b = max(lo, int(round(a))), min(hi, int(round(b)))
    return (a, b) if b > a else None


_KEPT: dict[tuple, dict] = {}
_KEPT_MAX = 400


def _version(store: Store, person: Person, d: date, tz: ZoneInfo, now: float, bed: Bed) -> tuple | None:
    """Everything a finished night's export depends on, cheaply: what its summary depends on (summary.night_version),
    plus what is laid over it here: the stage timelines around it, the person's corrections, their usual in-bed
    offset, when they were away, which source they trust, the estimate switch, the next night's rhythm (where this
    night's span ends) and what the bed can give. None while the night's window is still open: nothing is kept then."""
    from . import away, compare
    from .rhythm import pick_rhythm
    from .summary import night_version, night_window
    base = night_version(store, person, d, tz, now)
    if base is None:
        return None
    start, end = night_window(person, d, tz, now)
    nxt = pick_rhythm(person.rhythms, d + timedelta(days=1))
    stages = store.get_stages(person.id, start - 2 * 3600, end + 2 * 3600)
    off = compare.offset(store, person.id)
    st = person.settings
    return (base, bed, nxt.model_dump_json() if nxt else None,
            hashlib.sha256(json.dumps(stages, sort_keys=True).encode()).hexdigest(),
            json.dumps(compare.get_fix(store, person.id, d.isoformat()), sort_keys=True),
            off.get("in"), off.get("out"), tuple(away.away_periods(store, person.id, 0.0)),
            getattr(st.autopilot, "trust_more", "wearable"), getattr(st, "bed_stage_estimate", True))


def night(store: Store, person: Person, d: date, tz: ZoneInfo, now: float, bed: Bed) -> dict | None:
    """One night's data per kind and source. None: no rhythm for that date. A night still going on, an away night and
    a night with nothing come back with empty maps. A finished night is worked out once and kept until something it
    depends on changes (_version)."""
    key = _version(store, person, d, tz, now, bed)
    hit = _KEPT.get(key) if key is not None else None
    if hit is not None:
        return copy.deepcopy(hit)
    out = _night(store, person, d, tz, now, bed)
    if key is not None and out is not None and out["over"]:
        if len(_KEPT) >= _KEPT_MAX:
            _KEPT.pop(next(iter(_KEPT)), None)
        _KEPT[key] = copy.deepcopy(out)
    return out


def _night(store: Store, person: Person, d: date, tz: ZoneInfo, now: float, bed: Bed) -> dict | None:
    from . import compare
    from .away import hide_away_night
    from .stages import collect, totals
    from .summary import night_window, summarize
    span = night_span(person, d, tz, now)
    s = summarize(store, person, d, tz, now) if span else None
    if s is None:
        return None
    lo, hi = span
    mid = datetime.fromtimestamp((lo + hi) / 2, tz)
    out = {"date": d.isoformat(), "over": not s.get("in_progress"), "tz": str(tz),
           "utc_offset_s": int(mid.utcoffset().total_seconds()), "span": {"start": lo, "end": hi},
           "sleep": {}, "hr": {}, "resp_rate": {}}
    if not out["over"]:
        return out
    if hide_away_night(store, person.id, s, now, tz) is not s:
        return out                                 # away for most of it: whatever lay there was not this person
    shown, ctx, found = compare.lean_parts(store, person, {"date": d.isoformat(), **s}, tz, now)
    if ctx is None:                                # no bed data that night: a ring's cloud account may still have it
        win = night_window(person, d, tz, now)
        found = collect(store, person, *win) if win else []
    away_from_bed = bool(shown.get("slept_away"))
    in_bed = None if away_from_bed else _clip(shown.get("in_bed_at"), shown.get("out_at"), lo, hi)
    in_bed_json = {"start": in_bed[0], "end": in_bed[1]} if in_bed else None

    estimate_on = getattr(person.settings, "bed_stage_estimate", True)
    for x in found:
        src = x["id"]
        if x["kind"] == "summary" or src in FROM_A_HEALTH_STORE or src == BED or (src == ESTIMATE and x["kind"] != "estimate"):
            continue
        if x["kind"] == "estimate" and not (estimate_on and bed.hr):
            continue
        if x["kind"] == "orion" and not compare.maker_sleep((ctx or {}).get("bed") or {}, {**x, "totals": totals(x["segments"])}):
            continue                               # a few minutes so far: the maker is still scoring this night
        segs = clean_segments(x["segments"], lo, hi)
        if not any(g["stage"] != "awake" for g in segs):
            continue
        label = ESTIMATE_LABEL if x["kind"] == "estimate" else stage_label(src, x.get("label"))
        out["sleep"][src] = _entry(label, {"start": segs[0]["start"], "end": segs[-1]["end"], "in_bed": in_bed_json,
                                            "segments": segs})

    if ctx is not None and not away_from_bed and not shown.get("idle") and in_bed:
        asleep = shown.get("fell_asleep_est") if shown.get("fell_asleep_est") is not None else shown.get("in_bed_at")
        woke = shown.get("woke_at") if shown.get("woke_at") is not None else shown.get("out_at")
        slept = _clip(asleep, woke, lo, hi)
        if slept and slept[1] - slept[0] >= MIN_BED_SLEEP_S:
            out["sleep"][BED] = _entry(bed_label("sleep", bed), {"start": slept[0], "end": slept[1], "in_bed": in_bed_json,
                                                                 "segments": []})
        # the bed's readings: only while the bed itself had them in bed, and inside the in-bed time Sleep shows
        raw = ctx["bed"]
        seen = _clip(raw.get("in_bed_at"), raw.get("out_at"), in_bed[0], in_bed[1]) if not raw.get("slept_away") else None
        pets = [(float(x["start"]), float(x["end"])) for x in ((ctx.get("fix") or {}).get("stretches") or [])
                if x.get("who") == "pet"]
        if seen:
            for kind, on, key, limits, digits in (("hr", bed.hr, "hr", HR_LIMITS, 0), ("resp_rate", bed.br, "br", BR_LIMITS, 1)):
                pts = minute_means(ctx["rows"], key, seen[0], seen[1], limits, pets, digits) if on else []
                if pts:
                    out[kind][BED] = _entry(bed_label(kind, bed), {"unit": UNITS[kind], "points": pts})
    return out


def listing(store: Store, person: Person, tz: ZoneInfo, now: float, days: int, bed: Bed) -> dict:
    """What could be written: the sources to choose from, and the last `days` nights with a rev wherever a source has
    data. Newest night first. Dates without a rhythm are left out."""
    from .rhythm import night_date
    d0 = night_date(datetime.fromtimestamp(now, tz))
    nights = []
    for i in range(max(1, min(MAX_DAYS, days))):
        n = night(store, person, d0 - timedelta(days=i), tz, now, bed)
        if n is None:
            continue
        nights.append({"date": n["date"], "over": n["over"],
                       "revs": {k: {src: e["rev"] for src, e in n[k].items()} for k in KINDS if n[k]}})
    return {"kinds": sources(store, person, bed, now), "nights": nights}
