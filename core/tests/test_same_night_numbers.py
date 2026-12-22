"""One night, one set of numbers: the morning card, the morning notification, the AI review and a connected AI app say
what Sleep shows, which follows "Which to trust more" (the watch or ring, both, or the bed)."""

import json
from datetime import date
from types import SimpleNamespace

import httpx

from embertide.autopilot_api import _review
from embertide.config import Config
from embertide.engine import compare as C
from embertide.engine import morning as mo
from embertide.engine.summary import summarize
from embertide.mcp_server import Tools
from test_autopilot_suite import ts
from test_notify_review import morning

D = "2026-11-05"


async def _with_watch(tmp_path):
    n = await morning(tmp_path)
    segs = [{"start": ts("2026-11-05T22:20"), "end": ts("2026-11-05T22:55"), "stage": "awake"},
            {"start": ts("2026-11-05T22:55"), "end": ts("2026-11-06T06:20"), "stage": "light"},
            {"start": ts("2026-11-06T06:20"), "end": ts("2026-11-06T06:35"), "stage": "awake"}]
    n.store.put_stages("p1", "hc", "Watch", segs, segs[0]["start"], segs[-1]["end"])
    return n


async def test_every_place_shows_the_same_night(tmp_path, monkeypatch):
    n = await _with_watch(tmp_path)
    monkeypatch.setattr(mo, "waiting_suggestions", lambda *a, **k: [])
    now, sent = n.clock.now_ts(), []

    async def model(self, url, json=None, headers=None, **kw):
        sent.append(json)
        return httpx.Response(200, json={"choices": [{"message": {"content": "Fine."}}]}, request=httpx.Request("POST", url))
    monkeypatch.setattr(httpx.AsyncClient, "post", model)
    cfg = Config()
    cfg.llm_url = "http://fake/v1"
    state = SimpleNamespace(controller=n.c, cfg=cfg)
    bed = summarize(n.store, n.p1, date.fromisoformat(D), n.c.clock.tz, now)
    for trust in ("wearable", "balanced", "bed"):
        n.p1.settings.autopilot.trust_more = trust
        shown = C.lean_summary(n.store, n.p1, summarize(n.store, n.p1, date.fromisoformat(D), n.c.clock.tz, now), n.c.clock.tz, now)
        want = (shown["in_bed_min"], shown["time_to_settle_min"])
        if trust == "wearable":
            assert want[1] == 35 and want != (bed["in_bed_min"], bed["time_to_settle_min"])
        card = next(c for c in mo.feed(n.c, n.p1, now)["cards"] if c["kind"] == "night")
        assert (card["in_bed_min"], card["settle_min"]) == want, trust
        note = n.c.notifier._morning(n.p1, D, now)
        h, m = divmod(want[0], 60)
        assert f"{h} h {m} min in bed" in note.body and f"settled in {want[1]} min" in note.body, trust
        row = Tools(state, SimpleNamespace(person="p1"), None).night_row(date.fromisoformat(D), full=True)
        assert (row["in_bed_min"], row["time_to_settle_min"]) == want, trust
        await _review(state, n.p1, D, None)
        told = json.loads(sent[-1]["messages"][-1]["content"].split("```json\n", 1)[1].split("\n```", 1)[0])["night"]
        assert (told["in_bed_min"], told["time_to_settle_min"], told["settled_min"]) == (*want, shown["settled_min"]), trust
