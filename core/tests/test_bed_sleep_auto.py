"""The bed maker's own sleep staging is read by itself once a night is over (bed_sleep.py), not only when someone
opens that night on the Sleep screen. Reported: Orion had last night's sleep, the Sleep screen was open, and nothing
arrived."""
from datetime import date

import embertide.bed_sleep as BS
from embertide.bed_sleep import BedSleep
from embertide.drivers.orion_cloud import Stages
from embertide.engine.summary import night_window
from test_scenarios import Night

D = date(2026, 11, 5)


def _maker(n, monkeypatch, answers):
    """The bed gets a maker that scores nights; `answers` is what it has each time it is asked (the last one repeats)."""
    asked, mono = [], [1000.0]

    async def fetch_stages(day, zone=None, window=None):
        asked.append((day, zone))
        a = answers[min(len(asked), len(answers)) - 1]
        out = Stages([{"start": window[0] + 7200, "end": window[0] + 7200 + 3600 * a, "stage": "light"}] if a else [])
        out.in_progress = a == 0.5
        return out
    monkeypatch.setattr(n.c.driver, "fetch_stages", fetch_stages, raising=False)
    monkeypatch.setattr(BS.time, "monotonic", lambda: mono[0])
    return BedSleep(n.c), asked, mono


async def _night(tmp_path, until="2026-11-06T06:50"):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:40")
    n.present("left", False)
    await n.until(until)
    return n


async def test_read_by_itself_once_they_are_up(tmp_path, monkeypatch):
    n = await _night(tmp_path, "2026-11-06T07:30")
    assert n.e(n.p1).s.state == "done"
    bs, asked, mono = _maker(n, monkeypatch, [6])
    assert await bs.sweep() >= 1
    assert ("2026-11-05", "left") in asked
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    got = n.store.get_stages("p1", *win)["orion"]
    assert got["label"].startswith("Orion") and len(got["segments"]) == 1
    # the morning isn't over (back to bed, and the maker adds to the night): read once more when it is, then left alone
    assert "p1:2026-11-05" not in bs.done
    n.clock.jump_to(n.clock.now_ts() + 5 * 3600)
    mono[0] += 5 * 3600
    await bs.sweep()
    assert "p1:2026-11-05" in bs.done
    before = len(asked)
    mono[0] += 24 * 3600
    await bs.sweep()
    assert [a for a in asked[before:] if a == ("2026-11-05", "left")] == []


async def test_not_while_the_night_is_still_going(tmp_path, monkeypatch):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T03:00")
    bs, asked, _ = _maker(n, monkeypatch, [6])
    await bs.sweep()
    assert ("2026-11-05", "left") not in asked
    n.present("left", False)                                                    # up for an hour in the night: not over either
    await n.until("2026-11-06T03:40")
    await bs.sweep()
    assert ("2026-11-05", "left") not in asked


async def test_asked_again_more_slowly_while_the_maker_has_nothing(tmp_path, monkeypatch):
    n = await _night(tmp_path, "2026-11-06T07:30")
    bs, asked, mono = _maker(n, monkeypatch, [0, 0, 0.5, 6])
    mine = lambda: [a for a in asked if a == ("2026-11-05", "left")]  # noqa: E731
    await bs.sweep()
    assert len(mine()) == 1
    mono[0] += 10 * 60
    await bs.sweep()
    assert len(mine()) == 1                                                     # too soon
    mono[0] += 21 * 60                                                          # 31 min after the first: the second wait is 30
    await bs.sweep()
    assert len(mine()) == 2
    mono[0] += 31 * 60
    await bs.sweep()
    assert len(mine()) == 2                                                     # the third wait is an hour
    mono[0] += 30 * 60
    await bs.sweep()
    assert len(mine()) == 3 and "p1:2026-11-05" not in bs.done                  # still being recorded: stored, not final
    assert n.store.get_stages("p1", 0, 2e9)["orion"]["segments"]
    mono[0] += 2 * 3600 + 60
    n.clock.jump_to(n.clock.now_ts() + 6 * 3600)                                # the afternoon: the night's window is past
    await bs.sweep()
    assert len(mine()) == 4 and "p1:2026-11-05" in bs.done


async def test_a_bed_without_a_maker_is_never_asked(tmp_path):
    n = await _night(tmp_path, "2026-11-06T07:30")
    bs = BedSleep(n.c)
    assert bs.due() == [] and await bs.sweep() == 0


async def test_opening_the_night_and_the_automatic_read_share_one_record(tmp_path, monkeypatch):
    n = await _night(tmp_path, "2026-11-06T13:00")
    bs, asked, mono = _maker(n, monkeypatch, [6])
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    assert await bs.fetch(n.p1, D, win) is True                                 # someone opened that night
    mono[0] += 24 * 3600
    await bs.sweep()
    assert asked.count(("2026-11-05", "left")) == 1


async def test_someone_looking_while_it_is_being_read_waits_for_it(tmp_path, monkeypatch):
    import asyncio
    n = await _night(tmp_path, "2026-11-06T13:00")
    bs, asked, _ = _maker(n, monkeypatch, [6])
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    slow, real = asyncio.Event(), n.c.driver.fetch_stages

    async def fetch_stages(day, zone=None, window=None):
        await slow.wait()
        return await real(day, zone, window)
    monkeypatch.setattr(n.c.driver, "fetch_stages", fetch_stages, raising=False)
    first = asyncio.ensure_future(bs.fetch(n.p1, D, win, auto=True))             # the loop is reading it
    await asyncio.sleep(0)
    second = asyncio.ensure_future(bs.fetch(n.p1, D, win))                       # ... and someone opens that night
    await asyncio.sleep(0)
    assert not second.done()                                                     # not turned away with nothing
    slow.set()
    assert await first is True and await second is True
    assert asked.count(("2026-11-05", "left")) == 1 and n.store.get_stages("p1", *win)["orion"]["segments"]


async def test_a_guests_side_and_a_side_left_alone_are_not_read(tmp_path, monkeypatch):
    n = await _night(tmp_path, "2026-11-06T13:00")
    bs, asked, _ = _maker(n, monkeypatch, [6])
    n.c.leave_alone("p2")
    await bs.sweep()
    assert asked and not [a for a in asked if a[1] == "right"]
    bs.forget()
    assert not bs.done and not bs.last
