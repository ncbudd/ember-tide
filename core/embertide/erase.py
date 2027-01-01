"""Deleting your own account, and with it, if you ask for that, everything the server keeps about you.

Accounts and people are two things: an account signs in, a person is a side of the bed ("p1", "p2") with a name, a plan
and nights. `leave` always takes the account (auth.Auth.remove). With `erase` it also takes what is stored about its
person, and their side is a fresh one again. The other person, the bed's own set-up and the home's settings stay as they
are.

What is kept about a person, and where:
- tables: `telemetry`, `events`, `stages` carry the person's id (the oldest telemetry only the side); `samples` has it in
  the source's name ("wear:p1:…", "ap:p1:…"), or the name of a device that is theirs or stands on their side;
- kv rows of their own: the id is the second part of the key ("feedback:p1:2026-12-30", "push:p1", "oura_token:p1" …).
  Keep to that form for anything new and it is covered here;
- kv rows about both: ABOUT_BOTH and `shared_rows`;
- the night traces on disk (trace.forget);
- what the running server remembers (`memory`).
"""

from __future__ import annotations

import asyncio
import contextlib
import json
import logging
import time
from functools import partial
from typing import Any

from .auth import Gone
from .store import Batch
from .trace import finish_forgetting

log = logging.getLogger("embertide.erase")

WAIT_S = 30.0             # how long to wait for a sync or an import that is storing something right now
BUSY = "Sleep data is being stored right now. Nothing was deleted. Try again in a minute."
SHARED = ("Another account uses this side of the bed too, so what is stored about it stays. You can still delete your own "
          "account.")
FAILED = "Something went wrong and nothing was deleted. Try again in a minute."

# kv rows with something about each of the two: lists and maps of entries that name their person (`without`)
ABOUT_BOTH = ("notify", "notify_actions", "notify_counts", "notify_gaps", "notify_held", "notify_reach", "notify_recent", "notify_sent",
              "notify_track", "pet_questions", "cloud_hooks", "cloud_polls")


class Busy(Exception):
    """Something is storing data about this person and did not finish in time."""


def _about(x: Any, pid: str) -> bool:
    if isinstance(x, str):
        return pid in x.split(":")                        # "p1", "morning:p1:2026-12-30"
    if isinstance(x, dict):
        return pid in (x.get("person"), x.get("pid"))
    return isinstance(x, list) and bool(x) and x[0] == pid   # [person, kind, title, when]


def without(v: Any, pid: str) -> Any:
    """`v` without the entries about this person, at any depth."""
    if isinstance(v, dict):
        return {k: without(x, pid) for k, x in v.items() if not _about(k, pid) and not (isinstance(x, dict) and _about(x, pid))}
    if isinstance(v, list):
        return [without(x, pid) for x in v if not _about(x, pid)]
    return v


class Plan:
    """What changes, worked out before anything does. `rows` writes it in the caller's transaction; `memory` then brings
    the running server in line, without waiting for anything in between, so that no tick can write the old state back."""

    def __init__(self, state, pid: str) -> None:
        from .seed import fresh_side
        from .sources import TYPES, WEARABLE_ROLES, votes
        self.state, self.c, self.pid = state, state.controller, pid
        self.now = self.c.clock.now_ts()
        people = self.c.household.people
        self.was = self.c.person(pid)
        self.fresh = fresh_side(pid, self.was.zone, next((p for p in people if p.id != pid), None))
        self.people = [self.fresh if p.id == pid else p for p in people]
        src = state.sources
        mine = [s for s in src.configs if s.person == pid]
        # their watch, phone, location and calendar go; a bed sensor said to be theirs stays, as anyone's
        self.devices = {s.id for s in mine if TYPES[s.kind].get("person") or (s.kind == "custom" and s.role in WEARABLE_ROLES)}
        self.unnamed = {s.id for s in mine} - self.devices
        self.beside = {s.id for s in src.configs if votes(s) and s.zone == self.was.zone and s.id not in self.devices}    # radar, scale, pad
        self.kept = [s for s in src.configs if s.id not in self.devices]
        cal = src.calibration
        self.calibration = cal.model_copy(update={
            "person_kg": {k: v for k, v in cal.person_kg.items() if k != pid},
            "side_kg": {k: v for k, v in cal.side_kg.items() if k not in self.beside | self.devices},
            **{f: {k: v for k, v in getattr(cal, f).items() if k not in self.devices} for f in ("tare_kg", "empty_kg")}})

    # ---------- in the database ----------
    def rows(self, b: Batch, gone: Gone) -> None:
        db, pid, zone = b.db, self.pid, self.was.zone
        # their side's own sensors: only since the two last changed sides (before that it was the other one lying there)
        since = db.execute("SELECT MAX(ts) FROM events WHERE kind='sides_swapped'").fetchone()[0] or 0.0
        db.execute("DELETE FROM telemetry WHERE person=? OR (person IS NULL AND zone=?)", (pid, zone))
        db.execute("DELETE FROM stages WHERE person=?", (pid,))
        db.execute("DELETE FROM events WHERE person=?", (pid,))
        sign_ins(b, gone)
        for rid, data in db.execute("SELECT id,data FROM events WHERE kind='sides_swapped'").fetchall():
            if (d := json.loads(data or "{}")).get("left") == self.was.name:      # the one place in the diary with a name
                db.execute("UPDATE events SET data=? WHERE id=?", (json.dumps({**d, "left": None}), rid))
        names = [r[0] for r in db.execute("SELECT DISTINCT source FROM samples").fetchall()]
        db.executemany("DELETE FROM samples WHERE source=?", [(s,) for s in names if s in self.devices or pid in s.split(":")[1:2]])
        db.executemany("DELETE FROM samples WHERE source=? AND ts>=?", [(s, since) for s in names if s in self.beside])
        b.drop(*(k for k in b.keys() if pid in k.split(":")[1:2]))
        self.shared_rows(b)
        last_step(b, self)

    def shared_rows(self, b: Batch) -> None:
        pid = self.pid
        keys = b.keys()
        for k in (*ABOUT_BOTH, *(k for k in keys if k.endswith("_states"))):     # ..._states: cloud sign-ins that were begun
            if (was := b.get(k)) and (left := without(was, pid)) != was:
                b.put(k, left)
        b.put("notify_deliveries", [])                     # the last 50 messages, by title only: nobody can tell whose they were
        if (b.get("move_done") or {}).get("person") == pid:
            b.drop("move_done")
        b.put("household", {**self.c.household.model_dump(), "people": [p.model_dump() for p in self.people]})
        b.put("nights", {k: v for k, v in (b.get("nights") or {}).items() if k != pid})
        b.put("sources", [{**s.model_dump(), **({"person": None} if s.id in self.unnamed else {})} for s in self.kept])
        b.put("calibration", self.calibration.model_dump())
        b.put("not_set_up", sorted({*(b.get("not_set_up") or []), pid}))        # Controller.let_go
        b.put("side_let_go", {**(b.get("side_let_go") or {}), pid: "on"})
        b.put("erase_traces", {**(b.get("erase_traces") or {}), pid: self.now})   # trace.PENDING

    # ---------- in the running server ----------
    def memory(self) -> None:
        for step in (self._controller, self._devices, self._notifier, self._caches):
            try:
                step()
            except Exception:  # noqa: BLE001  (the data is gone; a leftover in memory ends with the next restart)
                log.exception("clearing %s from memory failed", step.__name__.strip("_"))

    def _controller(self) -> None:
        from .engine.night import NightEngine
        c, pid = self.c, self.pid
        c.erased[pid] = c.erased.get(pid, 0) + 1
        c.household.people = self.people
        c.engines[pid] = NightEngine(self.fresh, c.clock.tz)
        for o in (c, c.autopilot, getattr(c, "bed_sleep", None)):
            _sweep(o, pid, keep=("engines", "erased"))
        c.reload_household(c.household)
        c._persist()

    def _devices(self) -> None:
        src = self.state.sources
        src.configs, src.calibration = self.kept, self.calibration
        for s in self.kept:
            if s.id in self.unnamed:
                s.person = None
        for sid in self.devices:
            if t := src._tasks.pop(sid, None):
                t.cancel()
        for o in vars(src).values():
            if isinstance(o, dict):
                for sid in self.devices:
                    o.pop(sid, None)
        for sid in self.beside:
            src.scales.pop(sid, None)                       # made again from the empty bed's weight, which is kept
        src.save()

    def _notifier(self) -> None:
        n = self.state.notifier
        n._sent_cache = n._snap = None
        n._tracked()["blind"].pop(self.pid, None)
        _sweep(n, self.pid)
        n.sync_ha_listeners()

    def _caches(self) -> None:
        from .engine import health_export, summary
        (getattr(self.c.store, "_phone_ctx_cache", None) or {}).pop(self.pid, None)
        for cache in (summary._CACHE, health_export._KEPT):
            for k in [k for k in cache if self.pid in k]:
                cache.pop(k, None)


def last_step(b: Batch, plan: Plan) -> None:
    """The end of the transaction (tests make it fail here: nothing may have changed)."""


def _sweep(o: Any, pid: str, keep: tuple = ()) -> None:
    """Drop what an object remembers per person: entries of its dicts and sets named after them ("p1", "p1:2026-12-30")."""
    def named(k: Any) -> bool:
        return k == pid or (isinstance(k, str) and k.startswith(f"{pid}:")) or (isinstance(k, tuple) and pid in k)
    for name, v in list(vars(o).items()) if o is not None else ():
        if name in keep or not isinstance(v, (dict, set)):
            continue
        for k in [k for k in v if named(k)]:
            v.pop(k) if isinstance(v, dict) else v.discard(k)


@contextlib.asynccontextmanager
async def _quiet(state, pid: str):
    """Nothing is stored about this person meanwhile: running cloud syncs and imports are waited for, new ones wait."""
    from .autopilot_api import IMPORT_LOCK
    held: list[asyncio.Lock] = []
    until = time.monotonic() + WAIT_S
    imports = False
    try:
        for prov in state.cloud.providers.values():
            lock = prov._locks.setdefault(pid, asyncio.Lock())
            try:
                await asyncio.wait_for(lock.acquire(), max(0.01, until - time.monotonic()))
            except TimeoutError:
                raise Busy from None
            held.append(lock)
        while not (imports := IMPORT_LOCK.acquire(blocking=False)):       # a thread's lock: asked for, never waited in
            if time.monotonic() > until:
                raise Busy
            await asyncio.sleep(0.05)
        yield
    finally:
        if imports:
            IMPORT_LOCK.release()
        for lock in held:
            lock.release()


async def leave(state, uid: str, erase: bool) -> tuple[Gone, bool]:
    """Delete the account and, with `erase`, what is stored about its person. Returns (what went, whether the data went
    too). Raises auth.OnlyOwner, PermissionError (the side is shared with another account), Busy, or whatever stopped the
    transaction: nothing has changed then."""
    auth = state.auth
    pid = (auth.user(uid) or {}).get("person")
    if not (erase and pid and any(p.id == pid for p in state.controller.household.people)):
        return auth.delete_own(uid, sign_ins), False
    async with _quiet(state, pid):
        if auth.side_shared(uid):
            raise PermissionError(SHARED)
        signed_in = [(prov, t) for prov in state.cloud.providers.values() if (t := prov.token(pid))]
        plan = Plan(state, pid)
        # from here to the end of `memory` nothing else runs on the event loop
        gone = auth.delete_own(uid, plan.rows, wipe=True)
        plan.memory()
    _later(state, lambda: finish_forgetting(state.controller, state.cfg.data_dir), *(partial(prov.revoke, t) for prov, t in signed_in))
    return gone, True


def sign_ins(b: Batch, gone: Gone) -> None:
    """Its name goes from the diary too ("Account created", a password reset), also when the nights stay."""
    for rid, data in b.db.execute("SELECT id,data FROM events WHERE source='auth'").fetchall():
        if str(json.loads(data or "{}").get("username")).lower() == gone.username.lower():
            b.db.execute("DELETE FROM events WHERE id=?", (rid,))


def _later(state, *jobs) -> None:
    """What may take a while and needs nobody waiting for it."""
    async def run() -> None:
        for job in jobs:
            try:
                await job()
            except Exception:  # noqa: BLE001
                log.exception("tidying up after a deleted account failed")
    t = asyncio.get_running_loop().create_task(run())
    tasks = state.__dict__.setdefault("erase_tasks", set())      # kept, or it could be collected before it is done
    tasks.add(t)
    t.add_done_callback(tasks.discard)
