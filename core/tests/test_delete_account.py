"""Deleting your own account (POST /api/auth/me/delete), and with it, if asked, everything kept about you."""

import json
import sqlite3
import time
from functools import partial

import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from embertide import auth_api, erase, trace
from embertide.app import create_app
from embertide.config import Config

H = {"X-Embertide": "1"}
PW = "correct horse battery"
PW2 = "another fine password"
URL = "/api/auth/me/delete"


def app_for(path, demo=False):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = path, "America/New_York", "sim", path / "noweb", None, True
    if demo:
        cfg.demo = True
    return create_app(cfg)


def make(path):
    return TestClient(app_for(path), client=("127.0.0.1", 50000))


def other(c):
    """Another browser at the same server (on the same event loop: a client of its own would bring its own)."""
    g = TestClient(c.app, client=("127.0.0.1", 50000))
    g.portal = c.portal
    return g


def setup_owner(c, person="p1", name="alex"):
    r = c.post("/api/auth/setup", json={"username": name, "password": PW, "person": person, "setup_code": auth_api.current_setup_code(c)})
    assert r.status_code == 200, r.text


def join(owner, name="sam", person="p2", role="sleeper"):
    code = owner.post("/api/auth/invites", json={"person": person, "role": role}, headers=H).json()["code"]
    g = other(owner)
    assert g.post("/api/auth/accept", json={"code": code, "username": name, "password": PW2}).status_code == 200
    return g


def delete(c, pw, erase=False):
    return c.post(URL, json={"password": pw, "erase": erase}, headers=H)


def state(c):
    return c.app.state.et_state


def store(c):
    return state(c).controller.store


def names(c):
    return [u["username"] for u in state(c).auth.users()]


def phone(c, n=1, **more):
    """A registration as the phone app makes it, straight into the list (the route asks Google's or Apple's side first)."""
    return {"id": f"d{n}", "kind": "fcm", "endpoint": "x" * 120 + str(n), "p256dh": "k", "auth": "a", "device": f"Phone {n}", "ts": 1.0, **more}


# ---------- who may, and the password ----------
def test_a_wrong_password_changes_nothing_and_is_limited(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        for _ in range(5):
            r = delete(sam, "not my password", erase=True)
            assert r.status_code == 422 and "password" in r.json()["detail"]
        r = delete(sam, PW2)                                        # right, but too many tries by now
        assert r.status_code == 429
        assert names(owner) == ["alex", "sam"] and sam.get("/api/snapshot").status_code == 200
        # the same count as the password change: guessing can't go on over there
        assert sam.post("/api/auth/me/password", json={"current": "x", "new": PW}, headers=H).status_code == 429


def test_wrong_tries_at_the_password_change_count_here_too(tmp_path):
    with make(tmp_path) as c:
        setup_owner(c)
        for _ in range(5):
            assert c.post("/api/auth/me/password", json={"current": "x", "new": PW2}, headers=H).status_code == 422
        assert delete(c, PW).status_code == 429 and names(c) == ["alex"]


def test_it_needs_a_signed_in_account(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        api = owner.post("/api/auth/tokens", json={"name": "HA", "role": "owner", "person": "p1"}, headers=H).json()["token"]
        dev = sam.post("/api/auth/me/device-tokens", json={"scope": "phone"}, headers=H).json()["token"]
        mcp = sam.post("/api/auth/me/mcp-tokens", json={"scope": "change"}, headers=H).json()["token"]
        for tok, codes in ((api, (400,)), (dev, (403,)), (mcp, (401,))):
            for pw in (PW, PW2):
                r = other(owner).post(URL, json={"password": pw, "erase": True}, headers={**H, "Authorization": f"Bearer {tok}"})
                assert r.status_code in codes, (tok[:5], r.status_code)
            assert other(owner).get(URL, headers={"Authorization": f"Bearer {tok}"}).status_code in codes
        assert other(owner).post(URL, json={"password": PW}, headers=H).status_code == 401
        assert sam.post(URL, json={"password": PW2}).status_code == 403            # what a hostile page could send
        assert names(owner) == ["alex", "sam"]


def test_not_with_sign_in_turned_off(tmp_path):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, False
    with TestClient(create_app(cfg)) as c:
        assert delete(c, "anything", erase=True).status_code == 400


def test_the_demo_has_no_such_thing(tmp_path):
    with TestClient(app_for(tmp_path, demo=True)) as c:
        before = c.app.state.et_state.controller.household.model_dump()
        for r in (delete(c, "x", erase=True), c.get(URL)):
            assert r.status_code == 403 and "demo" in r.json()["detail"]
        assert c.app.state.et_state.controller.household.model_dump() == before


@pytest.mark.parametrize("role", ["sleeper", "viewer", "owner"])
def test_every_role_can_delete_their_own(tmp_path, role):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner, role=role)
        info = sam.get(URL).json()
        assert info == {"only_account": False, "blocked": None, "own_side": True, "shared_side": False}
        r = delete(sam, PW2)
        assert r.status_code == 200 and r.json() == {"ok": True, "erased": False, "setup_needed": False}
        assert names(owner) == ["alex"]
        assert sam.get("/api/snapshot").status_code == 401
        assert owner.get("/api/snapshot").status_code == 200
        assert other(owner).post("/api/auth/login", json={"username": "sam", "password": PW2}).status_code == 401


# ---------- owners ----------
def test_the_only_owner_hands_over_first(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        told = owner.get(URL).json()["blocked"]
        r = delete(owner, PW, erase=True)
        assert r.status_code == 409 and r.json()["detail"] == told
        assert "owner" in told and "remove" in told
        assert names(owner) == ["alex", "sam"] and owner.get("/api/snapshot").status_code == 200
        sam_id = next(u["id"] for u in owner.get("/api/auth/users").json() if u["username"] == "sam")
        owner.patch(f"/api/auth/users/{sam_id}", json={"role": "owner"}, headers=H)
        assert owner.get(URL).json()["blocked"] is None
        assert delete(owner, PW).status_code == 200
        assert names(sam) == ["sam"] and sam.get("/api/auth/users").status_code == 200


def test_the_only_account_leaves_a_server_that_still_asks_for_its_code(tmp_path, caplog):
    with make(tmp_path) as c:
        old = auth_api.current_setup_code(c)
        setup_owner(c)
        invite = c.post("/api/auth/invites", json={"person": "p2", "role": "owner"}, headers=H).json()["code"]
        api = c.post("/api/auth/tokens", json={"name": "HA", "role": "owner"}, headers=H).json()["token"]
        assert c.get(URL).json()["only_account"] is True
        caplog.clear()
        r = delete(c, PW)
        assert r.status_code == 200 and r.json() == {"ok": True, "erased": False, "setup_needed": True}
        new = auth_api.current_setup_code(c)
        assert new and new != old and new in caplog.text                       # told in the server's log, as at a first start
        assert json.loads((tmp_path / "setup-code").read_text())["code"] == new
        assert c.get("/api/auth/state").json()["setup_needed"] is True
        refuse_strangers(c, [old, "", "AAAA-AAAA-AAAA"], invite, api)
    # and after a restart
    with make(tmp_path) as c:
        assert auth_api.current_setup_code(c) == new
        refuse_strangers(c, [old, "", "AAAA-AAAA-AAAA"], invite, api)
        setup_owner(c, name="robin")
        assert names(c) == ["robin"] and not (tmp_path / "setup-code").exists()
        assert c.get("/api/auth/tokens").json() == [] and c.get("/api/auth/invites").json() == []


def refuse_strangers(c, codes, invite, api):
    """Nobody gets in, or becomes the owner, without the code on the server."""
    for code in codes:
        r = c.post("/api/auth/setup", json={"username": "mallory", "password": PW, "person": "p1", "setup_code": code})
        assert r.status_code in (403, 422), r.text
    assert c.post("/api/auth/setup", json={"username": "mallory", "password": PW, "person": "p1"}).status_code == 422
    good = auth_api.current_setup_code(c)
    r = c.post("/api/auth/setup", json={"username": "mallory", "password": PW, "setup_code": good}, headers={"X-Forwarded-For": "8.8.4.4"})
    assert r.status_code == 403                                                # even with the code: not from outside
    far = TestClient(c.app, client=("8.8.4.4", 50000))
    assert far.post("/api/auth/setup", json={"username": "mallory", "password": PW, "setup_code": good}).status_code == 403
    assert c.post("/api/auth/accept", json={"code": invite, "username": "mallory", "password": PW}).status_code == 422
    assert c.post("/api/auth/login", json={"username": "alex", "password": PW}).status_code == 401
    assert c.get("/api/snapshot").status_code == 401
    assert c.get("/api/snapshot", headers={"Authorization": f"Bearer {api}"}).status_code == 401
    assert names(c) == []


def test_an_invite_taken_up_while_the_last_account_goes_makes_no_account(tmp_path, monkeypatch):
    """The invite is claimed, its password is being hashed, and the only account is deleted meanwhile."""
    from embertide import auth as authlib
    with make(tmp_path) as c:
        setup_owner(c)
        code = c.post("/api/auth/invites", json={"person": "p2", "role": "owner"}, headers=H).json()["code"]
        a, real = state(c).auth, authlib.hash_password
        uid = a.users()[0]["id"]

        def slow(pw):
            a.delete_own(uid)
            return real(pw)
        monkeypatch.setattr(authlib, "hash_password", slow)
        with pytest.raises(ValueError):
            a.accept_invite(code, "mallory", PW)
        monkeypatch.undo()
        assert names(c) == [] and a.setup_needed() and a.setup_code()


# ---------- what an account leaves behind ----------
@pytest.mark.parametrize("how", ["own", "owner"])
def test_everything_that_signs_in_as_the_account_ends(tmp_path, how):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner, role="owner")
        uid = next(u["id"] for u in owner.get("/api/auth/users").json() if u["username"] == "sam")
        phone2 = other(owner)
        session = phone2.post("/api/auth/login", json={"username": "sam", "password": PW2}, headers={"X-Embertide-Client": "app"}).json()["token"]
        keys = [sam.post("/api/auth/me/device-tokens", json={"scope": s}, headers=H).json()["token"] for s in ("phone", "watch")]
        mcp = sam.post("/api/auth/me/mcp-tokens", json={"scope": "read"}, headers=H).json()
        api = sam.post("/api/auth/tokens", json={"name": "one", "role": "owner"}, headers=H).json()["token"]
        # a key made with a key made with their key
        for n in ("two", "three"):
            api2 = other(owner).post("/api/auth/tokens", json={"name": n, "role": "owner"}, headers={**H, "Authorization": f"Bearer {api}"}).json()["token"]
            keys.append(api)
            api = api2
        keys += [api, session]
        kept = owner.post("/api/auth/tokens", json={"name": "HA", "role": "owner"}, headers=H).json()["token"]
        invites = [c.post("/api/auth/invites", json={"person": "p2", "role": "owner"}, headers=h).json()["code"]
                   for c, h in ((sam, H), (other(owner), {**H, "Authorization": f"Bearer {api}"}))]
        reset = owner.post(f"/api/auth/users/{uid}/reset", headers=H).json()["code"]
        mine = owner.post("/api/auth/invites", json={"person": "p2", "role": "sleeper"}, headers=H).json()["code"]
        ticket = sam.post("/api/live/ticket", headers=H).json()["ticket"]
        s, a = store(owner), state(owner).auth
        s.put("push:p2", [phone(owner, 1, user=uid), phone(owner, 2)])
        s.put("push:p1", [phone(owner, 3), phone(owner, 4, user=uid)])       # signed in on the other side before
        s.put(f"assistant_asks:{uid}", [1.0])
        s.put(f"mcp_changes:{mcp['id']}", [1.0])
        code = state(owner).notifier.new_action("p2", __import__("embertide.notify", fromlist=["Action"]).Action("Hot flash", "flash"))
        inner = a.internal_key(a.session_principal(session))

        if how == "own":
            assert delete(sam, PW2).status_code == 200
        else:
            assert owner.delete(f"/api/auth/users/{uid}", headers=H).status_code == 200

        for tok in keys:
            assert other(owner).get("/api/snapshot", headers={"Authorization": f"Bearer {tok}"}).status_code == 401, tok[:6]
        assert other(owner).get("/api/snapshot", headers={"Authorization": f"Bearer {inner}"}).status_code == 401
        assert a.mcp_key(mcp["token"]) is None
        assert other(owner).post("/mcp", json={}, headers={"Authorization": f"Bearer {mcp['token']}"}).status_code == 401
        for cl in (sam, phone2):
            assert cl.get("/api/snapshot").status_code == 401
        for inv in (*invites, reset):
            assert other(owner).get(f"/api/auth/invite?code={inv}").status_code == 404
        with pytest.raises(WebSocketDisconnect), other(owner).websocket_connect(f"/api/live?ticket={ticket}") as ws:
            ws.receive_text()
        assert (s.get("push:p2") or []) == [] and [d["id"] for d in s.get("push:p1")] == ["d3"]
        assert other(owner).post(f"/api/notify/act/{code}").status_code == 404
        assert not s.has(f"assistant_asks:{uid}") and not s.has(f"mcp_changes:{mcp['id']}")
        for table, col in (("sessions", "user_id"), ("tokens", "user_id"), ("tokens", "created_by"), ("invites", "created_by"), ("invites", "user_id"), ("users", "id")):
            assert a._q(f"SELECT COUNT(*) FROM {table} WHERE {col}=?", (uid,))[0][0] == 0, (table, col)
        # the other account keeps its own
        assert other(owner).get("/api/snapshot", headers={"Authorization": f"Bearer {kept}"}).status_code == 200
        assert owner.get("/api/snapshot").status_code == 200
        assert other(owner).get(f"/api/auth/invite?code={mine}").status_code == 200


def test_a_side_two_accounts_share_keeps_the_others_phone(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam, kid = join(owner), join(owner, "kid", "p2", "viewer")
        ids = {u["username"]: u["id"] for u in owner.get("/api/auth/users").json()}
        s = store(owner)
        s.put("push:p2", [phone(owner, 1, user=ids["sam"]), phone(owner, 2, user=ids["kid"])])
        # a look-only account can't wipe the nights of the person it looks at
        assert kid.get(URL).json()["shared_side"] is True
        r = delete(kid, PW2, erase=True)
        assert r.status_code == 409 and "side" in r.json()["detail"]
        assert len(names(owner)) == 3
        assert delete(kid, PW2).status_code == 200
        assert [d["id"] for d in s.get("push:p2")] == ["d1"]
        assert sam.get("/api/snapshot").status_code == 200


def test_registering_a_phone_notes_whose_it_is(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        uid = owner.get("/api/auth/users").json()[0]["id"]
        n = state(owner).notifier
        p256dh, secret = browser_keys()
        r = owner.post("/api/notify/me/webpush", json={"endpoint": "https://fcm.googleapis.com/fcm/send/abcdef", "p256dh": p256dh, "auth": secret}, headers=H)
        assert r.status_code == 200, r.text
        assert n.devices("p1")[0]["user"] == uid
        assert "user" not in owner.get("/api/notify/me/webpush").json()["devices"][0]


# ---------- what is kept about a person ----------
#: every kv key that carries a person's id, as the server writes them
KEYS = ("feedback:{}:2026-12-30", "applied_insights:{}", "ap_dismissed:{}", "ap_shown:{}", "ap_recheck:{}:2026-12-30", "night_fix:{}:2026-12-30",
        "inbed_offsets:{}", "inbed_offsets_clean:{}", "person_range:{}", "ai_review:{}:2026-12-30", "ai_review_dismissed:{}:2026-12-30",
        "ai_review_started:{}:2026-12-30", "morning_dismissed:{}", "morning_sent:{}", "guide_dismissed:{}", "away:{}", "away_spans:{}",
        "away_log:{}", "away_check:{}", "sleeps:{}", "device_offset:{}:Ring", "imports:{}", "wear_flat:{}", "wear_repair:{}:1", "phone_ctx:{}",
        "phone_priority:{}", "watch_live:{}", "who_asked:{}", "assistant:{}", "voice_last:{}", "push:{}",
        "oura_token:{}", "withings_token:{}", "whoop_token:{}", "polar_token:{}", "garmin_token:{}",
        "oura_status:{}", "withings_status:{}", "whoop_status:{}", "polar_status:{}", "garmin_status:{}")
NAME = {"p1": "Zebulon", "p2": "Marigold"}


def fill(c, now):
    """Two weeks of both people in every place the server keeps something about them."""
    from embertide.sources import SourceConfig
    st = state(c)
    s, src = store(c), st.controller.sources
    for p in st.controller.household.people:
        c.patch(f"/api/people/{p.id}/settings", json={"welcomed": True, "units": "C"}, headers=H)
    hh = st.controller.household
    for p in hh.people:
        p.name = NAME[p.id]
    hh.people[0].rhythms[0].phases[0].temp_c = hh.people[1].rhythms[0].phases[0].temp_c = 24.5
    st.controller.reload_household(hh)
    for pid, zone in (("p1", "left"), ("p2", "right")):
        for d in range(14):
            t = now - d * 86400 - 20000
            s.telemetry([(t + k * 15, zone, 1, 20.0, 20.1, 1, 55 + k % 9, 14, 3, 20.0, "deep", 1, pid) for k in range(50)])
            s.telemetry([(t - 90000 + k, zone, 1, 20.0, 20.1, 1, 60, 14, 3, 20.0, "deep", 1) for k in range(3)])      # before rows had a person
            s.samples_many([(t + k, f"wear:{pid}:hr:Ring", 55.0) for k in range(20)] + [(t, f"ap:{pid}:score", 0.4), (t, f"wear:{pid}:weight_kg:Scale", 70.0)])
            s.put_stages(pid, "ring", "Ring", [{"start": t, "end": t + 600, "stage": "deep"}], t, t + 600)
            for kind in ("rhythm_started", "feel", "autopilot", "night_done"):
                s.event(t, kind, pid, "app", note="warm")
        for k in KEYS:
            s.put(k.format(pid), {"who": pid, "what": f"kept-for-{pid}"} if k not in ("push:{}", "assistant:{}", "imports:{}", "sleeps:{}", "away_log:{}") else [])
        s.put(f"push:{pid}", [phone(c, 1 if pid == "p1" else 2)])
        src.configs += [SourceConfig(id=f"watch-{pid}", name=f"{NAME[pid]}'s watch", driver="ha-entity", role="wearable_hr", kind="wearable", person=pid, zone=zone, enabled=False),
                        SourceConfig(id=f"cal-{pid}", name="Calendar", driver="ics", role="calendar", kind="calendar", person=pid, enabled=False),
                        SourceConfig(id=f"scale-{zone}", name=f"Scale {zone}", driver="mqtt-topic", role="weight", kind="scale", zone=zone, enabled=False)]
        src.calibration.person_kg[pid] = 70.0
        src.calibration.side_kg[f"scale-{zone}"] = 71.0
        src.calibration.empty_kg[f"scale-{zone}"] = 30.0
        s.samples_many([(now - 5000, f"watch-{pid}", 60.0), (now - 5000, f"scale-{zone}", 71.0)])
        s.put(f"padlag:{zone}", {"at": now, "model": {}})
    src.save()
    s.event(now - 9e6, "sides_swapped", None, "app", left="Zebulon")
    s.event(now - 9e5, "leak_detected", None, "x", sensor="Floor")
    both = ("p1", "p2")
    s.put("notify", [{"id": f"n-{p}", "kind": "ntfy", "name": "Phone", "person": p, "enabled": False, "settings": {"topic": "t" * 30}} for p in (*both, None)])
    s.put("notify_gaps", {**{f"account:{p}:Oura": {"ts": now} for p in both}, **{f"reach:{p}": {} for p in both}, "sensor:abc": {"ts": now}})
    s.put("notify_held", [{"ts": now, "kind": "feel", "title": "x", "body": "y", "person": p, "given": []} for p in both]
          + [{"ts": now, "kind": "problem", "title": "x", "body": "y", "person": None, "given": ["p1", "p2"]}])
    s.put("notify_recent", [[p, "morning", f"Good morning, {NAME[p]}", now] for p in both])
    s.put("notify_sent", [f"morning:{p}:2026-12-30" for p in both] + ["leak:1"])
    s.put("notify_reach", {p: 1 for p in both})
    s.put("pet_questions", [{"id": p, "person": p, "zone": "left", "group": "x", "kind": "pet", "created": now, "pets": [], "spans": [], "status": "answered"} for p in both])
    s.put("cloud_hooks", [{"id": f"h_{p}", "secret": "synthetic-hook-secret", "person": p, "name": "x"} for p in both])
    s.put("cloud_polls", [{"id": f"j_{p}", "url": "https://example.com", "enabled": False, "person": p, "name": "x"} for p in both])
    s.put("oura_states", {f"s{p}": {"pid": p, "ts": time.time(), "redirect_uri": "x"} for p in both})
    s.put("move_done", {"person": "p1", "answer": {"name": "Zebulon"}})
    st.notifier._log_delivery({"provider": "Phone", "title": "Good morning, Zebulon", "ok": True})
    st.controller._persist()
    d = trace.folder(st.cfg.data_dir)
    d.mkdir(parents=True, exist_ok=True)
    line = {"ts": now - 90000, "pads": {"left": {"hr": 51}, "right": {"hr": 61}}, "fused": {"left": {"present": True}, "right": {"present": False}},
            "maker": {"in_bed": True, "side": "left"}, "bed": {"left": {"on": True}, "right": {"on": False}},
            "people": [{"id": "p1", "zone": "left", "phone": {"home": True}}, {"id": "p2", "zone": "right", "phone": {"home": False}}]}
    swapped = {**line, "people": [{"id": "p1", "zone": "right"}, {"id": "p2", "zone": "left"}]}
    (d / "trace-2026-12-29.jsonl").write_text("\n".join(json.dumps(x) for x in (line, swapped)) + "\nnot json\n", encoding="utf-8")


def browser_keys():
    from base64 import urlsafe_b64encode

    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
    pub = ec.generate_private_key(ec.SECP256R1()).public_key().public_bytes(Encoding.X962, PublicFormat.UncompressedPoint)
    return tuple(urlsafe_b64encode(x).decode().rstrip("=") for x in (pub, b"0123456789abcdef"))


def dump(path):
    db = sqlite3.connect(path / "embertide.db")
    try:
        rows = {t: db.execute(f"SELECT rowid,* FROM {t}").fetchall() for t in ("telemetry", "events", "samples", "stages")}
        return rows, dict(db.execute("SELECT key,value FROM kv").fetchall())
    finally:
        db.close()


def on_disk(path):
    return b"".join(f.read_bytes() for f in path.glob("embertide.db*") if not f.name.endswith("-shm"))


def theirs(rows, pid, zone):
    """One person's rows, as the database has them."""
    swap = {"telemetry": lambda r: r[-1] == pid or (r[-1] is None and r[2] == zone), "events": lambda r: r[4] == pid,
            "samples": lambda r: pid in r[2].split(":") or r[2] in (f"watch-{pid}", f"scale-{zone}"), "stages": lambda r: r[1] == pid}
    return {t: [r for r in rs if swap[t](r)] for t, rs in rows.items()}


@pytest.mark.parametrize("who", ["p1", "p2"])
def test_erasing_takes_everything_of_one_and_nothing_of_the_other(tmp_path, who):
    """The owner p1 leaves p2 (made an owner), or the sleeper p2 leaves the owner p1."""
    rest = "p2" if who == "p1" else "p1"
    zone, rest_zone = ("left", "right") if who == "p1" else ("right", "left")
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner, role="owner")
        fill(owner, time.time())
        goes, stays, pw = (owner, sam, PW) if who == "p1" else (sam, owner, PW2)
        c = state(owner).controller
        kept_person = c.person(rest).model_dump()
        before, kv0 = dump(tmp_path)
        r = delete(goes, pw, erase=True)
        assert r.status_code == 200 and r.json() == {"ok": True, "erased": True, "setup_needed": False}, r.text
        # in the database: nothing of theirs, and not in the file's free space either
        assert f"kept-for-{rest}".encode() in on_disk(tmp_path) and f"kept-for-{who}".encode() not in on_disk(tmp_path)
        after, kv = dump(tmp_path)
        left = theirs(after, who, zone)
        assert {t: len(rs) for t, rs in left.items() if t != "telemetry"} == {"events": 0, "samples": 0, "stages": 0}
        assert left["telemetry"] == []
        assert [k for k in kv if who in k.split(":")] == []
        for k, v in kv.items():
            if k in ("household", "nights", "not_set_up", "side_let_go", "ha_object_ids", "erase_traces"):
                continue
            assert f'"{who}"' not in v and f":{who}:" not in v and f":{who}\"" not in v, k
            assert NAME[who] not in v, k
        assert NAME[who] not in json.dumps(after["events"])
        # a fresh side: no name, no settings, its old place in the bed
        p = c.person(who)
        assert (p.name, p.zone, p.settings.welcomed, p.settings.units) == (zone.title(), zone, False, "F")
        assert p.rhythms[0].phases[0].temp_c != 24.5
        saved = json.loads(kv["household"])["people"]
        assert next(x for x in saved if x["id"] == who) == json.loads(json.dumps(p.model_dump()))
        assert not any("sam" in (r[6] or "") for r in after["events"]) if who == "p2" else True
        # the other person, to the byte
        mine0, mine = theirs(before, rest, rest_zone), theirs(after, rest, rest_zone)
        for t, rs in mine0.items():
            assert rs and [r for r in mine[t] if r[0] <= rs[-1][0]] == rs, t
        for k in KEYS:
            k = k.format(rest)
            assert kv[k] == kv0[k], k
        assert c.person(rest).model_dump() == kept_person
        for k in ("notify", "cloud_hooks", "cloud_polls", "pet_questions", "notify_recent", "oura_states", "notify_reach"):
            v = store(owner).get(k)
            assert rest in json.dumps(v), k
        assert [n["person"] for n in store(owner).get("notify")] == [rest, None]
        assert [h["given"] for h in store(owner).get("notify_held") if h["title"] == "x"] == [[], [rest]]
        assert [h["person"] for h in store(owner).get("cloud_hooks")] == [rest]
        # the bed's own set-up
        src = c.sources
        ids = {x.id for x in src.configs}
        assert {f"watch-{rest}", f"cal-{rest}", "scale-left", "scale-right"} <= ids and not {f"watch-{who}", f"cal-{who}"} & ids
        assert src.calibration.person_kg == {rest: 70.0} and src.calibration.side_kg == {f"scale-{rest_zone}": 71.0}
        assert src.calibration.empty_kg == {"scale-left": 30.0, "scale-right": 30.0}
        for k in ("padlag:left", "padlag:right"):
            assert kv[k] == kv0[k]
        # the account itself
        assert len(names(owner)) == 1 and stays.get("/api/snapshot").status_code == 200
        assert goes.get("/api/snapshot").status_code == 401
        # the traces on disk
        wait_for(lambda: not store(owner).get("erase_traces"))
        lines = (tmp_path / "traces" / "trace-2026-12-29.jsonl").read_text(encoding="utf-8").splitlines()
        assert len(lines) == 2
        first, second = map(json.loads, lines)
        assert [x["id"] for x in first["people"]] == [rest] and list(first["pads"]) == [rest_zone] and list(first["bed"]) == [rest_zone]
        assert list(first["fused"]) == [rest_zone] and ("maker" in first) == (zone != "left")
        assert [x["id"] for x in second["people"]] == [rest] and list(second["pads"]) == [zone]          # they lay on the other side that night
    # and it stays that way after a restart
    with make(tmp_path) as c2:
        assert state(c2).controller.person(who).name == zone.title()
        assert state(c2).controller.person(rest).model_dump() == kept_person
        assert not [k for k in dump(tmp_path)[1] if who in k.split(":")]


def wait_for(ok, s=10.0):
    end = time.time() + s
    while not ok():
        assert time.time() < end, "never happened"
        time.sleep(0.05)


def test_without_erasing_the_nights_stay(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        fill(owner, time.time())
        before, kv0 = dump(tmp_path)
        assert delete(sam, PW2).json()["erased"] is False
        after, kv = dump(tmp_path)
        for t in before:
            last = before[t][-1][0]
            was = [r for r in before[t] if t != "events" or "sam" not in r[6]]     # ("Account created: sam" goes with the account)
            assert [r for r in after[t] if r[0] <= last] == was, t
        for k in KEYS:
            if k != "push:{}":
                assert kv[k.format("p2")] == kv0[k.format("p2")], k
        assert json.loads(kv["household"]) == json.loads(kv0["household"])
        assert not state(owner).controller.hands_off("p2")                     # the bed keeps its plan
        ev = [e for e in store(owner).events(limit=20) if e["kind"] == "account_deleted"]
        assert len(ev) == 1 and ev[0]["person"] == "p2" and "sam" not in json.dumps(ev)


def test_an_account_without_a_side_has_nothing_to_erase(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        guest = join(owner, "kit", None, "viewer")
        assert guest.get(URL).json()["own_side"] is False
        fill(owner, time.time())
        before, _ = dump(tmp_path)
        assert delete(guest, PW2, erase=True).json() == {"ok": True, "erased": False, "setup_needed": False}
        after, _ = dump(tmp_path)
        for t in before:
            assert [r for r in after[t] if r[0] <= before[t][-1][0]] == [r for r in before[t] if t != "events" or "kit" not in r[6]], t


def test_nothing_is_half_deleted_when_something_fails(tmp_path, monkeypatch):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        fill(owner, time.time())
        before, kv0 = dump(tmp_path)
        c = state(owner).controller
        was = c.person("p2").model_dump()

        def broken(*_a, **_k):
            raise sqlite3.OperationalError("disk I/O error")
        monkeypatch.setattr(erase, "last_step", broken)
        r = delete(sam, PW2, erase=True)
        assert r.status_code == 500 and "nothing was deleted" in r.json()["detail"].lower()
        monkeypatch.undo()
        after, kv = dump(tmp_path)
        for t in before:
            assert [r for r in after[t] if r[0] <= before[t][-1][0]] == before[t], t
        assert all(kv[k.format("p2")] == kv0[k.format("p2")] for k in KEYS)
        assert names(owner) == ["alex", "sam"] and sam.get("/api/snapshot").status_code == 200
        assert c.person("p2").model_dump() == was and not c.hands_off("p2")
        assert delete(sam, PW2, erase=True).status_code == 200                  # and the next try works


def test_a_cloud_sync_or_import_in_the_middle_cant_write_back(tmp_path):
    """A sync holds its lock while it stores: the erase waits for it, and gives up (changing nothing) if it never ends."""
    import asyncio
    from embertide.autopilot_api import IMPORT_LOCK
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        prov = state(owner).cloud.get("oura")
        lock = prov._locks.setdefault("p2", asyncio.Lock())
        old, erase.WAIT_S = erase.WAIT_S, 0.3
        try:
            owner.portal.call(lock.acquire)
            r = delete(sam, PW2, erase=True)
            assert r.status_code == 503 and names(owner) == ["alex", "sam"]
            owner.portal.call(lock.release)
            IMPORT_LOCK.acquire()
            assert delete(sam, PW2, erase=True).status_code == 503 and names(owner) == ["alex", "sam"]
            IMPORT_LOCK.release()
        finally:
            erase.WAIT_S = old
        assert delete(sam, PW2, erase=True).status_code == 200
        assert not IMPORT_LOCK.locked() and not any(x.locked() for p in state(owner).cloud.providers.values() for x in p._locks.values())


def test_an_import_that_waited_through_it_stores_nothing(tmp_path):
    from embertide import autopilot_api as AP
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        c = state(owner).controller
        p, now = c.person("p2"), time.time()
        body = AP.WearableBody(metric="hr", device="Ring", points=[[now - 60 * k, 55.0] for k in range(1, 30)])
        import threading
        AP.IMPORT_LOCK.acquire()
        out = []
        t = threading.Thread(target=lambda: out.append(AP._import_and_recheck(c, p, body)))
        t.start()
        time.sleep(0.2)
        c.erased["p2"] = c.erased.get("p2", 0) + 1                              # what erasing does first
        AP.IMPORT_LOCK.release()
        t.join(10)
        assert out[0]["stored"] == 0 and store(owner).sample_sources("wear:p2:") == []
        assert sam.get("/api/snapshot").status_code == 200


def test_an_erased_side_is_switched_off_once_and_then_left_alone(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        c = state(owner).controller
        assert sam.post("/api/people/p2/adjust", json={"temp_c": 30.0, "until": "night"}, headers=H).status_code == 200
        wait_for(lambda: c.driver.latest() and c.driver.latest().zones["right"].on)
        assert delete(sam, PW2, erase=True).status_code == 200
        wait_for(lambda: not c.driver.latest().zones["right"].on)
        wait_for(lambda: store(owner).get("side_let_go") == {"p2": "off"})
        snap = owner.get("/api/snapshot").json()
        pv = next(x for x in snap["people"] if x["id"] == "p2")
        assert pv["night"]["state"] == "not_set_up" and pv["name"] == "Right"
        # switched on at the bed itself: not ours to undo
        owner.portal.call(partial(c.driver.set_zone, "right", on=True, temp_c=28.0))
        time.sleep(2.5)
        assert c.driver.latest().zones["right"].on
        # someone joins on that side and is welcomed: theirs, and it runs like anyone's
        new = join(owner, "robin")
        new.patch("/api/people/p2/settings", json={"welcomed": True}, headers=H)
        wait_for(lambda: not c.hands_off("p2") and not store(owner).get("side_let_go"))


def test_one_person_with_the_whole_bed_leaves_it_off(tmp_path):
    with make(tmp_path) as c0:
        setup_owner(c0)
        c = state(c0).controller
        assert c0.put("/api/layout", json={"usual": "whole", "sleeper": "p1"}, headers=H).status_code == 200
        assert c0.post("/api/people/p1/adjust", json={"temp_c": 30.0, "until": "night"}, headers=H).status_code == 200
        on = lambda: [z.on for z in c.driver.latest().zones.values()]           # noqa: E731
        wait_for(lambda: on() == [True, True])
        assert delete(c0, PW, erase=True).json() == {"ok": True, "erased": True, "setup_needed": True}
        wait_for(lambda: on() == [False, False])
        assert c.household.layout.usual == "whole" and c.engines["p1"].s.state == "not_set_up"


def test_an_interrupted_trace_clean_up_is_finished_at_the_next_start(tmp_path):
    d = trace.folder(tmp_path)
    d.mkdir(parents=True)
    f = d / "trace-2026-12-29.jsonl"
    f.write_text(json.dumps({"ts": 5.0, "pads": {"left": {}, "right": {}}, "people": [{"id": "p1", "zone": "left"}, {"id": "p2", "zone": "right"}]}) + "\n")
    with make(tmp_path) as c:
        setup_owner(c)
        store(c).put("erase_traces", {"p2": 10.0})
    with make(tmp_path) as c:
        wait_for(lambda: not store(c).get("erase_traces"))
        assert [x["id"] for x in json.loads(f.read_text())["people"]] == ["p1"]


def test_the_old_sign_in_is_gone_from_the_browser(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        sam = join(owner)
        r = delete(sam, PW2)
        assert "et_session=" in r.headers["set-cookie"] and ("max-age=0" in r.headers["set-cookie"].lower())
