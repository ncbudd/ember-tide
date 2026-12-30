"""Sleep → Review, "What is this based on?": each thing is named with where it came from.

Found in the review before 1.0: every night with a heart rate said "Your watch or ring: heart rate and sleep stages",
also in a home with no watch or ring at all, because the bed's own heart rate and its own asleep estimate were taken
for a wearable's."""

from __future__ import annotations

from datetime import date

from embertide.engine import morning as mo
from test_scenarios import Night, ts

NIGHT = date(2026, 11, 5)


async def a_night(tmp_path) -> Night:
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:40")
    n.present("left", False)
    await n.until("2026-11-06T09:00")
    return n


def worn(lines: list[str]) -> list[str]:
    return [x for x in lines if "watch" in x.lower() or "ring" in x.lower()]


async def test_a_night_with_no_watch_or_ring_does_not_name_one(tmp_path):
    n = await a_night(tmp_path)
    page = mo.review_page(n.c, n.p1, NIGHT, n.clock.now_ts())
    assert page["has_data"] and page["basis"][0].startswith("The bed: ")
    assert worn(page["basis"]) == []
    assert "The bed's sensors: heart rate and breathing" in page["basis"]      # what the bed measured is the bed's


async def test_a_watch_is_named_with_what_it_recorded_that_night(tmp_path):
    n = await a_night(tmp_path)
    a = ts("2026-11-05T22:40")
    n.store.put_stages("p1", "watch", "Watch", [{"start": a, "end": a + 3600, "stage": "light"},
                                                {"start": a + 3600, "end": a + 7200, "stage": "deep"}], a, a + 86400)
    assert worn(mo.review_page(n.c, n.p1, NIGHT, n.clock.now_ts())["basis"]) == ["Your watch or ring: sleep stages"]
    n.store.samples_many([(a + i * 300, "wear:p1:hr:Watch", 55.0) for i in range(60)])
    assert worn(mo.review_page(n.c, n.p1, NIGHT, n.clock.now_ts())["basis"]) == ["Your watch or ring: heart rate and sleep stages"]
    n.store.samples_many([(a + i * 300, "wear:p1:skin_temp:Ring", 34.5) for i in range(60)])
    assert worn(mo.review_page(n.c, n.p1, NIGHT, n.clock.now_ts())["basis"]) == ["Your watch or ring: heart rate, skin temperature and sleep stages"]


async def test_another_nights_watch_data_is_not_this_nights(tmp_path):
    n = await a_night(tmp_path)
    a = ts("2026-11-03T22:40")                                    # two nights earlier
    n.store.put_stages("p1", "watch", "Watch", [{"start": a, "end": a + 3600, "stage": "light"}], a, a + 86400)
    n.store.samples_many([(a + i * 300, "wear:p1:hr:Watch", 55.0) for i in range(60)])
    assert worn(mo.review_page(n.c, n.p1, NIGHT, n.clock.now_ts())["basis"]) == []


def test_the_words():
    assert mo.basis({"has_data": True}, {}) == ["The bed: when you were on your side and its temperature, through the night"]
    b = mo.basis({"adjustments": 2, "hot_flashes": 1, "hr_avg": 55, "settled_min": 300}, {"temp": "cold"})
    assert b == ["The bed: when you were on your side and its temperature, through the night",
                 "The bed's sensors: heart rate",
                 "Your own changes: 2 on the dial or in the app", "1 hot or cold flash", "Your check-in: too cold"]
    assert mo.basis({"br_avg": 13.1}, {})[1] == "The bed's sensors: breathing"
    assert mo.basis({"hr_avg": 55}, {}, ["sleep stages"])[-1] == "Your watch or ring: sleep stages"
    # a night slept away from the bed is known from the watch alone
    away = mo.basis({"slept_away": True, "hr_avg": 52, "settled_min": 400}, {}, ["heart rate", "sleep stages"])
    assert away == ["Your watch or ring: heart rate and sleep stages"]
