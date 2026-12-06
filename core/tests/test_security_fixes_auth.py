"""Tests for auth, logging, MQTT password reuse, and partner snapshot privacy fixes."""

import json
import logging

from fastapi.testclient import TestClient

from embertide import auth_api
from embertide.__main__ import RedactTokens
from embertide.app import create_app
from embertide.config import Config

H = {"X-Embertide": "1"}
PW = "correct horse battery"


def make(tmp_path, *, auth: bool = True, trust_proxy: bool = False):
    cfg = Config()
    cfg.data_dir = tmp_path
    cfg.tz = "America/New_York"
    cfg.bed = "sim"
    cfg.web_dir = tmp_path / "noweb"
    cfg.llm_url = None
    cfg.auth = auth
    cfg.trust_proxy = trust_proxy
    cfg.trusted_proxies = "172.18.0.0/16" if trust_proxy else ""
    cfg.ha_mqtt_url = None
    return create_app(cfg)


def setup_owner(c, username="alex", person="p1"):
    r = c.post("/api/auth/setup", json={"username": username, "password": PW, "person": person, "setup_code": auth_api.current_setup_code(c)})
    assert r.status_code == 200, r.text
    return r


def invite_user(c, username, *, person="p2", role="sleeper"):
    code = c.post("/api/auth/invites", json={"person": person, "role": role}, headers=H).json()["code"]
    g = TestClient(c.app)
    r = g.post("/api/auth/accept", json={"code": code, "username": username, "password": PW})
    assert r.status_code == 200, r.text
    return g


# ---------- M1: partner cannot rewrite the other person's saved rhythm ----------
def test_partner_cannot_adjust_every_night_for_other_person(tmp_path):
    with TestClient(make(tmp_path), client=("127.0.0.1", 50000)) as owner:
        setup_owner(owner)
        # Turn partner control sharing on for p1.
        s1 = owner.get("/api/household").json()["people"][0]["settings"]
        s1["partner_can_adjust"] = True
        assert owner.put("/api/people/p1/settings", json=s1, headers=H).status_code == 200

        # Start p1's night so there is an active phase for every_night to edit.
        assert owner.post("/api/sim", json={"jump_to": "2026-11-05T23:30"}, headers=H).status_code == 200
        assert owner.post("/api/people/p1/tonight", json={"action": "start_now"}, headers=H).status_code == 200
        assert owner.post("/api/people/p2/tonight", json={"action": "start_now"}, headers=H).status_code == 200

        partner = invite_user(owner, "sam", person="p2", role="sleeper")
        tok_r = owner.post("/api/auth/tokens", json={"name": "partner-key", "role": "sleeper", "person": "p2"}, headers=H)
        assert tok_r.status_code == 200
        tok_hdr = {"Authorization": f"Bearer {tok_r.json()['token']}"}

        before_p1 = owner.get("/api/people/p1/rhythms").json()

        r = partner.post("/api/people/p1/adjust", json={"delta_c": -1.0, "until": "every_night"}, headers=H)
        assert r.status_code == 403
        assert r.json()["detail"] == "That changes their saved rhythm. You can change tonight only."

        r_tok = TestClient(owner.app).post("/api/people/p1/adjust", json={"delta_c": -1.0, "until": "every_night"}, headers=tok_hdr)
        assert r_tok.status_code == 403
        assert r_tok.json()["detail"] == "That changes their saved rhythm. You can change tonight only."

        # Saved rhythm for p1 must remain untouched.
        assert owner.get("/api/people/p1/rhythms").json() == before_p1

        # Tonight-only adjustment for p1, own-side every_night for p2, and owner every_night for p1 still work.
        assert partner.post("/api/people/p1/adjust", json={"delta_c": -1.0, "until": "night"}, headers=H).status_code == 200
        assert partner.post("/api/people/p2/adjust", json={"delta_c": -0.5, "until": "every_night"}, headers=H).status_code == 200
        assert owner.post("/api/people/p1/adjust", json={"delta_c": -0.5, "until": "every_night"}, headers=H).status_code == 200


# ---------- M3: per-name login limit slows down instead of 429, never slows home ----------
def test_per_name_throttle_slows_instead_of_locking_out(tmp_path, monkeypatch):
    slowed = []

    async def fake_slow():
        slowed.append(1)

    monkeypatch.setattr(auth_api, "_slow_down", fake_slow)

    app = make(tmp_path, trust_proxy=True)
    with TestClient(app, client=("172.18.0.5", 40000)) as home_client:
        setup_owner(home_client)
        home_client.post("/api/auth/logout", headers=H)

        # 40 wrong-password tries for "alex" spread across 10 external addresses (4 each < 5/5min per-name-per-ip).
        ext = TestClient(app, client=("172.18.0.5", 40000))
        for i in range(40):
            ip = f"203.0.113.{1 + (i // 4)}"
            r = ext.post("/api/auth/login", json={"username": "alex", "password": "wrong password 123"},
                         headers={"x-forwarded-for": ip})
            assert r.status_code == 401, (i, r.text)

        assert slowed == []

        # Correct login from a new external address is slowed, not locked out with 429.
        r_new = ext.post("/api/auth/login", json={"username": "alex", "password": PW},
                         headers={"x-forwarded-for": "198.51.100.77"})
        assert r_new.status_code == 200, r_new.text
        assert len(slowed) == 1

        # A direct home request is neither locked out nor slowed.
        r_home = home_client.post("/api/auth/login", json={"username": "alex", "password": PW})
        assert r_home.status_code == 200, r_home.text
        assert len(slowed) == 1

        # Per-name-plus-address (5 / 5 min) still returns 429.
        for _ in range(5):
            assert ext.post("/api/auth/login", json={"username": "alex", "password": "wrong password 123"},
                            headers={"x-forwarded-for": "198.51.100.88"}).status_code == 401
        assert ext.post("/api/auth/login", json={"username": "alex", "password": PW},
                        headers={"x-forwarded-for": "198.51.100.88"}).status_code == 429

        # Per-address (20 / 10 min) across usernames still returns 429.
        for i in range(20):
            assert ext.post("/api/auth/login", json={"username": f"other{i}", "password": "wrong password 123"},
                            headers={"x-forwarded-for": "198.51.100.99"}).status_code == 401
        assert ext.post("/api/auth/login", json={"username": "alex", "password": PW},
                        headers={"x-forwarded-for": "198.51.100.99"}).status_code == 429


# ---------- L1: RedactTokens filter + POST /api/auth/invite ----------
def test_redact_tokens_filter():
    f = RedactTokens()

    def render(msg, *args):
        rec = logging.LogRecord("uvicorn.access", logging.INFO, "", 0, msg, args, None)
        assert f.filter(rec)
        return rec.getMessage()

    assert render('127.0.0.1 - "GET /api/live?token=ses_secret HTTP/1.1" 200') == '127.0.0.1 - "GET /api/live?token=*** HTTP/1.1" 200'
    assert render('127.0.0.1 - "GET /api/live?ticket=tkt_secret HTTP/1.1" 200') == '127.0.0.1 - "GET /api/live?ticket=*** HTTP/1.1" 200'
    assert render('127.0.0.1 - "GET /api/auth/invite?code=inv_secret HTTP/1.1" 200') == '127.0.0.1 - "GET /api/auth/invite?code=*** HTTP/1.1" 200'
    assert render('127.0.0.1 - "GET /api/oura/callback?code=oa_secret&state=st123 HTTP/1.1" 200') == '127.0.0.1 - "GET /api/oura/callback?code=***&state=st123 HTTP/1.1" 200'
    assert render('127.0.0.1 - "POST /api/hooks/h_abc/sec_xyz123 HTTP/1.1" 200') == '127.0.0.1 - "POST /api/hooks/h_abc/*** HTTP/1.1" 200'
    assert render('127.0.0.1 - "POST /api/notify/act/act_secret99 HTTP/1.1" 200') == '127.0.0.1 - "POST /api/notify/act/*** HTTP/1.1" 200'
    assert render("%s - %s", "GET", "/api/hooks/h1/mysecret?x=1") == "GET - /api/hooks/h1/***?x=1"
    assert render("plain message %s", "ok") == "plain message ok"


def test_invite_check_accepts_post_and_get(tmp_path):
    with TestClient(make(tmp_path), client=("127.0.0.1", 50000)) as owner:
        setup_owner(owner)
        code = owner.post("/api/auth/invites", json={"person": "p2", "role": "sleeper"}, headers=H).json()["code"]
        anon = TestClient(owner.app)

        r_post = anon.post("/api/auth/invite", json={"code": code})
        assert r_post.status_code == 200
        assert r_post.json()["person"] == "p2" and r_post.json()["person_name"] == "Right"

        r_get = anon.get(f"/api/auth/invite?code={code}")
        assert r_get.status_code == 200
        assert r_get.json()["person"] == "p2"

        assert anon.post("/api/auth/invite", json={"code": "missing-code"}).status_code == 404


# ---------- L2: deleting or demoting a user revokes/caps their API tokens ----------
def test_delete_user_revokes_created_api_tokens(tmp_path):
    with TestClient(make(tmp_path), client=("127.0.0.1", 50000)) as owner1:
        setup_owner(owner1, username="alex", person="p1")
        owner1_tok = owner1.post("/api/auth/tokens", json={"name": "k1", "role": "owner"}, headers=H).json()["token"]

        owner2 = invite_user(owner1, "sam", person="p2", role="owner")
        u2_id = owner2.get("/api/auth/state").json()["me"]["id"]
        owner2_tok = owner2.post("/api/auth/tokens", json={"name": "k2", "role": "owner"}, headers=H).json()["token"]

        assert TestClient(owner1.app).get("/api/snapshot", headers={"Authorization": f"Bearer {owner2_tok}"}).status_code == 200
        assert owner1.delete(f"/api/auth/users/{u2_id}", headers=H).status_code == 200

        assert TestClient(owner1.app).get("/api/snapshot", headers={"Authorization": f"Bearer {owner2_tok}"}).status_code == 401
        assert TestClient(owner1.app).get("/api/snapshot", headers={"Authorization": f"Bearer {owner1_tok}"}).status_code == 200


def test_demote_user_revokes_higher_role_api_tokens(tmp_path):
    with TestClient(make(tmp_path), client=("127.0.0.1", 50000)) as owner1:
        setup_owner(owner1, username="alex", person="p1")
        owner2 = invite_user(owner1, "sam", person="p2", role="owner")
        u2_id = owner2.get("/api/auth/state").json()["me"]["id"]

        t_owner = owner2.post("/api/auth/tokens", json={"name": "own", "role": "owner"}, headers=H).json()["token"]
        t_sleeper = owner2.post("/api/auth/tokens", json={"name": "slp", "role": "sleeper", "person": "p2"}, headers=H).json()["token"]
        t_viewer = owner2.post("/api/auth/tokens", json={"name": "vw", "role": "viewer"}, headers=H).json()["token"]

        bare = TestClient(owner1.app)
        assert owner1.patch(f"/api/auth/users/{u2_id}", json={"role": "sleeper"}, headers=H).status_code == 200
        assert bare.get("/api/snapshot", headers={"Authorization": f"Bearer {t_owner}"}).status_code == 401
        assert bare.get("/api/snapshot", headers={"Authorization": f"Bearer {t_sleeper}"}).status_code == 200
        assert bare.get("/api/snapshot", headers={"Authorization": f"Bearer {t_viewer}"}).status_code == 200

        assert owner1.patch(f"/api/auth/users/{u2_id}", json={"role": "viewer"}, headers=H).status_code == 200
        assert bare.get("/api/snapshot", headers={"Authorization": f"Bearer {t_sleeper}"}).status_code == 401
        assert bare.get("/api/snapshot", headers={"Authorization": f"Bearer {t_viewer}"}).status_code == 200


# ---------- L3: put_ha keep_password refuses when broker address changes ----------
def test_put_ha_keep_password_refuses_new_broker_address(tmp_path):
    with TestClient(make(tmp_path, auth=False)) as c:
        r = c.put("/api/integrations/ha",
                  json={"host": "127.0.0.1", "port": 9, "username": "embertide", "password": "secret-pw"},
                  headers=H)
        assert r.status_code == 200
        saved_url = c.app.state.ha.url
        assert saved_url == "mqtt://embertide:secret-pw@127.0.0.1:9"

        # Changed host -> 422 and saved URL unchanged.
        r_host = c.put("/api/integrations/ha",
                       json={"host": "other-broker.local", "port": 9, "username": "embertide", "password": "", "keep_password": True},
                       headers=H)
        assert r_host.status_code == 422
        assert r_host.json()["detail"] == "Enter the password again for a new broker address."
        assert c.app.state.ha.url == saved_url

        # Changed port -> 422.
        r_port = c.put("/api/integrations/ha",
                       json={"host": "127.0.0.1", "port": 1884, "username": "embertide", "password": "", "keep_password": True},
                       headers=H)
        assert r_port.status_code == 422
        assert r_port.json()["detail"] == "Enter the password again for a new broker address."

        # Changed scheme (saved mqtts vs built mqtt) -> 422.
        c.app.state.ha.url = "mqtts://embertide:secret-pw@127.0.0.1:8883"
        r_scheme = c.put("/api/integrations/ha",
                         json={"host": "127.0.0.1", "port": 8883, "username": "embertide", "password": "", "keep_password": True},
                         headers=H)
        assert r_scheme.status_code == 422
        assert r_scheme.json()["detail"] == "Enter the password again for a new broker address."

        # Same scheme/host/port -> reuses password; turning off with host="" also works even with keep_password=True.
        c.app.state.ha.url = saved_url
        assert c.put("/api/integrations/ha",
                     json={"host": "127.0.0.1", "port": 9, "username": "embertide", "password": "", "keep_password": True},
                     headers=H).status_code == 200
        assert c.app.state.ha.url == saved_url
        assert c.put("/api/integrations/ha",
                     json={"host": "", "port": 9, "username": "embertide", "password": "", "keep_password": True},
                     headers=H).status_code == 200
        assert c.app.state.ha.url is None


# ---------- L5: partner snapshot drops private settle/sleep/settings fields ----------
def test_partner_snapshot_drops_settle_why_sleep_why_sign_and_private_settings(tmp_path):
    with TestClient(make(tmp_path), client=("127.0.0.1", 50000)) as owner:
        setup_owner(owner)
        partner = invite_user(owner, "sam", person="p2", role="sleeper")
        ctl = owner.app.state.et_state.controller

        snap = dict(ctl.last_snapshot)
        snap["people"] = [
            {
                **p,
                "night": {
                    **p["night"],
                    "settle": {"gate": True, "why": "phone on the charger", "share": 0.9, "ts": 1700000000},
                    "sleep": {"waiting": True, "at": 1700001000, "why": "charger", "sign": "bedtime_mode"},
                },
            }
            for p in snap["people"]
        ]
        ctl.last_snapshot = snap

        def check_partner_view(people_list):
            by_id = {p["id"]: p for p in people_list}
            other = by_id["p1"]
            mine = by_id["p2"]

            assert other["night"]["settle"]["why"] is None
            assert other["night"]["settle"]["gate"] is True
            assert other["night"]["settle"]["ts"] == 1700000000

            assert "why" not in other["night"]["sleep"]
            assert "sign" not in other["night"]["sleep"]
            assert other["night"]["sleep"]["waiting"] is True
            assert other["night"]["sleep"]["at"] == 1700001000

            assert set(other["settings"]) <= {"color", "units", "partner_can_flash", "partner_can_adjust", "hot_flash", "cold_flash"}
            for dropped in (
                "autopilot", "notify", "tone", "assistant_small_changes", "show_ask", "work_days", "wearable",
                "setup_steps", "wake_with_calendar", "wifi_off_away", "wake_with_alarm", "pet_questions",
                "in_bed_after_min", "up_after_min", "app_mode", "welcomed", "default_view", "simple_default",
                "simple_at_night", "simple_red", "appearance", "light_from", "dark_from", "weight_units",
                "clock", "language",
            ):
                assert dropped not in other["settings"], dropped
            assert set(other["settings"]["hot_flash"]) == {"extend_min"}
            assert set(other["settings"]["cold_flash"]) == {"extend_min"}

            # Partner's own view still keeps full details.
            assert mine["night"]["settle"]["why"] == "phone on the charger"
            assert mine["night"]["sleep"]["why"] == "charger"
            assert mine["night"]["sleep"]["sign"] == "bedtime_mode"
            assert "autopilot" in mine["settings"] and "notify" in mine["settings"]

        check_partner_view(partner.get("/api/snapshot").json()["people"])
        with partner.websocket_connect("/api/live") as ws:
            check_partner_view(json.loads(ws.receive_text())["people"])

        # Owner still sees everything on p1.
        owner_p1 = {p["id"]: p for p in owner.get("/api/snapshot").json()["people"]}["p1"]
        assert owner_p1["night"]["settle"]["why"] == "phone on the charger"
        assert owner_p1["night"]["sleep"]["why"] == "charger"
        assert owner_p1["night"]["sleep"]["sign"] == "bedtime_mode"
        assert "autopilot" in owner_p1["settings"]
