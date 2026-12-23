"""Moving from the app without a server to a server: what the phone packs and how the server takes it in.

The server shows a short code (move_api.py). The person types it into the phone, and the phone sends its household, bed and
nights in one request, sealed with a key made from that code: the code itself is never sent, a listener on the network can't
read the bed's key, and something else answering at the address can't either. The server's answer is sealed the same way,
so the phone lets go of the bed only when the right server says it has everything.

  request   MAGIC, id (16, random, also the salt of the key), then parts: length (4), nonce (12), sealed zlib-packed JSON
            the first part is the header, then rows, then the end with their number"""

from __future__ import annotations

import hashlib
import json
import os
import re
import secrets
import struct
import zlib
from collections.abc import Iterator

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

MAGIC = b"ETM1"
START = len(MAGIC) + 16
ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"            # nothing that looks like something else
PART_MAX, PLAIN_MAX, TOTAL_MAX = 2 * 1024 * 1024, 16 * 1024 * 1024, 96 * 1024 * 1024
ROWS = 4000                                             # per part
TABLES = {"telemetry": ("ts", "zone", "on_", "setpoint", "measured", "occupied", "hr", "br", "status", "target", "phase", "bed_occ", "person"),
          "events": ("ts", "kind", "person", "source", "data"),
          "samples": ("ts", "source", "value"),
          "stages": ("person", "source", "label", "start", "end_", "stage")}
# what the app has learned and been told about a person, night by night; everything else is this phone's own
KEPT = ("feedback", "applied_insights", "ap_dismissed", "ap_shown", "ap_recheck", "night_fix", "inbed_offsets", "inbed_offsets_clean",
        "person_range", "ai_review", "ai_review_dismissed", "morning_dismissed", "morning_sent", "guide_dismissed", "away_log")


class MoveError(Exception):
    """In plain words, for the person."""


class WrongCode(MoveError):
    pass


def new_code() -> str:
    raw = "".join(secrets.choice(ALPHABET) for _ in range(8))
    return f"{raw[:4]}-{raw[4:]}"


def clean_code(code: str) -> str:
    return re.sub(r"[^A-Z0-9]", "", (code or "").upper())


def key_from(code: str, move_id: bytes) -> bytes:
    return hashlib.scrypt(clean_code(code).encode(), salt=move_id, n=2 ** 14, r=8, p=1, dklen=32)


class Box:
    """Seals and opens the parts of one move, in order."""

    def __init__(self, key: bytes, move_id: bytes) -> None:
        self._aes, self.id, self.n = AESGCM(key), move_id, 0

    def _bound(self, what: bytes) -> bytes:
        return MAGIC + self.id + what

    def _next(self) -> bytes:
        self.n += 1
        return self._bound(b"part" + struct.pack(">I", self.n))

    def seal(self, value) -> bytes:
        nonce = os.urandom(12)
        ct = self._aes.encrypt(nonce, zlib.compress(json.dumps(value, separators=(",", ":")).encode(), 6), self._next())
        return struct.pack(">I", len(ct) + 12) + nonce + ct

    def open(self, part: bytes):
        return _unpack(self._aes.decrypt(part[:12], part[12:], self._next()))

    def answer(self, value: dict) -> str:
        nonce = os.urandom(12)
        return (nonce + self._aes.encrypt(nonce, json.dumps(value).encode(), self._bound(b"answer"))).hex()

    def read_answer(self, text: str) -> dict:
        raw = bytes.fromhex(text)
        return json.loads(self._aes.decrypt(raw[:12], raw[12:], self._bound(b"answer")))


def _unpack(raw: bytes):
    d = zlib.decompressobj()
    out = d.decompress(raw, PLAIN_MAX)
    if d.unconsumed_tail:
        raise MoveError("That is more than fits in one part.")
    return json.loads(out)


class Parts:
    """Cuts what arrives into its parts, whatever pieces the network delivers it in."""

    def __init__(self) -> None:
        self.buf, self.total = bytearray(), 0
        self.id = b""

    def feed(self, data: bytes) -> list[bytes]:
        self.buf += data
        self.total += len(data)
        if self.total > TOTAL_MAX:
            raise MoveError("That is more history than a move can carry.")
        if not self.id:
            if len(self.buf) < START:
                return []
            if self.buf[:4] != MAGIC:
                raise MoveError("That isn't something this server can take in. Update both, then try again.")
            self.id = bytes(self.buf[4:START])
            del self.buf[:START]
        out = []
        while len(self.buf) >= 4:
            n = struct.unpack(">I", self.buf[:4])[0]
            if not 28 < n <= PART_MAX:
                raise MoveError("Something went wrong on the way. Try again.")
            if len(self.buf) < 4 + n:
                break
            out.append(bytes(self.buf[4:4 + n]))
            del self.buf[:4 + n]
        return out


# ---------- the phone's side ----------
def rows_of(store) -> Iterator[tuple[str, list[list]]]:
    """Everything recorded on this phone, a piece at a time."""
    for table, cols in TABLES.items():
        last = 0
        while True:
            with store._lock:
                # nosemgrep: python.sqlalchemy.security.sqlalchemy-execute-raw-query.sqlalchemy-execute-raw-query, python.lang.security.audit.formatted-sql-query.formatted-sql-query -- table and columns come from TABLES above, never from outside
                got = store._db.execute(f"SELECT rowid,{','.join(cols)} FROM {table} WHERE rowid>? ORDER BY rowid LIMIT {ROWS}", (last,)).fetchall()
            if not got:
                break
            last = got[-1][0]
            yield table, [list(r[1:]) for r in got]


def pack(store, code: str, move_id: bytes, header: dict, rows: bool) -> tuple[Box, Iterator[bytes]]:
    key = key_from(code, move_id)

    def parts() -> Iterator[bytes]:
        box, n = Box(key, move_id), 0
        yield MAGIC + move_id + box.seal(header)
        if rows:
            for table, got in rows_of(store):
                n += len(got)
                yield box.seal({"t": table, "r": got})
        yield box.seal({"end": n})
    return Box(key, move_id), parts()


def kept_rows(store, person: str) -> dict:
    """The person's check-ins, corrections and answers, under names without the person: {"feedback:*:2026-12-01": ...}."""
    with store._lock:
        rows = store._db.execute("SELECT key, value FROM kv").fetchall()
    out = {}
    for k, v in rows:
        name, _, rest = k.partition(":")
        who, _, more = rest.partition(":")
        if name in KEPT and who == person:
            out[f"{name}:*" + (f":{more}" if more else "")] = json.loads(v)
    return out


# ---------- the server's side ----------
_NUM = {"ts", "on_", "setpoint", "measured", "occupied", "hr", "br", "status", "target", "bed_occ", "value", "start", "end_"}
_NEED = {"ts", "zone", "kind", "source", "value", "start", "end_", "stage"}


def _clean(table: str, row, who: dict[str, str], zones: set[str]) -> tuple | None:
    """One row as it may be stored, with this server's people. None = it belongs to nobody here."""
    cols = TABLES[table]
    if not isinstance(row, list) or len(row) != len(cols):
        raise MoveError("Something in the phone's history can't be read.")
    out = []
    for c, v in zip(cols, row):
        if v is None:
            if c in _NEED and not (table == "events" and c == "source"):
                return None
        elif c in _NUM:
            if isinstance(v, bool) or not isinstance(v, (int, float)) or v != v or abs(v) > 1e12:
                return None
        elif not isinstance(v, str) or len(v) > (20_000 if c == "data" else 120):
            return None
        if c == "person" and v is not None:
            if v not in who:
                return None
            v = who[v]
        elif c == "zone" and v not in zones:
            return None
        elif c == "data" and v is not None:
            try:
                if not isinstance(json.loads(v), dict):
                    return None
            except ValueError:
                return None
        elif table == "samples" and c == "source":
            m = re.match(r"^([a-z_]+):([^:]+)(:.*)?$", v)              # "ap:p1:hr": a reading about a person
            if m and m.group(2) in who:
                v = f"{m.group(1)}:{who[m.group(2)]}{m.group(3) or ''}"
        out.append(v)
    return tuple(out)


def take_in(store, parts: Iterator[bytes], box: Box, who: dict[str, str], *, clear: list[str] | None) -> dict[str, int]:
    """Store the rows, all or none. `clear`: this server only ever had the practice bed, whose nights go first (its pretend
    sensors by id)."""
    done = dict.fromkeys(TABLES, 0)
    said, n = None, 0
    zones = {"left", "right"}
    with store._lock, store._db:
        if clear is not None:
            for t in ("telemetry", "events"):
                # nosemgrep: python.sqlalchemy.security.sqlalchemy-execute-raw-query.sqlalchemy-execute-raw-query, python.lang.security.audit.formatted-sql-query.formatted-sql-query -- one of the two names in the line above
                store._db.execute(f"DELETE FROM {t}")
            for i in clear:
                store._db.execute("DELETE FROM samples WHERE source=?", (i,))
                store._db.execute("DELETE FROM stages WHERE source=?", (i,))
            store._db.execute("DELETE FROM samples WHERE substr(source, 1, 3)='ap:'")
        for raw in parts:
            p = box.open(raw)
            if said is not None or not isinstance(p, dict):
                raise MoveError("Something in the phone's history can't be read.")
            if "end" in p:
                said = p["end"]
                continue
            t, rows = p.get("t"), p.get("r")
            if t not in TABLES or not isinstance(rows, list):
                raise MoveError("Something in the phone's history can't be read.")
            n += len(rows)
            good = [r for r in (_clean(t, x, who, zones) for x in rows) if r is not None]
            store._db.executemany(f"INSERT INTO {t}({','.join(TABLES[t])}) VALUES({','.join('?' * len(TABLES[t]))})", good)
            done[t] += len(good)
        if said != n:
            raise MoveError("Part of the history got lost on the way. Try again.")
        store._sources = None
    return done


__all__ = ["Box", "InvalidTag", "MoveError", "Parts", "WrongCode", "kept_rows", "key_from", "new_code", "pack", "take_in"]
