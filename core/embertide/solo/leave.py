"""Moving from this phone to a server (the phone's side of move.py). The phone sends everything first and lets go of the bed
only after the server has said, sealed with the code, that it has it. If the bed can't be let go of right then, the phone
stops steering and keeps trying until its plan is gone from the bed: two never steer one bed."""

from __future__ import annotations

import asyncio
import logging
import secrets
from datetime import datetime

import httpx

from .. import __version__
from .. import move as M
from ..drivers.base import CommandError
from . import beds
from .live import LiveKeeper
from .planner import OWN, SETUP

log = logging.getLogger("embertide.solo")
MOVED = "solo_moved"                         # {"url", "at", "say", "left"}: this phone's bed is a server's now
TRIES = (0, 2, 5)
RETRY_S = 60


def nights(phone) -> int:
    """How many nights this phone has looked after, from noon to noon where it is. A bed that only just got warm is none."""
    noon = 43200 - datetime.now(phone.controller.clock.tz).utcoffset().total_seconds()
    with phone.store._lock:
        return phone.store._db.execute("SELECT COUNT(*) FROM (SELECT 1 FROM telemetry WHERE phase IS NOT NULL AND on_=1 "
                                       "GROUP BY CAST((ts - ?) / 86400 AS INTEGER) HAVING MAX(ts) - MIN(ts) >= 7200)", (noon,)).fetchone()[0]


def sleeping(phone) -> bool:
    e = phone.controller.engines[phone.keeper.person().id].s
    return bool(e.flash or e.started and e.state != "done")


def header(phone, key: str, check: bool) -> dict:
    setup, choice = phone.setup, phone.choice
    now = datetime.now(phone.controller.clock.tz)
    if phone.kind == "orion":
        k = key or (phone.auth.key() if phone.auth.how() == "key" else "")
        bed = {"bed": "orion", "serial": setup.get("serial"), **({"key": k} if k else {})}
    else:
        bed = {k: v for k, v in choice.items() if k in ("bed", "key", "url", "units", "trackers")}
    me = phone.keeper.person().id
    return {"v": 1, "app": __version__, "check": check, "person": me, "household": phone.controller.household.model_dump(mode="json"),
            "bed": bed, "nights": nights(phone), "utc_offset_s": int(now.utcoffset().total_seconds()), "tz": phone.controller.clock.tz.key,
            **({} if check else {"kept": M.kept_rows(phone.store, me)})}


async def send(phone, url: str, code: str, key: str = "", *, check: bool) -> dict:
    """Ask (check) or move. Returns the server's answer; raises MoveError in plain words."""
    move_id = phone.store.get("solo_move_id") if not check else None
    move_id = bytes.fromhex(move_id) if move_id else secrets.token_bytes(16)
    if not check:
        phone.store.put("solo_move_id", move_id.hex())        # asking again after a lost answer is the same move
    head = header(phone, key, check)
    for i, wait in enumerate(TRIES):
        await asyncio.sleep(wait)
        box, parts = await asyncio.to_thread(M.pack, phone.store, code, move_id, head, not check)

        async def body(parts=parts):
            while (p := await asyncio.to_thread(next, parts, None)) is not None:
                yield p
        try:
            async with httpx.AsyncClient(timeout=httpx.Timeout(15.0, read=180.0), transport=phone.out(), follow_redirects=False) as http:
                r = await http.post(url + "/api/move/in", content=body(), headers={"content-type": "application/octet-stream"})
        except (httpx.ConnectError, httpx.ConnectTimeout):
            if i == len(TRIES) - 1 or check:
                raise M.MoveError("Can't find the server there. Check the address, and that this phone is on your home Wi-Fi.") from None
            continue
        except httpx.HTTPError:
            if i == len(TRIES) - 1:
                raise M.MoveError("The server didn't answer. Try again: nothing gets lost or doubled.") from None
            continue
        if r.status_code == 200:
            try:
                return box.read_answer(r.json()["sealed"])
            except Exception:  # noqa: BLE001  (not our server, or an old answer to someone else)
                raise M.MoveError("The answer from that address can't be read. Check the address and the code on your server's page.") from None
        if r.status_code in (404, 405):
            raise M.MoveError("That server is too old for this, or it isn't Ember & Tide. Update it, then try again.")
        try:
            said = r.json()["detail"]
        except (ValueError, KeyError, TypeError):
            said = None
        raise M.MoveError(said if isinstance(said, str) and len(said) < 300 else f"The server couldn't take it ({r.status_code}). Try again.")
    raise M.MoveError("The server didn't answer. Try again.")


async def move(phone, url: str, code: str, key: str = "") -> dict:
    async with phone.keeper.turn:                              # nothing goes to the bed while it changes hands
        say = await send(phone, url, code, key, check=False)
        phone.store.put(MOVED, {"url": url, "at": phone.clock.now_ts(), "say": say, "left": False})
        phone.store.put("solo_move_id", None)
        phone.driver.parked = True
    await let_go(phone)
    return say


async def let_go(phone) -> bool:
    """Take this phone's plan off the bed and forget how to reach it. False: the bed can't be reached now."""
    m = phone.store.get(MOVED) or {}
    if m.get("left"):
        return True
    phone.move_retry = phone.clock.now_ts() + RETRY_S
    k = phone.keeper
    async with k.turn:
        try:
            if phone.kind == "orion":
                if phone.setup.get("on"):
                    from .setup import back_to_orion
                    await k.let_go()
                    if week := phone.setup.get("orion_week"):     # the person's own week comes back switched off: the server is in charge now
                        await phone.bed.call("PUT", "/v1/schedules", json={"week": [{**d, "enabled": False, "alarm_enabled": False} for d in back_to_orion(week)]})
                    phone.store.put(SETUP, {**phone.setup, "on": False, "orion_week": None})
                    phone.bed.sides = []
            elif isinstance(k, LiveKeeper) and phone.setup.get("on"):
                await k.let_go(for_server=True)
                if any(x in phone.setup for x in OWN):          # its own schedule is still to be given back one day
                    phone.store.put(SETUP, {**phone.setup, "own_of": beds.which(phone.choice)})
        except (httpx.HTTPError, CommandError) as e:
            log.info("the bed can't be let go of yet: %s", type(e).__name__)
            return False
    phone.store.put(MOVED, {**m, "left": True})
    if phone.driver.inner is not phone.bed:
        await phone.use(None)
    for out in (phone.auth.sign_out, phone.ha.sign_out):       # the server has its own way in
        try:
            await out()
        except httpx.HTTPError:
            pass
    phone.store.put(beds.CHOICE, None)
    return True


async def stay(phone) -> None:
    """Use this phone without a server again, from the start. The nights it has stay here."""
    phone.store.put(MOVED, None)
    phone.driver.parked = False
    # what a Pod or an OOLER had before our first change stays: the bed still has to get it back one day
    phone.store.put(SETUP, {k: v for k, v in phone.setup.items() if k in (*OWN, "ours", "own_of")} or None)
