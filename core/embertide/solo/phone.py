"""Ember & Tide running inside the phone app: the same core and the same screens, on this phone only.

ET_BED=phone starts it. It listens on this phone's own address (127.0.0.1) and nothing else. Any app on a phone
can open that address, so every page and request needs the key the app made when it started (ET_SOLO_SECRET): the app
opens /open?k=<key> once, which sets it as a cookie. Only the page Orion sends the person back to works without it."""

from __future__ import annotations

import asyncio
import json
import logging
import os
import secrets
from html import escape
from urllib.parse import parse_qs

import httpx

from ..drivers.base import CommandError
from ..drivers.ble import BleError
from ..drivers.orion_cloud import API
from . import beds, leave, newer
from .bed import SoloBed
from .ha_signin import HaLink, HaSignIn
from .keeper import SETUP, Keeper
from .live import LiveKeeper, PhoneBed
from .planner import OWN
from .practice import PracticeOrion
from .setup import clean, restore
from .signin import AUTH, AUTHORIZE, OrionSignIn, SignInNeeded

log = logging.getLogger("embertide.solo")
PRACTICE = "solo_practice"
PRACTICE_KEY = "os_practice"
CALLBACK = "/orion/callback"
HA_CALLBACK = "/ha/callback"
RADIO = None                                 # this phone's Bluetooth, set by the app before the core starts (solo_boot.py)
COOKIE = "et_solo"


class Switch(httpx.AsyncBaseTransport):
    """Orion over the internet, or the practice bed inside this phone."""

    def __init__(self) -> None:
        self.real = httpx.AsyncHTTPTransport(retries=1)
        self.practice: PracticeOrion | None = None

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        return await (self.practice or self.real).handle_async_request(request)

    async def aclose(self) -> None:
        await self.real.aclose()


class SoloPhone:
    def __init__(self, cfg, store, clock) -> None:
        self.cfg, self.store, self.clock = cfg, store, clock
        self.link = Switch()
        # other addresses only for trying the app against a pretend Orion on a computer
        self.env = env = os.environ
        api, auth = env.get("ET_ORION_API") or API, env.get("ET_ORION_AUTH") or AUTH
        page = env.get("ET_ORION_AUTHORIZE") or AUTHORIZE
        self.auth = OrionSignIn(store, now=clock.now_ts, transport=self.link, auth=auth, authorize=page, resource=api)
        self.bed = SoloBed(self.auth, api=api, transport=self.link, now=clock.now_ts)
        self.driver = PhoneBed(self.bed)               # what the rest of the core talks to: Orion until another bed is chosen
        self.net: httpx.AsyncBaseTransport | None = None      # (tests: a pretend home network)
        self.hosts: list[str] | None = None                   # (tests: where to look for a bed instead of on this Wi-Fi)
        self.reach = None
        self.plugged: bool | None = None                      # on the charger? told by the app from another thread
        self.ble = RADIO                                 # this phone's Bluetooth, given by the app (drivers/ble.py)
        self.ha = HaSignIn(store, clock.now_ts, transport=_Out(self))
        self.move_retry = 0.0
        self.keeper: Keeper | LiveKeeper | None = None
        self.controller = None
        self.signed_in_at = 0.0
        self._task: asyncio.Task | None = None
        self.on_signed_in = None                       # the app brings itself back to the front
        if store.get(PRACTICE):
            self._practice_bed()
        if self.kind != "orion":
            try:
                self.driver = PhoneBed(beds.make(self.choice, self))
            except (CommandError, KeyError, ValueError) as e:      # what was saved can't be used any more: set up again
                log.warning("the saved bed can't be used: %s", type(e).__name__)
                store.put(SETUP, {**self.setup, "on": False})

    # ---------- which bed ----------
    @property
    def setup(self) -> dict:
        return self.store.get(SETUP) or {}

    @property
    def choice(self) -> dict | None:
        """The bed chosen last: in use once it is set up, before that only being connected. None = Orion."""
        c = self.store.get(beds.CHOICE)
        return c if isinstance(c, dict) and c.get("bed") in beds.LIVE else None

    @property
    def kind(self) -> str:
        """The kind of bed in use."""
        s, c = self.setup, self.choice
        return c["bed"] if c and s.get("on") and s.get("bed") == c["bed"] else "orion"

    @property
    def moved(self) -> dict | None:
        """Where this phone's bed went, once a server looks after it (leave.py)."""
        return self.store.get(leave.MOVED)

    def phone_view(self, now: float) -> dict:
        m = self.moved
        if m is None:
            return self.keeper.phone_view(now)
        return {"on": not m["left"], "awake": not m["left"], "next_look_s": 60, "line": "Handing your bed to your server"}

    def out(self) -> httpx.AsyncBaseTransport:
        return _Out(self)

    def ha_link(self) -> httpx.AsyncBaseTransport:
        return HaLink(self.ha, self.out())

    def radio(self):
        return _Radio(self)

    async def use(self, choice: dict | None, driver=None) -> None:
        """Look after this bed from now on (None = Orion). `driver`: the one it was tried with, which already knows the bed."""
        p = self.controller.presence
        p.stale_s, p.bin_min, p.own = self._presence
        if choice is None:
            await self.driver.use(self.bed)
            self.keeper = Keeper(self.controller, self.bed)
        else:
            await self.driver.use(driver or beds.make(choice, self))
            self.keeper = beds.keeper_for(choice, self.controller, self.driver, self)
        self.controller.refresh_bed_range()

    def forget_choice(self) -> None:
        s = {k: v for k, v in self.setup.items() if k not in ("bed", "start_by", "feels_you")}
        if self.choice and any(k in s for k in OWN):           # let go of while out of reach: it still runs our plan, so its own is kept
            s["own_of"] = beds.which(self.choice)
        self.store.put(beds.CHOICE, None)
        self.store.put(SETUP, s or None)

    async def drop_bed(self) -> None:
        """This phone no longer looks after its bed (another kind than Orion's). Forgotten first: letting go of one that
        doesn't answer takes a while, and until then the setup would think it is still being connected."""
        self.forget_choice()
        await self.use(None)
        await self.ha.sign_out()

    async def turn_off(self) -> None:
        """The sides this phone looked after, before it lets go of a bed it moved itself."""
        f = self.driver.latest()
        for s in self.setup.get("sides") or []:
            if f is not None and s in f.zones and f.zones[s].on:
                await self.driver.inner.set_zone(s, on=False)

    def attach(self, controller) -> None:
        self.controller = controller
        p = controller.presence
        self._presence = (p.stale_s, p.bin_min, p.own)
        if self.kind == "orion":
            self.keeper = Keeper(controller, self.bed)
        else:
            self.keeper = beds.keeper_for(self.choice, controller, self.driver, self)
        restore(controller, self.keeper, self.bed)
        self.driver.parked = self.moved is not None

    async def start(self) -> None:
        self._task = asyncio.create_task(self._run())
        self._newer = asyncio.create_task(newer.keep_looking(self.store, self.clock))

    async def stop(self) -> None:
        if self._task:
            self._task.cancel()
            self._newer.cancel()
        if self.driver.inner is not self.bed:
            await self.bed.stop()
        await self.auth.close()
        await self.ha.close()

    async def _run(self) -> None:
        while True:
            try:
                now = self.clock.now_ts()
                self.controller.tick_s = 1.0 if self.keeper.open_until > now or not self.keeper.on() else 4.0
                if self.plugged is not None:
                    self.charger(self.plugged)
                if self.moved is None:
                    await self.keeper.sync(now)
                elif now >= self.move_retry:
                    await leave.let_go(self)
            except asyncio.CancelledError:
                raise
            except Exception:  # noqa: BLE001  (one bad round must never end the night)
                log.exception("looking after the plan failed")
            await asyncio.sleep(1.0 if self.keeper.open_until > self.clock.now_ts() else 4.0)

    def redirect_uri(self) -> str:
        return f"http://localhost:{self.cfg.port}{CALLBACK}"

    def ha_redirect(self) -> str:
        return f"http://localhost:{self.cfg.port}{HA_CALLBACK}"

    def practice(self) -> None:
        """The pretend bed: nothing leaves this phone, and nothing of it stays (`leave_practice`)."""
        if self.link.practice is None:
            self.store.put(PRACTICE, {**self.store.mark(self.clock.now_ts()), "setup": self.setup})
        self._practice_bed()

    def _practice_bed(self) -> None:
        p = PracticeOrion(self.clock, tz=self.clock.tz.key)
        p.keys[PRACTICE_KEY] = "user-a"
        self.link.practice = p
        self.auth.use_key(PRACTICE_KEY)
        self._other_bed()

    def _other_bed(self) -> None:
        self.bed._device_id = self.bed._frame = None
        self.bed.serial = None

    async def leave_practice(self) -> None:
        """The real Orion from here on. No round may be half-way: its steps were meant for the practice bed."""
        if self.link.practice is None:
            return
        async with self.keeper.turn:
            self.keeper.forget()
            self.link.practice = None
            self._other_bed()
            self.bed._asked.clear()                                  # none of it reached Orion, whose limit this counts for
            mark = self.store.get(PRACTICE)
            self.store.put(PRACTICE, None)
            clean(self.controller)
            self.store.put(SETUP, None)
            if isinstance(mark, dict):
                self.store.back_to(mark)
                self.store.put(SETUP, mark.get("setup") or None)     # (what an own bed had before, when it still has to get it back)

    def seen(self) -> None:
        """Someone is using the app right now."""
        if self.keeper is not None:
            self.keeper.open_until = max(self.keeper.open_until, self.clock.now_ts() + 45)

    async def ha_finish(self, q: dict) -> str | None:
        """Home Assistant sent the person back. Returns what went wrong, or None."""
        try:
            await self.ha.finish(q)
        except SignInNeeded as e:
            return str(e)
        if self.on_signed_in:
            self.on_signed_in()
        return None

    def charger(self, on: bool) -> None:
        """The phone was put on its charger, or taken off."""
        if isinstance(self.keeper, LiveKeeper):
            self.keeper.charger(on, self.clock.now_ts())

    async def finish(self, q: dict) -> str | None:
        """Orion sent the person back. Returns what went wrong, or None."""
        try:
            await self.auth.finish(q)
        except SignInNeeded as e:
            return str(e)
        self.signed_in_at = self.clock.now_ts()
        await self.leave_practice()
        self.keeper.retry_at = 0.0
        if self.on_signed_in:
            self.on_signed_in()
        return None


class _Out(httpx.AsyncBaseTransport):
    """The way to the home network and the internet, made when it is first used."""

    def __init__(self, phone: SoloPhone) -> None:
        self.phone, self._own = phone, None

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        if self.phone.net is not None:
            return await self.phone.net.handle_async_request(request)
        if self._own is None:
            self._own = httpx.AsyncHTTPTransport(retries=1)
        return await self._own.handle_async_request(request)

    async def aclose(self) -> None:
        own, self._own = self._own, None
        if own is not None:
            await own.aclose()


class _Radio:
    """The phone's Bluetooth, which the app may hand in after the bed was loaded."""

    def __init__(self, phone: SoloPhone) -> None:
        self.phone = phone

    def __getattr__(self, name: str):
        ble = self.phone.ble
        if ble is None:
            raise BleError("This phone's Bluetooth isn't ready")
        return getattr(ble, name)


class SoloGuard:
    """Nobody but this phone's own app gets in (see the module text)."""

    def __init__(self, app, state, port: int) -> None:
        self.app, self.state = app, state
        self.secret = os.environ.get("ET_SOLO_SECRET") or secrets.token_urlsafe(32)
        self.hosts = {f"127.0.0.1:{port}", f"localhost:{port}"}

    async def __call__(self, scope, receive, send):
        if scope["type"] not in ("http", "websocket"):
            return await self.app(scope, receive, send)
        h = {k.decode("latin-1").lower(): v.decode("latin-1") for k, v in scope.get("headers", [])}
        if h.get("host", "") not in self.hosts:              # another name pointing at this address
            return await _say(scope, send, 403, "Not from this phone.")
        path = scope.get("path", "")
        if path == "/healthz":
            return await self.app(scope, receive, send)
        q = {k: v[0] for k, v in parse_qs(scope.get("query_string", b"").decode("latin-1")).items()}
        if scope["type"] == "http" and path in (CALLBACK, HA_CALLBACK):
            phone = getattr(self.state, "solo", None)
            wrong = "Ember & Tide is still starting. Try again in a moment." if phone is None else \
                await (phone.finish(q) if path == CALLBACK else phone.ha_finish(q))
            return await _page(send, wrong)
        if scope["type"] == "http" and path == "/open" and secrets.compare_digest(q.get("k", ""), self.secret):
            cookie = f"{COOKIE}={self.secret}; Path=/; HttpOnly; SameSite=Strict"
            await send({"type": "http.response.start", "status": 303, "headers": [(b"location", b"/"), (b"set-cookie", cookie.encode()),
                                                                                  (b"cache-control", b"no-store")]})
            return await send({"type": "http.response.body", "body": b""})
        have = next((c.strip()[len(COOKIE) + 1:] for c in h.get("cookie", "").split(";") if c.strip().startswith(COOKIE + "=")), "")
        if not secrets.compare_digest(have, self.secret):
            return await _say(scope, send, 403, "Open Ember & Tide from its icon on this phone.")
        phone = getattr(self.state, "solo", None)
        if phone is not None and path.startswith("/api"):
            phone.seen()
            if scope.get("method") in ("POST", "PUT", "PATCH", "DELETE") and path.startswith("/api/people/") and phone.keeper is not None and phone.keeper.rival:
                return await _say(scope, send, 409, json.dumps({"detail": "Another phone looks after your side. Tap Use this phone first."}), "application/json")
        return await self.app(scope, receive, send)


async def _say(scope, send, status: int, text: str, kind: str = "text/plain; charset=utf-8") -> None:
    if scope["type"] == "websocket":
        await send({"type": "websocket.close", "code": 4401, "reason": text})
        return
    await send({"type": "http.response.start", "status": status, "headers": [(b"content-type", kind.encode())]})
    await send({"type": "http.response.body", "body": text.encode()})


async def _page(send, wrong: str | None) -> None:
    """What the browser shows after Orion's page: go back to the app."""
    title = "You're signed in" if not wrong else "That didn't work"
    text = "Go back to Ember &amp; Tide to finish." if not wrong else escape(wrong)
    html = f"""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Ember &amp; Tide</title><style>body{{margin:0;min-height:100vh;display:grid;place-items:center;background:#100e12;color:#f3ece3;
font:18px/1.5 system-ui,sans-serif;text-align:center}}main{{padding:24px;max-width:24rem}}h1{{font-size:28px;margin:0 0 8px}}a{{display:block;
margin-top:28px;padding:16px;border-radius:14px;background:#e2a878;color:#1b1512;text-decoration:none;font-weight:600}}</style>
<main><h1>{title}</h1><p>{text}</p><a href="embertide-solo://back">Back to Ember &amp; Tide</a></main></html>"""
    await send({"type": "http.response.start", "status": 200 if not wrong else 400, "headers": [
        (b"content-type", b"text/html; charset=utf-8"), (b"cache-control", b"no-store"), (b"referrer-policy", b"no-referrer"),
        (b"x-frame-options", b"DENY"), (b"content-security-policy", b"default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'")]})
    await send({"type": "http.response.body", "body": html.encode()})


def is_set_up(store) -> bool:
    return bool((store.get(SETUP) or {}).get("on"))
