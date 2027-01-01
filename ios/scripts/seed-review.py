"""Fill an empty data folder with the demo's household (Alex, Sam and the cat Milo) and two weeks of their nights:
`seed-review.py <data folder> [YYYY-MM-DD]`. For the App Store's pictures (the `shots` job of .github/workflows/ios.yml)
and for the server Apple's reviewers sign in to (SUBMIT.md). The nights end on the morning of that day, or of today."""
import asyncio
import sys
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

from embertide.demo import seed_demo_store
from embertide.store import Store

TZ = ZoneInfo("America/New_York")


def main(folder: str, day: str | None = None) -> None:
    Path(folder).mkdir(parents=True, exist_ok=True)
    place = Path(folder) / "embertide.db"
    if place.exists():
        sys.exit(f"{place} is there already: this is only for an empty folder")
    today = datetime.fromisoformat(day).replace(tzinfo=TZ) if day else datetime.now(TZ)
    store = Store(place)
    asyncio.run(seed_demo_store(store, TZ.key, today.replace(hour=10, minute=30, second=0, microsecond=0).timestamp(), nights=14))
    store._db.commit()
    store._db.close()
    print("seeded 14 nights")


main(*sys.argv[1:3])
