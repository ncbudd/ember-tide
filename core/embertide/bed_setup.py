"""Choosing the bed in the app (owner only, auth.OWNER_ONLY): Studio → Bed hub → Bed connection.

The bed used to be a line in the server's own settings only (ET_BED). It still can be, and then that wins. With ET_BED
left at the simulator, the choice saved here is used: which bed, and its key or address. It lives in the kv row
`bed_setup`, sealed like the other credentials (store.SEALED_KEYS); a key is never returned and never logged.

A new choice is tried first (a driver is started and has to hear from the bed), then saved, then the server starts
itself again inside the same process (__main__.serve), so no command line is needed.
"""

from __future__ import annotations

import asyncio
import dataclasses
import logging
import re
import time
from urllib.parse import urlsplit

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

from .drivers.base import BedFrame, CommandError

log = logging.getLogger("embertide.bed_setup")
KEY = "bed_setup"
HISTORY_KEY = "bed_history"              # "practice" until a real bed is used for the first time, then "real"
BEDS = ("orion-cloud", "orion-mqtt", "ha-climate", "sleepme", "free-sleep")
TRY_S = 25.0                             # how long a new choice gets to hear from the bed
NOBODY_S = 6.0       # keep trying an address nobody answers at for this long (a hub still waking up)


class BedBody(BaseModel):
    bed: str = Field(..., max_length=20)
    key: str = Field("", max_length=2000)            # orion-cloud, sleepme; empty keeps the saved one for the same bed
    url: str = Field("", max_length=300)             # free-sleep (the Pod) or orion-mqtt (the broker)
    left: str = Field("", max_length=255)            # ha-climate: the thermostat of each side
    right: str = Field("", max_length=255)
    anyway: bool = False                             # save although the bed didn't answer (it isn't plugged in yet)


class OfflineBed:
    """Stands in when the saved choice can't be used (its key was lost, or its Home Assistant connection removed): the
    app still opens and says so. Never the simulator: a pretend bed must not look like the real one."""
    id, name, zones = "none", "No bed connected", ["left", "right"]

    def __init__(self, why: str) -> None:
        self.capabilities: set = set()
        self.why = why

    async def start(self) -> None: ...
    async def stop(self) -> None: ...

    def latest(self) -> BedFrame | None:
        return None

    async def set_zone(self, zone: str, *, on: bool, temp_c: float | None = None) -> bool:
        raise CommandError(self.why)

    async def command(self, raw: str) -> str:
        raise CommandError(self.why)

    def status(self) -> dict:
        return {"driver": self.id, "name": self.name, "online": False, "detail": self.why, "age_s": None}


def set_on_server(cfg) -> bool:
    """The bed is set in the server's own settings: that wins, and the app can't change it."""
    return cfg.bed != "sim"


def with_choice(cfg, choice: dict, store):
    """A copy of the server's settings with this choice filled in."""
    bed, key, url = choice["bed"], choice.get("key") or None, choice.get("url") or None
    out = dataclasses.replace(cfg, bed=bed)
    if bed == "orion-cloud":
        out.orion_api_key = key
        out.orion_serial = choice.get("serial") or cfg.orion_serial
    elif bed == "sleepme":
        out.sleepme_token = key
        for name in ("units", "trackers"):               # which dock and tracker is whose, chosen on a phone that moved in
            if choice.get(name):
                setattr(out, {"units": "sleepme_devices", "trackers": "sleepme_trackers"}[name], ",".join(f"{s}={v}" for s, v in choice[name].items()))
    elif bed == "free-sleep":
        out.free_sleep_url = url
    elif bed == "orion-mqtt":
        out.mqtt_url = url or cfg.mqtt_url
    elif bed == "ha-climate":
        out.bed_entities = ",".join(f"{s}={choice[s]}" for s in ("left", "right") if choice.get(s))
        out.ha_url, out.ha_token = ha_access(cfg, store)
    return out


def ha_access(cfg, store) -> tuple[str | None, str | None]:
    """Home Assistant's address and token: the server's own (the add-on gets them by itself), else the app's connection."""
    if cfg.ha_url and cfg.ha_token:
        return cfg.ha_url, cfg.ha_token
    c = store.get("ha_connection") or {}
    return c.get("url"), c.get("token")


def driver_at_start(cfg, store, clock, make):
    """The bed driver for this start, and the settings it runs with (cfg itself when the server's settings decide)."""
    if cfg.demo or set_on_server(cfg):
        return make(cfg, clock), cfg
    choice = store.get(KEY, "missing")
    if choice == "missing" and store.has(KEY):
        return OfflineBed("The bed's saved key can't be read any more. Connect the bed again in Studio, Bed hub."), cfg
    if not isinstance(choice, dict) or choice.get("bed") not in BEDS:
        return make(cfg, clock), cfg
    used = with_choice(cfg, choice, store)
    try:
        return make(used, clock), used
    except SystemExit:
        why = "Home Assistant isn't connected. " if choice["bed"] == "ha-climate" else ""
        return OfflineBed(f"{why}Connect the bed again in Studio, Bed hub."), used


def leave_practice(store, household, sources: list, bed: str, now: float) -> tuple[list, bool]:
    """The first start with a real bed after the simulator: the pretend room, radar, scale and watch go, and the
    practice nights stop counting as your normal nights. (kept sources, whether people changed)"""
    was = store.get(HISTORY_KEY)
    if bed == "sim":
        if was is None:
            store.put(HISTORY_KEY, "practice")
        return sources, False
    from .sources import default_sim_sources
    pretend = {c.id for c in default_sim_sources()}
    kept = [c for c in sources if not (c.driver == "sim" and c.id in pretend)]
    if was == "practice":
        for p in household.people:
            p.settings.autopilot.learn_since = now
            p.settings.autopilot.learn_skip = False
    if was != "real":
        store.put(HISTORY_KEY, "real")
    return kept, was == "practice"


def _unreachable(detail: str) -> bool:
    """The other end can't be reached at all (nobody at that address, no network), whichever driver says so."""
    return bool(re.search(r"can't reach|could not reach|Connect\w*(Error|Timeout)|InvalidURL|UnsupportedProtocol", detail or "", re.I))


def explain(bed: str, detail: str) -> str:
    """A driver's own state line as something to do next."""
    d = detail or ""
    refused = re.search(r"\b(401|403)\b", d) or "refused" in d
    if bed == "orion-cloud":
        if refused:
            return "Orion refused that key. Make a new one at docs.orionsleep.com/api-keys and paste it here."
        if "429" in d or "too many" in d:
            return "Orion is asking for a pause (too many requests). Wait a few minutes and try again."
        if "no devices" in d:
            return "That key works, but there is no bed on its Orion account. Make the key with the account the bed is set up in."
    if bed == "sleepme" and refused:
        return "Sleepme refused that token. Make a new one in your Sleepme account, Developer API."
    if bed == "ha-climate" and refused:
        return "Home Assistant refused the token. Save a new one in Studio, Integrations."
    if bed == "ha-climate" and "404" in d:
        return "Home Assistant doesn't know that thermostat. Pick it from the list again."
    where = {"orion-cloud": "Orion", "sleepme": "Sleepme", "ha-climate": "Home Assistant", "free-sleep": "the Pod",
             "orion-mqtt": "the bed"}.get(bed, "the bed")
    if bed == "orion-mqtt":
        return "Nothing heard from the bed yet. Check that the broker runs and that the bed was moved to it (docs/bed-cutover.md)."
    if _unreachable(d):
        return {"free-sleep": "Can't reach the Pod at that address. Check the address, and that the Pod is on your home network.",
                "ha-climate": "Can't reach Home Assistant. Check that it is running."}.get(
            bed, f"Can't reach {where}. Check that this server is online, and try again.")
    if d in ("", "starting"):
        return f"No answer from {where} yet. Check that the bed is on, and try again."
    d = re.sub(r"\s*\(\w+\)$", "", d)                     # "error (ReadTimeout)": the class name helps nobody here
    return f"No answer from {where}. Try again in a minute." if d == "error" else f"Couldn't connect to {where}: {d}."


async def try_bed(cfg, clock, make, wait_s: float = TRY_S) -> dict:
    """Start a driver with these settings, wait until it hears from the bed, stop it. Only reads; never sets anything."""
    try:
        d = make(cfg, clock)
    except SystemExit as e:
        return {"ok": False, "error": str(e)}
    await d.start()
    lost = None
    try:
        until = time.monotonic() + wait_s
        while time.monotonic() < until:
            st, f = d.status(), d.latest()
            if st.get("online") and f:
                sides = [z for z in ("left", "right") if z in f.zones and f.zones[z].on is not None]
                return {"ok": True, "name": st.get("name") or d.name, "sides": sides}
            if re.search(r"\b401\b|refused", st.get("detail") or ""):      # a wrong key: waiting won't help
                break
            lost = (lost or time.monotonic()) if _unreachable(st.get("detail") or "") else None
            if lost and time.monotonic() - lost > NOBODY_S:                    # nobody at that address: same
                break
            await asyncio.sleep(0.2)
        return {"ok": False, "error": explain(cfg.bed, d.status().get("detail") or "")}
    finally:
        await d.stop()


def build_bed_setup_router(state) -> APIRouter:
    r = APIRouter(prefix="/api/bed-setup")

    def store():
        return state.controller.store

    def saved() -> dict:
        c = store().get(KEY)
        return c if isinstance(c, dict) else {}

    def view() -> dict:
        c, d = saved(), state.controller.driver
        url, token = ha_access(state.base_cfg, store())
        st = d.status()
        return {"why": None if d.id == "sim" or st.get("online") else explain(d.id, st.get("detail") or ""),
                "bed": d.id, "from": "server" if set_on_server(state.base_cfg) else "app" if c.get("bed") else "none",
                "problem": d.why if isinstance(d, OfflineBed) else None,
                "saved": {"bed": c.get("bed"), "key_set": bool(c.get("key")), "url": c.get("url") or "" if c.get("bed") == "free-sleep" else "",
                          "left": c.get("left") or "", "right": c.get("right") or ""},
                "ha_connected": bool(url and token), "can_restart": state.restart is not None}

    def refuse_if_set_on_server() -> None:
        if set_on_server(state.base_cfg):
            raise HTTPException(409, "The bed is set in the server's own settings (ET_BED). Change it there, or remove that line to choose here.")

    def choice_from(b: BedBody) -> dict:
        from .studio_api import ha_entity_ok, ha_origin
        old = saved()
        out: dict = {"bed": b.bed}
        if b.bed in ("orion-cloud", "sleepme"):
            key = b.key.strip() or (old.get("key") if old.get("bed") == b.bed else "")
            if not key:
                raise HTTPException(422, "Paste the key first." if b.bed == "orion-cloud" else "Paste the token first.")
            if re.search(r"\s", key):
                raise HTTPException(422, "That key has a space or line break in it. Copy it again, just the key.")
            out["key"] = key
            if old.get("bed") == b.bed and old.get("key") == key:      # the same account: what was chosen on the phone stays
                out.update({k: old[k] for k in ("serial", "units", "trackers") if old.get(k)})
        elif b.bed == "free-sleep":
            raw = b.url.strip()
            url = ha_origin(raw if "://" in raw else f"http://{raw}")
            if not raw or not url:
                raise HTTPException(422, "Enter the Pod's address, for example http://192.168.1.60:3000")
            out["url"] = url if urlsplit(url).port else url + ":3000"
        elif b.bed == "orion-mqtt":
            raw = b.url.strip() or (old.get("url") if old.get("bed") == b.bed else "")
            u = urlsplit(raw)
            if u.scheme not in ("mqtt", "mqtts") or not u.hostname or not ha_origin(f"http://{u.hostname}"):
                raise HTTPException(422, "Enter the broker's address, for example mqtt://mosquitto:1884")
            out["url"] = raw
        elif b.bed == "ha-climate":
            for side in ("left", "right"):
                e = getattr(b, side).strip()
                if e and not (e.startswith("climate.") and ha_entity_ok(e)):
                    raise HTTPException(422, "Pick the bed's thermostat from the list (its name starts with climate.).")
                if e:
                    out[side] = e
            if "left" not in out and "right" not in out:
                raise HTTPException(422, "Pick the thermostat for at least one side.")
            if out.get("left") == out.get("right"):
                raise HTTPException(422, "Pick a different thermostat for each side. One thermostat for the whole bed? Choose it for one side only.")
            if not all(ha_access(state.base_cfg, store())):
                raise HTTPException(422, "Connect Home Assistant first (Studio, Integrations), then pick the bed.")
        elif b.bed != "sim":
            raise HTTPException(422, "Pick one of the beds.")
        return out

    async def check(choice: dict) -> dict:
        if choice["bed"] == "sim":
            return {"ok": True, "name": "Simulator", "sides": ["left", "right"]}
        from .app import make_driver
        return await try_bed(with_choice(state.base_cfg, choice, store()), state.controller.clock, make_driver, state.bed_try_s)

    @r.get("")
    async def get_setup():
        return view()

    @r.get("/thermostats")
    async def thermostats():
        """The thermostats Home Assistant has, for picking the bed's; names only."""
        import httpx
        url, token = ha_access(state.base_cfg, store())
        if not url or not token:
            raise HTTPException(409, "Connect Home Assistant first (Studio, Integrations).")
        try:
            async with httpx.AsyncClient(timeout=10, follow_redirects=False, headers={"Authorization": f"Bearer {token}"},
                                         transport=getattr(state.sources, "http_transport", None)) as http:
                a = await http.get(url + "/api/states")
                a.raise_for_status()
                rows = a.json()
        except Exception as e:  # noqa: BLE001
            raise HTTPException(502, "Home Assistant didn't answer. Check that it is running.") from e
        return [{"entity_id": x["entity_id"], "name": (x.get("attributes") or {}).get("friendly_name") or x["entity_id"]}
                for x in rows if isinstance(x, dict) and str(x.get("entity_id", "")).startswith("climate.")]

    @r.post("/test")
    async def test_setup(b: BedBody):
        refuse_if_set_on_server()
        return await check(choice_from(b))

    @r.put("")
    async def put_setup(b: BedBody):
        refuse_if_set_on_server()
        choice = choice_from(b)
        test = await check(choice)
        if not test["ok"] and not b.anyway:
            return {**view(), "saved_now": False, "test": test}
        store().put(KEY, None if choice["bed"] == "sim" else choice)
        store().event(state.controller.clock.now_ts(), "bed_chosen", None, "studio", bed=choice["bed"])
        log.info("bed chosen in the app: %s", choice["bed"])
        if state.restart is not None:                         # after this answer has gone out
            asyncio.get_running_loop().call_later(0.5, state.restart)
        return {**view(), "saved_now": True, "restarting": state.restart is not None, "test": test}

    return r
