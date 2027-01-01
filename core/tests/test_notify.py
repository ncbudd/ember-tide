"""Notifications: triggers fire once, go to the right phone, and buttons work exactly once."""

import json

import httpx
import pytest
from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.auth_api import current_setup_code
from embertide.config import Config
from embertide.drivers.base import CommandError
from embertide.notify import Action, Message, Notifier
from test_scenarios import Night

H = {"X-Embertide": "1"}


class Fake:
    """Records what would have gone to ntfy / Home Assistant."""

    def __init__(self, status=200):
        self.calls: list[dict] = []
        self.status = status

    def client(self):
        def handler(req: httpx.Request):
            self.calls.append({"url": str(req.url), "json": json.loads(req.content or b"{}"), "auth": req.headers.get("authorization")})
            return httpx.Response(self.status, json={})
        return httpx.AsyncClient(transport=httpx.MockTransport(handler))


def providers():
    return [
        {"id": "n1", "kind": "ntfy", "name": "Left phone", "person": "p1", "enabled": True,
         "settings": {"url": "https://ntfy.example", "topic": "alex-bed", "token": "tk_x"}},
        {"id": "n2", "kind": "ha", "name": "Right phone", "person": "p2", "enabled": True,
         "settings": {"url": "http://ha.local:8123", "token": "ha_tok", "service": "notify.mobile_app_sam"}},
        {"id": "n3", "kind": "ntfy", "name": "House", "person": None, "enabled": True,
         "settings": {"url": "https://ntfy.example", "topic": "house", "token": None}},
    ]


async def test_away_at_precool_notifies_once_with_buttons(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:00")
    fake = Fake()
    n.c.notifier = Notifier(n.c, "https://bed.example", client=fake.client())
    n.c.notifier.save_providers(providers())
    n.c.home[n.p1.id] = False
    await n.until("2026-11-05T21:50")
    for t in list(n.c.notifier._tasks):
        await t
    to_alex = [c for c in fake.calls if c["json"].get("topic") == "alex-bed"]
    assert len(to_alex) == 1                                     # once, not every tick
    body = to_alex[0]["json"]
    assert "not home" in body["title"] and to_alex[0]["auth"] == "Bearer tk_x"
    labels = [a["label"] for a in body["actions"]]
    assert labels == ["Wait an hour", "Off tonight", "Start anyway"]
    assert all(a["url"].startswith("https://bed.example/api/notify/act/") and "tk_" not in a["url"] for a in body["actions"])
    assert not [c for c in fake.calls if "mobile_app_sam" in c["url"]]   # Sam is home: nothing for Sam


async def test_household_problem_goes_to_household_target(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:00")
    fake = Fake()
    n.c.notifier = Notifier(n.c, None, client=fake.client())
    n.c.notifier.save_providers(providers())
    snap = n.c.snapshot()
    snap["system"]["online"] = False
    snap["system"]["detail"] = "no broker"
    now = n.clock.now_ts()
    assert n.c.notifier.observe(now, snap) == []
    out = n.c.notifier.observe(now + 301, snap)
    assert [m.kind for m in out] == ["problem"]
    for t in list(n.c.notifier._tasks):
        await t
    assert [c["json"]["topic"] for c in fake.calls] == ["house"]
    assert n.c.notifier.observe(now + 900, snap) == []          # not again while it stays offline


async def test_ha_message_shape_and_link_buttons(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:00")
    fake = Fake()
    nt = Notifier(n.c, "https://bed.example", client=fake.client())
    p = providers()[1]
    r = await nt.deliver(p, Message("empty_side", "t", "b", "p2", [Action("Off tonight", "skip")]))
    assert r["ok"]
    call = fake.calls[0]
    assert call["url"] == "http://ha.local:8123/api/services/notify/mobile_app_sam" and call["auth"] == "Bearer ha_tok"
    act = call["json"]["data"]["actions"][0]
    assert act["action"] == "URI" and act["uri"].startswith("https://bed.example/act#")


async def test_plain_language_delivery_errors(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:00")
    nt = Notifier(n.c, None, client=Fake(status=401).client())
    r = await nt.deliver(providers()[0], Message("test", "t", "b", "p1"))
    assert not r["ok"] and "token" in r["error"]


def make(tmp_path, auth=False):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, auth
    return TestClient(create_app(cfg), client=("127.0.0.1", 50000))


def test_buttons_work_once_and_without_sign_in(tmp_path):
    with make(tmp_path, auth=True) as c:
        assert c.post("/api/auth/setup", json={"username": "alex", "password": "correct horse battery", "person": "p1", "setup_code": current_setup_code(c)}).status_code == 200
        from embertide.notify import Action as A
        stranger = TestClient(c.app)
        code = c.app.state.notifier.new_action("p1", A("Off tonight", "skip"))
        assert stranger.get(f"/api/notify/act/{code}").json()["person_name"] == "Left"
        assert stranger.post(f"/api/notify/act/{code}").status_code == 200          # no cookie, no header: the code is the key
        # "off tonight": the night now, or (in the morning, after it ended) the next one; both count
        e = c.app.state.notifier.c.engine_for("p1")
        snap_skip = c.get("/api/snapshot").json()["people"][0]["night"]["skip"]
        assert snap_skip is True or e.s.skip_next is True
        assert stranger.post(f"/api/notify/act/{code}").status_code == 404          # once
        assert stranger.post("/api/notify/act/made-up-code").status_code == 404
        assert stranger.get("/api/notify/providers").status_code == 401             # the rest stays locked


def test_provider_api_hides_tokens_and_validates(tmp_path):
    with make(tmp_path) as c:
        assert c.post("/api/notify/providers", json={"kind": "ntfy", "name": "x", "settings": {"topic": ""}}, headers=H).status_code == 422
        assert c.post("/api/notify/providers", json={"kind": "ha", "name": "x", "settings": {"url": "ha.local", "token": "t", "service": "notify.x"}}, headers=H).status_code == 422
        r = c.post("/api/notify/providers", json={"kind": "ntfy", "name": "Pixel", "person": "p1", "settings": {"topic": "abc", "token": "tk_secret123"}}, headers=H)
        assert r.status_code == 200 and "tk_secret123" not in r.text
        p = c.get("/api/notify/providers").json()[0]
        assert p["settings"]["token"].startswith("••••")
        # saving it back unchanged keeps the real token
        assert c.put(f"/api/notify/providers/{p['id']}", json={**p, "enabled": False}, headers=H).status_code == 200
        assert c.app.state.notifier.providers[0]["settings"]["token"] == "tk_secret123"
        assert c.put("/api/notify/settings", json={"public_url": "bed.example"}, headers=H).status_code == 422
        assert c.put("/api/notify/settings", json={"public_url": "https://bed.example/"}, headers=H).json()["public_url"] == "https://bed.example"


async def test_home_assistant_one_tap_buttons(tmp_path):
    """A fake Home Assistant websocket: auth, subscribe, then a button press event comes in and is applied."""
    import asyncio

    import websockets
    from embertide.notify import HaActionListener  # noqa: F401
    n = Night(tmp_path, "2026-11-05T21:00")
    nt = Notifier(n.c, None, client=Fake().client())
    pressed = asyncio.Event()
    code_box = {}

    async def fake_ha(ws):
        await ws.send(json.dumps({"type": "auth_required"}))
        auth = json.loads(await ws.recv())
        await ws.send(json.dumps({"type": "auth_ok" if auth["access_token"] == "good" else "auth_invalid"}))
        sub = json.loads(await ws.recv())
        assert sub["event_type"] == "mobile_app_notification_action"
        await pressed.wait()
        await ws.send(json.dumps({"type": "event", "event": {"data": {"action": f"ET_{code_box['code']}"}}}))
        await asyncio.sleep(0.5)

    async with websockets.serve(fake_ha, "127.0.0.1", 0) as server:
        port = server.sockets[0].getsockname()[1]
        nt.save_providers([{"id": "h", "kind": "ha", "name": "HA", "person": "p1", "enabled": True,
                            "settings": {"url": f"http://127.0.0.1:{port}", "token": "good", "service": "notify.x"}}])
        nt.sync_ha_listeners()
        lis = nt.ha_listeners[f"http://127.0.0.1:{port}"]
        for _ in range(50):
            if lis.connected:
                break
            await asyncio.sleep(0.05)
        assert lis.connected
        fake = Fake()
        nt.client = fake.client()
        await nt.deliver(nt.providers[0], Message("away_precool", "t", "b", "p1", [Action("Off tonight", "skip")]))
        act = fake.calls[0]["json"]["data"]["actions"][0]
        assert act["action"].startswith("ET_") and "uri" not in act          # a real one-tap button
        code_box["code"] = act["action"][3:]
        pressed.set()
        for _ in range(50):
            if n.e(n.p1).s.skip:
                break
            await asyncio.sleep(0.05)
        assert n.e(n.p1).s.skip
        nt.stop()


async def test_left_on_by_hand_and_empty_asks_to_turn_it_off(tmp_path):
    n = Night(tmp_path, "2026-11-06T14:00")                     # afternoon: the rhythm has the side off
    fake = Fake()
    n.c.notifier = Notifier(n.c, "https://bed.example", client=fake.client())
    n.c.notifier.save_providers(providers())
    await n.until("2026-11-06T14:01")
    e = n.c.engine_for(n.p1.id)
    now = n.clock.now_ts()
    e.adjust(now, temp_c=20.0, minutes=90)                      # a nap
    await n.until("2026-11-06T14:02")
    snap = n.c.snapshot()
    me = next(p for p in snap["people"] if p["id"] == n.p1.id)
    assert me["night"]["override"]["manual"] and me["night"]["target_c"] is not None
    me["presence"]["present"] = False
    n.c.notifier._empty_since.clear()                           # (the live ticks above already started the clock)
    t = n.clock.now_ts()
    assert n.c.notifier.observe(t, snap) == []
    assert n.c.notifier.observe(t + 19 * 60, snap) == []        # not yet
    out = n.c.notifier.observe(t + 21 * 60, snap)
    assert [m.kind for m in out] == ["left_on"]
    assert n.c.notifier.observe(t + 30 * 60, snap) == []        # once per session
    me["presence"]["present"] = None                            # unknown presence never counts as empty
    n.c.notifier._empty_since.clear()
    assert n.c.notifier.observe(t + 90 * 60, snap) == []
    for task in list(n.c.notifier._tasks):
        await task
    call = next(c for c in fake.calls if c["json"].get("topic") == "alex-bed")
    assert [a["label"] for a in call["json"]["actions"]] == ["Turn it off"]
    code = call["json"]["actions"][0]["url"].rsplit("/", 1)[-1]
    used = n.c.notifier.use_action(code)
    assert used and used["done"].endswith("side is off")
    assert e.s.override is None


# ---------- app notifications (UnifiedPush + Web Push encryption) ----------
def _phone_keys():
    import base64, os
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    k = ec.generate_private_key(ec.SECP256R1())
    pub = k.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    b = lambda x: base64.urlsafe_b64encode(x).rstrip(b"=").decode()   # noqa: E731
    return k, b(pub), b(os.urandom(16))


class RawFake:
    """Records raw POSTs (encrypted push bodies) and answers with a fixed status."""
    def __init__(self, status=200):
        self.calls, self.status = [], status

    def client(self):
        def handler(req: httpx.Request):
            self.calls.append({"url": str(req.url), "body": req.content, "headers": dict(req.headers)})
            return httpx.Response(self.status, json={})
        return httpx.AsyncClient(transport=httpx.MockTransport(handler))


def _push_setup(tmp_path, status=200, token=None):
    n = Night(tmp_path, "2026-11-05T21:00")
    fake = RawFake(status)
    n.c.notifier = Notifier(n.c, "https://bed.example", client=fake.client())
    n.c.store.put("notify_settings", {"push_server": "https://ntfy.example", "push_token": token})
    return n, fake


def test_push_address_must_be_on_the_owners_push_server(tmp_path):
    n, _ = _push_setup(tmp_path)
    ok = n.c.notifier.check_endpoint
    assert ok("https://ntfy.example/upAbC123xyz?up=1") is None
    assert ok("https://evil.example/upAbC123xyz") is not None            # someone else's server
    assert ok("http://ntfy.example/upAbC123xyz") is not None             # downgrade to http
    assert ok("https://ntfy.example:8443/upAbC123xyz") is not None       # other port
    assert ok("https://ntfy.example/v1/account") is not None             # not a topic
    assert ok("https://ntfy.example/up123456?x=1") is not None
    n.c.store.put("notify_settings", {})
    assert "aren't set up" in ok("https://ntfy.example/upAbC123xyz")


async def test_push_is_encrypted_and_only_the_phone_can_read_it(tmp_path):
    from embertide import webpush
    n, fake = _push_setup(tmp_path, token="tk_push")
    k, pub, auth = _phone_keys()
    n.c.notifier.add_device(n.p1.id, "https://ntfy.example/upAbC123xyz?up=1", pub, auth, "Pixel 9")
    m = Message("left_on", "Left's side is on", "Nobody in it", n.p1.id,
                [Action("Turn it off", "manual_off"), Action("Delete everything", "rm_rf")], priority=3)
    assert await n.c.notifier.push(n.p1.id, n.c.notifier.devices(n.p1.id)[0], m)
    call = fake.calls[0]
    assert call["headers"]["content-encoding"] == "aes128gcm" and call["headers"]["authorization"] == "Bearer tk_push"
    assert b"Left" not in call["body"]                                    # ciphertext on the wire
    got = json.loads(webpush.decrypt(call["body"], k, auth))
    assert got["title"] == "Left's side is on" and got["t"] == "et"
    assert [a["act"] for a in got["actions"]] == ["manual_off"]           # only actions the app knows survive


async def test_gone_phone_is_removed(tmp_path):
    n, _ = _push_setup(tmp_path, status=410)
    _, pub, auth = _phone_keys()
    n.c.notifier.add_device(n.p1.id, "https://ntfy.example/upAbC123xyz", pub, auth, "Old phone")
    assert not await n.c.notifier.push(n.p1.id, n.c.notifier.devices(n.p1.id)[0], Message("test", "t", "b", n.p1.id))
    assert n.c.notifier.devices(n.p1.id) == []


async def test_app_first_then_ntfy_when_the_phone_push_fails(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:00")
    seen = []

    def handler(req: httpx.Request):
        seen.append(str(req.url))
        return httpx.Response(403 if "/upAbC" in str(req.url) else 200, json={})
    n.c.notifier = Notifier(n.c, "https://bed.example", client=httpx.AsyncClient(transport=httpx.MockTransport(handler)))
    n.c.notifier.save_providers(providers())
    n.c.store.put("notify_settings", {"push_server": "https://ntfy.example"})
    _, pub, auth = _phone_keys()
    n.c.notifier.add_device(n.p1.id, "https://ntfy.example/upAbC123xyz", pub, auth, "Pixel")
    n.c.notifier.send(Message("left_on", "On", "empty", n.p1.id))
    for t in list(n.c.notifier._tasks):
        await t
    assert seen[0].startswith("https://ntfy.example/upAbC") and any(u.rstrip("/") == "https://ntfy.example" for u in seen[1:])


def test_push_routes(tmp_path):
    with make(tmp_path) as c:
        c.put("/api/notify/settings", json={"push_server": "https://ntfy.example"}, headers=H)
        _, pub, auth = _phone_keys()
        bad = c.post("/api/notify/me/push", json={"endpoint": "https://evil.example/upAbC123xyz", "p256dh": pub, "auth": auth, "person": "p1"}, headers=H)
        assert bad.status_code == 422
        good = c.post("/api/notify/me/push", json={"endpoint": "https://ntfy.example/upAbC123xyz", "p256dh": pub, "auth": auth, "device": "Pixel", "person": "p1"}, headers=H)
        assert good.status_code == 200
        lst = c.get("/api/notify/me/push", params={"person": "p1"}).json()
        assert lst["server"] == "https://ntfy.example" and [d["device"] for d in lst["devices"]] == ["Pixel"]
        assert "p256dh" not in lst["devices"][0] and "endpoint" not in lst["devices"][0]
        assert c.post("/api/notify/me/push/remove", json={"id": lst["devices"][0]["id"], "person": "p1"}, headers=H).json()["ok"]


# ---------- Google push (FCM) ----------
def _fake_service_account(tmp_path):
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    k = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = k.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()
    (tmp_path / "fcm-service-account.json").write_text(json.dumps({
        "type": "service_account", "project_id": "ember-test", "private_key": pem,
        "client_email": "push@ember-test.iam.gserviceaccount.com", "token_uri": "https://oauth2.googleapis.com/token"}))
    return k


async def test_fcm_send_is_signed_and_encrypted(tmp_path):
    import base64
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import padding
    from embertide import webpush
    rsa_key = _fake_service_account(tmp_path)
    seen = []

    def handler(req: httpx.Request):
        seen.append(req)
        if "oauth2" in str(req.url):
            return httpx.Response(200, json={"access_token": "ya29.test", "expires_in": 3600})
        return httpx.Response(200, json={"name": "projects/ember-test/messages/1"})
    n = Night(tmp_path, "2026-11-05T21:00")
    n.c.notifier = Notifier(n.c, None, client=httpx.AsyncClient(transport=httpx.MockTransport(handler)))
    n.c.notifier.fcm.data_dir = tmp_path
    assert n.c.notifier.fcm.configured and n.c.notifier.fcm.project == "ember-test"
    k, pub, auth = _phone_keys()
    n.c.notifier.add_device(n.p1.id, "f" * 160, pub, auth, "Pixel", kind="fcm")
    ok = await n.c.notifier.push(n.p1.id, n.c.notifier.devices(n.p1.id)[0], Message("test", "Hello", "body", n.p1.id))
    assert ok
    # the token request carries a JWT signed with the service-account key
    from urllib.parse import parse_qs
    assertion = parse_qs(seen[0].content.decode())["assertion"][0]
    head, claim, sig = assertion.split(".")
    pad = lambda s: base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))   # noqa: E731
    rsa_key.public_key().verify(pad(sig), f"{head}.{claim}".encode(), padding.PKCS1v15(), hashes.SHA256())
    assert json.loads(pad(claim))["scope"].endswith("firebase.messaging")
    send = seen[1]
    assert str(send.url).endswith("/v1/projects/ember-test/messages:send") and send.headers["authorization"] == "Bearer ya29.test"
    msg = json.loads(send.content)["message"]
    assert msg["token"] == "f" * 160 and msg["android"]["priority"] == "high"
    assert json.loads(webpush.decrypt(pad(msg["data"]["e"]), k, auth))["title"] == "Hello"   # Google only sees ciphertext


async def test_fcm_unregistered_phone_is_removed(tmp_path):
    _fake_service_account(tmp_path)

    def handler(req: httpx.Request):
        if "oauth2" in str(req.url):
            return httpx.Response(200, json={"access_token": "ya29.test", "expires_in": 3600})
        return httpx.Response(404, json={"error": {"status": "NOT_FOUND", "details": [{"errorCode": "UNREGISTERED"}]}})
    n = Night(tmp_path, "2026-11-05T21:00")
    n.c.notifier = Notifier(n.c, None, client=httpx.AsyncClient(transport=httpx.MockTransport(handler)))
    n.c.notifier.fcm.data_dir = tmp_path
    _, pub, auth = _phone_keys()
    n.c.notifier.add_device(n.p1.id, "g" * 160, pub, auth, "Old", kind="fcm")
    assert not await n.c.notifier.push(n.p1.id, n.c.notifier.devices(n.p1.id)[0], Message("test", "t", "b", n.p1.id))
    assert n.c.notifier.devices(n.p1.id) == []


def test_fcm_registration_needs_the_server_set_up(tmp_path, monkeypatch):
    monkeypatch.setenv("ET_PUSH_RELAY", "off")      # no relay, no key: Google push is off
    monkeypatch.delenv("ET_FCM_CREDENTIALS", raising=False)
    with make(tmp_path) as c:
        _, pub, auth = _phone_keys()
        r = c.post("/api/notify/me/push", json={"kind": "fcm", "endpoint": "a" * 160, "p256dh": pub, "auth": auth, "person": "p1"}, headers=H)
        assert r.status_code == 422 and "Firebase" in r.json()["detail"]
        _fake_service_account(tmp_path)
        assert c.get("/api/notify/me/push", params={"person": "p1"}).json()["fcm"] is True
        assert c.post("/api/notify/me/push", json={"kind": "fcm", "endpoint": "bad token!", "p256dh": pub, "auth": auth, "person": "p1"}, headers=H).status_code == 422
        ok = c.post("/api/notify/me/push", json={"kind": "fcm", "endpoint": "a" * 160, "p256dh": pub, "auth": auth, "device": "Pixel", "person": "p1"}, headers=H)
        assert ok.status_code == 200
        assert c.get("/api/notify/me/push", params={"person": "p1"}).json()["devices"][0]["kind"] == "fcm"


async def test_a_side_that_ignores_commands_is_reported_once(tmp_path):
    """The bed is online but one side keeps ignoring changes: after 20 minutes, one plain alert for that night."""
    n = Night(tmp_path, "2026-11-05T21:00")
    fake = Fake()
    n.c.notifier = Notifier(n.c, None, client=fake.client())
    n.c.notifier.save_providers(providers())
    n.present("left", True)
    await n.until("2026-11-05T22:40")
    now = n.clock.now_ts()
    zone = n.p1.zone
    n.c.unconfirmed_since = {zone: now - 60}
    assert not [m for m in n.c.notifier.observe(now, n.c.snapshot()) if m.kind == "problem"]
    n.c.unconfirmed_since = {zone: now - 21 * 60}
    out = [m for m in n.c.notifier.observe(now, n.c.snapshot()) if m.kind == "problem"]
    assert len(out) == 1 and "isn't taking changes" in out[0].title
    assert not [m for m in n.c.notifier.observe(now + 600, n.c.snapshot()) if m.kind == "problem"]


async def test_calibration_morning_has_one_tap_check_in(tmp_path):
    """The morning message carries Too cold / Just right / Too warm; a tap stores it for
    the night that just ended (tunes Autopilot), from the app or a link button alike."""
    from embertide.notify import Action
    n = Night(tmp_path, "2026-11-05T22:00")
    n.c.notifier = Notifier(n.c, "https://bed.example", client=Fake().client())
    n.present("left", True)
    await n.until("2026-11-06T07:00", dt=120)
    n.present("left", False)
    await n.until("2026-11-06T08:30", dt=120)
    m = n.c.notifier._morning(n.p1, "2026-11-05", n.clock.now_ts())
    assert m and [a.act for a in m.actions] == ["feel_cold", "feel_right", "feel_warm"]
    code = n.c.notifier.new_action(n.p1.id, Action("Too warm", "feel_warm"))
    done = n.c.notifier.use_action(code)
    assert done and done["done"] == "Noted: too warm"
    assert n.store.get(f"feedback:{n.p1.id}:2026-11-05")["temp"] == "warm"
    n.p1.settings.autopilot.learn_skip = True                          # calibration over: the check-in stays, every morning
    m2 = n.c.notifier._morning(n.p1, "2026-11-05", n.clock.now_ts())
    assert m2 and [a.act for a in m2.actions] == ["feel_cold", "feel_right", "feel_warm"]


@pytest.mark.parametrize("sent,tapped,night", [
    ("2026-11-06T08:30", "2026-11-06T09:00", "2026-11-05"),
    ("2026-11-06T08:30", "2026-11-07T00:40", "2026-11-05"),          # in bed the next evening: not the night just begun
    ("2026-11-06T08:30", "2026-11-07T07:10", "2026-11-05"),          # the next morning's message isn't out yet
    ("2026-11-04T08:30", "2026-11-07T09:00", "2026-11-06"),          # that message is days old: the night just ended
    (None, "2026-11-07T09:00", "2026-11-06"),
])
def test_a_morning_button_answers_for_the_night_its_message_was_about(tmp_path, sent, tapped, night):
    """The app's own buttons send no date. Pressed after midnight, the answer went to the night that had just begun."""
    from datetime import date, timedelta
    from test_autopilot_suite import make
    from test_scenarios import ts
    with make(tmp_path) as c:
        ctl = c.app.state.oura.c
        ctl.notifier = Notifier(ctl, "https://bed.example", client=Fake().client())
        if sent:
            about = (date.fromisoformat(sent[:10]) - timedelta(days=1)).isoformat()
            ctl.store.put("morning_sent:p1", {"night": about, "ts": ts(sent), "title": "t", "base": "b", "sugg": False})
        c.post("/api/sim", json={"jump_to": tapped}, headers=H)
        assert c.post("/api/people/p1/feedback", json={"temp": "cold"}, headers=H).status_code == 200
        assert (ctl.store.get(f"feedback:p1:{night}") or {}).get("temp") == "cold"
        assert ctl.notifier.use_action(ctl.notifier.new_action("p1", Action("Too warm", "feel_warm")))
        assert ctl.store.get(f"feedback:p1:{night}")["temp"] == "warm"
        others = {"2026-11-05", "2026-11-06", "2026-11-03"} - {night}
        assert not [d for d in others if ctl.store.get(f"feedback:p1:{d}")]


def test_feedback_without_a_date_is_for_the_night_that_just_ended(tmp_path):
    from test_autopilot_suite import make
    with make(tmp_path) as c:
        c.post("/api/sim", json={"jump_to": "2026-11-06T09:00"}, headers=H)
        assert c.post("/api/people/p1/feedback", json={"temp": "cold"}, headers=H).json()["ok"]
        assert c.app.state.oura.c.store.get("feedback:p1:2026-11-05")["temp"] == "cold"


# ---------- public ntfy.sh privacy & action hardening (M2) ----------
NTFY_REFUSAL = "Public ntfy.sh topics can be read by anyone who guesses them. Use the generated topic, or add an access token."


def test_generated_ntfy_topic_format_and_save_flag(tmp_path):
    import re
    from embertide.notify import new_ntfy_topic
    direct = new_ntfy_topic()
    assert re.fullmatch(r"et-[A-Za-z0-9_-]{24}", direct) and len(direct) == 27
    with make(tmp_path) as c:
        r1 = c.post("/api/notify/providers/topic", headers=H)
        r2 = c.post("/api/notify/providers/topic", headers=H)
        assert r1.status_code == 200 and r2.status_code == 200
        t1, t2 = r1.json()["topic"], r2.json()["topic"]
        assert re.fullmatch(r"et-[A-Za-z0-9_-]{24}", t1) and t1 != t2
        saved = c.post("/api/notify/providers", json={"kind": "ntfy", "name": "Phone", "person": "p1", "settings": {"topic": t1}}, headers=H)
        assert saved.status_code == 200 and saved.json()["settings"]["topic"] == t1 and "warning" not in saved.json()
        flagged = c.post("/api/notify/providers", json={"kind": "ntfy", "name": "Phone 2", "person": "p1", "generate_topic": True, "settings": {}}, headers=H)
        assert flagged.status_code == 200 and re.fullmatch(r"et-[A-Za-z0-9_-]{24}", flagged.json()["settings"]["topic"])


def test_ntfy_sh_refuses_short_topics_without_token_and_allows_with_token_or_other_host(tmp_path):
    from embertide.notify import is_ntfy_sh
    assert all(is_ntfy_sh(u) for u in (None, "", "https://ntfy.sh", "http://ntfy.sh", "https://www.ntfy.sh", "ws://ntfy.sh", "ntfy://www.ntfy.sh"))
    assert not any(is_ntfy_sh(u) for u in ("https://ntfy.example", "http://192.168.1.20:8080", "https://sub.ntfy.sh"))
    with make(tmp_path) as c:
        for url in ("", "https://ntfy.sh", "http://ntfy.sh", "https://www.ntfy.sh", "HTTP://WWW.NTFY.SH/"):
            r = c.post("/api/notify/providers", json={"kind": "ntfy", "name": "x", "settings": {"url": url, "topic": "a" * 19}}, headers=H)
            assert r.status_code == 422 and r.json()["detail"] == NTFY_REFUSAL, (url, r.text)
        # 20+ chars on ntfy.sh without token is allowed
        ok_long = c.post("/api/notify/providers", json={"kind": "ntfy", "name": "Long", "person": "p1", "settings": {"url": "https://ntfy.sh", "topic": "a" * 20}}, headers=H)
        assert ok_long.status_code == 200
        # downgrading an existing valid target to a short public topic is refused
        pid = ok_long.json()["id"]
        bad_put = c.put(f"/api/notify/providers/{pid}", json={"kind": "ntfy", "name": "Long", "person": "p1", "settings": {"url": "https://www.ntfy.sh", "topic": "my-bed"}}, headers=H)
        assert bad_put.status_code == 422 and bad_put.json()["detail"] == NTFY_REFUSAL
        # short topics on ntfy.sh WITH an access token are allowed
        ok_tok = c.post("/api/notify/providers", json={"kind": "ntfy", "name": "Authed", "person": "p1",
                                                        "settings": {"url": "https://www.ntfy.sh", "topic": "bed", "token": "tk_secret123"}}, headers=H)
        assert ok_tok.status_code == 200 and "warning" not in ok_tok.json()
        # stripping the token while keeping a short topic on ntfy.sh is refused
        tid = ok_tok.json()["id"]
        assert c.put(f"/api/notify/providers/{tid}", json={"kind": "ntfy", "name": "Authed", "person": "p1",
                                                           "settings": {"url": "https://www.ntfy.sh", "topic": "bed", "token": ""}}, headers=H).status_code == 422
        # short topics on another host without a token are allowed
        for host_url in ("https://ntfy.example", "http://192.168.1.20:8080"):
            ok_host = c.post("/api/notify/providers", json={"kind": "ntfy", "name": "Local", "person": "p1",
                                                             "settings": {"url": host_url, "topic": "bed"}}, headers=H)
            assert ok_host.status_code == 200 and "warning" not in ok_host.json()


def test_existing_saved_short_ntfy_sh_topics_keep_working_and_warn(tmp_path):
    with make(tmp_path) as c:
        fake = Fake()
        nt = c.app.state.notifier
        nt.client = fake.client()
        c.put("/api/notify/settings", json={"public_url": "https://bed.example"}, headers=H)
        nt.save_providers([{"id": "n_old", "kind": "ntfy", "name": "Old", "person": "p1", "enabled": True,
                            "settings": {"url": "https://ntfy.sh", "topic": "short-bed", "token": None}}])
        listed = c.get("/api/notify/providers").json()
        assert listed[0]["warning"] == NTFY_REFUSAL
        assert c.get("/api/notify/settings").json()["warning"] == NTFY_REFUSAL
        tested = c.post("/api/notify/test/n_old", headers=H).json()
        assert tested["ok"] is True and tested["warning"] == NTFY_REFUSAL
        assert len(fake.calls) == 1 and fake.calls[0]["json"]["topic"] == "short-bed" and "actions" not in fake.calls[0]["json"]
        # pausing an existing legacy target still works, while changing to another short topic is refused
        paused = c.put("/api/notify/providers/n_old", json={**listed[0], "enabled": False}, headers=H)
        assert paused.status_code == 200 and paused.json()["enabled"] is False and paused.json()["warning"] == NTFY_REFUSAL
        assert c.put("/api/notify/providers/n_old", json={**listed[0], "settings": {"url": "https://ntfy.sh", "topic": "other-short"}}, headers=H).status_code == 422


async def test_ntfy_sh_without_token_omits_actions_and_keeps_them_otherwise(tmp_path):
    n = Night(tmp_path, "2026-11-05T21:00")
    fake = Fake()
    nt = Notifier(n.c, "https://bed.example", client=fake.client())
    acts = [Action("Wait an hour", "pause", 60), Action("Off tonight", "skip"), Action("Start anyway", "start_now")]
    open_acts = [Action("Read review", "open", ref="/sleep#review")]

    # ntfy.sh (default, https, http, www) without token: no actions, no codes minted, fallback line added
    for i, url in enumerate((None, "https://ntfy.sh", "http://ntfy.sh", "https://www.ntfy.sh", "http://www.ntfy.sh")):
        p = {"id": f"u{i}", "kind": "ntfy", "name": "Pub", "person": "p1", "enabled": True,
             "settings": {"url": url, "topic": "et-" + "a" * 24, "token": None}}
        assert (await nt.deliver(p, Message("away_precool", "Away", "Pre-cooling is due.", "p1", acts if i < 4 else open_acts)))["ok"]
        payload = fake.calls[-1]["json"]
        assert "actions" not in payload
        assert "/api/notify/act/" not in json.dumps(payload)
        assert payload["message"] == "Pre-cooling is due.\nOpen the app to choose."
    assert not n.c.store.get("notify_actions")

    # ntfy.sh WITH an access token keeps the action buttons
    authed = {"id": "a1", "kind": "ntfy", "name": "Authed", "person": "p1", "enabled": True,
              "settings": {"url": "https://ntfy.sh", "topic": "bed", "token": "tk_good"}}
    assert (await nt.deliver(authed, Message("away_precool", "Away", "Pre-cooling is due.", "p1", acts)))["ok"]
    p_auth = fake.calls[-1]["json"]
    assert fake.calls[-1]["auth"] == "Bearer tk_good"
    assert [a["label"] for a in p_auth["actions"]] == ["Wait an hour", "Off tonight", "Start anyway"]
    assert all(a["url"].startswith("https://bed.example/api/notify/act/") for a in p_auth["actions"])
    assert p_auth["message"] == "Pre-cooling is due."

    # self-hosted ntfy WITHOUT a token keeps the action buttons
    self_hosted = {"id": "s1", "kind": "ntfy", "name": "Home ntfy", "person": "p1", "enabled": True,
                   "settings": {"url": "https://ntfy.example", "topic": "bed", "token": None}}
    assert (await nt.deliver(self_hosted, Message("away_precool", "Away", "Pre-cooling is due.", "p1", acts)))["ok"]
    p_self = fake.calls[-1]["json"]
    assert fake.calls[-1]["auth"] is None
    assert [a["label"] for a in p_self["actions"]] == ["Wait an hour", "Off tonight", "Start anyway"]
    assert p_self["message"] == "Pre-cooling is due."


async def test_not_started_requires_home_evidence_and_non_echo(tmp_path):
    """2026-12-08: partner away with no phone location and empty radar got a 00:21 'Your side hasn't started' push.
    Never send not_started when home is False, home is None, or the side is marked echo; send when home is True."""
    from notify_rig import Rig

    # 1. home False -> suppressed
    rig = Rig(tmp_path / "false", "2026-12-09T00:21")
    rig.phone("p1")
    snap = await rig.prime()
    rig.put(snap, "p1", state="waiting", home=None, context={"home": False}, settle={"gate": False, "offer_start": True})
    assert not [m for m in await rig.observe(snap) if m.kind == "not_started"]
    assert not rig.sent("not_started", "p1")

    # 2. home None (no location) -> suppressed
    rig2 = Rig(tmp_path / "none", "2026-12-09T00:21")
    rig2.phone("p1")
    snap2 = await rig2.prime()
    rig2.put(snap2, "p1", state="waiting", home=None, context={"home": None}, settle={"gate": False, "offer_start": True})
    assert not [m for m in await rig2.observe(snap2) if m.kind == "not_started"]
    assert not rig2.sent("not_started", "p1")

    # 3. side marked echo (even with home True) -> suppressed
    rig3 = Rig(tmp_path / "echo", "2026-12-09T00:21")
    rig3.phone("p1")
    snap3 = await rig3.prime()
    pv3 = rig3.put(snap3, "p1", state="waiting", home=True, context={"home": True}, settle={"gate": False, "offer_start": True})
    pv3["presence"]["echo"] = True
    assert not [m for m in await rig3.observe(snap3) if m.kind == "not_started"]
    assert not rig3.sent("not_started", "p1")

    # 4. phone says home True and not echo -> goes out as today
    rig4 = Rig(tmp_path / "home", "2026-12-09T00:21")
    rig4.phone("p1")
    snap4 = await rig4.prime()
    rig4.put(snap4, "p1", state="waiting", home=None, context={"home": True}, settle={"gate": False, "offer_start": True})
    out = [m for m in await rig4.observe(snap4) if m.kind == "not_started"]
    assert len(out) == 1 and len(rig4.sent("not_started", "p1")) == 1


async def test_start_gate_offer_start_not_on_an_echo_side(tmp_path):
    """Controller._start_gate notices the long lie-down whatever the phone says (notify.py decides whether to send),
    but never on a side marked as the partner's echo (2026-12-08)."""
    n = Night(tmp_path, "2026-12-09T00:21")
    now = n.clock.now_ts()
    p, e = n.p1, n.e(n.p1)
    since = now - n.c.OFFER_START_S - 60
    e.s.presence_since = since
    n.c.__dict__["_eps"] = {p.zone: {"since": since, "pet_ticks": 0}}
    n.c.__dict__["_settle_hist"] = {p.zone: [(now - 600 + i * 30, 0.0, 1.0) for i in range(21)]}

    # side marked echo -> no offer_start
    n.c.presence.sides[p.zone].echo = True
    assert n.c._start_gate(p, e, now) is False
    assert not n.c._settle_info[p.id].get("offer_start")

    # not echo -> offer_start set, even with no location (the push itself is gated in notify.py)
    n.c.presence.sides[p.zone].echo = False
    n.c.context[p.id] = {"home": None}
    assert n.c._start_gate(p, e, now) is False
    assert n.c._settle_info[p.id].get("offer_start") is True


@pytest.mark.parametrize("err", [CommandError("The bed refused that setting."), RuntimeError("boom")])
async def test_a_bed_that_refuses_commands_is_reported_and_not_hammered(tmp_path, err):
    """Readings arrive but every change is refused with an error: nobody was told, and it was retried without a pause."""
    n = Night(tmp_path, "2026-11-05T21:00")
    n.c.notifier = Notifier(n.c, None, client=Fake().client())
    n.present("left", True)
    await n.until("2026-11-05T22:40")
    real, n.bed.set_zone = n.bed.set_zone, None
    tries = []

    async def refuse(zone, **kw):
        tries.append(zone)
        raise err
    n.bed.set_zone = refuse
    n.e(n.p1).adjust(n.clock.now_ts(), delta_c=-1, until="wake")
    await n.step(30)                                                         # past the ramp, so it is one steady command
    assert tries and "left" in n.c.unconfirmed_since
    assert n.c._unconfirmed["left"][1] >= 3                                   # what the growing pause between tries counts
    n.clock.advance(21 * 60)
    out = [m for m in n.c.notifier.observe(n.clock.now_ts(), n.c.snapshot()) if m.kind == "problem"]
    assert any("isn't taking changes" in m.title for m in out)
    n.bed.set_zone = real                                                    # obeys again: the mark is gone
    await n.step(2)
    assert "left" not in n.c.unconfirmed_since
