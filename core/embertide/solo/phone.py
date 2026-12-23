"""Ember & Tide running inside the phone app: the same core and the same screens, on this phone only.

ET_BED=orion-solo starts it. It listens on this phone's own address (127.0.0.1) and nothing else. Any app on a phone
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

from ..drivers.orion_cloud import API
from .bed import SoloBed
from .keeper import SETUP, Keeper
from .practice import PracticeOrion
from .setup import restore
from .signin import AUTH, AUTHORIZE, OrionSignIn, SignInNeeded

log = logging.getLogger("embertide.solo")
PRACTICE = "solo_practice"
PRACTICE_KEY = "os_practice"
CALLBACK = "/orion/callback"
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
        api, auth = os.environ.get("ET_ORION_API") or API, os.environ.get("ET_ORION_AUTH") or AUTH
        page = os.environ.get("ET_ORION_AUTHORIZE") or AUTHORIZE
        self.auth = OrionSignIn(store, now=clock.now_ts, transport=self.link, auth=auth, authorize=page, resource=api)
        self.bed = SoloBed(self.auth, api=api, transport=self.link, now=clock.now_ts)
        self.keeper: Keeper | None = None
        self.controller = None
        self.signed_in_at = 0.0
        self._task: asyncio.Task | None = None
        self.on_signed_in = None                       # the app brings itself back to the front
        if store.get(PRACTICE):
            self.practice(True)

    def attach(self, controller) -> None:
        self.controller = controller
        self.keeper = Keeper(controller, self.bed)
        restore(controller, self.keeper, self.bed)
        if self.keeper.on() and self.link.practice is not None:
            self.link.practice.week = {**self.link.practice.week}

    async def start(self) -> None:
        self._task = asyncio.create_task(self._run())

    async def stop(self) -> None:
        if self._task:
            self._task.cancel()
        await self.auth.close()

    async def _run(self) -> None:
        while True:
            try:
                now = self.clock.now_ts()
                self.controller.tick_s = 1.0 if self.keeper.open_until > now or not self.keeper.on() else 4.0
                await self.keeper.sync(now)
            except asyncio.CancelledError:
                raise
            except Exception:  # noqa: BLE001  (one bad round must never end the night)
                log.exception("keeping the plan at Orion failed")
            await asyncio.sleep(1.0 if self.keeper.open_until > self.clock.now_ts() else 4.0)

    def redirect_uri(self) -> str:
        return f"http://localhost:{self.cfg.port}{CALLBACK}"

    def practice(self, on: bool) -> None:
        """The pretend bed: nothing leaves this phone."""
        if on:
            p = PracticeOrion(self.clock, tz=self.clock.tz.key)
            p.keys[PRACTICE_KEY] = "user-a"
            self.link.practice = p
            self.auth.use_key(PRACTICE_KEY)
        else:
            self.link.practice = None
        self.store.put(PRACTICE, on or None)
        self.bed._device_id = self.bed._frame = None
        self.bed.serial = None

    async def leave_practice(self) -> None:
        """The real Orion from here on. No round may be half-way: its steps were meant for the practice bed."""
        if self.link.practice is None:
            return
        async with self.keeper.turn:
            self.keeper.forget()
            self.practice(False)

    def seen(self) -> None:
        """Someone is using the app right now."""
        if self.keeper is not None:
            self.keeper.open_until = max(self.keeper.open_until, self.clock.now_ts() + 45)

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
        if scope["type"] == "http" and path == CALLBACK:
            phone = getattr(self.state, "solo", None)
            wrong = "Ember & Tide is still starting. Try again in a moment." if phone is None else await phone.finish(q)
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
