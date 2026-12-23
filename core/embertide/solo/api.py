"""What the phone's own setup screen and settings use (/api/solo). In every other install GET says {"solo": false}."""

from __future__ import annotations

import httpx
from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

from ..drivers.base import CommandError
from ..drivers.orion_cloud import _RateLimited, _why
from . import setup as S
from .signin import SignInNeeded


class KeyBody(BaseModel):
    key: str = Field(min_length=8, max_length=400)


class StartBody(BaseModel):
    feel: str = Field("keep", pattern="^(keep|hot|cold|between)$")
    serial: str | None = Field(None, max_length=80)
    sides: list[str] | None = Field(None, max_length=2)
    name: str = Field("", max_length=40)
    start_on_presence: bool = True


def build_solo_router(state) -> APIRouter:
    r = APIRouter(prefix="/api/solo")

    def solo():
        p = getattr(state, "solo", None)
        if p is None:
            raise HTTPException(404, "Only in the app that runs without a server.")
        return p

    async def ask(coro):
        """Orion's or the network's trouble as one plain sentence."""
        try:
            return await coro
        except (SignInNeeded, S.SetupError) as e:
            raise HTTPException(409, str(e)) from None
        except _RateLimited:
            raise HTTPException(503, "Orion asked to slow down. Try again in a minute.") from None
        except httpx.HTTPStatusError as e:
            if e.response.status_code == 401:
                raise HTTPException(409, "Orion didn't accept that. Sign in again, or check the key.") from None
            raise HTTPException(502, f"Orion had a problem ({_why(e)}). Try again.") from None
        except httpx.HTTPError:
            raise HTTPException(503, "Couldn't reach Orion. Check the internet on this phone.") from None
        except CommandError as e:
            raise HTTPException(409, str(e)[:200]) from None

    def view(p) -> dict:
        s, now = p.keeper.setup, p.clock.now_ts()
        st = p.bed.status()
        return {"solo": True, "set_up": p.keeper.on(), "how": p.auth.how(), "ended": p.auth.ended(), "practice": p.link.practice is not None,
                "sides": s.get("sides") or [], "timezone": s.get("tz"), "feel": s.get("feel"), "intelligence": bool(s.get("intelligence")),
                "bed": {"online": st["online"], "detail": st["detail"]}, "plan": p.keeper.view(now)}

    @r.get("")
    async def get_state():
        p = getattr(state, "solo", None)
        return {"solo": False} if p is None or p.keeper is None else view(p)

    @r.post("/sign-in")
    async def sign_in():
        p = solo()
        if p.link.practice is not None:
            p.practice(False)
            p.auth.use_key("")
        return {"url": await ask(p.auth.begin(p.redirect_uri()))}

    @r.post("/key")
    async def key(b: KeyBody):
        p = solo()
        if not b.key.strip().startswith("os_"):
            raise HTTPException(422, "Orion keys start with os_. Copy the whole key from docs.orionsleep.com/api-keys.")
        if p.link.practice is not None:
            p.practice(False)
        p.auth.use_key(b.key)
        try:
            await ask(p.bed.call("GET", "/v1/devices"))
        except HTTPException:
            p.auth.use_key("")                         # a key that doesn't work isn't kept
            raise
        return view(p)

    @r.post("/practice")
    async def practice():
        p = solo()
        if p.keeper.on() and p.link.practice is None:
            raise HTTPException(409, "Give your bed back to Orion first.")
        p.practice(True)
        return view(p)

    @r.get("/look")
    async def look():
        p = solo()
        out = await ask(S.look(p.bed))
        week = [n for w in out.pop("week") if (n := S._night(w))]
        usual = max(week, key=week.count) if week else None
        return {**out, "usual": usual}

    @r.post("/start")
    async def start(b: StartBody):
        p = solo()
        await ask(S.start(p.controller, p.keeper, p.bed, feel=b.feel, serial=b.serial, sides=b.sides, name=b.name,
                          start_on_presence=b.start_on_presence))
        await p.bed.poll_once()
        await p.controller.tick()
        await p.keeper.sync(p.clock.now_ts())
        return view(p)

    @r.post("/give-back")
    async def give_back():
        p = solo()
        await ask(S.give_back(p.keeper, p.bed))
        return view(p)

    @r.post("/sign-out")
    async def sign_out():
        p = solo()
        if p.keeper.on():
            raise HTTPException(409, "Give the bed back to Orion first.")
        await p.auth.sign_out()
        if p.link.practice is not None:
            p.practice(False)
        return view(p)

    @r.post("/take-over")
    async def take_over():
        p = solo()
        p.keeper.rival, p.keeper.fresh, p.keeper.audited = False, True, 0.0
        await p.keeper.sync(p.clock.now_ts())
        return view(p)
    return r
