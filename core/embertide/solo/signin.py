"""Signing in with Orion, so nobody has to make or paste an API key: OAuth 2.1 with PKCE, as published at
auth.orionsleep.com/.well-known/oauth-authorization-server (read 2026-12-22).

The app registers itself the first time, opens Orion's own page in the browser, and Orion sends the person back to this
phone (http://localhost:<port>/orion/callback). The password is only ever typed on Orion's page. What is kept is the
session, sealed like every other credential (store.SEALED_PATTERN: `orion_app`, `orion_token`). A pasted API key works
too and is kept the same way."""

from __future__ import annotations

import asyncio
import hashlib
import logging
import secrets
import time
from base64 import urlsafe_b64encode
from urllib.parse import urlencode, urlsplit

import httpx

log = logging.getLogger("embertide.solo")

AUTHORIZE = "https://app.orionsleep.com/oauth/authorize"
AUTH = "https://auth.orionsleep.com"
RESOURCE = "https://api.orionsleep.com"
SCOPE = "orion:api"
APP_NAME = "Ember & Tide"
LOGIN_S = 900                 # how long a started sign-in may take
EARLY_S = 300                 # renew this long before the token ends
APP, TOKEN, KEY = "orion_app", "orion_token", "orion_token:key"


class SignInNeeded(Exception):
    """No way in: never signed in, or Orion ended the session. The message is for the person."""


class OrionSignIn:
    def __init__(self, store, *, now=time.time, transport: httpx.AsyncBaseTransport | None = None, auth: str = AUTH,
                 authorize: str = AUTHORIZE, resource: str = RESOURCE) -> None:
        self.store, self._now = store, now
        self._auth, self._authorize, self._resource = auth.rstrip("/"), authorize, resource
        self._http = httpx.AsyncClient(timeout=20, transport=transport)
        self._lock = asyncio.Lock()

    async def close(self) -> None:
        await self._http.aclose()

    # ---------- what the driver uses ----------
    def how(self) -> str | None:
        """"key", "sign_in" or None."""
        if (self.store.get(KEY) or {}).get("key"):
            return "key"
        return "sign_in" if (self.store.get(TOKEN) or {}).get("refresh_token") else None

    def ended(self) -> bool:
        """Was signed in, and Orion ended it."""
        return bool((self.store.get(TOKEN) or {}).get("ended"))

    async def get(self, fresh: bool = False) -> str:
        k = (self.store.get(KEY) or {}).get("key")
        if k:
            return k
        t = self.store.get(TOKEN) or {}
        if not fresh and t.get("access_token") and t.get("end", 0) - EARLY_S > self._now():
            return t["access_token"]
        async with self._lock:                               # one renewal at a time: an old refresh token ends the session
            t2 = self.store.get(TOKEN) or {}
            if t2.get("access_token") and t2.get("access_token") != t.get("access_token"):
                return t2["access_token"]                    # renewed while waiting
            if not t2.get("refresh_token"):
                raise SignInNeeded("Sign in with Orion again." if t2.get("ended") else "Not signed in with Orion yet.")
            app = self.store.get(APP) or {}
            r = await self._http.post(self._auth + "/oauth/token", data={
                "grant_type": "refresh_token", "refresh_token": t2["refresh_token"], "client_id": app.get("client_id", ""),
                "resource": self._resource})
            if r.status_code in (400, 401) and _error(r) in ("invalid_grant", "invalid_client"):
                self.store.put(TOKEN, {"ended": True})
                if _error(r) == "invalid_client":
                    self.store.put(APP, None)                # Orion no longer knows this phone: register again next time
                raise SignInNeeded("Orion ended the sign-in. Sign in again.")
            r.raise_for_status()
            return self._keep(r.json(), t2)

    def _keep(self, body: dict, old: dict | None = None) -> str:
        if not isinstance(body.get("access_token"), str):
            raise SignInNeeded("Orion's answer wasn't understood. Try signing in again.")
        self.store.put(TOKEN, {"access_token": body["access_token"],
                               "refresh_token": body.get("refresh_token") or (old or {}).get("refresh_token"),
                               "end": self._now() + float(body.get("expires_in") or 3600)})
        return body["access_token"]

    # ---------- signing in ----------
    async def begin(self, redirect_uri: str) -> str:
        """The address of Orion's sign-in page for this phone."""
        app = self.store.get(APP) or {}
        # the last try never came back and this phone registered long ago: Orion may have forgotten it, so register again
        stale = app.get("login") and self._now() - app.get("since", 0) > 86400
        if app.get("redirect_uri") != redirect_uri or not app.get("client_id") or stale:
            r = await self._http.post(self._auth + "/oauth/register", json={
                "client_name": APP_NAME, "redirect_uris": [redirect_uri], "token_endpoint_auth_method": "none",
                "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"], "scope": SCOPE})
            r.raise_for_status()
            app = {"client_id": r.json()["client_id"], "redirect_uri": redirect_uri, "since": self._now()}
        verifier, state = secrets.token_urlsafe(48), secrets.token_urlsafe(24)
        # kept, not only in memory: Android may close the app while the browser is open
        app["login"] = {"state": state, "verifier": verifier, "until": self._now() + LOGIN_S}
        self.store.put(APP, app)
        challenge = urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
        return self._authorize + "?" + urlencode({
            "response_type": "code", "client_id": app["client_id"], "redirect_uri": redirect_uri, "scope": SCOPE, "state": state,
            "code_challenge": challenge, "code_challenge_method": "S256", "resource": self._resource})

    async def finish(self, q: dict) -> None:
        """Orion sent the person back. Raises SignInNeeded with a plain reason."""
        app = self.store.get(APP) or {}
        login = app.get("login") or {}
        if not login or not secrets.compare_digest(str(q.get("state") or ""), login["state"]) or login["until"] < self._now():
            raise SignInNeeded("That sign-in is no longer valid. Start it again in the app.")
        if q.get("iss") and q["iss"].rstrip("/") != self._auth:
            raise SignInNeeded("That answer didn't come from Orion.")
        app.pop("login")
        self.store.put(APP, app)                             # one use only
        if q.get("error") or not q.get("code"):
            raise SignInNeeded("Sign-in was cancelled." if q.get("error") == "access_denied" else "Orion didn't allow the sign-in.")
        try:
            r = await self._http.post(self._auth + "/oauth/token", data={
                "grant_type": "authorization_code", "code": q["code"], "redirect_uri": app["redirect_uri"],
                "client_id": app["client_id"], "code_verifier": login["verifier"], "resource": self._resource})
            r.raise_for_status()
        except httpx.HTTPStatusError as e:
            log.warning("orion sign-in: HTTP %s %s", e.response.status_code, _error(e.response))
            if _error(e.response) == "invalid_client":
                self.store.put(APP, None)
            raise SignInNeeded("Orion didn't accept the sign-in. Try again.") from None
        except httpx.HTTPError:
            raise SignInNeeded("Couldn't reach Orion. Check the internet and try again.") from None
        self.store.put(KEY, None)
        self._keep(r.json())

    def key(self) -> str:
        """The pasted key, for the person's own server when they move there (leave.py)."""
        return (self.store.get(KEY) or {}).get("key") or ""

    def use_key(self, key: str) -> None:
        self.store.put(KEY, {"key": key.strip()})

    async def sign_out(self) -> None:
        t = self.store.get(TOKEN) or {}
        self.store.put(TOKEN, None)
        self.store.put(KEY, None)
        if t.get("refresh_token"):
            try:
                await self._http.post(await self._revocation(), data={
                    "token": t["refresh_token"], "token_type_hint": "refresh_token",
                    "client_id": (self.store.get(APP) or {}).get("client_id", "")})
            except httpx.HTTPError:
                pass                                         # signed out here either way

    async def _revocation(self) -> str:
        """Where a session is ended, as Orion publishes it (today the token address). Never another host."""
        usual = self._auth + "/oauth/token"
        try:
            r = await self._http.get(self._auth + "/.well-known/oauth-authorization-server")
            r.raise_for_status()
            url = str(r.json().get("revocation_endpoint") or "")
        except (httpx.HTTPError, ValueError, AttributeError):
            return usual
        return url if urlsplit(url)[:2] == urlsplit(self._auth)[:2] else usual


def _error(r: httpx.Response) -> str:
    try:
        e = r.json().get("error")
    except (ValueError, AttributeError):
        return ""
    return str(e.get("code") if isinstance(e, dict) else e)[:60]
