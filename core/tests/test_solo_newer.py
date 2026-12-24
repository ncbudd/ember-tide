"""The phone app without a server says when a newer version of itself is out, and mixes nothing up with the normal app."""

import asyncio

import httpx
import pytest

from embertide.clock import Clock
from embertide.solo import newer
from embertide.store import Store
from test_solo_app import App

SHA = "ab" * 32
APK = [{"name": "SHA256SUMS.txt", "size": 94, "digest": "sha256:" + "cd" * 32}, {"name": "ember-tide-solo-android.apk", "size": 34109579, "digest": f"sha256:{SHA}"}]
FILE = {"sha256": SHA, "size": 34109579}


def rel(tag, assets=APK, **kw):
    return {"tag_name": tag, "assets": assets, "prerelease": True, "draft": False, **kw}


@pytest.mark.parametrize("releases,want", [
    ([rel("v9.9.9"), rel("solo-v0.1.0"), rel("solo-v0.10.0"), rel("solo-v0.9.3")], "0.10.0"),
    ([rel("solo-v0.3.0", []), rel("solo-v0.4.0", [{"name": "SHA256SUMS.txt"}]), rel("solo-v0.2.0")], "0.2.0"),     # its files aren't there yet
    ([rel("solo-v0.3.0", [{"name": "another.apk"}]), rel("solo-v0.2.0")], "0.2.0"),
    ([rel("solo-v0.3.0", draft=True), rel("solo-v1.2"), rel("solo-v1.2.3-rc1"), rel("solo-vx"), rel(None), None, 7, {}], None),
    ([], None), ({"message": "API rate limit exceeded"}, None),
])
def test_only_its_own_finished_versions_count(releases, want):
    assert newer.newest(releases) == (want and {"version": want, **FILE})


@pytest.mark.parametrize("asset", [{}, {"size": 5}, {"digest": f"sha256:{SHA}"}, {"size": 0, "digest": f"sha256:{SHA}"}, {"size": True, "digest": f"sha256:{SHA}"}, {"size": "5", "digest": f"sha256:{SHA}"},
                                   {"size": 10 ** 10, "digest": f"sha256:{SHA}"}, {"size": 5, "digest": SHA}, {"size": 5, "digest": f"sha256:{SHA}00"}, {"size": 5, "digest": None}])
def test_without_a_size_and_checksum_the_page_opens_instead(tmp_path, monkeypatch, asset):
    monkeypatch.setenv("ET_SOLO_VERSION", "0.1.0")
    s, asked = Store(tmp_path / "x.db"), httpx.MockTransport(lambda r: httpx.Response(200, json=[rel("solo-v0.2.0", [{"name": newer.APK, **asset}])]))
    asyncio.run(newer.look(s, 1.0, asked))
    assert newer.view(s)["newer"] == {"version": "0.2.0", "url": newer.PAGE + "0.2.0", "file": None}


def test_the_newest_one_replaces_all_of_the_one_before(tmp_path, monkeypatch):
    """Never one version's number with another one's checksum; and a list with nothing in it forgets nothing."""
    monkeypatch.setenv("ET_SOLO_VERSION", "0.1.0")
    s = Store(tmp_path / "x.db")
    for lists, version, file in (([rel("solo-v0.2.0")], "0.2.0", FILE), ([], "0.2.0", FILE), ([rel("solo-v0.3.0", [{"name": newer.APK}]), rel("solo-v0.2.0")], "0.3.0", None)):
        asyncio.run(newer.look(s, 1.0, httpx.MockTransport(lambda r, x=lists: httpx.Response(200, json=x))))
        n = newer.view(s)["newer"]
        assert (n["version"], n["file"]) == (version, file)


@pytest.mark.parametrize("have,seen,want", [("0.1.0", "0.1.1", "0.1.1"), ("0.1.1", "0.1.1", None), ("0.2.0", "0.1.9", None), ("dev", "9.0.0", None),
                                            ("0.1.0", None, None), ("0.1.0", "https://elsewhere.example", None)])
def test_what_the_app_says(tmp_path, monkeypatch, have, seen, want):
    monkeypatch.setenv("ET_SOLO_VERSION", have)
    s = Store(tmp_path / "x.db")
    s.put(newer.KEY, {"version": seen, "at": 1.0, **FILE})
    v = newer.view(s)
    assert v["version"] == have and (v["newer"] or {}).get("version") == want
    if want:
        assert v["newer"] == {"version": want, "url": f"https://github.com/Ncbudd/ember-tide/releases/tag/solo-v{want}", "file": FILE}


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


class Net(httpx.AsyncBaseTransport):
    def __init__(self, answers):
        self.answers, self.asked = answers, []

    async def handle_async_request(self, request):
        self.asked.append(request)
        a = self.answers.pop(0)
        if isinstance(a, Exception):
            raise a
        return a


def test_check_now(tmp_path, monkeypatch):
    """Someone asks: at most once a minute, and trouble is one plain sentence that forgets nothing."""
    monkeypatch.setenv("ET_SOLO_VERSION", "0.1.0")
    with App(tmp_path, monkeypatch) as a:
        assert a.http.post("/api/solo/check-version").status_code in (401, 403)          # not for another app on this phone
        a.open()
        a.phone.net = net = Net([httpx.ConnectError("x"), httpx.Response(403, json={"message": "API rate limit exceeded"}), httpx.Response(200, text="<html>"),
                                 httpx.Response(200, json=[rel("solo-v0.1.0")]), httpx.Response(200, json=[rel("solo-v0.1.1")])])
        assert "internet" in a.post("/api/solo/check-version", want=503)["detail"]
        for _ in range(2):
            assert "Try again later" in a.post("/api/solo/check-version", want=503)["detail"]
        for _ in range(3):
            assert a.post("/api/solo/check-version")["app"] == {"version": "0.1.0", "newer": None}
        assert len(net.asked) == 4 and str(net.asked[-1].url) == newer.LIST
        a.phone.store.put(newer.KEY, {**a.phone.store.get(newer.KEY), "at": a.phone.clock.now_ts() - 61})
        v = a.post("/api/solo/check-version")
        assert v["app"]["newer"]["version"] == "0.1.1" and v["app"]["newer"]["file"] == FILE and v["solo"] is True


def test_a_build_of_ones_own_never_asks_when_someone_does(tmp_path, monkeypatch):
    monkeypatch.delenv("ET_SOLO_VERSION", raising=False)
    with App(tmp_path, monkeypatch) as a:
        a.open().phone.net = Net([])
        assert a.post("/api/solo/check-version")["app"] == {"version": "dev", "newer": None}
