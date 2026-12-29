"""First setup on a phone without a server, as few questions as possible: everything Orion already knows is read from
Orion (the bed, the side, the time zone, °F or °C, bedtime, wake time and temperatures). Giving the bed back puts the
person's own Orion week back exactly as it was."""

from __future__ import annotations

import logging
from collections import Counter
from zoneinfo import ZoneInfo

import httpx

from ..engine.night import NightState
from ..models import Anchor, BedLayout, Household, Person, Phase, Rhythm, Schedule
from ..seed import default_household, default_rhythms
from .bed import ZONE_ID, SoloBed
from .keeper import SETUP
from .plan import DAYS
from .planner import OWN

log = logging.getLogger("embertide.solo")
SIDE = {v: k for k, v in ZONE_ID.items()}
FEEL = {"hot": "tide", "cold": "ember", "between": "neutral"}


class SetupError(Exception):
    """Something the person can act on, in plain words."""


def _min(hm: str) -> int:
    h, m = map(int, hm.split(":"))
    return h * 60 + m


def _hm(x: int) -> str:
    x %= 1440
    return f"{x // 60:02d}:{x % 60:02d}"


async def _own_id(bed: SoloBed) -> str | None:
    """The person's own user id. Insights are always your own, and say whose they are."""
    try:
        d = await bed.call("GET", "/v1/insights", params={"granularity": "day", "count": 1})
    except (httpx.HTTPError, ValueError) as e:
        log.info("orion insights not read: %s", type(e).__name__)
        return None
    return str(d.get("user_id") or "") or None


async def look(bed: SoloBed) -> dict:
    """What Orion knows about this person's bed. Only reads."""
    d = await bed.call("GET", "/v1/devices")
    others = {str((u.get("user") or {}).get("id")) for u in d.get("shared_with") or [] if isinstance(u, dict)}
    beds, me = [], await _own_id(bed)
    sch = (await bed.call("GET", "/v1/schedules", params={"days": 1})).get("schedules") or {}
    if me is None and len(sch) == 1:                          # a guest only gets their own schedule
        me = next(iter(sch))
    own_id = me                                               # unknown: whoever isn't someone the bed is shared with
    for dev in d.get("devices") or []:
        users = {z.get("id"): str((z.get("user") or {}).get("id") or "") for z in dev.get("zones") or [] if isinstance(z, dict)}
        mine = [z for z, u in users.items() if z in SIDE and u and (u == own_id if own_id else u not in others)]
        me = me or next((users[z] for z in mine), None)
        beds.append({"serial": dev.get("serial_number"), "name": dev.get("name") or "Orion bed",
                     "sides": sorted(SIDE[z] for z in mine)})
    if not beds:
        raise SetupError("There is no Orion bed on this account yet. Add the bed in the Orion app first.")
    own = sch.get(me) if me else None
    if own is None and len(sch) == 1:
        own = next(iter(sch.values()))
    conf = (await bed.call("GET", "/v1/sleep-configuration")).get("configuration") or {}
    unit = next((str(v) for k, v in conf.items() if "unit" in k and isinstance(v, str)), "")
    changes = []
    try:
        changes = (await bed.call("GET", "/v1/intelligence/changes", params={"limit": 20})).get("changes") or []
    except Exception as e:  # noqa: BLE001  (not on every account)
        log.info("orion intelligence not read: %s", type(e).__name__)
    return {"beds": beds, "timezone": (own or {}).get("timezone"), "week": (own or {}).get("week") or [],
            "units": "C" if unit.lower().startswith("c") else "F" if unit else None,
            "away": bool((conf.get("away") or {}).get("is_away")),
            "intelligence": bool((own or {}).get("programs")) or any(c.get("status") == "applied" for c in changes if isinstance(c, dict))}


def _night(w: dict) -> dict | None:
    """One Orion day as {bed, wake, temps...}, None when it has no usable times."""
    ph = {p.get("phase"): p for p in w.get("phases") or [] if isinstance(p, dict)}
    bed, alarm = (ph.get("bedtime") or {}), (ph.get("alarm") or {})
    if not bed.get("time") or not alarm.get("time"):
        return None
    out = {"bed": bed["time"], "wake": alarm["time"], "fall": bed.get("temp_c")}
    for k, name in (("night", "deep"), ("dawn", "late")):
        p = ph.get(k) or {}
        if p.get("time") and p.get("temp_c") is not None:
            out[name], out[name + "_at"] = p["temp_c"], p["time"]
    out["up"] = alarm.get("temp_c")
    return out


def _after(a: str, b: str) -> int:
    """Minutes from clock time a to b, within a night."""
    return (_min(b) - _min(a)) % 1440


def rhythms_from(week: list[dict], feel: str, air: bool = False) -> list[Rhythm]:
    """Rhythms with Orion's own bedtimes and wake times. `feel` "keep" also takes Orion's temperatures; "hot", "cold" and
    "between" start from the usual temperatures for that."""
    nights = {DAYS.index(w["day"]): _night(w) for w in week if w.get("day") in DAYS}
    good = {d: n for d, n in nights.items() if n}
    if not good:
        return default_rhythms(FEEL.get(feel, "neutral"), air)
    seen = Counter(repr(sorted(n.items())) for n in good.values())
    usual = next(n for n in good.values() if repr(sorted(n.items())) == seen.most_common(1)[0][0])
    groups: dict[str, tuple[dict, list[int]]] = {}
    for d in range(7):
        n = good.get(d) or usual
        groups.setdefault(repr(sorted(n.items())), (n, []))[1].append(d)
    out = []
    for i, (n, days) in enumerate(sorted(groups.values(), key=lambda g: -len(g[1]))):
        if 6 * 60 <= _min(n["bed"]) < 17 * 60:
            raise SetupError("That schedule has you asleep during the day. Ember & Tide only follows nights so far.")
        if 12 * 60 <= _min(n["wake"]) < 15 * 60:
            n = {**n, "wake": "11:55"}                              # a night belongs to one evening and ends before noon
        length = _after(n["bed"], n["wake"])
        if not 180 <= length <= 960:                              # not a night (a nap, a mistake): keep the usual hours
            n = {**n, "bed": "22:15", "wake": "06:30"}
            length = _after(n["bed"], n["wake"])
        b = _min(n["bed"])
        sched = Schedule(bedtime=n["bed"], wake=n["wake"], window_start=_hm(b - 75), window_end=_hm(b + max(30, min(195, length - 60))))
        name = "Every night" if len(groups) == 1 else {(0, 1, 2, 3, 6): "Weeknights", (4, 5): "Weekends"}.get(tuple(days), _names(days))
        base = default_rhythms(FEEL.get(feel, "neutral"), air)[0].phases
        phases = _keep(n, base) if feel == "keep" and n.get("fall") is not None else base
        out.append(Rhythm(id=f"r{i + 1}", name=name, days=days, nights="", schedule=sched, phases=phases))
    return out


def _names(days: list[int]) -> str:
    return ", ".join(DAYS[d][:3].title() for d in days)


def _keep(n: dict, base: list[Phase]) -> list[Phase]:
    by = {p.id: p.model_copy(deep=True) for p in base}
    fall = float(n["fall"])
    deep = float(n.get("deep", fall))
    late = float(n.get("late", deep))
    up = float(n["up"]) if n.get("up") is not None else late
    by["wind_down"].temp_c = by["fall_asleep"].temp_c = fall
    by["deep"].temp_c, by["late"].temp_c, by["wake"].temp_c = deep, late, up
    if n.get("deep_at"):
        by["deep"].start = Anchor(kind="in_bed", offset_min=max(5, min(240, _after(n["bed"], n["deep_at"]))))
    if n.get("late_at"):
        by["late"].start = Anchor(kind="wake", offset_min=-max(20, min(300, _after(n["late_at"], n["wake"]))))
    if n.get("late_at") and _after(n["late_at"], n["wake"]) < 45:
        by["wake"].start = Anchor(kind="wake", offset_min=-15)
        by["wake"].ramp_min = 15
    return [by[k] for k in ("wind_down", "fall_asleep", "deep", "late", "wake")]


async def start(state_controller, keeper, bed: SoloBed, *, feel: str = "keep", serial: str | None = None, sides: list[str] | None = None,
                name: str = "", start_on_presence: bool = True, timezone: str | None = None, degrees: str | None = None) -> dict:
    """Set this phone up: the household, the side, and the first upload."""
    seen = await look(bed)
    dev = next((b for b in seen["beds"] if serial in (None, b["serial"])), None)
    if dev is None:
        raise SetupError("That bed isn't on this Orion account any more.")
    sides = sorted(set(sides or dev["sides"]))
    if not sides or any(s not in ZONE_ID for s in sides):
        raise SetupError("Choose your side of the bed.")
    if seen["away"]:
        raise SetupError("You're set to away in the Orion app. Come back from away there first, then try again.")
    old = keeper.setup
    tz = move_in(state_controller, seen["week"], feel, sides, units=seen["units"] or degrees, name=name, start_on_presence=start_on_presence,
                 tz=seen["timezone"] or timezone)
    if bed.serial and dev["serial"] and bed.serial != dev["serial"]:
        bed._device_id = None                                          # the other bed on the account: look it up again
    bed.serial, bed.sides = dev["serial"] or bed.serial, sides
    # the person's own Orion week is kept from before our first change, never from after it
    again = old.get("orion_week") and old.get("serial") == bed.serial and (old.get("on") or still_ours(seen["week"], old.get("orion_sent")))
    keeper.store.put(SETUP, {"on": True, "person": "p1", "serial": bed.serial, "sides": sides, "tz": tz, "feel": feel,
                             "orion_week": old["orion_week"] if again else seen["week"], "orion_sent": old.get("orion_sent") if again else None,
                             "intelligence": seen["intelligence"]})
    keeper.take_over()
    return {**seen, "sides": sides, "tz": tz}


def still_ours(has: list[dict], ours: list[dict] | None) -> bool:
    """Does Orion still have the week we last sent, or did the person change it since (in the Orion app)?"""
    def times(week: list[dict]) -> dict:
        return {(w["day"], p["phase"]): (p["time"], p.get("temp_c")) for w in week for p in w.get("phases") or [] if p.get("time")}
    a, b = times(has), times(ours or [])
    return bool(b) and all(k in a and a[k][0] == t and (c is None or a[k][1] is None or abs(a[k][1] - c) <= 0.6) for k, (t, c) in b.items())


def move_in(c, week: list[dict], feel: str, sides: list[str], *, units: str | None, name: str, start_on_presence: bool, tz: str | None, air: bool = False,
            feels: bool = True) -> str:
    """The household of this phone: one person with their side, or the whole bed. Returns the time zone it follows."""
    rh = rhythms_from(week, feel, air)
    for r in rh:
        r.schedule.start_on_presence = start_on_presence
    me = Person(id="p1", name=name.strip()[:40] or "Me", persona=FEEL.get(feel, "neutral"), zone=sides[0], rhythms=rh)
    me.settings.units = units or me.settings.units
    me.settings.welcomed = True
    me.settings.autopilot.learn_skip = not feels       # nothing to learn from a bed that can't tell who is in it: it goes by what they press
    if air:
        me.settings.cold_flash.target_c = 40.0
    people, layout = [me], BedLayout()
    if len(sides) == 2:
        other = default_household().people[1]
        other.zone, other.name = sides[1], "Other side"
        other.settings.welcomed = True
        people, layout = [me, other], BedLayout(usual="whole", sleeper="p1")
    try:
        ZoneInfo(tz or "")
    except Exception:  # noqa: BLE001
        tz = c.clock.tz.key
    use_tz(c, tz)
    clean(c)
    c.engines.clear()
    c.reload_household(Household(people=people, layout=layout))
    c._persist()                                       # Android may end the app any second: it must not start again with the last bed's flash
    return tz


def clean(c) -> None:
    """Nothing that was pressed or felt with one bed goes on with the next."""
    for t in c._inflight.values():
        t.cancel()
    for x in (c._inflight, c._inflight_key, c._pending_force, c._pending_desired, c._last_cmd, c.presence.sides, c.fused,
              vars(c).get("_unconfirmed", {}), vars(c).get("unconfirmed_since", {}), vars(c).get("_fan_sent", {})):
        x.clear()
    for e in c.engines.values():
        e.s = NightState()
    if c.bed_sleep is not None:
        c.bed_sleep.forget()                           # (the maker's sleep staging read so far was the other bed's)
    for o in (c, c.autopilot):                         # what was worked out from the nights so far
        for k in [k for k in vars(o) if k.endswith("_cache")]:
            delattr(o, k)


def feels(air: bool = False) -> dict[str, dict[str, float]]:
    """What each choice of "how should it feel" starts with, to show next to it (°C)."""
    out = {}
    for k, persona in FEEL.items():
        t = {p.id: p.temp_c for p in default_rhythms(persona, air)[0].phases}
        out[k] = {"fall": t["fall_asleep"], "deep": t["deep"], "up": t["wake"]}
    return out


def week_from(bed: str, wake: str, late_bed: str | None = None, late_wake: str | None = None) -> list[dict]:
    """A week in Orion's form from the two times the person gave, with other ones for Friday and Saturday night if they like."""
    def night(b: str, w: str) -> list[dict]:
        return [{"phase": "bedtime", "time": b}, {"phase": "alarm", "time": w}]
    return [{"day": d, "phases": night(late_bed or bed, late_wake or wake) if i in (4, 5) and (late_bed or late_wake) else night(bed, wake)}
            for i, d in enumerate(DAYS)]


async def start_live(phone, *, units: dict[str, str], sides: list[str], feel: str, bed: str, wake: str, late_bed: str | None = None,
                     late_wake: str | None = None, start_by: str = "bedtime", degrees: str | None = None, name: str = "", tracker: str | None = None) -> None:
    """Set this phone up for a bed it moves itself. `units`: which dock, thermostat or address each side is (none for a
    bed that is one unit). The bed has to answer before anything is kept."""
    from . import beds
    if not sides or any(s not in ("left", "right") for s in sides):
        raise SetupError("Choose your side of the bed.")
    if phone.keeper.on():
        raise SetupError("This phone already looks after a bed. Give that one back first.")
    choice = {**phone.choice, "units": units, "trackers": {sides[0]: tracker} if tracker else {}}
    week = week_from(bed, wake, late_bed, late_wake)
    rhythms_from(week, feel)                                          # (daytime hours are refused before anything changes)
    driver = beds.make(choice, phone)
    if not await _answers(driver, sides):
        said = driver.status().get("detail") or ""
        await driver.stop()
        raise SetupError(beds.say(choice["bed"], said))
    away = getattr(driver, "away", {})                                # (a Pod: its schedule wouldn't run for a side that is away)
    if away and all(away.get(s) for s in sides):
        await driver.stop()
        raise SetupError("Away mode is on for your side in free-sleep. Turn it off there, then try again.")
    feels = "occupancy" in {c.value for c in driver.capabilities}
    air = choice["bed"] == "bedjet" or choice["bed"] == "ha-climate" and driver._kind_for(sides[0]) == "bedjet"
    phone.store.put(beds.CHOICE, choice)
    tz = move_in(phone.controller, week, feel, sides, units=degrees, name=name, start_on_presence=feels and start_by == "in_bed", tz=None, air=air,
                 feels=feels)
    old = phone.setup                                                 # (the same bed again: what it holds now is our own old plan)
    own = {k: old[k] for k in (*OWN, "ours") if k in old and old.get("own_of") == beds.which(choice)}
    phone.store.put(SETUP, {**own, "on": True, "bed": choice["bed"], "person": "p1", "sides": sides, "tz": tz, "feel": feel, "feels_you": feels,
                            "start_by": start_by if feels or start_by != "in_bed" else "bedtime"})
    await phone.use(choice, driver)


async def _answers(driver, sides: list[str], tries: int = 3) -> bool:
    for _ in range(tries):
        await driver._poll_once()
        f = driver.latest()
        if f is not None and f.online and all(s in f.zones and f.zones[s].on is not None for s in sides):
            return True
    return False


def use_tz(controller, tz: str) -> None:
    z = ZoneInfo(tz)
    controller.clock.tz = z
    for e in controller.engines.values():
        e.tz = z


def back_to_orion(week: list[dict]) -> list[dict]:
    """The saved Orion week as a change that restores it completely."""
    out = []
    for w in week:
        ph = []
        for p in w.get("phases") or []:
            if p.get("time"):
                ph.append({"phase": p["phase"], "time": p["time"], **({"temp_c": p["temp_c"]} if p.get("temp_c") is not None else {}),
                           **({"shape": p["shape"]} if p.get("shape") else {})})
            elif p.get("phase") in ("night", "dawn"):
                ph.append({"phase": p["phase"], "remove": True})
        out.append({"day": w["day"], "enabled": bool(w.get("enabled", True)), "alarm_enabled": bool(w.get("alarm_enabled")), "phases": ph})
    return out


async def give_back(keeper, bed: SoloBed) -> None:
    """Stop, and leave the bed at Orion as it was before this app. Nothing is forgotten here until Orion has taken it."""
    async with keeper.turn:
        s = keeper.setup
        await keeper.let_go()
        if s.get("orion_week"):
            await bed.call("PUT", "/v1/schedules", json={"week": back_to_orion(s["orion_week"])})
        keeper.store.put(SETUP, {**s, "on": False, "orion_week": None})
        bed.sides = []


def restore(controller, keeper, bed: SoloBed) -> None:
    """At start-up: the saved side, bed and time zone."""
    s = keeper.setup
    if s.get("on"):
        if s.get("bed", "orion") == "orion":
            bed.sides, bed.serial = list(s["sides"]), s.get("serial")
        if s.get("tz") and s["tz"] != controller.clock.tz.key:
            use_tz(controller, s["tz"])
