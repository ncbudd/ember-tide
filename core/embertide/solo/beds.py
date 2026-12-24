"""The beds this app can look after without a server, what each needs to connect, and who moves the bed at night.

  orion       Orion's own service runs the plan (keeper.py)            sign-in or key
  sleepme     the phone moves it through Sleepme's official API         token
  free-sleep  the phone, over the home Wi-Fi; the Pod keeps the plan    the Pod's address
  ha-climate  the phone, through the person's own Home Assistant        sign-in
  bedjet      the phone, over Bluetooth                                 nothing
  ooler       the phone, over Bluetooth; the OOLER keeps the plan       nothing"""

from __future__ import annotations

import re
from datetime import datetime

import httpx

from ..drivers import bedjet_ble, ooler_ble
from ..drivers.base import CommandError
from ..drivers.free_sleep import FreeSleepBed, too_old
from ..drivers.ha_climate import HaClimateBed, looks_like_bedjet
from ..drivers.sleepme import SLOW_DOWN, SleepmeBed
from .live import LiveKeeper
from .pod import PodPlan

CHOICE = "solo_bed"                       # {"bed", "key" | "url" | "address", ...}: sealed (store.SEALED_KEYS)
NAMES = {"orion": "Orion", "sleepme": "Sleepme Dock Pro", "free-sleep": "Eight Sleep Pod", "ha-climate": "Home Assistant",
         "bedjet": "BedJet", "ooler": "OOLER"}
LIVE = tuple(k for k in NAMES if k != "orion")
KEEPS_PLAN = ("orion", "free-sleep", "ooler")      # the night goes on without the phone


def which(choice: dict) -> list:
    """The very same bed, when it is set up another time."""
    return [choice["bed"], choice.get("units") or choice.get("url")]
BEDLIKE = re.compile(r"bed\s?jet|ooler|chili|sleep|mattress|topper|\bpod\b|\bbed\b", re.I)


def make(choice: dict, phone):
    """The driver for this choice."""
    bed, sides = choice["bed"], choice.get("units") or {}        # units: side -> the dock, thermostat or address of that side
    if bed == "sleepme":
        return SleepmeBed(choice["key"], sides or None, transport=phone.out(), trackers=choice.get("trackers"), api=phone.env.get("ET_SLEEPME_API"))
    if bed == "free-sleep":
        return FreeSleepBed(choice["url"], transport=phone.out())
    if bed == "ha-climate":
        return HaClimateBed(choice["url"], "", sides, transport=phone.ha_link())
    if bed == "bedjet":
        return bedjet_ble.BedJetBle(sides, phone.radio())
    if bed == "ooler":
        return ooler_ble.OolerBle(sides, phone.radio())
    raise CommandError("Pick one of the beds.")


def keeper_for(choice: dict, controller, bed, phone) -> LiveKeeper:
    shelf = None
    if choice["bed"] == "free-sleep":
        shelf = PodPlan(choice["url"], transport=phone.out())
    elif choice["bed"] == "ooler":
        from .ooler import OolerPlan
        shelf = OolerPlan(bed)
    return LiveKeeper(controller, bed, shelf)


def say(bed: str, detail: str) -> str:
    """What went wrong while connecting, as something to do next."""
    d = detail or ""
    if re.search(r"\b(401|403)\b", d) or "refused" in d:
        return {"sleepme": "Sleepme didn't accept that token. Copy the whole token, or make a new one.",
                "ha-climate": "Home Assistant signed this phone out. Sign in again."}.get(bed, "It didn't let this phone in.")
    if "429" in d or SLOW_DOWN in d:
        return "Sleepme asks for a short break. Wait a minute and try again."
    return {"sleepme": "Can't reach Sleepme. Check the internet on this phone.",
            "free-sleep": "Can't find the Pod there. Check the address, and that this phone is on your home Wi-Fi.",
            "ha-climate": "Can't reach Home Assistant. Check that this phone is on your home Wi-Fi.",
            "bedjet": "Can't reach the BedJet. Stand close to it, and close its own app: it talks to one phone at a time.",
            "ooler": HOLD}.get(bed, "No answer from the bed. Try again in a minute.")


HOLD = ("Can't connect to the OOLER. Hold its power button for about 5 seconds until the Bluetooth sign blinks, close its own app, "
        "and look again.")
OLD_BEDJET = ("Can't use this BedJet. Only the BedJet 3 works here over Bluetooth. A BedJet V2 can be used through Home Assistant. "
              "If yours is a BedJet 3, stand close to it, close its own app and look again.")
OLD_PAIR = ("This phone was paired with the OOLER before, and the OOLER doesn't let it in any more. In your phone's Bluetooth settings, "
            "forget the OOLER. Then hold its power button until the Bluetooth sign blinks, and look again.")


async def _nearby(bed: str, radio, now: datetime) -> list[dict]:
    """The units of this kind that this phone can talk to."""
    m = bedjet_ble if bed == "bedjet" else ooler_ble
    found = await radio.scan(["BEDJET"] if bed == "bedjet" else ["OOLER"], [m.SERVICE] if bed == "bedjet" else [], 8.0)
    if not found:
        raise CommandError(HOLD if bed == "ooler" else "No BedJet found. Check that it has power, stand close to it, and close its own app: it talks to one phone at a time.")
    out, old = [], False
    for x in found[:4]:
        name = x["name"] or NAMES[bed]
        try:
            if bed == "bedjet":
                name = (await radio.read(x["address"], bedjet_ble.NAME)).split(b"\0")[0].decode("utf-8", "replace").strip() or name
            else:
                await ooler_ble.OolerBle({"left": x["address"]}, radio).meet("left", now)
        except CommandError:
            old = old or bed == "bedjet" and x["name"] == "BEDJET"   # the V2 advertises as just that, and has no name to read
            continue
        out.append({"id": x["address"], "name": name[:40], "sides": []})
    if not out:
        if old:
            raise CommandError(OLD_BEDJET)
        raise CommandError(OLD_PAIR if bed == "ooler" and any(x.get("paired") for x in found[:4]) else say(bed, ""))
    return out


async def look(choice: dict, phone) -> dict:
    """What is there to pick from: [{id, name, sides}]. A bed with sides is one unit for both; without, each unit is one
    side. Changes nothing the bed does. Raises CommandError with something to do next."""
    bed = choice["bed"]
    try:
        if bed == "sleepme":
            d = make({**choice, "units": None, "trackers": {}}, phone)
            try:
                await d._discover()
            finally:
                await d.stop()
            return {"beds": [{"id": x["id"], "name": x["name"] or "Dock Pro", "sides": []} for x in d.account if not x["tracker"]],
                    "trackers": [{"id": x["id"], "name": x["name"] or "Sleep Tracker"} for x in d.account if x["tracker"]]}
        if bed == "free-sleep":
            d, plan = make(choice, phone), PodPlan(choice["url"], transport=phone.out())
            try:
                f = await d._read()
                names = await plan.names()
            finally:
                await d.stop()
                await plan._http.aclose()
            if any(z.on is None for z in f.zones.values()):
                raise CommandError("That address answers, but not like a Pod with free-sleep. Check the address.")
            if d.old:
                raise CommandError("Update free-sleep on the Pod first (in free-sleep's settings), then try again.")
            return {"beds": [{"id": "pod", "name": "Eight Sleep Pod", "sides": ["left", "right"]}], "names": names, "trackers": []}
        if bed == "ha-climate":
            async with httpx.AsyncClient(base_url=choice["url"], timeout=10.0, transport=phone.ha_link()) as http:
                r = await http.get("/api/states")
                r.raise_for_status()
                rows = [x for x in r.json() if isinstance(x, dict) and str(x.get("entity_id", "")).startswith("climate.")]
            found = [{"id": x["entity_id"], "name": str((x.get("attributes") or {}).get("friendly_name") or x["entity_id"]), "sides": [],
                      "air": looks_like_bedjet(str(x["entity_id"]), x.get("attributes") or {})} for x in rows]
            found.sort(key=lambda x: (not BEDLIKE.search(x["name"] + " " + x["id"].replace("_", " ")), x["name"].lower()))
            if not found:
                raise CommandError("Home Assistant has no thermostat this app could use for a bed. Add your bed to Home Assistant first.")
            for x in found:
                x["likely"] = bool(BEDLIKE.search(x["name"] + " " + x["id"].replace("_", " ")))
            return {"beds": found, "trackers": []}
        if bed in ("bedjet", "ooler"):
            return {"beds": await _nearby(bed, phone.radio(), datetime.fromtimestamp(phone.controller.clock.now_ts(), phone.controller.clock.tz)), "trackers": []}
    except httpx.HTTPStatusError as e:
        raise CommandError(say(bed, f"HTTP {e.response.status_code}")) from None
    except httpx.HTTPError as e:
        raise CommandError(say(bed, type(e).__name__)) from None
    except (ValueError, TypeError, KeyError, AttributeError):
        raise CommandError(say(bed, "")) from None
    except CommandError as e:
        raise CommandError(say(bed, str(e)) if "refused" in str(e) or SLOW_DOWN in str(e) else str(e)) from None
    raise CommandError("Pick one of the beds.")
