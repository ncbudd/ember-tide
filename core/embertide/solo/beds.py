"""The beds this app can look after without a server, what each needs to connect, and who moves the bed at night.

  orion       Orion's own service runs the plan (keeper.py)            sign-in or key
  sleepme     the phone moves it through Sleepme's official API         token
  free-sleep  the phone, over the home Wi-Fi; the Pod keeps the plan    the Pod's address
  ha-climate  the phone, through the person's own Home Assistant        sign-in
  bedjet      the phone, over Bluetooth                                 nothing
  ooler       the phone, over Bluetooth; the OOLER keeps the plan       nothing"""

from __future__ import annotations

import re

import httpx

from ..bed_setup import explain
from ..drivers.base import CommandError
from ..drivers.free_sleep import FreeSleepBed
from ..drivers.ha_climate import HaClimateBed
from ..drivers.sleepme import SleepmeBed
from .live import LiveKeeper
from .pod import PodPlan

CHOICE = "solo_bed"                       # {"bed", "key" | "url" | "address", ...}: sealed (store.SEALED_KEYS)
NAMES = {"orion": "Orion", "sleepme": "Sleepme Dock Pro", "free-sleep": "Eight Sleep Pod", "ha-climate": "Home Assistant",
         "bedjet": "BedJet", "ooler": "OOLER"}
LIVE = tuple(k for k in NAMES if k != "orion")
KEEPS_PLAN = ("orion", "free-sleep", "ooler")      # the night goes on without the phone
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
        from ..drivers.bedjet_ble import BedJetBle
        return BedJetBle(sides, phone.radio())
    if bed == "ooler":
        from ..drivers.ooler_ble import OolerBle
        return OolerBle(sides, phone.radio())
    raise CommandError("Pick one of the beds.")


def keeper_for(choice: dict, controller, bed, phone) -> LiveKeeper:
    shelf = None
    if choice["bed"] == "free-sleep":
        shelf = PodPlan(choice["url"], transport=phone.out())
    elif choice["bed"] == "ooler":
        from .ooler import OolerPlan
        shelf = OolerPlan(bed)
    return LiveKeeper(controller, bed, shelf)


async def look(choice: dict, phone) -> dict:
    """What is there to pick from: [{id, name, sides}]. A bed with sides is one unit for both; without, each unit is one
    side. Only reads. Raises CommandError with something to do next."""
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
            return {"beds": [{"id": "pod", "name": "Eight Sleep Pod", "sides": ["left", "right"]}], "names": names, "trackers": []}
        if bed == "ha-climate":
            async with httpx.AsyncClient(base_url=choice["url"], timeout=10.0, transport=phone.ha_link()) as http:
                r = await http.get("/api/states")
                r.raise_for_status()
                rows = [x for x in r.json() if isinstance(x, dict) and str(x.get("entity_id", "")).startswith("climate.")]
            found = [{"id": x["entity_id"], "name": str((x.get("attributes") or {}).get("friendly_name") or x["entity_id"]), "sides": []} for x in rows]
            found.sort(key=lambda x: (not BEDLIKE.search(x["name"] + " " + x["id"].replace("_", " ")), x["name"].lower()))
            if not found:
                raise CommandError("Home Assistant has no thermostat this app could use for a bed. Add your bed to Home Assistant first.")
            for x in found:
                x["likely"] = bool(BEDLIKE.search(x["name"] + " " + x["id"].replace("_", " ")))
            return {"beds": found, "trackers": []}
        if bed in ("bedjet", "ooler"):
            found = await phone.radio().scan(bed)
            if not found:
                raise CommandError(f"No {NAMES[bed]} found nearby. Check that it has power, stand close to it, and close its own app: it talks to one phone at a time.")
            return {"beds": [{"id": x["address"], "name": x["name"], "sides": []} for x in found], "trackers": []}
    except httpx.HTTPStatusError as e:
        raise CommandError(explain(bed, f"HTTP {e.response.status_code}")) from None
    except httpx.HTTPError as e:
        raise CommandError(explain(bed, f"can't reach ({type(e).__name__})")) from None
    except (ValueError, TypeError, KeyError, AttributeError):
        raise CommandError(explain(bed, "")) from None
    except CommandError as e:
        raise CommandError(explain(bed, str(e)) if "refused" in str(e) else str(e)) from None
    raise CommandError("Pick one of the beds.")
