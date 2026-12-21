"""Self-service password reset via a one-time code written to the server log."""

from __future__ import annotations

import re
import time

from fastapi.testclient import TestClient

from embertide import auth_api
from embertide.app import create_app
from embertide.auth import RESET_CODE_S, _h, normalize_setup_code
from embertide.config import Config

H = {"X-Embertide": "1"}
PW = "correct horse battery"
NEW_PW = "a brand new passphrase"
OUT = "93.184.216.34"
CODE_RE = re.compile(r"Password reset code for (\S+): ([A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4})\b")


def auth_of(app):
    return next(m for m in app.user_middleware if m.cls.__name__ == "AuthMiddleware").kwargs["state"].auth


def make(tmp_path, *, auth=True, trust_proxy=False, client=("127.0.0.1", 50000)):
    cfg = Config()
    cfg.data_dir = tmp_path
    cfg.tz = "America/New_York"
    cfg.bed = "sim"
    cfg.web_dir = tmp_path / "noweb"
    cfg.llm_url = None
    cfg.auth = auth
    cfg.trust_proxy = trust_proxy
    return TestClient(create_app(cfg), client=client)


def setup_owner(c, username="alex", person="p1"):
    code = auth_api.current_setup_code(c)
    r = c.post("/api/auth/setup", json={"username": username, "password": PW, "person": person, "setup_code": code})
    assert r.status_code == 200, r.text
    return r


def extract_code(caplog) -> str:
    matches = [m.group(2) for rec in caplog.records if (m := CODE_RE.search(rec.getMessage()))]
    assert len(matches) == 1, [rec.getMessage() for rec in caplog.records]
    return matches[0]


def test_full_forgot_password_flow_from_home(tmp_path, caplog):
    with make(tmp_path) as owner:
        setup_owner(owner)
        assert owner.get("/api/snapshot").status_code == 200

        visitor = TestClient(owner.app, client=("192.168.1.50", 50000))
        with caplog.at_level("WARNING", logger=auth_api.log.name):
            r = visitor.post("/api/auth/forgot", json={"username": "  ALEX  "})
        assert r.status_code == 200, r.text
        body = r.json()
        assert body["ok"] is True and body["log_hint"]
        code = extract_code(caplog)
        assert code not in r.text and normalize_setup_code(code) not in r.text

        store = owner.app.state.et_state.controller.store
        req_events = [e for e in store.events() if e["kind"] == "password_reset_requested"]
        assert len(req_events) == 1 and req_events[0]["username"] == "alex"
        assert code not in str(req_events[0]) and normalize_setup_code(code) not in str(req_events[0])

        typed = code.lower().replace("-", " ")
        r2 = visitor.post("/api/auth/forgot/confirm", json={"code": typed, "password": NEW_PW})
        assert r2.status_code == 200, r2.text
        assert code not in r2.text and normalize_setup_code(code) not in r2.text
        assert "token" not in r2.json()
        assert r2.json()["me"]["name"] == "alex"

        # New session cookie signs the visitor in, and the old session is signed out.
        assert visitor.get("/api/auth/state").json()["me"]["name"] == "alex"
        assert visitor.get("/api/snapshot").status_code == 200
        assert owner.get("/api/snapshot").status_code == 401

        # Old password fails; new password signs in.
        fresh = TestClient(owner.app, client=("192.168.1.51", 50000))
        assert fresh.post("/api/auth/login", json={"username": "alex", "password": PW}).status_code == 401
        assert fresh.post("/api/auth/login", json={"username": "alex", "password": NEW_PW}).status_code == 200

        done_events = [e for e in store.events() if e["kind"] == "password_reset"]
        assert len(done_events) == 1 and done_events[0]["username"] == "alex"


def test_forgot_confirm_returns_app_token_for_app_client(tmp_path, caplog):
    with make(tmp_path) as owner:
        setup_owner(owner)
        app_client = TestClient(owner.app, client=("192.168.1.50", 50000))
        with caplog.at_level("WARNING", logger=auth_api.log.name):
            r = app_client.post("/api/auth/forgot", json={"username": "alex"})
        assert r.status_code == 200
        code = extract_code(caplog)

        r2 = app_client.post(
            "/api/auth/forgot/confirm",
            json={"code": code, "password": NEW_PW},
            headers={"X-Embertide-Client": "app"},
        )
        assert r2.status_code == 200, r2.text
        tok = r2.json().get("token")
        assert tok and not tok.startswith("et_")
        assert code not in r2.text and normalize_setup_code(code) not in r2.text

        bare = TestClient(owner.app, client=("192.168.1.51", 50000))
        st = bare.get("/api/auth/state", headers={"Authorization": f"Bearer {tok}"}).json()
        assert st["me"]["name"] == "alex"


def test_unknown_username_matches_known_reply_and_logs_accounts(tmp_path, caplog):
    with make(tmp_path) as owner:
        setup_owner(owner)
        inv = owner.post("/api/auth/invites", json={"person": "p2", "role": "sleeper"}, headers=H).json()["code"]
        partner = TestClient(owner.app, client=("127.0.0.1", 50001))
        assert partner.post("/api/auth/accept", json={"code": inv, "username": "sam", "password": PW}).status_code == 200

        visitor = TestClient(owner.app, client=("192.168.1.50", 50000))
        with caplog.at_level("WARNING", logger=auth_api.log.name):
            r_real = visitor.post("/api/auth/forgot", json={"username": "alex"})
        assert r_real.status_code == 200
        code = extract_code(caplog)
        assert code not in r_real.text

        a = auth_of(owner.app)
        before = a._q("SELECT hash FROM invites WHERE user_id IS NOT NULL")
        caplog.clear()

        with caplog.at_level("WARNING", logger=auth_api.log.name):
            r_unknown = visitor.post("/api/auth/forgot", json={"username": "nobody"})
        assert r_unknown.status_code == 200
        assert r_unknown.json() == r_real.json()
        assert a._q("SELECT hash FROM invites WHERE user_id IS NOT NULL") == before

        msgs = [rec.getMessage() for rec in caplog.records]
        assert not any(CODE_RE.search(m) for m in msgs)
        assert any("'nobody'" in m and "alex" in m and "sam" in m for m in msgs), msgs


def test_outside_home_network_refused_and_nothing_logged(tmp_path, caplog):
    for trust_proxy in (False, True):
        sub = tmp_path / f"tp_{int(trust_proxy)}"
        with make(sub, trust_proxy=trust_proxy) as owner:
            setup_owner(owner)
            home = TestClient(owner.app, client=("192.168.1.50", 50000))
            caplog.clear()
            with caplog.at_level("WARNING", logger=auth_api.log.name):
                r = home.post("/api/auth/forgot", json={"username": "alex"})
            assert r.status_code == 200
            real_code = extract_code(caplog)
            caplog.clear()

            with caplog.at_level("WARNING", logger=auth_api.log.name):
                for hdr in ({"X-Forwarded-For": OUT}, {"CF-Connecting-IP": "192.168.1.50"}):
                    r1 = home.post("/api/auth/forgot", json={"username": "alex"}, headers=hdr)
                    assert r1.status_code == 403
                    assert "home network" in r1.json()["detail"] and "local address" in r1.json()["detail"]

                    r2 = home.post("/api/auth/forgot/confirm", json={"code": real_code, "password": NEW_PW}, headers=hdr)
                    assert r2.status_code == 403
                    assert r2.json()["detail"] == r1.json()["detail"]
            assert not [rec for rec in caplog.records if rec.name == auth_api.log.name]

            # The code was not consumed by the refused outside request and still works from home.
            assert home.post("/api/auth/forgot/confirm", json={"code": real_code, "password": NEW_PW}).status_code == 200


def test_forgot_throttles_sixth_request_from_same_address(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        visitor = TestClient(owner.app, client=("192.168.1.50", 50000))
        for i in range(5):
            name = "alex" if i % 2 == 0 else f"missing{i}"
            assert visitor.post("/api/auth/forgot", json={"username": name}).status_code == 200
        assert visitor.post("/api/auth/forgot", json={"username": "alex"}).status_code == 429

        other = TestClient(owner.app, client=("192.168.1.51", 50000))
        assert other.post("/api/auth/forgot", json={"username": "alex"}).status_code == 200


def test_wrong_reused_and_expired_codes_refused(tmp_path, caplog):
    assert RESET_CODE_S == 1800
    with make(tmp_path) as owner:
        setup_owner(owner)
        visitor = TestClient(owner.app, client=("192.168.1.50", 50000))

        bad = visitor.post("/api/auth/forgot/confirm", json={"code": "AAAA-BBBB-CCCC", "password": NEW_PW})
        assert bad.status_code == 422
        assert "isn't right or has expired" in bad.json()["detail"]

        with caplog.at_level("WARNING", logger=auth_api.log.name):
            assert visitor.post("/api/auth/forgot", json={"username": "alex"}).status_code == 200
        code = extract_code(caplog)

        # Weak password returns its own error and does not consume the code.
        weak = visitor.post("/api/auth/forgot/confirm", json={"code": code, "password": "short"})
        assert weak.status_code == 422 and "8 characters" in weak.json()["detail"]

        # Valid once, then refused on reuse.
        assert visitor.post("/api/auth/forgot/confirm", json={"code": code, "password": NEW_PW}).status_code == 200
        assert visitor.post("/api/auth/forgot/confirm", json={"code": code, "password": "second long passphrase"}).status_code == 422

        # Expired code (> 30 minutes old) is refused.
        caplog.clear()
        with caplog.at_level("WARNING", logger=auth_api.log.name):
            assert visitor.post("/api/auth/forgot", json={"username": "alex"}).status_code == 200
        code2 = extract_code(caplog)
        a = auth_of(owner.app)
        a._x(
            "UPDATE invites SET expires=? WHERE hash=?",
            (time.time() - 1, _h(normalize_setup_code(code2))),
        )
        expired = visitor.post("/api/auth/forgot/confirm", json={"code": code2, "password": "third long passphrase"})
        assert expired.status_code == 422
        assert "isn't right or has expired" in expired.json()["detail"]


def test_invite_link_cannot_be_redeemed_via_forgot_confirm(tmp_path):
    with make(tmp_path) as owner:
        setup_owner(owner)
        a = auth_of(owner.app)
        inv_code = owner.post("/api/auth/invites", json={"person": "p2", "role": "sleeper"}, headers=H).json()["code"]

        visitor = TestClient(owner.app, client=("192.168.1.50", 50000))
        r = visitor.post("/api/auth/forgot/confirm", json={"code": inv_code, "password": NEW_PW})
        assert r.status_code == 422

        # Even an invite row whose hash matches a normalized code shape (with user_id NULL) is refused.
        a._x(
            "INSERT INTO invites(hash,person,role,created,expires,created_by) VALUES(?,?,?,?,?,?)",
            (_h("AAAA2222BBBB"), "p2", "sleeper", time.time(), time.time() + 3600, "test"),
        )
        r2 = visitor.post("/api/auth/forgot/confirm", json={"code": "AAAA-2222-BBBB", "password": NEW_PW})
        assert r2.status_code == 422
        assert len(a.users()) == 1


def test_new_code_replaces_previous_one(tmp_path, caplog):
    with make(tmp_path) as owner:
        setup_owner(owner)
        visitor = TestClient(owner.app, client=("192.168.1.50", 50000))

        with caplog.at_level("WARNING", logger=auth_api.log.name):
            assert visitor.post("/api/auth/forgot", json={"username": "alex"}).status_code == 200
        code1 = extract_code(caplog)

        caplog.clear()
        with caplog.at_level("WARNING", logger=auth_api.log.name):
            assert visitor.post("/api/auth/forgot", json={"username": "alex"}).status_code == 200
        code2 = extract_code(caplog)
        assert code1 != code2

        assert visitor.post("/api/auth/forgot/confirm", json={"code": code1, "password": NEW_PW}).status_code == 422
        assert visitor.post("/api/auth/forgot/confirm", json={"code": code2, "password": NEW_PW}).status_code == 200


def test_setup_still_needed_returns_409_and_disabled_returns_404(tmp_path):
    with make(tmp_path / "setup") as c:
        r1 = c.post("/api/auth/forgot", json={"username": "alex"})
        assert r1.status_code == 409 and r1.json()["detail"] == "This home isn't set up yet."
        r2 = c.post("/api/auth/forgot/confirm", json={"code": "AAAA-BBBB-CCCC", "password": NEW_PW})
        assert r2.status_code == 409 and r2.json()["detail"] == "This home isn't set up yet."

    with make(tmp_path / "off", auth=False) as c2:
        assert c2.post("/api/auth/forgot", json={"username": "alex"}).status_code == 404
        assert c2.post("/api/auth/forgot/confirm", json={"code": "AAAA-BBBB-CCCC", "password": NEW_PW}).status_code == 404
