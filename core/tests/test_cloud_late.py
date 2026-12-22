"""Cloud accounts: a watch or ring that reaches its maker days late, imports off the event loop, and disconnecting."""

import asyncio
import threading
from types import SimpleNamespace

import httpx

from embertide.engine.sleeps import all_for
from embertide.store import Store
from test_cloud import H, Fake, client, connect, iso, ts


def _whoop(records):
    """A fake WHOOP whose sleeps are `records` [(start, end)], answering only the asked-for days."""
    asked = []

    def sleep(req):
        from urllib.parse import parse_qs, urlsplit
        since = parse_qs(urlsplit(str(req.url)).query)["start"][0][:10]
        asked.append(since)
        out = [{"id": f"s{a}", "start": iso(a), "end": iso(b), "nap": False,
                "score": {"respiratory_rate": 15.0}} for a, b in records if a[:10] >= since]
        return httpx.Response(200, json={"records": out, "next_token": None})
    fake = Fake({("api.prod.whoop.com", "/oauth/oauth2/token"): lambda r: httpx.Response(200, json={"access_token": "a", "refresh_token": "r", "expires_in": 3600}),
                 ("api.prod.whoop.com", "/developer/v2/activity/sleep"): sleep,
                 ("api.prod.whoop.com", "/developer/v2/recovery"): lambda r: httpx.Response(200, json={"records": []})})
    return fake, asked


def test_nights_uploaded_days_late_are_fetched(tmp_path):
    records = [("2026-11-04T23:00", "2026-11-05T07:00")]
    fake, asked = _whoop(records)
    with client(tmp_path) as c:
        def sync(when):
            c.post("/api/sim", json={"jump_to": when}, headers=H)
            asked.clear()
            assert c.post("/api/cloud/me/whoop/sync", json={"person": "p2"}, headers=H).status_code == 200
        c.post("/api/sim", json={"jump_to": "2026-11-05T12:00"}, headers=H)
        p, _ = connect(c, "whoop", fake)
        sync("2026-11-05T13:00")
        for d in range(6, 11):                                   # the strap isn't uploading; the server keeps looking
            sync(f"2026-11-{d:02d}T12:00")
            assert len(asked) == 1
        records += [(f"2026-11-{d:02d}T23:00", f"2026-11-{d + 1:02d}T07:00") for d in range(5, 11)]
        sync("2026-11-11T12:00")                                 # all of them at once
        assert asked[-1] <= "2026-11-05"
        assert [x["start"] for x in all_for(c.app.state.cloud.c.store, "p2")] == [ts(a) for a, _ in records]
        sync("2026-11-11T14:00")
        assert len(asked) == 1                                   # and only once


def test_an_import_leaves_the_loop_free(tmp_path, monkeypatch):
    from embertide.cloud import base
    fake, _ = _whoop([("2026-11-04T23:00", "2026-11-05T07:00")])
    with client(tmp_path) as c:
        c.post("/api/sim", json={"jump_to": "2026-11-05T12:00"}, headers=H)
        p, _ = connect(c, "whoop", fake)
        on = []
        real = base.store_data
        monkeypatch.setattr(base, "store_data", lambda *a, **k: (on.append(threading.get_ident()), real(*a, **k))[1])
        loop = c.portal.call(_ident)
        c.portal.call(p.sync, "p2")
        assert on and loop not in on


async def _ident():
    return threading.get_ident()


async def test_disconnecting_waits_for_a_running_sync(tmp_path):
    from embertide.cloud.base import CloudConnector
    store = Store(tmp_path / "s.db")
    p = CloudConnector.__new__(CloudConnector)
    p.c, p.store, p._locks = SimpleNamespace(store=store), store, {}
    p.revoke_url = None
    store.put(p.k("token", "p1"), {"access_token": "old"})
    gate = asyncio.Event()

    async def running():
        async with p._locks.setdefault("p1", asyncio.Lock()):
            await gate.wait()
            store.put(p.k("token", "p1"), {"access_token": "refreshed"})
    t = asyncio.create_task(running())
    await asyncio.sleep(0)
    d = asyncio.create_task(p.disconnect("p1"))
    await asyncio.sleep(0.01)
    gate.set()
    await asyncio.gather(t, d)
    assert not store.get(p.k("token", "p1"))
