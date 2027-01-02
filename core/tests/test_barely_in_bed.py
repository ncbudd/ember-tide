"""Twenty minutes in the side and then nothing more is not a night: no "0 h 20 min in bed" with a check-in question, no
card, no review of it. Half an hour is where a night begins to count, as in the list of nights Autopilot learns from."""

import pytest

from embertide.engine import morning as mo
from embertide.engine.compare import shown_night
from embertide.notify import Notifier
from test_notify import Fake, providers
from test_notify_review import out
from test_scenarios import Night

NIGHT = "2026-11-05"


async def after(tmp_path, monkeypatch, until: str):
    """In their side from 22:30 until `until`, then not again; the next morning at 08:30."""
    from datetime import date
    monkeypatch.setattr(mo, "waiting_suggestions", lambda *a, **k: [])
    n = Night(tmp_path, f"{NIGHT}T22:00")
    n.c.notifier = Notifier(n.c, None, client=Fake().client())
    n.c.notifier.save_providers(providers())
    await n.until(f"{NIGHT}T22:30", dt=60)
    n.present("left", True)
    await n.until(f"{NIGHT}T{until}", dt=15)
    n.present("left", False)
    await n.until("2026-11-06T08:30", dt=60)
    n.c.notifier._snap = n.c.snapshot()
    n.p1.settings.autopilot.ai_review = True
    now = n.clock.now_ts()
    n.store.put(f"ai_review:{n.p1.id}:{NIGHT}", {"answer": "A short one.", "model": "m", "proposal": None})
    s = shown_night(n.store, n.p1, date.fromisoformat(NIGHT), n.clock.tz, now)
    return n, s, [c["kind"] for c in mo.feed(n.c, n.p1, now)["cards"]], n.c.notifier._morning(n.p1, NIGHT, now), \
        n.c.notifier.review_message(n.p1, NIGHT, out())


@pytest.mark.parametrize("until", ["22:36", "22:50"])           # (6 minutes were "not there at all" before, too)
async def test_a_few_minutes_in_bed_are_no_night(tmp_path, monkeypatch, until):
    n, s, cards, message, review = await after(tmp_path, monkeypatch, until)
    assert s["has_data"] and 0 < s["in_bed_min"] < 30, s["in_bed_min"]
    assert cards == [] and message is None and review is None


async def test_a_short_night_still_gets_its_morning(tmp_path, monkeypatch):
    n, s, cards, message, review = await after(tmp_path, monkeypatch, "23:15")
    assert s["in_bed_min"] >= 30
    assert cards == ["night", "review"] and message and "in bed" in message.body and review
