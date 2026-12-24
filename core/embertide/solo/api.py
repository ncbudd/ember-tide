"""What the phone's own setup screen and settings use (/api/solo). In every other install GET says {"solo": false}."""

from __future__ import annotations

import httpx
from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

from .. import move as M
from ..drivers.base import CommandError
from ..drivers.orion_cloud import _RateLimited, _why
from . import beds, leave, newer
from . import setup as S
from .find import find as find_beds
from .live import LiveKeeper
from .planner import SETUP
from .signin import SignInNeeded

HM = r"^([01]\d|2[0-3]):[0-5]\d$"


class KeyBody(BaseModel):
    key: str = Field(min_length=8, max_length=400)


class ConnectBody(BaseModel):
    bed: str = Field(pattern="^(sleepme|free-sleep|ha-climate|bedjet|ooler)$")
    key: str = Field("", max_length=2000)
    url: str = Field("", max_length=300)


class ReconnectBody(BaseModel):
    key: str = Field("", max_length=2000)
    url: str = Field("", max_length=300)


class StartByBody(BaseModel):
    start_by: str = Field(pattern="^(in_bed|charger|bedtime)$")


class GiveBackBody(BaseModel):
    anyway: bool = False               # the bed can't be reached any more: only stop looking after it here


class MoveBody(BaseModel):
    url: str = Field(max_length=300)
    code: str = Field(max_length=40)
    key: str = Field("", max_length=400)               # an Orion key for the server, when this phone uses Orion's sign-in


class StartBody(BaseModel):
    feel: str = Field("keep", pattern="^(keep|hot|cold|between)$")
    serial: str | None = Field(None, max_length=80)
    sides: list[str] | None = Field(None, max_length=2)
    name: str = Field("", max_length=40)
    start_on_presence: bool = True
    # beds the phone moves itself
    unit: str | None = Field(None, max_length=255)              # the dock, thermostat or Bluetooth address of your side
    unit2: str | None = Field(None, max_length=255)             # ... and of the other one, when the whole bed is yours
    tracker: str | None = Field(None, max_length=80)
    bed: str = Field("22:15", pattern=HM)
    wake: str = Field("06:30", pattern=HM)
    late_bed: str | None = Field(None, pattern=HM)              # Friday and Saturday night
    late_wake: str | None = Field(None, pattern=HM)
    start_by: str = Field("bedtime", pattern="^(in_bed|charger|bedtime)$")
    degrees: str | None = Field(None, pattern="^[CF]$")


def _address(raw: str, port: int, example: str) -> str:
    """What the person typed as a full address on the home network."""
    from urllib.parse import urlsplit

    from ..studio_api import ha_origin
    raw = raw.strip()
    url = ha_origin(raw if "://" in raw else f"http://{raw}") if raw else None
    if not url:
        raise HTTPException(422, f"Enter the address, for example {example}")
    return url if urlsplit(url).port or url.startswith("https://") else f"{url}:{port}"


def build_solo_router(state) -> APIRouter:
    r = APIRouter(prefix="/api/solo")

    def solo():
        p = getattr(state, "solo", None)
        if p is None:
            raise HTTPException(404, "Only in the app that runs without a server.")
        return p

    async def ask(coro, refused: str = "Orion didn't accept that. Sign in again, or check the key."):
        """Orion's or the network's trouble as one plain sentence."""
        try:
            return await coro
        except (SignInNeeded, S.SetupError) as e:
            raise HTTPException(409, str(e)) from None
        except _RateLimited:
            raise HTTPException(503, "Orion asked to slow down. Try again in a minute.") from None
        except httpx.HTTPStatusError as e:
            if e.response.status_code == 401:
                raise HTTPException(409, refused) from None
            raise HTTPException(502, f"Orion had a problem ({_why(e)}). Try again.") from None
        except httpx.HTTPError:
            raise HTTPException(503, "Couldn't reach Orion. Check the internet on this phone.") from None
        except CommandError as e:
            raise HTTPException(409, str(e)[:240]) from None

    def view(p) -> dict:
        s, now, kind = p.keeper.setup, p.clock.now_ts(), p.kind
        st = p.driver.status()
        on = p.keeper.on()
        how = p.auth.how() if kind == "orion" else "sign_in" if kind == "ha-climate" else "key" if kind == "sleepme" else "direct"
        ended = p.auth.ended() if kind == "orion" else kind == "ha-climate" and not p.ha.saved or kind == "sleepme" and "refused" in (st["detail"] or "")
        draft = p.choice["bed"] if p.choice and not on else None
        m = p.moved
        gone = m and {"url": m["url"], "at": m["at"], "left": m["left"], "person": m["say"].get("person"), "nights": m["say"].get("nights") or 0}
        return {"solo": True, "moved": gone, "set_up": on, "asleep": on and leave.sleeping(p), "how": how, "ended": ended, "practice": p.link.practice is not None,
                "sides": s.get("sides") or [], "timezone": s.get("tz"), "feel": s.get("feel"), "intelligence": bool(s.get("intelligence")),
                "bed": {"online": st["online"], "detail": st["detail"], "kind": kind, "name": beds.NAMES[kind], "keeps_plan": kind in beds.KEEPS_PLAN,
                        "feels_you": kind == "orion" or bool(s.get("feels_you")), "start_by": s.get("start_by") or "in_bed"},
                "connecting": draft and {"bed": draft, "ready": draft != "ha-climate" or bool(p.ha.saved)}, "bluetooth": p.ble is not None,
                "plan": p.keeper.view(now), "app": newer.view(p.store)}

    def not_in_use(p) -> None:
        if p.keeper.on() and not (p.kind == "orion" and p.link.practice is not None):
            raise HTTPException(409, "This phone already looks after a bed. Give that one back first.")

    @r.get("")
    async def get_state():
        p = getattr(state, "solo", None)
        return {"solo": False} if p is None or p.keeper is None else view(p)

    @r.post("/check-version")
    async def check_version():
        """Is there a newer version of this app, now?"""
        p = solo()
        try:
            await newer.look_now(p.store, p.clock.now_ts(), p.out())
        except (httpx.HTTPError, ValueError) as e:
            gone = isinstance(e, httpx.TransportError)
            raise HTTPException(503, "Couldn't look for a new version. Check this phone's internet." if gone else "Couldn't look for a new version right now. Try again later.") from None
        return view(p)

    # ---------- Orion ----------
    @r.post("/sign-in")
    async def sign_in():
        p = solo()
        if p.kind != "orion":
            if p.kind != "ha-climate":
                raise HTTPException(409, "This phone already looks after a bed. Give that one back first.")
            return {"url": p.ha.begin(p.choice["url"], p.ha_redirect())}      # Home Assistant signed this phone out
        if p.link.practice is not None:
            await p.leave_practice()
            p.auth.use_key("")
        p.store.put(beds.CHOICE, None)
        return {"url": await ask(p.auth.begin(p.redirect_uri()))}

    @r.post("/key")
    async def key(b: KeyBody):
        p = solo()
        if p.kind != "orion":
            not_in_use(p)
        if not b.key.strip().startswith("os_"):
            raise HTTPException(422, "Orion keys start with os_. Copy the whole key from docs.orionsleep.com/api-keys.")
        await p.leave_practice()
        p.store.put(beds.CHOICE, None)
        p.auth.use_key(b.key)
        try:
            await ask(p.bed.call("GET", "/v1/devices"), "Orion didn't accept that key. Copy the whole key, or make a new one.")
        except HTTPException:
            p.auth.use_key("")                         # a key that doesn't work isn't kept
            raise
        return view(p)

    @r.post("/practice")
    async def practice():
        p = solo()
        if p.keeper.on() and p.link.practice is None:
            raise HTTPException(409, "Give your bed back first.")
        p.store.put(beds.CHOICE, None)
        p.practice()
        return view(p)

    # ---------- the other beds ----------
    @r.post("/connect")
    async def connect(b: ConnectBody):
        """The first contact with a bed the phone moves itself: check what the person gave, and say what is there."""
        p = solo()
        not_in_use(p)
        choice: dict = {"bed": b.bed}
        if b.bed == "sleepme":
            choice["key"] = "".join(b.key.split())
            if len(choice["key"]) < 8:
                raise HTTPException(422, "Paste the token first.")
        elif b.bed == "free-sleep":
            choice["url"] = _address(b.url, 3000, "192.168.1.60")
        elif b.bed == "ha-climate":
            choice["url"] = _address(b.url, 8123, "homeassistant.local")
            await _reach_ha(p, choice["url"])
        seen = None if b.bed == "ha-climate" else await looked(p, choice)
        await p.leave_practice()
        if p.auth.how():
            await p.auth.sign_out()
        p.store.put(beds.CHOICE, choice)
        if b.bed == "ha-climate":
            return {**view(p), "url": p.ha.begin(choice["url"], p.ha_redirect())}
        return {**view(p), "look": seen}

    async def looked(p, choice: dict) -> dict:
        seen = await ask(beds.look(choice, p))
        for x in seen["beds"]:                          # a bed that blows air starts from other temperatures
            x["feels"] = S.feels(choice["bed"] == "bedjet" or x.pop("air", False))
        return seen

    @r.get("/find")
    async def find(bed: str):
        """Look for a Pod, Home Assistant or an Ember & Tide server on the Wi-Fi this phone is on."""
        p = solo()
        if bed not in ("free-sleep", "ha-climate", "server"):
            raise HTTPException(422, "Pick one of the beds.")
        return {"found": await find_beds(bed, p.out(), p.hosts, *([p.reach] if p.reach else []))}

    @r.post("/reconnect")
    async def reconnect(b: ReconnectBody):
        """The bed in use got a new token or moved to another address. Everything else stays."""
        p = solo()
        kind, choice = p.kind, dict(p.choice or {})
        if kind == "sleepme":
            choice["key"] = "".join(b.key.split())
            if len(choice["key"]) < 8:
                raise HTTPException(422, "Paste the token first.")
        elif kind == "free-sleep":
            choice["url"] = _address(b.url, 3000, "192.168.1.60")
        elif kind == "ha-climate":
            choice["url"] = _address(b.url, 8123, "homeassistant.local")
            await _reach_ha(p, choice["url"])
            if p.ha.saved:
                p.ha.moved(choice["url"])
        else:
            raise HTTPException(409, "There is nothing to change for this bed.")
        if kind != "ha-climate":
            await ask(beds.look(choice, p))
        p.store.put(beds.CHOICE, choice)
        async with p.keeper.turn:
            await p.use(choice)
        await p.driver.inner._poll_once()
        return view(p)

    @r.post("/start-by")
    async def start_by(b: StartByBody):
        """How the night begins, for a bed the phone moves itself."""
        p = solo()
        if not isinstance(p.keeper, LiveKeeper) or b.start_by == "in_bed" and not p.setup.get("feels_you"):
            raise HTTPException(409, "This bed can't tell when you get in.")
        p.store.put(SETUP, {**p.setup, "start_by": b.start_by})
        h = p.controller.household.model_copy(deep=True)
        for x in h.people:
            for rh in x.rhythms:
                rh.schedule.start_on_presence = b.start_by == "in_bed"
        p.controller.reload_household(h)
        return view(p)

    async def _reach_ha(p, url: str) -> None:
        try:
            async with httpx.AsyncClient(timeout=8.0, transport=p.out()) as http:
                r = await http.get(url + "/auth/providers")
            if r.status_code not in (200, 401, 403) or "json" not in r.headers.get("content-type", ""):
                raise HTTPException(409, "Something answers there, but it isn't Home Assistant. Check the address.")
        except httpx.HTTPError:
            raise HTTPException(409, "Can't find Home Assistant there. Check the address, and that this phone is on your home Wi-Fi.") from None

    @r.get("/look")
    async def look():
        p = solo()
        if p.choice and not p.keeper.on():
            return {"usual": None, "units": None, "timezone": None, "away": False, "intelligence": False, **await looked(p, p.choice)}
        out = await ask(S.look(p.bed))
        week = [n for w in out.pop("week") if (n := S._night(w))]
        usual = max(week, key=week.count) if week else None
        for x in out["beds"]:
            x["feels"] = S.feels()
        return {**out, "usual": usual}

    @r.post("/start")
    async def start(b: StartBody):
        p = solo()
        if p.choice and p.keeper.on():
            return view(p)                              # asked again after a lost answer: it runs already
        if p.choice:
            sides = sorted(set(b.sides or [])) or (["left", "right"] if b.unit2 else ["left"])
            units = {} if p.choice["bed"] == "free-sleep" else dict(zip(sides, [u for u in (b.unit, b.unit2) if u], strict=False))
            if p.choice["bed"] != "free-sleep" and len(units) != len(sides):
                raise HTTPException(422, "Pick your bed first.")
            await ask(S.start_live(p, units=units, sides=sides, feel="between" if b.feel == "keep" else b.feel, bed=b.bed, wake=b.wake, late_bed=b.late_bed,
                                   late_wake=b.late_wake, start_by=b.start_by, degrees=b.degrees, name=b.name, tracker=b.tracker))
        else:
            await ask(S.start(p.controller, p.keeper, p.bed, feel=b.feel, serial=b.serial, sides=b.sides, name=b.name,
                              start_on_presence=b.start_on_presence, degrees=b.degrees))
            await p.bed.poll_once()
        await p.controller.tick()
        await p.keeper.sync(p.clock.now_ts())
        return view(p)

    # ---------- letting go ----------
    @r.post("/give-back")
    async def give_back(b: GiveBackBody | None = None):
        p = solo()
        if b is not None and b.anyway:
            async with p.keeper.turn:
                p.keeper.forget()
            if p.choice is not None or p.driver.inner is not p.bed:
                await p.drop_bed()
            return view(p)
        if p.kind == "orion":
            await ask(S.give_back(p.keeper, p.bed))
            return view(p)
        async with p.keeper.turn:
            try:
                await p.turn_off()
                await p.keeper.let_go()
            except (httpx.HTTPError, CommandError):
                raise HTTPException(503, f"Can't reach your {beds.NAMES[p.kind]} right now. Try again when it answers.") from None
        await p.drop_bed()
        return view(p)

    # ---------- moving to a server ----------
    def can_move(p, b: MoveBody) -> str:
        if p.moved is not None:
            raise HTTPException(409, "Your bed is on your server already.")
        if not p.keeper.on() or p.link.practice is not None:
            raise HTTPException(409, "Set up your bed here first. With the practice bed there is nothing to move.")
        if len(M.clean_code(b.code)) != 8:
            raise HTTPException(422, "The code has 8 letters and numbers. It's on your server's page.")
        if b.key.strip() and not b.key.strip().startswith("os_"):
            raise HTTPException(422, "Orion keys start with os_. Copy the whole key from docs.orionsleep.com/api-keys.")
        return _address(b.url, 8790, "192.168.1.20")

    @r.post("/move/check")
    async def move_check(b: MoveBody):
        """Ask the server whether everything fits. Nothing changes."""
        p = solo()
        url = can_move(p, b)
        try:
            return {**await leave.send(p, url, b.code, b.key.strip(), check=True), "nights": leave.nights(p), "asleep": leave.sleeping(p)}
        except M.MoveError as e:
            raise HTTPException(409, str(e)) from None

    @r.post("/move")
    async def move(b: MoveBody):
        p = solo()
        url = can_move(p, b)
        if leave.sleeping(p):
            raise HTTPException(409, "Your night is running. Move in the morning, when it is over.")
        try:
            await leave.move(p, url, b.code, b.key.strip())
        except M.MoveError as e:
            raise HTTPException(409, str(e)) from None
        return view(p)

    @r.post("/move/stay")
    async def move_stay():
        """This phone looks after a bed again, from the start."""
        p = solo()
        if p.moved is None or not p.moved["left"]:
            raise HTTPException(409, "Your bed isn't handed over yet. Try again in a minute.")
        await leave.stay(p)
        return view(p)

    @r.post("/sign-out")
    async def sign_out():
        p = solo()
        if p.keeper.on():
            raise HTTPException(409, "Give the bed back first.")
        await p.auth.sign_out()
        await p.ha.sign_out()
        p.forget_choice()
        await p.leave_practice()
        return view(p)

    @r.post("/take-over")
    async def take_over():
        p = solo()
        if p.kind == "orion":
            async with p.keeper.turn:
                p.keeper.take_over()
        await p.keeper.sync(p.clock.now_ts())
        return view(p)
    return r
