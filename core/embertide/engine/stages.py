"""Sleep stages from every available source, one timeline per source.

- "estimate": computed here from the bed's own heart rate, breathing and movement (5-minute epochs). An estimate,
  labeled as such: deep = still and heart rate near the night's low, awake = moving or heart rate well above
  the night's median, REM = still but heart rate restless and above baseline (after the first hour), light = the rest.
  Lying still and awake reads as light sleep to the bed alone, so two things it cannot see are passed in: the time
  before the night's "fell asleep" (engine/summary.py) is awake, and so is a block in which they changed the bed
  themselves (summary.awake_moments).
- imported sources (watch via Health Connect, Oura, Orion cloud, anything that POSTs segments) are stored as-is.
"""

from __future__ import annotations

from statistics import median, pstdev

STAGES = ("awake", "rem", "light", "deep")
CODE = {s: i for i, s in enumerate(STAGES)}


def estimate(rows: list[dict], awake_at: list[float] | tuple = (), asleep_from: float | None = None) -> list[dict]:
    occ = [r for r in rows if r.get("occupied") == 1 and r.get("hr")]
    if len(occ) < 6:
        return []
    hrs = sorted(r["hr"] for r in occ)
    low, med = hrs[max(0, len(hrs) // 10)], median(hrs)
    start = occ[0]["ts"]
    epochs: dict[int, list[dict]] = {}
    for r in occ:
        epochs.setdefault(int((r["ts"] - start) // 300), []).append(r)
    segs: list[dict] = []
    for k in sorted(epochs):
        e = epochs[k]
        hr = sum(x["hr"] for x in e) / len(e)
        jitter = pstdev([x["hr"] for x in e]) if len(e) > 1 else 0.0
        moving = sum(1 for x in e if x.get("status") in (4, 6, 7)) / len(e)
        a = start + k * 300
        if (moving >= 0.25 or hr >= med + 6 or (asleep_from is not None and a + 150 <= asleep_from)
                or any(a <= t < a + 300 for t in awake_at)):
            st = "awake"
        elif hr <= low + 2 and moving == 0:
            st = "deep"
        elif k >= 12 and hr >= med + 1.5 and jitter >= 1.4:
            st = "rem"
        else:
            st = "light"
        if segs and segs[-1]["stage"] == st and abs(segs[-1]["end"] - a) < 1:
            segs[-1]["end"] = a + 300
        else:
            segs.append({"start": a, "end": a + 300, "stage": st})
    return segs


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
