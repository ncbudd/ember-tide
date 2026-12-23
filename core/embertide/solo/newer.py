"""Is there a newer version of the phone app? No store updates it, so it looks after that itself.

Once a day, and when someone taps "Check now", it reads the public list of releases on GitHub. That request is the same from every phone: nothing about this
phone, its owner or the bed is in it. The app without a server has its own versions there (tags like solo-v0.1.0, marked as
pre-releases), so the normal app and the server never see these, and this one never offers theirs. The Android part
(web/android-solo Update.kt) downloads the file, checks it against the size and checksum from that list and against the key
this app is signed with, and hands it to Android's own installer."""

from __future__ import annotations

import asyncio
import logging
import os
import re

import httpx

log = logging.getLogger("embertide.solo")
LIST = "https://api.github.com/repos/Ncbudd/ember-tide/releases?per_page=100"
PAGE = "https://github.com/Ncbudd/ember-tide/releases/tag/solo-v"
APK = "ember-tide-solo-android.apk"
KEY = "solo_newer"                               # kv {"version", "at", "sha256", "size"}: the newest one seen
DAY_S = 86400
AGAIN_S = 60                                     # "Check now" asks GitHub at most once a minute
MOST = 200 * 1024 * 1024
VERSION = re.compile(r"(\d{1,3})\.(\d{1,3})\.(\d{1,3})")
SHA256 = re.compile(r"sha256:([0-9a-f]{64})")


def parts(v) -> tuple[int, ...] | None:
    m = VERSION.fullmatch(v) if isinstance(v, str) else None
    return tuple(map(int, m.groups())) if m else None


def mine() -> str:
    """The app's own version; a build of one's own says "dev" and never looks for another."""
    return os.environ.get("ET_SOLO_VERSION") or "dev"


def the_file(asset: dict) -> dict:
    """What the download has to be. Empty when GitHub doesn't say: then the app opens the page instead."""
    size, m = asset.get("size"), SHA256.fullmatch(str(asset.get("digest") or ""))
    return {"sha256": m[1], "size": size} if m and type(size) is int and 0 < size < MOST else {}


def newest(releases) -> dict | None:
    """The newest released version that has an app to download. Anything unexpected in the list is skipped."""
    found = []
    for r in releases if isinstance(releases, list) else []:
        if not isinstance(r, dict) or r.get("draft"):
            continue
        tag, files = r.get("tag_name"), r.get("assets")
        v = tag.removeprefix("solo-v") if isinstance(tag, str) and tag.startswith("solo-v") else None
        apk = next((a for a in files if isinstance(a, dict) and a.get("name") == APK), None) if isinstance(files, list) else None
        if parts(v) and apk:
            found.append({"version": v, **the_file(apk)})
    return max(found, key=lambda x: parts(x["version"]), default=None)


async def look(store, now: float, transport=None) -> None:
    async with httpx.AsyncClient(transport=transport, timeout=20, headers={"User-Agent": "ember-tide", "Accept": "application/vnd.github+json"}) as c:
        r = await c.get(os.environ.get("ET_SOLO_RELEASES") or LIST)          # (the test build asks this computer instead)
    r.raise_for_status()
    store.put(KEY, {**(newest(r.json()) or store.get(KEY) or {"version": None}), "at": now})


async def look_now(store, now: float, transport=None) -> None:
    """Someone asked. A clock that was set back doesn't stop it."""
    if parts(mine()) is not None and not 0 <= now - ((store.get(KEY) or {}).get("at") or 0) < AGAIN_S:
        await look(store, now, transport)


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
    have, seen = parts(mine()), store.get(KEY) or {}
    new = seen.get("version")
    if not (have and parts(new) and parts(new) > have):
        return {"version": mine(), "newer": None}
    file = {"sha256": seen["sha256"], "size": seen["size"]} if seen.get("sha256") and seen.get("size") else None
    return {"version": mine(), "newer": {"version": new, "url": PAGE + new, "file": file}}
