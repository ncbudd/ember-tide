"""Taking in someone who used the app without a server until now (/api/move). See move.py for what travels and how it is sealed.

  POST /api/move/code   an account that can use the bed asks for a code: good once, for 20 minutes
  GET  /api/move        the code's state, for the page that shows it
  POST /api/move/in     the phone, without an account: the code opens what it sends (home network only)

With `check` in the header nothing changes: the phone hears whether the code fits and what will happen to its bed."""

from __future__ import annotations

import asyncio
import logging
import re
import tempfile
import time
from datetime import datetime
from pathlib import Path

from fastapi import APIRouter, HTTPException, Request
from pydantic import ValidationError

from . import __version__, bed_setup
from . import move as M
from .models import BedLayout, Household
from .sources import default_sim_sources

log = logging.getLogger("embertide.move")
GOOD_S = 20 * 60
DONE = "move_done"                          # the last move taken in, so that a phone that missed the answer can ask again
BEDS = {"orion": "Orion", "sleepme": "Dock Pro", "free-sleep": "Pod", "ha-climate": "bed", "bedjet": "BedJet", "ooler": "OOLER"}


class Invite:
    def __init__(self, code: str, person: str, owner: bool, by: str) -> None:
        self.code, self.person, self.owner, self.by = code, person, owner, by
        self.until = time.monotonic() + GOOD_S

    def good(self) -> bool:
        return time.monotonic() < self.until


def choice_for(bed: dict) -> dict | None:
    """The phone's bed as this server's saved choice (bed_setup). None = this server can't reach that bed by itself."""
    kind, units = bed.get("bed"), bed.get("units") if isinstance(bed.get("units"), dict) else {}
    units = {s: str(units[s])[:255] for s in ("left", "right") if units.get(s)}
    key, url = str(bed.get("key") or "")[:2000], str(bed.get("url") or "")[:300]
    if kind == "orion" and key:
        return {"bed": "orion-cloud", "key": key, **({"serial": str(bed["serial"])[:80]} if bed.get("serial") else {})}
    if kind == "sleepme" and key:
        t = bed.get("trackers") if isinstance(bed.get("trackers"), dict) else {}
        return {"bed": "sleepme", "key": key, "units": units, "trackers": {s: str(v)[:80] for s, v in t.items() if s in ("left", "right") and v}}
    if kind == "free-sleep" and url:
        from .studio_api import ha_origin
        clean = ha_origin(url)
        return {"bed": "free-sleep", "url": clean} if clean else None
    if kind == "ha-climate":
        from .studio_api import ha_entity_ok
        ok = {s: e for s, e in units.items() if e.startswith("climate.") and ha_entity_ok(e)}
        return {"bed": "ha-climate", **ok} if ok else None
    return None


def build_move_router(state) -> APIRouter:
    r = APIRouter(prefix="/api/move")
    state.move = None
    busy = asyncio.Lock()

    def c():
        return state.controller

    def view(p) -> dict:
        m, done = state.move, c().store.get(DONE) or {}
        mine = m is not None and m.good() and (m.by == p.id or p.role == "owner")
        return {"code": m.code if mine else None, "left_s": int(m.until - time.monotonic()) if mine else 0, "person": m.person if mine else None,
                "done": {k: done[k] for k in ("at", "person", "bed", "nights") if k in done} or None}

    def account(request: Request):
        from .auth_api import principal_of
        return principal_of(request)

    @r.get("")
    async def get_state(request: Request):
        return view(account(request))

    @r.post("/code")
    async def make_code(request: Request):
        if state.cfg.demo or state.solo is not None:
            raise HTTPException(404, "Only on your own server.")
        p = account(request)
        people = [x.id for x in c().household.people]
        who = p.person if p.person in people else people[0]
        state.move = Invite(M.new_code(), who, p.role == "owner", p.id)
        return view(p)

    @r.delete("/code")
    async def drop_code(request: Request):
        state.move = None
        return view(account(request))

    # ---------- the phone ----------
    @r.post("/in")
    async def move_in(request: Request):
        from .auth_api import from_home, peer_ip
        peer, heads = request.client.host if request.client else None, {k.lower(): v for k, v in request.headers.items()}
        if not from_home(heads, peer, state.cfg.trust_proxy):
            raise HTTPException(403, "Moving in works on your home network only: use the server's address at home.")
        now, key = time.time(), f"move:{peer_ip(heads, peer, state.cfg)}"
        if state.auth.throttled(key, now, 10, 600):
            raise HTTPException(429, "Too many tries. Wait a few minutes and try again.")
        parts, first, spool, box = M.Parts(), None, None, None
        folder = None if c().store.path == ":memory:" else str(Path(c().store.path).parent)
        async with busy:
            invite = state.move
            try:
                async for data in request.stream():
                    for part in parts.feed(data):
                        if first is None:
                            again = c().store.get(DONE) or {}
                            again = again if again.get("id") == parts.id.hex() else None      # it has moved in already; only our answer got lost
                            if invite is None or not invite.good():
                                if again:
                                    return {"sealed": again["answer"]}
                                raise HTTPException(403, "That code isn't valid any more. Get a new one on your server.")
                            box = M.Box(await asyncio.to_thread(M.key_from, invite.code, parts.id), parts.id)
                            try:
                                first = box.open(part)
                            except M.InvalidTag:
                                if again:
                                    return {"sealed": again["answer"]}
                                state.auth.failed(key, now)
                                raise HTTPException(403, "That code doesn't fit. Check it on your server's page.") from None
                            if again:                                 # asked with a new code: sealed for that one
                                return {"sealed": box.answer(again["say"])}
                            plan = await looked(invite, first)
                            if first.get("check"):
                                return {"sealed": box.answer(plan["say"])}
                            if plan["say"]["bed"]["state"] not in ("ready", "has"):      # nobody would move the bed tonight
                                raise M.MoveError("Your server can't reach the bed yet. Connect it there first.")
                            spool = tempfile.TemporaryFile(dir=folder)   # still sealed: nothing readable reaches the disk before it is checked
                            continue
                        spool.write(len(part).to_bytes(4, "big") + part)
                if first is None or parts.buf:
                    raise HTTPException(422, "Something went wrong on the way. Try again.")
                state.move = None                                # good once
                try:
                    say = await take(invite, first, plan, spool, box, parts.id)
                except BaseException:
                    state.move = invite
                    raise
                return {"sealed": say}
            except (M.MoveError, M.InvalidTag) as e:
                raise HTTPException(422, str(e) or "Something went wrong on the way. Try again.") from None
            finally:
                if spool is not None:
                    spool.close()

    async def looked(invite: Invite, h: dict) -> dict:
        """What will happen, without changing anything."""
        if not isinstance(h, dict) or h.get("v") != 1:
            raise M.MoveError("This server doesn't know that version yet. Update the server, then try again.")
        try:
            theirs = Household.model_validate(h.get("household"))
        except ValidationError:
            raise M.MoveError("This server doesn't know that version yet. Update the server, then try again.") from None
        me = next((p for p in theirs.people if p.id == h.get("person")), None)
        here = next((p for p in c().household.people if p.id == invite.person), None)
        if me is None or here is None:
            raise M.MoveError("The person to move isn't there any more. Get a new code.")
        practice = c().driver.id == "sim" and not bed_setup.set_on_server(state.base_cfg)
        e = c().engines[here.id].s
        if not practice and (e.flash or e.started and e.state != "done"):
            raise M.MoveError("A night is running on your server. Move in the morning, when it is over.")
        bed = await bed_plan(invite, h.get("bed") if isinstance(h.get("bed"), dict) else {}, practice)
        z = c().clock.tz
        now = datetime.now(z)
        try:
            off = abs(int(h.get("utc_offset_s")) - int(now.utcoffset().total_seconds()))
        except (TypeError, ValueError):
            off = 0
        return {"theirs": theirs, "me": me, "practice": practice, "choice": bed.pop("choice", None),
                "say": {"ok": True, "version": __version__, "person": here.name, "bed": bed, "tz": z.key if off else None}}

    async def bed_plan(invite: Invite, bed: dict, practice: bool) -> dict:
        """ready: this server reaches it. has: it has a bed already. Anything else has to be finished here first: the phone
        keeps moving the bed until this server can, so there is no night without either."""
        kind = bed.get("bed")
        if not practice:
            return {"state": "has", "name": c().driver.status().get("name") or c().driver.name}
        name = BEDS.get(kind, "bed")
        if not invite.owner:
            return {"state": "owner", "name": name}
        if kind == "orion" and not bed.get("key"):
            return {"state": "needs_key", "name": name}
        choice = choice_for(bed)
        if choice is None:
            return {"state": "needs_ha", "name": name, "bluetooth": kind in ("bedjet", "ooler")}
        if choice["bed"] == "ha-climate" and not all(bed_setup.ha_access(state.base_cfg, c().store)):
            return {"state": "needs_ha", "name": name, "bluetooth": False}
        from .app import make_driver
        test = await bed_setup.try_bed(bed_setup.with_choice(state.base_cfg, choice, c().store), c().clock, make_driver, min(state.bed_try_s, 20.0))
        if test["ok"]:
            return {"state": "ready", "name": name, "choice": choice}
        return {"state": "needs_key" if kind == "orion" and "refused that key" in (test["error"] or "") else "silent", "name": name, "error": test["error"]}

    async def take(invite: Invite, h: dict, plan: dict, spool, box: M.Box, move_id: bytes) -> str:
        store = c().store
        mine, other = plan["me"], next((p for p in plan["theirs"].people if p.id != plan["me"].id), None)
        house = c().household.model_copy(deep=True)
        here = next(p for p in house.people if p.id == invite.person)
        beside = next((p for p in house.people if p.id != here.id), None)
        who = {mine.id: here.id, **({other.id: beside.id} if other and beside else {})}
        if here.zone != mine.zone and beside is not None:
            beside.zone = here.zone
        here.zone = mine.zone
        here.rhythms, here.persona = mine.rhythms, mine.persona
        keep = {k: getattr(here.settings, k) for k in ("notify", "color", "work_days", "wearable")}
        here.settings = mine.settings.model_copy(update={**keep, "welcomed": True})
        if mine.name.strip().lower() not in ("me", ""):
            here.name = mine.name
        if plan["theirs"].layout.usual == "whole" and beside is not None and not beside.settings.welcomed:
            house.layout = BedLayout(usual="whole", sleeper=here.id)
        spool.seek(0)

        def pieces():
            while head := spool.read(4):
                yield spool.read(int.from_bytes(head, "big"))
        if plan["choice"]:                        # nobody is in the real bed because someone was in the practice one
            c().fresh_nights(*(p for p in (here, beside) if p is not None))
        if plan["practice"] and plan["theirs"].layout.usual != "whole" and beside is not None and not beside.settings.welcomed:
            c().leave_alone(beside.id)            # the phone never touched the other side: neither does this server, until someone sets it up
        clear = [x.id for x in default_sim_sources()] if plan["practice"] and plan["choice"] else None
        done = await asyncio.to_thread(M.take_in, store, pieces(), box, who, clear=clear)
        rows = h.get("kept") if isinstance(h.get("kept"), dict) else {}
        for k, v in rows.items():
            name, _, more = str(k).partition(":*")
            if name in M.KEPT and re.fullmatch(r"(:[\w:.-]{1,60})?", more):
                store.put(f"{name}:{here.id}{more}", v)
        c().reload_household(house)
        bed = plan["say"]["bed"]
        if plan["choice"]:
            store.put(bed_setup.KEY, plan["choice"])
            store.put(bed_setup.HISTORY_KEY, "real")                # the nights that came along are real ones: don't start learning over
        nights = max(0, min(100_000, int(h.get("nights") or 0)))
        say = {**plan["say"], "nights": nights, "restarting": bool(plan["choice"]) and state.restart is not None}
        sealed = box.answer(say)
        store.put(DONE, {"id": move_id.hex(), "at": time.time(), "person": here.id, "bed": bed, "nights": nights, "say": say, "answer": sealed})
        store.event(c().clock.now_ts(), "moved_in", here.id, "phone", bed=bed["state"], nights=nights)
        log.info("someone moved in from a phone: bed %s, %s", bed["state"], ", ".join(f"{v} {k}" for k, v in done.items()))
        if plan["choice"] and state.restart is not None:            # after this answer has gone out
            asyncio.get_running_loop().call_later(1.0, state.restart)
        return sealed

    return r


__all__ = ["build_move_router", "choice_for"]
