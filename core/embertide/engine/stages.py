"""Sleep stages from every available source, one timeline per source.

- "estimate": computed here from the bed's own heart rate and movement, in 5-minute blocks. An estimate, labeled as
  such. The heart rate falls through the night, so each block is judged against the hours around it, not against the
  whole night (against the night's low, "deep" landed on the early morning, when the heart rate is lowest anyway):
  deep = still, a steady heart rate clearly under that level (it comes early in the night, so later it takes a
  clearer drop); REM = still, a restless heart rate over that level, after the first hour (it comes late, so early it
  takes a clearer rise); awake = moving, or a heart rate well over it; light = the rest. A lone block between two
  blocks of one other stage is taken as noise, and deep or REM that lasted a single block reads as light: stages
  come in stretches.
  Lying still and awake reads as light sleep to the bed alone, so two things it cannot see are passed in: the time
  before the night's "fell asleep" (engine/summary.py) is awake, and so is a block in which they changed the bed
  themselves (summary.awake_moments).
- imported sources (watch via Health Connect, Oura, Orion cloud, anything that POSTs segments) are stored as-is.
"""

from __future__ import annotations

from statistics import median, pstdev

STAGES = ("awake", "rem", "light", "deep")
CODE = {s: i for i, s in enumerate(STAGES)}


EPOCH_S = 300
BASE_SPAN = 12           # blocks each way for the heart rate's own level around a block (about two hours in all)
MOVING = (4, 6, 7)       # the strip's "moving" readings


def _pct(xs, q: float) -> float:
    s = sorted(xs)
    return s[min(len(s) - 1, max(0, int(q * len(s))))] if s else 0.0


def estimate(rows: list[dict], awake_at: list[float] | tuple = (), asleep_from: float | None = None) -> list[dict]:
    occ = [r for r in rows if r.get("occupied") == 1 and r.get("hr")]
    if len(occ) < 6:
        return []
    start = occ[0]["ts"]
    epochs = {}
    for r in occ:
        epochs.setdefault(int((r["ts"] - start) // EPOCH_S), []).append(r)
    ks = sorted(epochs)
    hr = {k: sum(x["hr"] for x in epochs[k]) / len(epochs[k]) for k in ks}
    jit = {k: (pstdev([x["hr"] for x in epochs[k]]) if len(epochs[k]) > 1 else 0.0) for k in ks}
    mov = {k: sum(1 for x in epochs[k] if x.get("status") in MOVING) / len(epochs[k]) for k in ks}
    # the heart rate falls through the night, so "low" and "high" are judged against the hours around, not the night
    base = {k: median(hr[j] for j in ks if abs(j - k) <= BASE_SPAN) for k in ks}
    steady, restless = _pct(jit.values(), 0.4), _pct(jit.values(), 0.6)
    first = next((k for k in ks if asleep_from is None or start + k * EPOCH_S + 150 > asleep_from), ks[0])
    span = max(1, ks[-1] - first)
    st = {}
    forced = set()
    for k in ks:
        a = start + k * EPOCH_S
        dev = hr[k] - base[k]
        part = (k - first) / span                      # 0 at falling asleep .. 1 at the end
        if (asleep_from is not None and a + 150 <= asleep_from) or any(a <= t < a + EPOCH_S for t in awake_at):
            st[k] = "awake"
            forced.add(k)
        elif mov[k] >= 0.25 or (mov[k] >= 0.10 and dev >= 2.0) or dev >= 7.0:
            st[k] = "awake"
        elif mov[k] == 0 and jit[k] <= steady and dev <= -(1.0 + 1.5 * part):
            st[k] = "deep"                              # deep sleep comes early: later it takes a clearer drop
        elif k - first >= 12 and mov[k] < 0.10 and jit[k] >= restless and dev >= 2.0 - part:
            st[k] = "rem"                               # REM comes late: early it takes a clearer rise
        else:
            st[k] = "light"
    # a lone 5-minute block between two blocks of one other stage is noise, not a stage of its own
    for i in range(1, len(ks) - 1):
        p, k, n = ks[i - 1], ks[i], ks[i + 1]
        if k in forced or n - p != 2:
            continue
        if st[p] == st[n] != st[k] and not (st[k] == "awake" and mov[k] >= 0.10):
            st[k] = st[p]
    segs = []
    for k in ks:
        a = start + k * EPOCH_S
        if segs and segs[-1]["stage"] == st[k] and abs(segs[-1]["end"] - a) < 1:
            segs[-1]["end"] = a + EPOCH_S
        else:
            segs.append({"start": a, "end": a + EPOCH_S, "stage": st[k]})
    # deep and REM come in stretches: one that lasted a single block reads as light
    for i, g in enumerate(segs):
        if g["stage"] in ("deep", "rem") and g["end"] - g["start"] < 2 * EPOCH_S:
            g["stage"] = "light"
    out = []
    for g in segs:
        if out and out[-1]["stage"] == g["stage"] and abs(out[-1]["end"] - g["start"]) < 1:
            out[-1]["end"] = g["end"]
        else:
            out.append(dict(g))
    return out


def shown(sources: list[dict], person) -> list[dict]:
    """What Sleep offers for a night, from collect(): the bed's own estimate is a rough guide, so it steps aside when
    a watch, a ring or the bed's maker has a stage timeline for that night (unless the person trusts the bed more),
    and it is left out altogether when they turned it off (settings.bed_stage_estimate)."""
    st = person.settings
    better = any(x["kind"] in ("wearable", "orion") and x.get("segments") for x in sources)
    trust_bed = getattr(st.autopilot, "trust_more", "wearable") == "bed"
    if not getattr(st, "bed_stage_estimate", True) or (better and not trust_bed):
        return [x for x in sources if x["kind"] != "estimate"]
    return sources


def totals(segs: list[dict]) -> dict[str, int]:
    sec = {s: 0.0 for s in STAGES}
    for g in segs:
        sec[g["stage"]] = sec.get(g["stage"], 0.0) + (g["end"] - g["start"])
    return {k: round(v / 60) for k, v in sec.items()}


def agreement(a: list[dict], b: list[dict]) -> float | None:
    """Share of minutes where two stage timelines say the same thing (only where both have data)."""
    if not a or not b:
        return None
    t0, t1 = max(a[0]["start"], b[0]["start"]), min(a[-1]["end"], b[-1]["end"])
    same = total = 0
    t = t0
    ia = ib = 0
    while t < t1:
        while ia < len(a) and a[ia]["end"] <= t:
            ia += 1
        while ib < len(b) and b[ib]["end"] <= t:
            ib += 1
        if ia < len(a) and ib < len(b) and a[ia]["start"] <= t and b[ib]["start"] <= t:
            total += 1
            same += a[ia]["stage"] == b[ib]["stage"]
        t += 60
    return round(same / total, 3) if total else None


def normalize_stage(v) -> str | None:
    """Map whatever a device calls a stage onto awake / rem / light / deep."""
    if v is None:
        return None
    s = str(v).strip().lower()
    for key, st in (("deep", "deep"), ("rem", "rem"), ("light", "light"), ("core", "light"), ("awake", "awake"), ("wake", "awake"), ("out", "awake")):
        if key in s:
            return st
    try:   # Health Connect: 1 awake, 2 sleeping, 3 out of bed, 4 light, 5 deep, 6 REM, 7 awake in bed
        return {1: "awake", 2: "light", 3: "awake", 4: "light", 5: "deep", 6: "rem", 7: "awake"}.get(int(float(s)))
    except ValueError:
        return None


def parse_orion_hypnogram(hyp) -> list[dict]:
    """Best-effort parser for Orion's sleep_summary.hypnogram. The exact shape isn't documented publicly,
    so several plausible layouts are accepted. Unverified against a real account."""
    out: list[dict] = []
    if isinstance(hyp, dict):
        hyp = hyp.get("values") or hyp.get("data") or hyp.get("stages") or []
    if not isinstance(hyp, list):
        return out
    for i, it in enumerate(hyp):
        start = end = stage = None
        if isinstance(it, dict):
            start = it.get("start") or it.get("start_time") or it.get("timestamp") or it.get("ts")
            end = it.get("end") or it.get("end_time")
            stage = normalize_stage(it.get("stage") or it.get("value") or it.get("type"))
        elif isinstance(it, (list, tuple)) and len(it) >= 2:
            start, stage = it[0], normalize_stage(it[1])
        if isinstance(start, str):
            from datetime import datetime
            try:
                start = datetime.fromisoformat(start.replace("Z", "+00:00")).timestamp()
            except ValueError:
                start = None
        if isinstance(end, str):
            from datetime import datetime
            try:
                end = datetime.fromisoformat(end.replace("Z", "+00:00")).timestamp()
            except ValueError:
                end = None
        if start is None or stage is None:
            continue
        start = float(start) / (1000 if float(start) > 1e11 else 1)
        if end is not None:
            end = float(end) / (1000 if float(end) > 1e11 else 1)
        out.append({"start": start, "end": end, "stage": stage})
    for i, g in enumerate(out):
        if g["end"] is None:
            g["end"] = out[i + 1]["start"] if i + 1 < len(out) else g["start"] + 300
    return [g for g in out if g["end"] > g["start"]]


def collect(store, person, start: float, end: float, asleep_from: float | None = None) -> list[dict]:
    """All imported timelines and provider summaries for a night, then the bed estimate. `asleep_from`: when that night's sleep
    began (summarize(...)["fell_asleep_est"]: the bed's estimate, or the person's own correction)."""
    from .summary import awake_moments, mask_pet_rows
    rows = mask_pet_rows(store, person, store.history(person.zone, start, end, person=person.id), start, end)
    out = []
    for src, d in store.get_stages(person.id, start, end).items():
        kind = "orion" if src == "orion" else "wearable"
        out.append({"id": src, "label": d["label"] or src, "kind": kind, "segments": d["segments"], "totals": totals(d["segments"])})
    # Summary-only sources publish stage durations without stage timestamps; show totals without inventing a timeline.
    from .sleeps import stage_summaries_for
    out.extend(stage_summaries_for(store, person.id, start, end))
    est = estimate(rows, awake_moments(store.events_between(start, end, person=person.id), person.id), asleep_from)
    if est:
        out.append({"id": "estimate", "label": "Ember & Tide estimate · bed heart rate + movement", "kind": "estimate", "segments": est, "totals": totals(est)})
    rank = {"wearable": 0, "orion": 1, "estimate": 2, "summary": 3}
    out.sort(key=lambda x: rank[x["kind"]])
    first = next((x for x in out if x["kind"] != "summary" and x.get("segments")), None)
    ref = first["segments"] if first else []
    for x in out:
        if x is first:
            continue
        x["agree_with_first"] = None if x["kind"] == "summary" else agreement(ref, x["segments"])
    return out
