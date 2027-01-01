"""SQLite storage. One file, no server: the default for most installs. Thread-safe via a lock."""

from __future__ import annotations

import json
import logging
import os
import re
import sqlite3
import threading
from collections.abc import Iterable, Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Any

log = logging.getLogger("embertide.store")

SCHEMA = """
CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS events (
  id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL NOT NULL, kind TEXT NOT NULL,
  person TEXT, source TEXT, data TEXT
);
CREATE INDEX IF NOT EXISTS events_ts ON events(ts);
CREATE TABLE IF NOT EXISTS telemetry (
  ts REAL NOT NULL, zone TEXT NOT NULL, on_ INTEGER, setpoint REAL, measured REAL,
  occupied INTEGER, hr INTEGER, br INTEGER, status INTEGER, target REAL, phase TEXT
);
CREATE INDEX IF NOT EXISTS telemetry_ts ON telemetry(ts);
CREATE TABLE IF NOT EXISTS samples (ts REAL NOT NULL, source TEXT NOT NULL, value REAL);
CREATE INDEX IF NOT EXISTS samples_src_ts ON samples(source, ts);
CREATE TABLE IF NOT EXISTS stages (person TEXT NOT NULL, source TEXT NOT NULL, label TEXT, start REAL NOT NULL, end_ REAL NOT NULL, stage TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS stages_p_ts ON stages(person, start);
"""


def cant_write_message(folder) -> str:
    """Plain words for the most common first-start problem: a data folder this user can't write (in Docker usually a
    ./data folder that Docker created owned by root while the image runs as uid 1000)."""
    uid = os.getuid() if hasattr(os, "getuid") else "?"
    gid = os.getgid() if hasattr(os, "getgid") else "?"
    return (f"Ember & Tide can't write to its data folder {folder} (running as uid {uid}). "
            f"Fix it once on the host with: sudo chown -R {uid}:{gid} <your data folder>  "
            "(the example Compose file's data-init helper does this for a new folder). "
            "See docs/troubleshooting.md, The data folder cannot be written.")


# kv rows that hold credentials (API keys, tokens, passwords, webhook secrets) are sealed at rest with AES-GCM
# (cloud/sealed.py, row name as associated data), so a copied database or export holds no usable secret. get()/put()
# do it transparently; rows written plain by older versions still read and are resealed at startup.
SEALED_KEYS = frozenset({"ai_settings", "ha_connection", "ha_bridge", "notify", "notify_settings", "cloud_polls",
                         "cloud_hooks", "push_relay", "sources", "bed_setup", "solo_bed"})
SEALED_PATTERN = re.compile(r"^[a-z]+_(?:token|app)(?::[A-Za-z0-9_-]+)?$")      # cloud providers: <id>_app, <id>_token:<person>


SELF_SEALED = ("garmin_",)          # already seal their secret part themselves and keep status fields readable on purpose


def is_sealed_key(key: str) -> bool:
    return key in SEALED_KEYS or (bool(SEALED_PATTERN.match(key)) and not key.startswith(SELF_SEALED))


class Batch:
    """Reads and writes inside one transaction (Store.batch). Everything in it goes through here: the store's own methods
    take the same lock and would wait for it forever."""

    def __init__(self, store: Store) -> None:
        self._store, self.db = store, store._db

    def keys(self) -> list[str]:
        return [r[0] for r in self.db.execute("SELECT key FROM kv").fetchall()]

    def get(self, key: str, default: Any = None) -> Any:
        row = self.db.execute("SELECT value FROM kv WHERE key=?", (key,)).fetchone()
        return self._store._value(key, row, default)

    def put(self, key: str, value: Any) -> None:
        self.db.execute(PUT, (key, self._store._raw(key, value)))

    def drop(self, *keys: str) -> None:
        self.db.executemany("DELETE FROM kv WHERE key=?", [(k,) for k in keys])


PUT = "INSERT INTO kv(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value"


class Store:
    def __init__(self, path: str | Path) -> None:
        self.path = str(path)
        if self.path != ":memory:":
            folder = Path(self.path).parent
            try:
                folder.mkdir(parents=True, exist_ok=True)
            except PermissionError:
                pass                                         # reported just below
            if not os.access(folder, os.W_OK | os.X_OK):
                raise SystemExit(cant_write_message(folder))
        self._db = sqlite3.connect(self.path, check_same_thread=False)
        self._db.execute("PRAGMA journal_mode=WAL")
        # With the write-ahead log this is SQLite's recommended setting: a power cut can cost the newest changes,
        # never the file. The default (FULL) waits for the disk on every commit, on the event loop: ~10 ms on an SSD and far
        # longer on a Raspberry Pi's SD card, several times a minute all night.
        self._db.execute("PRAGMA synchronous=NORMAL")
        self._db.executescript(SCHEMA)
        if self.path != ":memory:" and os.name == "posix":
            for suffix in ("", "-wal", "-shm"):
                try:
                    os.chmod(self.path + suffix, 0o600)
                except OSError:
                    pass
        for col in ("bed_occ INTEGER", "person TEXT"):
            try:
                # nosemgrep: python.lang.security.audit.formatted-sql-query.formatted-sql-query, python.sqlalchemy.security.sqlalchemy-execute-raw-query.sqlalchemy-execute-raw-query -- col comes from the literal tuple above, never from input (DDL cannot be parameterised)
                self._db.execute(f"ALTER TABLE telemetry ADD COLUMN {col}")
            except sqlite3.OperationalError:
                pass
        self._lock = threading.Lock()
        self._sources: set[str] | None = None      # distinct sample source names, loaded once and kept up to date
        from .cloud.sealed import Sealer
        self._sealer = Sealer(None if self.path == ":memory:" else Path(self.path).parent)
        self._seal_plain_rows()

    # ---- sealing credential rows ----
    def _seal(self, key: str, value: Any) -> str:
        return json.dumps(self._sealer.seal({"v": value}, f"kv:{key}"))

    def _unseal(self, key: str, raw: Any, default: Any) -> Any:
        from .cloud.sealed import PREFIX
        if not (isinstance(raw, str) and raw.startswith(PREFIX)):
            return raw                                   # written plain by an older version (resealed at startup)
        opened = self._sealer.open(raw, f"kv:{key}")
        if opened is None:
            log.warning("stored settings %r could not be opened (secret key file changed?); treating them as unset", key)
            return default
        return opened.get("v")

    def _seal_plain_rows(self) -> None:
        from .cloud.sealed import PREFIX
        with self._lock:
            rows = self._db.execute("SELECT key, value FROM kv").fetchall()
        todo = [(k, v) for k, v in rows if is_sealed_key(k) and not (isinstance(json.loads(v), str) and json.loads(v).startswith(PREFIX))]
        if not todo:
            return
        with self._lock, self._db:
            for k, v in todo:
                self._db.execute("UPDATE kv SET value=? WHERE key=?", (self._seal(k, json.loads(v)), k))
        log.info("sealed %d stored settings rows that held secrets", len(todo))

    # ---- key/value documents ----
    def get(self, key: str, default: Any = None) -> Any:
        with self._lock:
            row = self._db.execute("SELECT value FROM kv WHERE key=?", (key,)).fetchone()
        return self._value(key, row, default)

    def _value(self, key: str, row: tuple | None, default: Any) -> Any:
        if not row:
            return default
        value = json.loads(row[0])
        return self._unseal(key, value, default) if is_sealed_key(key) else value

    def _raw(self, key: str, value: Any) -> str:
        return self._seal(key, value) if is_sealed_key(key) else json.dumps(value)

    def has(self, key: str) -> bool:
        """Whether something is stored here, even a sealed row that can no longer be opened (get() treats that as unset)."""
        with self._lock:
            row = self._db.execute("SELECT value FROM kv WHERE key=?", (key,)).fetchone()
        return row is not None and json.loads(row[0]) is not None

    def put(self, key: str, value: Any) -> None:
        raw = self._raw(key, value)
        with self._lock, self._db:
            self._db.execute(PUT, (key, raw))

    @contextmanager
    def batch(self, wipe: bool = False) -> Iterator[Batch]:
        """Several changes that belong together: all of them are kept, or (when anything in it fails) none. `wipe`: what is
        deleted leaves the file too, instead of staying in it as free space until something else needs the room."""
        with self._lock:
            try:
                with self._db:
                    yield Batch(self)
            finally:
                self._sources = None
            if wipe:
                try:
                    self._db.execute("VACUUM")
                    self._db.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchall()
                except sqlite3.Error as e:                # a full disk, say. The rows are gone; only their old pages aren't yet
                    log.warning("the database file could not be tidied after deleting: %s", e)

    # ---- events ----
    def event(self, ts: float, kind: str, person: str | None = None, source: str | None = None, **data: Any) -> dict:
        with self._lock, self._db:
            self._db.execute("INSERT INTO events(ts,kind,person,source,data) VALUES(?,?,?,?,?)", (ts, kind, person, source, json.dumps(data)))
        return {"ts": ts, "kind": kind, "person": person, "source": source, **data}

    def events(self, since: float = 0, limit: int = 200, person: str | None = None) -> list[dict]:
        q = "SELECT ts,kind,person,source,data FROM events WHERE ts>=?"
        args: list[Any] = [since]
        if person:
            q += " AND (person=? OR person IS NULL)"
            args.append(person)
        q += " ORDER BY ts DESC LIMIT ?"
        args.append(limit)
        with self._lock:
            rows = self._db.execute(q, args).fetchall()
        return [{"ts": r[0], "kind": r[1], "person": r[2], "source": r[3], **json.loads(r[4] or "{}")} for r in rows]

    def events_between(self, since: float, until: float, person: str | None = None, limit: int = 5000) -> list[dict]:
        """Events inside [since, until], oldest first (bounded at both ends, unlike events())."""
        q = "SELECT ts,kind,person,source,data FROM events WHERE ts>=? AND ts<=?"
        args: list[Any] = [since, until]
        if person:
            q += " AND (person=? OR person IS NULL)"
            args.append(person)
        q += " ORDER BY ts LIMIT ?"
        args.append(limit)
        with self._lock:
            rows = self._db.execute(q, args).fetchall()
        return [{"ts": r[0], "kind": r[1], "person": r[2], "source": r[3], **json.loads(r[4] or "{}")} for r in rows]

    # ---- telemetry ----
    def telemetry(self, rows: Iterable[tuple]) -> None:
        with self._lock, self._db:
            self._db.executemany("INSERT INTO telemetry(ts,zone,on_,setpoint,measured,occupied,hr,br,status,target,phase,bed_occ,person) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)", [tuple(r) + ((None,) if len(r) == 12 else ()) for r in rows])

    def history(self, zone: str, since: float, until: float | None = None, step_s: float = 0, person: str | None = None) -> list[dict]:
        """Rows for one side. With `person`, rows recorded for that person (whatever side they were on) plus old
        rows that predate person tagging and were on `zone`."""
        if person:
            q = "SELECT ts,on_,setpoint,measured,occupied,hr,br,status,target,phase,bed_occ FROM telemetry WHERE (person=? OR (person IS NULL AND zone=?)) AND ts>=?"
            args: list[Any] = [person, zone, since]
        else:
            q = "SELECT ts,on_,setpoint,measured,occupied,hr,br,status,target,phase,bed_occ FROM telemetry WHERE zone=? AND ts>=?"
            args = [zone, since]
        if until is not None:
            q += " AND ts<=?"
            args.append(until)
        q += " ORDER BY ts"
        with self._lock:
            rows = self._db.execute(q, args).fetchall()
        out, last = [], -1e18
        keys = ("ts", "on", "setpoint", "measured", "occupied", "hr", "br", "status", "target", "phase", "bed_occ")
        for r in rows:
            if step_s and r[0] - last < step_s:
                continue
            last = r[0]
            out.append(dict(zip(keys, r)))
        return out

    def window_version(self, zone: str, person: str, since: float, until: float) -> tuple:
        """A cheap fingerprint of everything recorded for one person in [since, until]: changes whenever a row or
        event inside the window is added or removed. Used to cache summaries of finished nights."""
        with self._lock:
            t = self._db.execute("SELECT COUNT(*), MAX(ts) FROM telemetry WHERE (person=? OR (person IS NULL AND zone=?)) AND ts>=? AND ts<=?",
                                 (person, zone, since, until)).fetchone()
            e = self._db.execute("SELECT COUNT(*), MAX(ts), MAX(id) FROM events WHERE (person=? OR person IS NULL) AND ts>=? AND ts<=?",
                                 (person, since, until)).fetchone()
        return tuple(t) + tuple(e)

    def sample(self, ts: float, source: str, value: float) -> None:
        with self._lock, self._db:
            self._db.execute("INSERT INTO samples VALUES(?,?,?)", (ts, source, value))
            if self._sources is not None:
                self._sources.add(source)

    def sample_sources(self, prefix: str) -> list[str]:
        """Source names starting with `prefix`. A full DISTINCT scan of a large samples table costs ~0.1 s, and this is
        asked every Autopilot minute, so the set of names is read once and kept up to date on every insert."""
        with self._lock:
            if self._sources is None:
                self._sources = {r[0] for r in self._db.execute("SELECT DISTINCT source FROM samples").fetchall()}
            return sorted(s for s in self._sources if s.startswith(prefix))

    def samples_many(self, rows: list[tuple[float, str, float]]) -> None:
        with self._lock, self._db:
            self._db.executemany("INSERT INTO samples VALUES(?,?,?)", rows)
            if self._sources is not None:
                self._sources.update(r[1] for r in rows)

    def samples(self, source: str, since: float, until: float) -> list[tuple[float, float]]:
        with self._lock:
            return self._db.execute("SELECT ts,value FROM samples WHERE source=? AND ts>=? AND ts<=? ORDER BY ts", (source, since, until)).fetchall()

    def put_stages(self, person: str, source: str, label: str, segs: list[dict], replace_from: float, replace_to: float) -> None:
        """This source's stages for a stretch of time, in place of what it said before: every stage of it that began in
        [replace_from, replace_to) goes, and so does every one lying over the time the new segments cover (a night that
        comes again a little later or shorter: the first version's stage that began before it and reached into it would
        stay under the new ones, two stages at once and that time counted twice). Callers put a margin around the
        range for a start that moved; a stage that only reaches into the margin belongs to a separate sleep next to
        this one and stays, whole. So does what an earlier version had wholly outside both: nothing here says whether
        that was the same sleep or another one."""
        with self._lock, self._db:
            self._db.execute("DELETE FROM stages WHERE person=? AND source=? AND start>=? AND start<?", (person, source, replace_from, replace_to))
            if segs:
                self._db.execute("DELETE FROM stages WHERE person=? AND source=? AND start<? AND end_>?",
                                 (person, source, max(g["end"] for g in segs), min(g["start"] for g in segs)))
            self._db.executemany("INSERT INTO stages VALUES(?,?,?,?,?,?)", [(person, source, label, g["start"], g["end"], g["stage"]) for g in segs])

    def append_stage(self, person: str, source: str, label: str, start: float, end: float, stage: str) -> None:
        with self._lock, self._db:
            row = self._db.execute("SELECT rowid,end_,stage FROM stages WHERE person=? AND source=? ORDER BY start DESC LIMIT 1", (person, source)).fetchone()
            if row and row[2] == stage and 0 <= start - row[1] < 120:
                self._db.execute("UPDATE stages SET end_=? WHERE rowid=?", (end, row[0]))
            else:
                self._db.execute("INSERT INTO stages VALUES(?,?,?,?,?,?)", (person, source, label, start, end, stage))

    def get_stages(self, person: str, since: float, until: float) -> dict[str, dict]:
        with self._lock:
            rows = self._db.execute("SELECT source,label,start,end_,stage FROM stages WHERE person=? AND end_>? AND start<? ORDER BY start", (person, since, until)).fetchall()
        out: dict[str, dict] = {}
        for src, label, a, b, st in rows:
            out.setdefault(src, {"source": src, "label": label, "segments": []})["segments"].append({"start": a, "end": b, "stage": st})
        return out

    def stage_sources(self, person: str, since: float) -> dict[str, str]:
        """Every source that stored sleep stages for this person since `since`, with the label it last used."""
        with self._lock:
            rows = self._db.execute("SELECT source,label,MAX(start) FROM stages WHERE person=? AND start>=? GROUP BY source ORDER BY source",
                                    (person, since)).fetchall()
        return {src: label or src for src, label, _ in rows}

    def _mine(self) -> dict[str, str]:
        """Every kv row about people and nights: no credentials, and nothing about which bed the phone app looks after."""
        return {k: v for k, v in self._db.execute("SELECT key, value FROM kv").fetchall() if not is_sealed_key(k) and not k.startswith("solo_")}

    def mark(self, ts: float) -> dict:
        """How things are now, for `back_to`: before trying something that shouldn't leave anything behind."""
        with self._lock:
            return {"at": ts, "kv": self._mine()}

    def back_to(self, mark: dict) -> None:
        """As it was at `mark`: what was recorded since then goes, and what was changed is as before."""
        self.drop_after(mark["at"])
        with self._lock, self._db:
            for k in self._mine().keys() - mark["kv"].keys():
                self._db.execute("DELETE FROM kv WHERE key=?", (k,))
            self._db.executemany("INSERT INTO kv(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", list(mark["kv"].items()))

    def drop_after(self, ts: float) -> None:
        """Forget every row recorded after `ts` (the simulator jumping back in time; the end of practicing)."""
        with self._lock, self._db:
            self._db.execute("DELETE FROM telemetry WHERE ts>?", (ts,))
            self._db.execute("DELETE FROM events WHERE ts>?", (ts,))
            self._db.execute("DELETE FROM samples WHERE ts>?", (ts,))
            self._db.execute("DELETE FROM stages WHERE start>?", (ts,))
            self._sources = None

    def compact(self, now: float, samples_after_days: int = 30, telemetry_after_days: int = 60) -> dict:
        """Keep the database from growing without end, without losing what the nights looked like:
        - device readings older than `samples_after_days` become one 5-minute average per device;
        - bed telemetry older than `telemetry_after_days` keeps one row per side per minute.
        Each run only touches what the previous run hadn't (tracked in kv), so it's cheap to run often."""
        s_cut = now - samples_after_days * 86400
        t_cut = now - telemetry_after_days * 86400
        done = self.get("compacted", {}) or {}
        s_from, t_from = float(done.get("samples", 0)), float(done.get("telemetry", 0))
        out = {"samples_before": 0, "samples_after": 0, "telemetry_removed": 0}
        with self._lock, self._db:
            if s_cut > s_from:
                n = self._db.execute("SELECT COUNT(*) FROM samples WHERE ts>=? AND ts<?", (s_from, s_cut)).fetchone()[0]
                if n:
                    rows = self._db.execute(
                        "SELECT source, CAST(ts/300 AS INTEGER) AS b, AVG(ts), AVG(value) FROM samples WHERE ts>=? AND ts<? "
                        "AND value IS NOT NULL GROUP BY source, b", (s_from, s_cut)).fetchall()
                    self._db.execute("DELETE FROM samples WHERE ts>=? AND ts<?", (s_from, s_cut))
                    self._db.executemany("INSERT INTO samples VALUES(?,?,?)", [(t, src, round(v, 3)) for src, _, t, v in rows])
                    out["samples_before"], out["samples_after"] = n, len(rows)
                done["samples"] = s_cut
            if t_cut > t_from:
                cur = self._db.execute(
                    "DELETE FROM telemetry WHERE ts>=? AND ts<? AND rowid NOT IN (SELECT MIN(rowid) FROM telemetry "
                    "WHERE ts>=? AND ts<? GROUP BY zone, COALESCE(person, ''), CAST(ts/60 AS INTEGER))", (t_from, t_cut, t_from, t_cut))
                out["telemetry_removed"] = cur.rowcount
                done["telemetry"] = t_cut
        self.put("compacted", done)
        return out

    # ---- targeted forgetting (Autopilot "Start over: recalibrate") ----
    def delete_events(self, kind: str, person: str) -> int:
        with self._lock, self._db:
            return self._db.execute("DELETE FROM events WHERE kind=? AND person=?", (kind, person)).rowcount

    def delete_samples(self, prefix: str) -> int:
        with self._lock, self._db:
            n = self._db.execute("DELETE FROM samples WHERE substr(source, 1, ?)=?", (len(prefix), prefix)).rowcount
            if self._sources is not None:
                self._sources = {x for x in self._sources if not x.startswith(prefix)}
            return n

    def delete_samples_between(self, source: str, since: float, until: float) -> int:
        """One source's readings in [since, until) (a repair of a bad import; the phone sends them again)."""
        with self._lock, self._db:
            return self._db.execute("DELETE FROM samples WHERE source=? AND ts>=? AND ts<?", (source, since, until)).rowcount

    def delete_keys(self, prefix: str) -> int:
        with self._lock, self._db:
            return self._db.execute("DELETE FROM kv WHERE substr(key, 1, ?)=?", (len(prefix), prefix)).rowcount

    def clear_all(self) -> None:
        """Reset every table in place (demo hourly resets)."""
        with self._lock, self._db:
            for stmt in ("DELETE FROM kv", "DELETE FROM events", "DELETE FROM telemetry",
                         "DELETE FROM samples", "DELETE FROM stages"):
                self._db.execute(stmt)
            self._sources = None
        with self._lock:
            self._db.execute("VACUUM")          # give the space back so the file shrinks (outside the transaction)
