"""Fill a data folder with two weeks of past nights for the iPhone app's Sleep tests: `seed-nights.py <data folder> [YYYY-MM-DD]
[Left,Right]`. (Also for the server Apple's reviewers use, with names of its own: ios/SUBMIT.md.)

The nights come from the same simulated bed the demo uses; a few of them are then turned into the kinds a test wants
to see. Counted back from the morning the tests start at (that day, or today, 10:30 in New York):

  1  last night: a watch's and a ring's sleep stages, the ring's numbers, a nap the day before, changes made in the
     night, a review
  2  the bed's own estimate only, felt too warm, with a note
  3  a wearable that reports only minutes per stage
  4  marked away
  5  slept away, with the watch
  6  the bed was off and empty
"""
import asyncio
import random
import sys
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

from embertide.demo import build_demo_household, seed_demo_store
from embertide.store import Store

TZ = ZoneInfo("America/New_York")
PID, ZONE = "p1", "left"


def at(day, hm: str) -> float:
    """HH:MM on the night of `day`: times before noon are the next morning."""
    h, m = map(int, hm.split(":"))
    d = day + timedelta(days=1 if h < 12 else 0)
    return datetime(d.year, d.month, d.day, h, m, tzinfo=TZ).timestamp()


def adjust(store, day, hm: str, phase: str, delta: float, total: float) -> None:
    store.event(at(day, hm), "adjust", PID, "app", delta_c=delta, total_delta_c=total, phase=phase)


def main(folder: str, day: str | None = None, names: str = "Left,Right") -> None:
    Path(folder).mkdir(parents=True, exist_ok=True)
    store = Store(Path(folder) / "embertide.db")
    today = datetime.fromisoformat(day).replace(tzinfo=TZ) if day else datetime.now(TZ)
    now = today.replace(hour=10, minute=30, second=0, microsecond=0)
    hh = build_demo_household()
    p1, p2 = hh.people
    p1.name, p2.name = names.split(",")
    p1.settings.autopilot.learn_skip = True                # suggestions from the first morning
    for rh in p1.rhythms:
        rh.schedule.bedtime = "23:15"                      # in bed well before it every night: the guide says so
    asyncio.run(seed_demo_store(store, TZ.key, now.timestamp(), hh, nights=14))

    night = {i: (now - timedelta(days=i)).date() for i in range(1, 15)}
    db = store._db
    rnd = random.Random(4)

    # 1: last night. Two changes in the night, a hot flash made longer, the cat, out of bed once
    d = night[1]
    adjust(store, d, "03:40", "late", -0.56, -0.56)
    adjust(store, d, "03:42", "late", -0.56, -1.12)
    store.event(at(d, "01:05"), "hot_flash", PID, "watch", minutes=15)
    store.event(at(d, "01:12"), "flash_extended", PID, "app")
    store.event(at(d, "02:20"), "pet_suspected", None, "pets", zone=ZONE, pet="Milo", why="heart rate", evidence="heart", with_person=True)
    store.event(at(d, "02:41"), "pet_cleared", None, "pets", zone=ZONE)
    db.execute("UPDATE telemetry SET occupied=0, bed_occ=0, hr=NULL, br=NULL WHERE zone=? AND ts BETWEEN ? AND ?",
               (ZONE, at(d, "04:30"), at(d, "04:42")))
    db.execute("UPDATE stages SET source='demo_ring', label='Simulated Ring' WHERE person=? AND source='demo_watch' AND start BETWEEN ? AND ?",
               (PID, at(d, "18:00"), at(d, "11:00")))
    store.put(f"feedback:{PID}:{d}", None)
    store.put(f"ai_review:{PID}:{d}", {"model": "a test model", "answer":
              "Your side followed the plan closely.\n\nYou made Late night cooler twice, so a slightly cooler Late night may suit you."})
    for i in range(30):                                    # a month of the ring's temperature, and last night's numbers
        store.sample(at((now - timedelta(days=i + 1)).date(), "07:00"), f"wear:{PID}:temp_dev:Oura",
                     1.2 if i == 6 else round(0.35 * rnd.uniform(-1, 1), 2))
        store.sample(at((now - timedelta(days=i + 1)).date(), "07:00"), f"wear:{PID}:readiness:Oura", 74 + rnd.randint(-6, 9))
    for metric, value in (("readiness", 84), ("sleep_score", 88), ("temp_dev", 0.2), ("resting_hr", 51), ("night_breath", 14.2)):
        store.sample(at(d, "07:01"), f"wear:{PID}:{metric}:Oura", value)
    for m in range(0, 400, 20):
        store.sample(at(d, "23:00") + m * 60, f"wear:{PID}:hrv:Oura", 48 + rnd.randint(-8, 8))

    def sleep(key, day, a, b, kind, source, device, asleep, **more):
        return {"id": f"{source}:{key}", "source": source, "device": device, "kind": kind, "start": a, "end": b, "asleep_min": asleep,
                "segments": [], **more}
    noon = datetime(d.year, d.month, d.day, 14, 10, tzinfo=TZ).timestamp()
    sleeps = [
        sleep("n1", d, at(d, "22:40"), at(d, "06:30"), "night", "watch", "Simulated Watch", 431, hr_avg=58, hr_low=51),
        sleep("nap", d, noon, noon + 2700, "nap", "oura", "Oura", 38, where="away", where_why="Your side of the bed was empty."),
    ]

    # 2: only the bed's own estimate
    d = night[2]
    db.execute("DELETE FROM stages WHERE person=? AND start BETWEEN ? AND ?", (PID, at(d, "18:00"), at(d, "11:00")))
    store.put(f"feedback:{PID}:{d}", {"temp": "warm", "rested": 2, "note": "woke up hot around 3"})

    # 3 (and three older ones): minutes per stage, without when
    for i, deep in ((3, 71), (9, 64), (10, 80), (11, 58)):
        d = night[i]
        db.execute("DELETE FROM stages WHERE person=? AND start BETWEEN ? AND ?", (PID, at(d, "18:00"), at(d, "11:00")))
        sleeps.append(sleep(f"t{i}", d, at(d, "22:35"), at(d, "06:35"), "night", "whoop", "WHOOP", 440 - i,
                            deep_min=deep, light_min=231, rem_min=102, awake_min=19))

    # 4: away. 5: slept away with the watch. 6: the bed off and empty
    store.put(f"away_log:{PID}", [[at(night[4], "18:00"), at(night[4], "11:00")]])
    for i in (4, 5, 6):
        d = night[i]
        a, b = at(d, "17:00"), at(d, "11:30")
        db.execute("UPDATE telemetry SET occupied=0, bed_occ=0, hr=NULL, br=NULL, on_=0, target=NULL, phase=NULL WHERE person=? AND ts BETWEEN ? AND ?", (PID, a, b))
        db.execute("DELETE FROM events WHERE person=? AND ts BETWEEN ? AND ?", (PID, a, b))
        store.put(f"feedback:{PID}:{d}", None)
        if i != 5:
            db.execute("DELETE FROM stages WHERE person=? AND start BETWEEN ? AND ?", (PID, a, b))

    store.put(f"sleeps:{PID}", sorted(sleeps, key=lambda x: x["start"]))
    db.commit()
    db.close()
    print("seeded", ", ".join(f"{i}: {night[i]}" for i in range(1, 8)))


main(*sys.argv[1:3])
