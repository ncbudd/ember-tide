"""What a person's own phone tells us (the Android app's "From this phone" switches): at home or away, on the way
home, on the home Wi-Fi, tonight's last calendar event and tomorrow's first, the next alarm, on the charger,
bedtime mode, the watch connected. No setup in Studio or Home Assistant: the app sends it, this merges it into the
person's context next to any devices.

Rules
- Phone location counts like a GPS device: "home" is definite and wins; "away" wins over a Wi-Fi device that
  merely hasn't seen the phone. On the way home with the arrival inside 30 min, the person counts as home (so the
  bed is ready on arrival).
- Home Wi-Fi from the phone counts as home; off the home Wi-Fi for 30 min counts as away (when the "Off the home
  Wi-Fi means away" setting is on and nothing better—like phone location, another device, or a bedside dial—says
  otherwise). A stale report never makes someone away.
- Every field goes stale: location/heading after 45 min, home/away after 6 h, Wi-Fi after 30 min, charging and
  bedtime mode after 20 min, the watch after 30 min. Calendar times and the alarm are used until they pass.
- Only times and yes/no values ever arrive: no event titles, no coordinates.
"""

from __future__ import annotations

import time as _time

READY_MIN = 30                    # heading home this close → get the bed ready
TRAVEL_S = 20 * 60                # after an evening event, time to get home
WIFI_AWAY_S = 30 * 60             # off the home Wi-Fi this long → counts as away (when nothing better says so)
# charging/bedtime: Android batches the 15-min check; real check-ins came 15-35 min apart overnight (2026-11-08)
STALE = {"location": 45 * 60, "home": 6 * 3600, "wifi": 30 * 60, "charging": 50 * 60, "bedtime": 50 * 60, "watch": 30 * 60,
         "alarm": 50 * 60}         # the alarm's time is used until it passes; this is only how recent "the phone said" is
PRIORITY_STALE_S = 6 * 3600       # a priority phone silent this long no longer blocks another phone
MULTI_WINDOW_S = 24 * 3600        # phones seen in this window count as active for the person
MAX_PHONES = 6                    # cap per-person phone list, dropping the oldest

# person id → {"data": {...}, "ts": {field: when it was last reported}}, per store (tests run several apps)


def _bucket(store) -> dict[str, dict]:
    # kept on the store itself: keyed by id(store), a new store could inherit a freed one's address and its phones
    b = getattr(store, "_phone_ctx_cache", None)
    if b is None:
        b = {}
        store._phone_ctx_cache = b
    return b


def latest(store, pid: str) -> dict | None:
    b = _bucket(store)
    if pid not in b:
        saved = store.get(f"phone_ctx:{pid}")
        if saved:
            b[pid] = saved
    return b.get(pid)


def _record_phone(cur: dict, phone_id: str, device: str | None, now: float) -> None:
    phones_map = dict(cur.get("phones") or {})
    prev_dev = (phones_map.get(phone_id) or {}).get("device") if isinstance(phones_map.get(phone_id), dict) else None
    dev = device[:60] if device else prev_dev
    phones_map[phone_id] = {"device": dev, "seen": now}
    if len(phones_map) > MAX_PHONES:
        keep = sorted(phones_map.items(),
                      key=lambda kv: (float((kv[1] or {}).get("seen") or 0), kv[0] == phone_id),
                      reverse=True)[:MAX_PHONES]
        phones_map = dict(keep)
    cur["phones"] = phones_map


def priority(store, pid: str) -> str | None:
    v = store.get(f"phone_priority:{pid}")
    return v if isinstance(v, str) and v else None


def set_priority(store, pid: str, phone_id: str | None) -> None:
    store.put(f"phone_priority:{pid}", phone_id or None)


def phones(store, pid: str, now: float, live_ids: set[str] | None = None) -> list[dict]:
    """Phones seen for this person in the last MULTI_WINDOW_S, newest first.
    When `live_ids` (current session ids for the person's account) is given, drop signed-out session ids
    (never 'dev:' ids) and clear priority if it pointed at one."""
    cur = latest(store, pid)
    prio = priority(store, pid)
    if not cur or not isinstance(cur.get("phones"), dict):
        if live_ids is not None and prio and not prio.startswith("dev:") and prio not in live_ids:
            set_priority(store, pid, None)
        return []
    phones_map = dict(cur["phones"])
    changed = False
    if live_ids is not None:
        for k in list(phones_map):
            if not k.startswith("dev:") and k not in live_ids:
                phones_map.pop(k, None)
                changed = True
                if prio == k:
                    set_priority(store, pid, None)
                    prio = None
        if prio and not prio.startswith("dev:") and prio not in live_ids:
            set_priority(store, pid, None)
            prio = None
    if changed:
        cur["phones"] = phones_map
        _bucket(store)[pid] = cur
        store.put(f"phone_ctx:{pid}", cur)
    out = []
    for k, info in phones_map.items():
        if not isinstance(info, dict):
            continue
        seen = info.get("seen")
        if seen is None or now - float(seen) > MULTI_WINDOW_S:
            continue
        out.append({"id": k, "device": info.get("device"), "seen": float(seen), "priority": k == prio})
    out.sort(key=lambda x: x["seen"], reverse=True)
    return out


def update(store, pid: str, fields: dict, now: float, device: str | None = None,
           sharing: list[str] | None = None, phone_id: str | None = None) -> dict:
    """Store what the app sent. Only fields present are updated; each keeps its own time."""
    cur = latest(store, pid) or {"data": {}, "ts": {}}
    if phone_id:
        prio = priority(store, pid)
        if prio and phone_id != prio:
            pinfo = (cur.get("phones") or {}).get(prio)
            pseen = pinfo.get("seen") if isinstance(pinfo, dict) else None
            if pseen is not None and now - float(pseen) <= PRIORITY_STALE_S:
                _record_phone(cur, phone_id, device, now)
                _bucket(store)[pid] = cur
                store.put(f"phone_ctx:{pid}", cur)
                return cur
        _record_phone(cur, phone_id, device, now)
    wifi_prev = (cur.get("ts") or {}).get("wifi_home")      # when the phone last said anything about the Wi-Fi
    for k, v in fields.items():
        cur["data"][k] = v
        cur["ts"][k] = now
    if fields.get("steps_total") is not None and fields.get("steps_at") is not None:
        sa, st_val = float(fields["steps_at"]), float(fields["steps_total"])
        hist = list(cur.get("steps_hist") or [])
        if hist and st_val < hist[-1][1]:
            hist = [[sa, st_val]]                        # phone rebooted: cumulative counter reset, start afresh
        elif hist and sa == hist[-1][0]:
            hist[-1] = [sa, st_val]
        else:
            hist.append([sa, st_val])
        cur["steps_hist"] = hist[-12:]
    if device:
        cur["device"] = device[:60]
    if "wifi_home" in fields:
        # off since this report, unless it already said "off" lately (a phone silent for a while starts afresh)
        if fields["wifi_home"] is False and (not cur.get("wifi_off_since") or wifi_prev is None
                                             or now - wifi_prev > STALE["wifi"]):
            cur["wifi_off_since"] = now
        elif fields["wifi_home"] is True:
            cur["wifi_off_since"] = None
    if sharing is not None:
        cur["sharing"] = [s for s in sharing if isinstance(s, str)][:12]
        # a switch turned off: forget what it used to say
        drop = {"location": ("home", "distance_km", "heading_home", "eta_min"), "wifi": ("wifi_home",),
                "calendar": ("evening_event_end", "early_start"), "alarm": ("next_alarm",),
                "charging": ("charging", "bedtime_mode"), "watch": ("watch_connected",), "dial": ("dials",),
                "steps": ("steps_total", "steps_at")}
        if "watch_hr" not in cur["sharing"] and store.get(f"watch_live:{pid}"):
            store.put(f"watch_live:{pid}", None)       # live watch heart rate switched off: stop using it at once
        if "steps" not in cur["sharing"]:
            cur.pop("steps_hist", None)
        if "wifi" not in cur["sharing"]:
            cur.pop("wifi_off_since", None)
        for src, keys in drop.items():
            if src not in cur["sharing"]:
                for k in keys:
                    cur["data"].pop(k, None)
                    cur["ts"].pop(k, None)
    # on the charger since when (a phone that hasn't been unplugged hasn't moved)
    if "charging" in fields:
        if fields["charging"] and not cur.get("charging_since"):
            cur["charging_since"] = now
        elif not fields["charging"]:
            cur["charging_since"] = None
            cur["near"] = None
    # bedtime mode on since when (a sign of going to sleep only when it comes on while they're in bed: sleepsign.py)
    if "bedtime_mode" in fields:
        if fields["bedtime_mode"] and not cur.get("bedtime_since"):
            cur["bedtime_since"] = now
        elif not fields["bedtime_mode"]:
            cur["bedtime_since"] = None
    if "dials" in fields:
        side = _near_side(store, fields.get("dials") or [], now, now)
        if side:
            cur["near"] = {"side": side, "at": now}
    cur["seen"] = now
    _bucket(store)[pid] = cur
    store.put(f"phone_ctx:{pid}", cur)
    return cur


def forget(store, pid: str) -> None:
    _bucket(store).pop(pid, None)
    store.put(f"phone_ctx:{pid}", None)
    set_priority(store, pid, None)


def fresh(cur: dict, key: str, kind: str, now: float):
    ts = (cur.get("ts") or {}).get(key)
    if ts is None or now - ts > STALE[kind] or now < ts - 300:
        return None
    return (cur.get("data") or {}).get(key)


def reported(cur: dict, key: str, kind: str, now: float) -> bool:
    """The phone sent this field lately (whatever it said, "none" included)."""
    ts = (cur.get("ts") or {}).get(key)
    return ts is not None and ts - 300 <= now <= ts + STALE[kind]


def merge(ctx, store, p, now: float | None = None) -> None:
    """Fold the phone's report into a PersonContext (in place)."""
    now = _time.time() if now is None else now
    cur = latest(store, p.id)
    if not cur:
        return
    ctx.phone_seen = cur.get("seen")
    home = fresh(cur, "home", "home", now)
    dist = fresh(cur, "distance_km", "location", now)
    heading = fresh(cur, "heading_home", "location", now)
    eta = fresh(cur, "eta_min", "location", now)
    wifi = fresh(cur, "wifi_home", "wifi", now)
    from_gps_device = (ctx.why or "").startswith(("phone location", "on the way home"))
    if dist is not None and ctx.distance_km is None:
        ctx.distance_km = round(float(dist), 2)
    if heading and eta is not None and not from_gps_device:
        ctx.heading_home, ctx.eta_min = True, round(float(eta), 1)
    if home is True:
        ctx.home, ctx.why = True, "your phone: home"
    elif heading and eta is not None and float(eta) <= READY_MIN and not (ctx.home is True and from_gps_device):
        ctx.home, ctx.why = True, f"your phone: on the way home, about {round(float(eta))} min out"
    elif home is False and not (ctx.home is True and from_gps_device):
        ctx.home = False
        ctx.why = f"your phone: {round(float(dist), 1)} km away" if dist is not None else "your phone: away from home"
    if wifi is True and ctx.home is not True:
        ctx.home, ctx.why = True, "your phone is on the home Wi-Fi"
    elif (ctx.home is None and wifi is False and getattr(p.settings, "wifi_off_away", True)
          and (off_since := cur.get("wifi_off_since")) and now - off_since >= WIFI_AWAY_S):
        ctx.home = False
        ctx.why = f"your phone has been off the home Wi-Fi for {int((now - off_since) // 60)} min"
    # calendar on the phone: only times
    ev = (cur.get("data") or {}).get("evening_event_end")
    if ev and ev > now and ev - now < 20 * 3600:
        ctx.event_end = max(ctx.event_end or 0, float(ev)) or None
        ctx.busy_until = max(ctx.busy_until or 0, float(ev) + TRAVEL_S) or None
    es = (cur.get("data") or {}).get("early_start")
    if es and es > now and es - now < 30 * 3600:
        ctx.early_start = float(es) if ctx.early_start is None else min(ctx.early_start, float(es))
    al = (cur.get("data") or {}).get("next_alarm")
    if al and al > now and al - now < 24 * 3600:
        ctx.next_alarm = float(al)
    # the phone said lately what its next alarm is (none counts): a followed alarm it no longer reports was turned off
    ctx.alarm_reported = reported(cur, "next_alarm", "alarm", now)
    ctx.charging = fresh(cur, "charging", "charging", now)
    ctx.bedtime_mode = fresh(cur, "bedtime_mode", "bedtime", now)
    ctx.watch_connected = fresh(cur, "watch_connected", "watch", now)
    side = bedside_side(store, cur, now)
    ctx.near_dial = side
    if side and ctx.home is not True:
        ctx.home, ctx.why = True, f"your phone is by the {side} dial"


# ---------- bedside dials (Bluetooth beacons) ----------
# Each bedside dial advertises an iBeacon (Ember & Tide UUID, major 1, minor = which dial). At night, with the phone
# on the charger or in bedtime mode, the app does a short low-power scan and reports the dials it hears. A phone
# lying next to the left dial is a good hint that its owner is in bed on the left. It's a WEAK in-bed vote for that
# person's own side only (like a motion sensor); hearing no dial is never a "not in bed" vote.
DIAL_UUID = "7c1f0e2a-5d3b-4e8a-9b6c-ed0a11e1de00"
DEFAULT_BEACONS = [{"minor": 1, "side": "left", "name": "Left dial"}, {"minor": 2, "side": "right", "name": "Right dial"}]
NEAR_RSSI = -70.0              # dBm: this strong means the phone is right by that dial
CLEARER_DB = 8.0               # or this much stronger than the other dial
SIGHTING_S = 20 * 60           # a sighting counts for this long (the phone scans every 15 min)
FAINT_RSSI = -88.0             # weaker than this the other dial is across the room
STICKY_S = 3 * 3600            # a near sighting holds while the phone stays plugged in, up to this long
BEDSIDE_WEIGHT = 0.15          # its share in the in-bed vote (the bed strip is 0.5)


def dial_beacons(store) -> list[dict]:
    v = store.get("dial_beacons")
    return v if isinstance(v, list) and v else DEFAULT_BEACONS


def bedside_side(store, cur: dict | None, now: float) -> str | None:
    """Which side's dial the phone is lying by right now, or None."""
    if not cur:
        return None
    ts = (cur.get("ts") or {}).get("dials")
    seen = (cur.get("data") or {}).get("dials") or []
    if fresh(cur, "charging", "charging", now) or fresh(cur, "bedtime_mode", "bedtime", now):
        side = _near_side(store, seen, ts, now) if ts is not None and now - ts <= SIGHTING_S else None
        if side:
            return side                               # only a phone put down for the night counts
    elif not (cur.get("data") or {}).get("charging"):
        return None
    # (no fresh report: Android 15+ can hold the phone's check for an hour or more; the last report said plugged in)
    # a scan with the screen off can miss the dial: if the phone was heard right by a dial and hasn't been unplugged
    # since, it's still lying there (2026-11-08: one 02:09 scan caught only the far dial)
    near, since = cur.get("near") or {}, cur.get("charging_since")
    if near.get("side") and since is not None and since <= near.get("at", 0) and now - near["at"] <= STICKY_S:
        # ...unless this scan hears the OTHER side's dial as the strongest, and not faintly: then it has moved
        sides = {int(b["minor"]): b["side"] for b in dial_beacons(store) if b.get("side") in ("left", "right")}
        strongest = max(((float(d.get("rssi", -999)), sides.get(int(d.get("minor", -1)))) for d in seen),
                        key=lambda x: x[0], default=None)
        if strongest and strongest[1] and strongest[1] != near["side"] and strongest[0] >= FAINT_RSSI:
            return None
        return near["side"]
    return None


def _near_side(store, seen: list, ts: float, now: float) -> str | None:
    """From one scan's dials: the side whose dial the phone is right by, or None."""
    sides = {int(b["minor"]): b["side"] for b in dial_beacons(store) if b.get("side") in ("left", "right")}
    heard = sorted(((float(d["rssi"]), sides.get(int(d["minor"]))) for d in seen
                    if sides.get(int(d.get("minor", -1))) and now - float(d.get("seen_at") or ts) <= SIGHTING_S),
                   reverse=True)
    if not heard:
        return None
    best_rssi, best_side = heard[0]
    other = next((r for r, s in heard[1:] if s != best_side), None)
    if best_rssi >= NEAR_RSSI or (other is not None and best_rssi - other >= CLEARER_DB):
        return best_side
    return None


PHONE_FRESH_S = 20 * 60        # the phone must have checked in this recently to say anything about where its owner is
PICK_UP_S = 2 * 60             # getting up, a phone may still lie on its charger this long
SCAN_RECHECK_S = 90            # a report this long after the dial scan, with no new scan: the phone was picked up since


def bedside_state(store, cur: dict | None, zone: str, now: float) -> str | None:
    """Supporting evidence for "is it them on `zone`?" (pets.py), never enough alone:
    - "in":  the phone lies by that side's dial (on the charger or in bedtime mode), or a scan in the last SIGHTING_S
             heard that dial strongly (NEAR_RSSI or better) and the phone hasn't checked in since without scanning;
    - "out": a fresh phone on the home Wi-Fi, NOT charging, and that side's dial not heard lately or only weakly
             (−83 dBm from across the room counts as not at the bedside);
    - None:  anything else: a phone heard right by the dial lately but picked up since (it checked in again without a
             scan, so the screen was on: in bed or walking around, it can't tell), or a phone that hasn't checked in
             for PHONE_FRESH_S (stale is unknown, never evidence)."""
    if not cur or not cur.get("seen") or now - float(cur["seen"]) > PHONE_FRESH_S:
        return None
    if bedside_side(store, cur, now) == zone:
        return "in"
    minors = {int(b["minor"]) for b in dial_beacons(store) if b.get("side") == zone}
    ts = (cur.get("ts") or {}).get("dials")
    own = [float(d.get("rssi", -999)) for d in (cur.get("data") or {}).get("dials") or []
           if int(d.get("minor", -1)) in minors and ts is not None and now - float(d.get("seen_at") or ts) <= SIGHTING_S]
    if own and max(own) >= NEAR_RSSI:
        # The phone only scans with the screen off (or charging / in bedtime mode). If it has checked in again since
        # without a scan, it was picked up: it no longer vouches for the bedside, and it doesn't say "up" either
        # (2026-11-14: set down by the bed at 23:41, picked up, and that one scan kept saying "in" until 00:01)
        if float(cur["seen"]) - float(ts) > SCAN_RECHECK_S:
            return None
        return "in"
    if fresh(cur, "wifi_home", "wifi", now) is True and fresh(cur, "charging", "charging", now) is False:
        return "out"
    return None


def steps_since(cur: dict | None, t: float, now: float) -> int | None:
    """Steps counted strictly after `t`, using only readings taken at or after `t` (first is the baseline, latest is
    the end). None when fewer than two such readings exist or the latest is older than PHONE_FRESH_S."""
    if not cur:
        return None
    pts = [(float(at), float(tot)) for at, tot in (cur.get("steps_hist") or []) if float(at) >= t]
    if len(pts) < 2 or now - pts[-1][0] > PHONE_FRESH_S:
        return None
    return max(0, round(pts[-1][1] - pts[0][1]))


STILL_STEPS = 10               # fewer new steps than this since the last walk: the phone was handled, not carried about
STILL_S = 3 * 60               # a check-in this long after the last walk without more steps: they have stopped walking


def walking_since(cur: dict | None, t: float, now: float) -> int | None:
    """Steps counted after `t` (steps_since) while their owner still looks up and about. None once a check-in STILL_S or
    more after the last walk counted no more steps (they may have lain down since), and when the phone has gone quiet."""
    n = steps_since(cur, t, now)
    if n is None:
        return None
    walk = last_walk(cur, t)
    last = max(float(at) for at, _ in cur["steps_hist"])
    return n if walk is not None and last - walk < STILL_S else None


def last_walk(cur: dict | None, t: float) -> float | None:
    """The newest check-in after `t` that counted STILL_STEPS or more new steps: they were up some time before it."""
    pts = [(float(at), float(tot)) for at, tot in ((cur or {}).get("steps_hist") or []) if float(at) >= t]
    walk, mark = None, pts[0][1] if pts else 0.0
    for at, tot in pts[1:]:
        if tot - mark >= STILL_STEPS:
            walk, mark = at, tot
    return walk


def gone_quiet(cur: dict | None, now: float) -> bool:
    """The phone has reported before, but not for PHONE_FRESH_S. That is no evidence by itself (bedside_state says None);
    pets.py only uses it to not drop what the phone's last word already established."""
    return bool(cur and cur.get("seen") and now - float(cur["seen"]) > PHONE_FRESH_S)


def silent_since(cur: dict | None, empty_since: float | None, now: float) -> bool:
    """The strip has read empty for PHONE_FRESH_S and the phone's last word is from before that, or from the moments in
    which its owner was only just getting up (PICK_UP_S)."""
    return bool(cur and empty_since is not None and now - empty_since >= PHONE_FRESH_S
                and float(cur.get("seen") or 0) < empty_since + PICK_UP_S)


def bedside_vote(store, household, zone: str, now: float, empty_since: float | None = None) -> float | None:
    """1.0 when the phone of the person on `zone` is lying by that side's dial; otherwise no vote at all.
    `empty_since`: since when the bed strip reads empty there. A phone that has said nothing since then can't know
    whether they left with it, so after PHONE_FRESH_S it stops vouching. (In two weeks of real nights the strip lost
    someone who was still there 16 times for more than three minutes. Unless it found them again before that, their
    phone reported within about ten minutes.)"""
    p = next((x for x in household.people if x.zone == zone), None)
    if p is None:
        return None
    cur = latest(store, p.id)
    if silent_since(cur, empty_since, now):
        return None
    return 1.0 if bedside_side(store, cur, now) == zone else None
