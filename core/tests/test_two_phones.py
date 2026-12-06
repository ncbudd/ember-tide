"""Two phones reporting for one person: tracking per-phone activity, priority phone blocking,
staleness fallback, live-session filtering, and the /phones + /phone-priority endpoints."""

from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.auth import Principal, authorize
from embertide.auth_api import current_setup_code
from embertide.config import Config
from embertide.engine import phone_context as PC
from test_autopilot_suite import H, make

APP = {"X-Embertide": "1", "X-Embertide-Client": "app"}
PW = "correct horse battery"


class MemStore(dict):
    def get(self, k, d=None):
        return super().get(k, d)

    def put(self, k, v):
        self[k] = v


def ctl(c):
    return c.app.state.notifier.c


def ctx(c, pid="p1"):
    from embertide.engine.context import person_context
    k = ctl(c)
    p = next(x for x in k.household.people if x.id == pid)
    return person_context(k.sources, k.store, p, k.clock.now_ts())


def nogap(monkeypatch):
    import embertide.phone_api as A
    monkeypatch.setattr(A, "MIN_GAP_S", 0)


def make_auth(tmp_path):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = (
        tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, True,
    )
    return TestClient(create_app(cfg), client=("127.0.0.1", 50000))


def login_app(c, username):
    r = TestClient(c.app).post("/api/auth/login", json={"username": username, "password": PW}, headers=APP)
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['token']}", **H}


def test_two_phones_both_update_when_no_priority():
    st = MemStore()
    t = 1_800_000_000.0
    PC.update(st, "p1", {"home": True}, t, device="Pixel 9", sharing=["location"], phone_id="sessA")
    cur = PC.update(st, "p1", {"home": False, "distance_km": 340.0}, t + 60, device="Pixel 7",
                    sharing=["location", "wifi"], phone_id="sessB")
    assert cur["data"]["home"] is False
    assert cur["data"]["distance_km"] == 340.0
    assert cur["device"] == "Pixel 7"
    assert cur["seen"] == t + 60
    listed = PC.phones(st, "p1", t + 120)
    assert [x["id"] for x in listed] == ["sessB", "sessA"]
    assert all(not x["priority"] for x in listed)


def test_priority_blocks_other_phone_but_records_it_in_phones():
    st = MemStore()
    t = 1_800_000_000.0
    PC.update(st, "p1", {"home": True, "wifi_home": True, "charging": True}, t,
              device="Pixel 9", sharing=["location", "wifi", "charging"], phone_id="sessA")
    PC.set_priority(st, "p1", "sessA")
    cur = PC.update(
        st, "p1",
        {"home": False, "distance_km": 340.0, "wifi_home": False, "charging": False,
         "steps_total": 500, "steps_at": t + 60, "dials": [{"minor": 1, "rssi": -55}]},
        t + 60, device="Pixel 7", sharing=["location"], phone_id="sessB",
    )
    assert cur["data"]["home"] is True
    assert "distance_km" not in cur["data"]
    assert cur["data"]["wifi_home"] is True
    assert cur["data"]["charging"] is True
    assert cur["sharing"] == ["location", "wifi", "charging"]
    assert cur["device"] == "Pixel 9"
    assert cur["seen"] == t
    assert cur["ts"]["home"] == t
    assert "steps_hist" not in cur
    assert cur.get("wifi_off_since") is None
    listed = PC.phones(st, "p1", t + 120)
    assert [x["id"] for x in listed] == ["sessB", "sessA"]
    assert listed[0] == {"id": "sessB", "device": "Pixel 7", "seen": t + 60, "priority": False}
    assert listed[1] == {"id": "sessA", "device": "Pixel 9", "seen": t, "priority": True}
    # priority phone itself still updates the bucket
    cur2 = PC.update(st, "p1", {"home": False, "distance_km": 5.0}, t + 180, device="Pixel 9",
                     sharing=["location"], phone_id="sessA")
    assert cur2["data"]["home"] is False and cur2["data"]["distance_km"] == 5.0 and cur2["seen"] == t + 180


def test_stale_priority_phone_no_longer_blocks():
    st = MemStore()
    t = 1_800_000_000.0
    PC.update(st, "p1", {"home": True}, t, device="Pixel 9", sharing=["location"], phone_id="sessA")
    PC.set_priority(st, "p1", "sessA")
    # within PRIORITY_STALE_S (6 h): still blocked
    cur = PC.update(st, "p1", {"home": False, "distance_km": 340.0}, t + PC.PRIORITY_STALE_S - 10,
                    device="Pixel 7", sharing=["location"], phone_id="sessB")
    assert cur["data"]["home"] is True
    # past PRIORITY_STALE_S: no longer blocks
    t_after = t + PC.PRIORITY_STALE_S + 1
    cur = PC.update(st, "p1", {"home": False, "distance_km": 12.0}, t_after,
                    device="Pixel 7", sharing=["location"], phone_id="sessB")
    assert cur["data"]["home"] is False
    assert cur["data"]["distance_km"] == 12.0
    assert cur["device"] == "Pixel 7"
    assert cur["seen"] == t_after


def test_live_ids_drops_signed_out_session_clears_priority_and_keeps_dev_ids():
    st = MemStore()
    t = 1_800_000_000.0
    PC.update(st, "p1", {"home": True}, t, device="Pixel 9", phone_id="sessA")
    PC.update(st, "p1", {"home": True}, t + 10, device="Pixel 7", phone_id="sessB")
    PC.update(st, "p1", {"home": True}, t + 20, device="Tablet", phone_id="dev:Tablet")
    PC.set_priority(st, "p1", "sessA")
    listed = PC.phones(st, "p1", t + 30, live_ids={"sessB"})
    assert [x["id"] for x in listed] == ["dev:Tablet", "sessB"]
    assert all(not x["priority"] for x in listed)
    assert PC.priority(st, "p1") is None


def test_phones_window_and_cap():
    st = MemStore()
    t = 1_800_000_000.0
    for i in range(8):
        PC.update(st, "p1", {"home": True}, t + i * 60, device=f"Phone {i}", phone_id=f"s{i}")
    cur = PC.latest(st, "p1")
    assert len(cur["phones"]) == 6
    assert set(cur["phones"]) == {f"s{i}" for i in range(2, 8)}
    # past MULTI_WINDOW_S (24 h): filtered out of phones()
    assert PC.phones(st, "p1", t + 7 * 60 + PC.MULTI_WINDOW_S + 1) == []


def test_endpoints_auth_off_and_validation(tmp_path, monkeypatch):
    nogap(monkeypatch)
    with make(tmp_path) as c:
        k = ctl(c)
        t0 = k.clock.now_ts()
        k.clock.jump_to(t0)
        assert c.post("/api/people/p1/phone-context", headers=H,
                      json={"home": True, "device": "Pixel 9", "sharing": ["location"]}).status_code == 200
        k.clock.jump_to(t0 + 60)
        assert c.post("/api/people/p1/phone-context", headers=H,
                      json={"home": False, "distance_km": 340.0, "device": "Pixel 7", "sharing": ["location"]}).status_code == 200
        r = c.get("/api/people/p1/phones")
        assert r.status_code == 200
        j = r.json()
        assert j["multiple"] is True and j["this"] is None and j["priority"] is None
        assert [p["id"] for p in j["phones"]] == ["dev:Pixel 7", "dev:Pixel 9"]

        # unknown phone id -> 422
        assert c.put("/api/people/p1/phone-priority", headers=H, json={"id": "nope"}).status_code == 422
        # unknown person -> 404
        assert c.get("/api/people/nobody/phones").status_code == 404
        assert c.put("/api/people/nobody/phone-priority", headers=H, json={"id": None}).status_code == 404

        # pick Pixel 9 as priority
        r2 = c.put("/api/people/p1/phone-priority", headers=H, json={"id": "dev:Pixel 9"})
        assert r2.status_code == 200 and r2.json()["priority"] == "dev:Pixel 9"
        assert c.post("/api/people/p1/phone-context", headers=H,
                      json={"home": True, "device": "Pixel 9", "sharing": ["location"]}).status_code == 200
        assert c.post("/api/people/p1/phone-context", headers=H,
                      json={"home": False, "distance_km": 340.0, "device": "Pixel 7", "sharing": ["location"]}).status_code == 200
        assert ctx(c).home is True

        # clear priority ("Listen to all")
        r3 = c.put("/api/people/p1/phone-priority", headers=H, json={"id": None})
        assert r3.status_code == 200 and r3.json()["priority"] is None
        assert c.post("/api/people/p1/phone-context", headers=H,
                      json={"home": False, "distance_km": 340.0, "device": "Pixel 7", "sharing": ["location"]}).status_code == 200
        assert ctx(c).home is False


def test_endpoints_with_sessions_sign_out_and_permissions(tmp_path, monkeypatch):
    nogap(monkeypatch)
    with make_auth(tmp_path) as owner:
        assert owner.post("/api/auth/setup", json={"username": "alex", "password": PW, "person": "p1", "setup_code": current_setup_code(owner)}).status_code == 200
        code = owner.post("/api/auth/invites", json={"person": "p2", "role": "sleeper"}, headers=H).json()["code"]
        assert TestClient(owner.app).post("/api/auth/accept", json={"code": code, "username": "sam", "password": PW}).status_code == 200

        phone_new = login_app(owner, "alex")
        phone_old = login_app(owner, "alex")
        sam_sess = login_app(owner, "sam")
        bare = TestClient(owner.app)

        k = ctl(owner)
        t0 = k.clock.now_ts()
        k.clock.jump_to(t0)
        assert bare.post("/api/people/p1/phone-context", headers=phone_new,
                         json={"home": True, "device": "Pixel 9", "sharing": ["location"]}).status_code == 200
        k.clock.jump_to(t0 + 60)
        assert bare.post("/api/people/p1/phone-context", headers=phone_old,
                         json={"home": False, "distance_km": 340.0, "device": "Pixel 7", "sharing": ["location"]}).status_code == 200

        j = bare.get("/api/people/p1/phones", headers=phone_new).json()
        assert j["multiple"] is True and j["priority"] is None and j["this"] is not None
        new_id = j["this"]
        old_id = next(p["id"] for p in j["phones"] if p["id"] != new_id)

        # set priority to old_id, then sign out old_id -> disappears and clears priority
        assert bare.put("/api/people/p1/phone-priority", headers=phone_new, json={"id": old_id}).status_code == 200
        assert bare.put("/api/people/p1/phone-priority", headers=phone_new, json={"id": "unknown12345"}).status_code == 422
        assert bare.delete(f"/api/auth/me/sessions/{old_id}", headers=phone_new).json()["ok"] is True

        after = bare.get("/api/people/p1/phones", headers=phone_new).json()
        assert after["multiple"] is False
        assert [p["id"] for p in after["phones"]] == [new_id]
        assert after["priority"] is None
        assert PC.priority(ctl(owner).store, "p1") is None

        # the priority phone signs itself out: the other phone's very next report counts (no 6 h wait)
        third = login_app(owner, "alex")
        k.clock.jump_to(t0 + 120)
        assert bare.post("/api/people/p1/phone-context", headers=third,
                         json={"home": True, "device": "Pixel 11", "sharing": ["location"]}).status_code == 200
        third_id = next(p["id"] for p in bare.get("/api/people/p1/phones", headers=third).json()["phones"]
                        if p["id"] != new_id)
        assert bare.put("/api/people/p1/phone-priority", headers=third, json={"id": third_id}).status_code == 200
        assert bare.post("/api/auth/logout", headers=third).status_code == 200
        k.clock.jump_to(t0 + 180)
        assert bare.post("/api/people/p1/phone-context", headers=phone_new,
                         json={"home": False, "distance_km": 12.0, "device": "Pixel 9", "sharing": ["location"]}).status_code == 200
        assert ctx(owner).home is False
        assert PC.priority(ctl(owner).store, "p1") is None

        # partner cannot read or change p1's phones, but can read their own
        assert bare.get("/api/people/p1/phones", headers=sam_sess).status_code == 403
        assert bare.put("/api/people/p1/phone-priority", headers=sam_sess, json={"id": None}).status_code == 403
        assert bare.get("/api/people/p2/phones", headers=sam_sess).status_code == 200

        # device-key principal carries its parent session
        tok = bare.post("/api/auth/me/device-tokens", headers=phone_new,
                        json={"scope": "phone", "label": "Widget"}).json()["token"]
        dp = owner.app.state.et_state.auth.token_principal(tok)
        assert dp is not None and dp.session and dp.session[:12] == new_id


def test_phones_auth_rules():
    sleeper = Principal(kind="user", id="u2", name="Sam", role="sleeper", person="p2")
    viewer = Principal(kind="user", id="u3", name="V", role="viewer", person="p2")
    shares = lambda pid: (True, True)  # noqa: E731
    assert authorize(sleeper, "GET", "/api/people/p2/phones", shares) is None
    assert authorize(sleeper, "GET", "/api/people/p1/phones", shares) is not None
    assert authorize(sleeper, "PUT", "/api/people/p2/phone-priority", shares) is None
    assert authorize(sleeper, "PUT", "/api/people/p1/phone-priority", shares) is not None
    assert authorize(viewer, "GET", "/api/people/p2/phones", shares) is None
    assert authorize(viewer, "GET", "/api/people/p1/phones", shares) is not None
    assert authorize(viewer, "PUT", "/api/people/p2/phone-priority", shares) is not None
