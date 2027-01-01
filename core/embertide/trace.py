"""Night trace: a compact JSON line every 15 s with everything that decides who is in bed, for tuning on real nights.

Written to <data dir>/traces/trace-YYYY-MM-DD.jsonl (local date), kept 14 days. Holds per side: the bed pad's raw
reading, the presence filter's echo state, every fusion vote, pet suspicion, the night engine state and the bed's
setpoint, plus each person's latest phone context (charging, dials heard, watch heart rate when shared). While a side
reads empty in a running night, also what the bed's maker itself says about being in bed (`maker`), where it can be asked.
No names: people are listed by id and side. Turn off with ET_TRACE=off.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import time
from datetime import datetime
from pathlib import Path

log = logging.getLogger("embertide.trace")
PENDING = "erase_traces"
EVERY_S = 15.0
KEEP_DAYS = 14


def _r(v, n=1):
    return round(v, n) if isinstance(v, (int, float)) and not isinstance(v, bool) else v


MAKER_EVERY_S = 60       # the bed maker's own "in bed" is asked for at most this often, and only when wants_maker


def wants_maker(ctl) -> bool:
    """Is a side reading empty in a night that is running, or did a night just end on an empty reading? Then what the
    bed's maker itself says about being in bed goes into the trace too (a bed whose driver can ask: `maker_in_bed`)."""
    pf = getattr(ctl, "presence", None)
    for p in getattr(getattr(ctl, "household", None), "people", None) or []:
        e = (getattr(ctl, "engines", None) or {}).get(p.id)
        if e is None:
            continue
        s = e.s
        if getattr(s, "up_since", None) is not None or getattr(s, "back_on", None) is not None:
            return True
        side = pf.sides.get(p.zone) if pf is not None else None
        if s.started and s.state != "done" and side is not None and side.occupied is False:
            return True
    return False


def frame(ctl) -> dict:
    """One trace line from the live controller (pure read, never raises on missing parts)."""
    now = ctl.clock.now_ts()
    out: dict = {"ts": round(now, 1)}
    said = getattr(getattr(ctl, "driver", None), "in_bed_said", None)
    if isinstance(said, dict) and time.time() - said.get("at", 0) < 3 * MAKER_EVERY_S:
        out["maker"] = {"in_bed": said.get("in_bed"), "side": said.get("side"), "phase": said.get("phase"),
                        "age": round(time.time() - said["at"])}
    pf = getattr(ctl, "presence", None)
    if pf is not None:
        out["filter"] = {
            "follower": getattr(pf, "_follower", None), "echo_pair": getattr(pf, "_echo_pair", None),
            "streak": getattr(pf, "_together_streak", None),
            "weak": {k: len(v) for k, v in (getattr(pf, "_weak", {}) or {}).items()},
            "bins": len(getattr(pf, "_bins", []) or []),
        }
        out["pads"] = {z: {"raw": s.raw_occupied, "occ": s.occupied, "echo": s.echo, "hr": s.hr, "br": s.br,
                           "st": s.status, "stale": s.stale,
                           **({"faint": list(s.faint)} if getattr(s, "faint", None) else {})} for z, s in pf.sides.items()}
    out["fused"] = {z: {"present": f.get("present"), "score": f.get("score"),
                        "votes": [[v["signal"], v["weight"], _r(v["value"], 2)] for v in f.get("votes", [])],
                        **({"pet": {k: f["pet"].get(k) for k in ("suspected", "candidate", "with_person", "why", "pet")}}
                           if f.get("pet") else {}),
                        **({"crosstalk": f["crosstalk"]} if f.get("crosstalk") else {}),
                        **({k: f[k] for k in f if k.startswith("watch")})}
                    for z, f in (getattr(ctl, "fused", {}) or {}).items()}
    people = []
    from .engine import phone_context as PC
    for p in ctl.household.people:
        e = ctl.engines.get(p.id) if hasattr(ctl, "engines") else None
        st = getattr(e, "s", None)
        row = {"id": p.id, "zone": p.zone}
        if st is not None:
            row["night"] = {"state": getattr(st, "state", None), "phase": getattr(st, "phase_id", None),
                            "target": _r(getattr(st, "target_c", None), 2), "started": getattr(st, "started", None)}
            settle = (ctl.__dict__.get("_settle_info") or {}).get(p.id)    # why the night has (not) started yet
            if settle:
                row["night"]["settle"] = {"gate": settle.get("gate"), "why": settle.get("why"), "share": settle.get("share")}
            # in bed early: waiting for a sign of sleep, or when and why the night moved on (engine/sleepsign.py)
            try:
                waiting = bool(e.waiting_for_sleep())
            except Exception:  # noqa: BLE001
                waiting = False
            if waiting or getattr(st, "sleep_at", None) is not None:
                sg = getattr(e, "sleep_sign", None)
                row["night"]["sleep"] = {"waiting": waiting, "at": _r(getattr(st, "sleep_at", None), 0),
                                         "why": getattr(st, "sleep_why", None), "sign": list(sg) if sg else None,
                                         "awake": getattr(e, "awake", None)}
        cur = PC.latest(ctl.store, p.id) or {}
        data = cur.get("data") or {}
        if data:
            row["phone"] = {k: data.get(k) for k in ("charging", "bedtime_mode", "dials", "home", "watch_hr",
                                                     "watch", "watch_connected") if k in data}
            row["phone_seen"] = round(cur.get("seen") or 0)
        people.append(row)
    out["people"] = people
    try:
        fr = ctl.driver.latest() if hasattr(ctl.driver, "latest") else None
        if fr is not None:
            out["bed"] = {z: {"on": zf.on, "set": _r(zf.setpoint_c), "meas": _r(zf.measured_c)} for z, zf in fr.zones.items()}
    except Exception:  # noqa: BLE001
        pass
    return out


def folder(data_dir: Path) -> Path:
    return Path(data_dir) / "traces"


def without(line: dict, pid: str) -> dict:
    """A trace line without one person: their row, and everything about the side they were on at that moment."""
    zones = {p.get("zone") for p in line.get("people") or [] if p.get("id") == pid}
    out = {**line, "people": [p for p in line.get("people") or [] if p.get("id") != pid]}
    for k in ("pads", "fused", "bed"):
        if isinstance(out.get(k), dict):
            out[k] = {z: v for z, v in out[k].items() if z not in zones}
    if zones and (out.get("maker") or {}).get("side") not in {p.get("zone") for p in out["people"]}:
        out.pop("maker", None)                     # the maker's own word about "in bed": only if it is surely the other one's
    return out


def forget(data_dir: Path, pid: str, until: float) -> None:
    """Take one person out of every line up to `until` (erase.py). A line that can't be read goes; a file that can't be
    rewritten goes as a whole. The files keep their date, so they are still thrown away on time."""
    for f in folder(data_dir).glob("trace-*.jsonl"):
        tmp = f.with_suffix(".tmp")
        try:
            was = f.stat()
            with open(f, encoding="utf-8", errors="replace") as src, open(tmp, "w", encoding="utf-8") as dst:
                for raw in src:
                    try:
                        line = json.loads(raw)
                        if line.get("ts", 0) <= until:
                            line = without(line, pid)
                    except (ValueError, AttributeError, TypeError):
                        continue
                    dst.write(json.dumps(line, separators=(",", ":")) + "\n")
            os.replace(tmp, f)
            os.utime(f, (was.st_atime, was.st_mtime))
        except OSError:
            log.exception("trace %s could not be cleaned; deleting it", f.name)
            tmp.unlink(missing_ok=True)
            f.unlink(missing_ok=True)


def _files(ctl) -> asyncio.Lock:
    """Held while a trace file is written or rewritten."""
    return ctl.__dict__.setdefault("_trace_files", asyncio.Lock())


async def finish_forgetting(ctl, data_dir: Path) -> None:
    """The traces of people who deleted everything about themselves: kv `erase_traces` = {person id: up to when}, written
    together with the rest of the deletion and cleared once the files are done, so a restart in between finishes it."""
    store = ctl.store
    while todo := store.get(PENDING) or {}:
        pid, until = next(iter(todo.items()))
        async with _files(ctl):                    # not while a line is being added
            await asyncio.to_thread(forget, data_dir, pid, until)
        store.put(PENDING, {k: v for k, v in (store.get(PENDING) or {}).items() if (k, v) != (pid, until)})


async def run(ctl, data_dir: Path) -> None:
    try:
        await finish_forgetting(ctl, data_dir)
    except Exception:  # noqa: BLE001
        log.exception("taking someone out of the traces failed")
    if os.environ.get("ET_TRACE", "on").lower() in ("off", "0", "false"):
        return
    d = folder(data_dir)
    d.mkdir(parents=True, exist_ok=True)
    last_prune = last_ask = 0.0
    while True:
        try:
            ask = getattr(ctl.driver, "maker_in_bed", None)
            if ask is not None and time.monotonic() - last_ask >= MAKER_EVERY_S and wants_maker(ctl):
                last_ask = time.monotonic()
                await ask()
            line = json.dumps(frame(ctl), separators=(",", ":"), default=str)
            day = datetime.now().strftime("%Y-%m-%d")
            async with _files(ctl):
                with open(d / f"trace-{day}.jsonl", "a", encoding="utf-8") as fh:
                    fh.write(line + "\n")
            if time.time() - last_prune > 3600:
                last_prune = time.time()
                for f in d.glob("trace-*.jsonl"):
                    if time.time() - f.stat().st_mtime > KEEP_DAYS * 86400:
                        f.unlink(missing_ok=True)
        except Exception:  # noqa: BLE001
            log.exception("trace line failed")
        await asyncio.sleep(EVERY_S)
