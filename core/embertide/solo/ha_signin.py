"""Signing in with the person's own Home Assistant, on its own page in the phone's browser: nothing to create or copy.

Home Assistant's authorization API (developers.home-assistant.io/docs/auth_api): the app is known by its address, a code
comes back to the phone, and is traded for a short access token and a refresh token."""

from __future__ import annotations

import asyncio
import secrets
from urllib.parse import urlencode

import httpx

from .signin import SignInNeeded

KEY = "ha_token:phone"                 # (sealed by its name: store.SEALED_PATTERN)
WAIT_S = 900


class HaSignIn:
    def __init__(self, store, now, transport=None) -> None:
        self.store, self._now = store, now
        self._http = httpx.AsyncClient(timeout=10.0, transport=transport, follow_redirects=False)
        self._pending: dict | None = None
        self._lock = asyncio.Lock()

    @property
    def saved(self) -> dict:
        return self.store.get(KEY) or {}

    def begin(self, url: str, back: str) -> str:
        """The address of Home Assistant's sign-in page. `back`: where it sends the person afterwards."""
        app = back.split("/", 3)
        client = f"{app[0]}//{app[2]}/"
        self._pending = {"state": secrets.token_urlsafe(24), "url": url.rstrip("/"), "client": client, "at": self._now()}
        return f"{self._pending['url']}/auth/authorize?" + urlencode({"response_type": "code", "client_id": client, "redirect_uri": back,
                                                                       "state": self._pending["state"]})

    async def finish(self, q: dict) -> None:
        p, self._pending = self._pending, None
        if p is None or self._now() - p["at"] > WAIT_S or not secrets.compare_digest(str(q.get("state") or ""), p["state"]):
            raise SignInNeeded("That sign-in is too old. Start it again from Ember & Tide.")
        if not q.get("code"):
            raise SignInNeeded("Home Assistant didn't sign you in. Try again.")
        try:
            r = await self._http.post(p["url"] + "/auth/token", data={"grant_type": "authorization_code", "code": q["code"], "client_id": p["client"]})
            r.raise_for_status()
            d = r.json()
            self._keep(p["url"], p["client"], d["refresh_token"], d)
        except (httpx.HTTPError, KeyError, ValueError, TypeError):
            raise SignInNeeded("Home Assistant didn't finish the sign-in. Try again.") from None

    def _keep(self, url: str, client: str, refresh: str, d: dict) -> None:
        self.store.put(KEY, {"url": url, "client": client, "refresh": refresh, "access": str(d["access_token"]),
                             "until": self._now() + max(60.0, float(d.get("expires_in") or 1800)) - 60})

    def moved(self, url: str) -> None:
        self.store.put(KEY, {**self.saved, "url": url.rstrip("/")})

    async def token(self) -> str:
        async with self._lock:
            s = self.saved
            if not s:
                raise SignInNeeded("Sign in with Home Assistant again.")
            if self._now() < s["until"]:
                return s["access"]
            r = await self._http.post(s["url"] + "/auth/token", data={"grant_type": "refresh_token", "refresh_token": s["refresh"], "client_id": s["client"]})
            if r.status_code in (400, 401, 403):
                self.store.put(KEY, None)
                raise SignInNeeded("Home Assistant signed this phone out. Sign in again.")
            r.raise_for_status()
            self._keep(s["url"], s["client"], s["refresh"], r.json())
            return self.saved["access"]

    async def sign_out(self) -> None:
        s = self.saved
        self.store.put(KEY, None)
        if s:
            try:
                await self._http.post(s["url"] + "/auth/revoke", data={"token": s["refresh"]})
            except httpx.HTTPError:
                pass                                            # it can also be taken away in Home Assistant's own profile page

    async def close(self) -> None:
        await self._http.aclose()


class HaLink(httpx.AsyncBaseTransport):
    """Puts the current access token on every request the bed's driver makes."""

    def __init__(self, auth: HaSignIn, transport: httpx.AsyncBaseTransport) -> None:
        self.auth, self.out = auth, transport

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        try:
            request.headers["Authorization"] = f"Bearer {await self.auth.token()}"
        except SignInNeeded:
            return httpx.Response(401, request=request)
        return await self.out.handle_async_request(request)
