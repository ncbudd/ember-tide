"""Is there a newer version of the phone app? No store updates it, so it has to say so itself.

Once a day it reads the public list of releases on GitHub. That request is the same from every phone: nothing about this
phone, its owner or the bed is in it. The app without a server has its own versions there (tags like solo-v0.1.0, marked as
pre-releases), so the normal app and the server never see these, and this one never offers theirs."""

from __future__ import annotations

import asyncio
import logging
import os
import re

import httpx

log = logging.getLogger("embertide.solo")
LIST = "https://api.github.com/repos/Ncbudd/ember-tide/releases?per_page=60"
PAGE = "https://github.com/Ncbudd/ember-tide/releases/tag/solo-v"
KEY = "solo_newer"                               # kv {"version", "at"}: the newest one seen
DAY_S = 86400
VERSION = re.compile(r"(\d{1,3})\.(\d{1,3})\.(\d{1,3})")


def parts(v) -> tuple[int, ...] | None:
    m = VERSION.fullmatch(v) if isinstance(v, str) else None
    return tuple(map(int, m.groups())) if m else None


def mine() -> str:
    """The app's own version; a build of one's own says "dev" and never looks for another."""
    return os.environ.get("ET_SOLO_VERSION") or "dev"


def newest(releases) -> str | None:
    """The newest released version that has an app to download. Anything unexpected in the list is skipped."""
    found = []
    for r in releases if isinstance(releases, list) else []:
        if not isinstance(r, dict) or r.get("draft"):
            continue
        tag, files = r.get("tag_name"), r.get("assets")
        v = tag.removeprefix("solo-v") if isinstance(tag, str) and tag.startswith("solo-v") else None
        if parts(v) and isinstance(files, list) and any(isinstance(a, dict) and str(a.get("name", "")).endswith(".apk") for a in files):
            found.append(v)
    return max(found, key=parts, default=None)


async def look(store, now: float, transport=None) -> None:
    async with httpx.AsyncClient(transport=transport, timeout=20, headers={"User-Agent": "ember-tide", "Accept": "application/vnd.github+json"}) as c:
        r = await c.get(LIST)
    r.raise_for_status()
    store.put(KEY, {"version": newest(r.json()) or (store.get(KEY) or {}).get("version"), "at": now})


async def keep_looking(store, clock, transport=None, first_s: float = 30) -> None:
    if parts(mine()) is None:
        return
    await asyncio.sleep(first_s)
    while True:
        try:
            if clock.now_ts() - ((store.get(KEY) or {}).get("at") or 0) >= DAY_S:
                await look(store, clock.now_ts(), transport)
        except (httpx.HTTPError, ValueError) as e:
            log.info("could not look for a newer version: %s", type(e).__name__)
        await asyncio.sleep(3600)


def view(store) -> dict:
    have, seen = parts(mine()), (store.get(KEY) or {}).get("version")
    new = seen if have and parts(seen) and parts(seen) > have else None
    return {"version": mine(), "newer": new and {"version": new, "url": PAGE + new}}
