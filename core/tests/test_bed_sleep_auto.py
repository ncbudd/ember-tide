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


async def test_over_here_but_the_maker_is_still_recording(tmp_path, monkeypatch):
    """Reported: the night ends in the morning and the side goes off, but Orion keeps its own recording open until it
    closes it by itself or it is ended in Orion's app. The night says so, and is read again soon when looked at."""
    n = await _night(tmp_path, "2026-11-06T07:30")
    bs, asked, mono = _maker(n, monkeypatch, [0.5, 0.5, 6])
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    assert not bs.still_recording(n.p1, D)                                      # nothing read yet: nothing claimed
    assert await bs.fetch(n.p1, D, win) is False
    assert bs.still_recording(n.p1, D) and not bs.still_recording(n.p2, D)
    mono[0] += 60
    await bs.fetch(n.p1, D, win)
    assert len(asked) == 1                                                      # not hammered
    mono[0] += 90                                                               # 2.5 min after the first, not 15
    await bs.fetch(n.p1, D, win)
    assert len(asked) == 2 and bs.still_recording(n.p1, D)
    mono[0] += 150
    await bs.fetch(n.p1, D, win)                                                # ended in the maker's app meanwhile
    assert len(asked) == 3 and not bs.still_recording(n.p1, D)
    bs.recording.add("p1:2026-11-05")
    bs.forget()                                                                 # another bed or account: nothing carried over
    assert not bs.recording


async def test_not_said_while_the_night_is_still_going_here(tmp_path, monkeypatch):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T03:00")
    bs, _, _ = _maker(n, monkeypatch, [0.5])
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    await bs.fetch(n.p1, D, win)                                                # someone looks at tonight in the night
    assert "p1:2026-11-05" in bs.recording and not bs.still_recording(n.p1, D)


def test_the_night_says_when_the_maker_is_still_recording(tmp_path):
    from fastapi.testclient import TestClient
    from embertide.app import create_app
    from embertide.config import Config
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, False
    with TestClient(create_app(cfg)) as c:
        assert c.post("/api/sim", json={"jump_to": "2026-11-06T13:00"}).status_code == 200
        assert "maker_recording" not in c.get("/api/people/p1/night?date=2026-11-05").json()
        bs = c.app.state.et_state.controller.bed_sleep
        bs.recording.add("p1:2026-11-05")
        assert c.get("/api/people/p1/night?date=2026-11-05").json()["maker_recording"] == "Orion"
        assert "maker_recording" not in c.get("/api/people/p2/night?date=2026-11-05").json()


def _ender(n, monkeypatch, answer=True):
    calls = []

    async def end_sleep_session():
        calls.append(n.clock.now_ts())
        if isinstance(answer, Exception):
            raise answer
        return answer
    monkeypatch.setattr(n.c.driver, "end_sleep_session", end_sleep_session, raising=False)
    return calls


async def test_the_makers_recording_is_ended_with_the_night_when_chosen(tmp_path, monkeypatch):
    """Asked for: "I'm up" turns the side off but Orion keeps recording, so its results need a trip to Orion's app."""
    n = await _night(tmp_path, "2026-11-06T07:30")
    n.p1.settings.end_maker_session = True
    bs, asked, mono = _maker(n, monkeypatch, [0.5, 6])
    calls = _ender(n, monkeypatch)
    mine = lambda: [a for a in asked if a == ("2026-11-05", "left")]  # noqa: E731
    assert bs.next_sweep_s() == BS.SOON_S                                       # looked at soon after the night, not in 10 min
    await bs.sweep()
    assert len(calls) == 1 and len(mine()) == 1
    ev = n.events("maker_session_ended")
    assert len(ev) == 1 and ev[0]["ok"] is True and ev[0]["person"] == "p1" and ev[0]["night"] == "2026-11-05"
    mono[0] += 30
    await bs.sweep()
    assert len(mine()) == 1                                                     # a moment for the maker to close it
    mono[0] += 45
    await bs.sweep()                                                            # ... then read again: 75 s later, not 15 min
    assert len(mine()) == 2 and len(calls) == 1 and not bs.still_recording(n.p1, D)
    assert n.store.get_stages("p1", 0, 2e9)["orion"]["segments"]


async def test_once_a_night_even_when_the_maker_keeps_recording(tmp_path, monkeypatch):
    n = await _night(tmp_path, "2026-11-06T07:30")
    n.p1.settings.end_maker_session = True
    bs, asked, mono = _maker(n, monkeypatch, [0.5])
    calls = _ender(n, monkeypatch, False)                                       # the maker didn't take it
    for _ in range(5):
        await bs.sweep()
        mono[0] += 120
    assert len(calls) == 1 and bs.still_recording(n.p1, D)                      # the note stays, nothing is hammered
    assert 2 <= len([a for a in asked if a == ("2026-11-05", "left")]) <= 5
    assert n.events("maker_session_ended")[0]["ok"] is False


async def test_a_failed_call_is_noted_and_not_repeated(tmp_path, monkeypatch):
    from embertide.drivers.base import CommandError
    n = await _night(tmp_path, "2026-11-06T07:30")
    n.p1.settings.end_maker_session = True
    bs, _, mono = _maker(n, monkeypatch, [0.5])
    calls = _ender(n, monkeypatch, CommandError("no"))
    await bs.sweep()
    mono[0] += 600
    await bs.sweep()
    assert len(calls) == 1 and n.events("maker_session_ended")[0]["ok"] is False


async def test_not_ended_unless_chosen_and_never_under_someone_in_bed(tmp_path, monkeypatch):
    n = await _night(tmp_path, "2026-11-06T07:30")
    bs, asked, mono = _maker(n, monkeypatch, [0.5])
    calls = _ender(n, monkeypatch)
    await bs.sweep()
    assert calls == [] and bs.next_sweep_s() == BS.SOON_S                       # (soon only because it is still recording)
    n.p1.settings.end_maker_session = True
    n.present("left", True)                                                     # back on the bed
    await n.step(8)
    mono[0] += 20 * 60
    await bs.sweep()
    assert calls == []
    before = len(asked)
    mono[0] += 60
    await bs.sweep()
    assert calls == [] and len(asked) == before                                     # (nothing new is read a minute later)
    n.present("left", False)
    await n.step(8)
    e = n.e(n.p1)
    e.adjust(n.clock.now_ts(), temp_c=28.0)                                     # the side turned on by hand: they aren't done
    await n.step(2)
    mono[0] += 20 * 60
    await bs.sweep()
    assert calls == []
    e.clear_override(n.clock.now_ts())
    await n.step(2)
    mono[0] += 60
    await bs.sweep()
    assert len(calls) == 1                                                      # the side is empty now: a minute later, not at the next read


async def test_a_night_that_ended_on_an_empty_reading_waits_until_that_is_sure(tmp_path, monkeypatch):
    """A bed strip can read "empty" under a still sleeper: their recording must not be cut off on that alone."""
    n = await _night(tmp_path, "2026-11-06T07:30")
    n.p1.settings.end_maker_session = True
    bs, _, mono = _maker(n, monkeypatch, [0.5])
    calls = _ender(n, monkeypatch)
    e = n.e(n.p1)
    e.s.up_since = n.clock.now_ts() - 600                                       # ended on "empty", ten minutes ago
    await bs.sweep()
    mono[0] += 60
    await bs.sweep()
    assert calls == []
    e.s.up_since = n.clock.now_ts() - 41 * 60                                   # still empty forty minutes on
    mono[0] += 60
    await bs.sweep()
    assert len(calls) == 1


async def test_not_while_the_night_is_going_and_not_a_day_later(tmp_path, monkeypatch):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.p1.settings.end_maker_session = True
    n.present("left", True)
    await n.until("2026-11-06T03:00")
    n.present("left", False)                                                    # up in the night
    await n.until("2026-11-06T03:20")
    bs, _, mono = _maker(n, monkeypatch, [0.5])
    calls = _ender(n, monkeypatch)
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    await bs.fetch(n.p1, D, win)                                                # someone looks at tonight
    assert calls == []
    n.clock.jump_to(n.clock.now_ts() + 30 * 3600)                               # found still "recording" a day and more later
    mono[0] += 30 * 3600
    win = night_window(n.p1, D, n.c.clock.tz, n.clock.now_ts())
    await bs.fetch(n.p1, D, win)
    assert calls == []


async def test_a_bed_that_cannot_end_it_only_says_so(tmp_path, monkeypatch):
    n = await _night(tmp_path, "2026-11-06T07:30")
    n.p1.settings.end_maker_session = True
    bs, _, _ = _maker(n, monkeypatch, [0.5])
    await bs.sweep()
    assert bs.still_recording(n.p1, D) and not n.events("maker_session_ended") and not bs.ended
