"""The phone app without a server says when a newer version of itself is out, and mixes nothing up with the normal app."""

import asyncio

import httpx
import pytest

from embertide.clock import Clock
from embertide.solo import newer
from embertide.store import Store
from test_solo_app import App

APK = [{"name": "ember-tide-solo-android.apk"}]


def rel(tag, assets=APK, **kw):
    return {"tag_name": tag, "assets": assets, "prerelease": True, "draft": False, **kw}


@pytest.mark.parametrize("releases,want", [
    ([rel("v9.9.9"), rel("solo-v0.1.0"), rel("solo-v0.10.0"), rel("solo-v0.9.3")], "0.10.0"),
    ([rel("solo-v0.3.0", []), rel("solo-v0.4.0", [{"name": "SHA256SUMS.txt"}]), rel("solo-v0.2.0")], "0.2.0"),     # its files aren't there yet
    ([rel("solo-v0.3.0", draft=True), rel("solo-v1.2"), rel("solo-v1.2.3-rc1"), rel("solo-vx"), rel(None), None, 7, {}], None),
    ([], None), ({"message": "API rate limit exceeded"}, None),
])
def test_only_its_own_finished_versions_count(releases, want):
    assert newer.newest(releases) == want


@pytest.mark.parametrize("have,seen,want", [("0.1.0", "0.1.1", "0.1.1"), ("0.1.1", "0.1.1", None), ("0.2.0", "0.1.9", None), ("dev", "9.0.0", None),
                                            ("0.1.0", None, None), ("0.1.0", "https://elsewhere.example", None)])
def test_what_the_app_says(tmp_path, monkeypatch, have, seen, want):
    monkeypatch.setenv("ET_SOLO_VERSION", have)
    s = Store(tmp_path / "x.db")
    s.put(newer.KEY, {"version": seen, "at": 1.0})
    v = newer.view(s)
    assert v["version"] == have and (v["newer"] or {}).get("version") == want
    if want:
        assert v["newer"]["url"] == f"https://github.com/Ncbudd/ember-tide/releases/tag/solo-v{want}"


def test_once_a_day_and_nothing_about_the_phone_is_sent(tmp_path, monkeypatch):
    monkeypatch.setenv("ET_SOLO_VERSION", "0.1.0")
    s, asked, answers = Store(tmp_path / "x.db"), [], [httpx.Response(403, json={}), httpx.Response(200, text="<html>"), httpx.Response(200, json=[rel("solo-v0.2.0")])]

    def out(request):
        asked.append(request)
        return answers.pop(0)
    real, naps = asyncio.sleep, []

    async def nap(s_):
        naps.append(s_)
        await real(0)

    async def run():
        monkeypatch.setattr(newer.asyncio, "sleep", nap)
        t = asyncio.create_task(newer.keep_looking(s, Clock(tz="America/New_York"), httpx.MockTransport(out)))
        for _ in range(400):
            await real(0.001)
        assert not t.done()                              # an error or a strange page doesn't end it
        t.cancel()
    asyncio.run(run())
    assert len(asked) == 3 and newer.view(s)["newer"]["version"] == "0.2.0"       # tried again after both failures, then a day's rest
    for r in asked:
        assert str(r.url) == newer.LIST and r.method == "GET" and not r.content and r.headers["user-agent"] == "ember-tide" and "authorization" not in r.headers


def test_a_build_of_ones_own_never_asks(tmp_path, monkeypatch):
    monkeypatch.delenv("ET_SOLO_VERSION", raising=False)
    asyncio.run(asyncio.wait_for(newer.keep_looking(Store(tmp_path / "x.db"), Clock(tz="UTC"), httpx.MockTransport(lambda r: 1 / 0)), 2))


def test_the_app_shows_it(tmp_path, monkeypatch):
    monkeypatch.setenv("ET_SOLO_VERSION", "0.1.0")
    with App(tmp_path, monkeypatch) as a:
        a.open()
        assert a.get()["app"] == {"version": "0.1.0", "newer": None}
        a.phone.store.put(newer.KEY, {"version": "0.1.1", "at": 1.0})
        assert a.get()["app"]["newer"]["version"] == "0.1.1"
