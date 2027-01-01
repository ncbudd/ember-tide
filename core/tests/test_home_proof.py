"""The home address proves that it is the server a phone signed in to (POST /api/auth/proof), before the app sends the
sign-in to it in clear."""

from __future__ import annotations

import hashlib
import hmac
import time

import pytest
from fastapi.testclient import TestClient

from embertide import auth_api
from embertide.app import create_app
from embertide.auth import _h
from embertide.config import Config

H = {"X-Embertide": "1"}
APP = {"X-Embertide": "1", "X-Embertide-Client": "app"}
PW = "correct horse battery"
HOME = ("192.168.1.50", 50000)
NONCE = "0123456789abcdef" * 2

# the same example is in web/tests/homeAddress.test.mjs: every app has to come to this answer
EXAMPLE = {"token": "example-sign-in", "key": "864c7d48a7a3d561", "nonce": "00112233445566778899aabbccddeeff",
           "proof": "9c2911b9aa880052601618c6c9072e4d90981a0ced2d9dddccf978aa62d83e8a"}


def make(tmp_path, *, auth=True, trust_proxy=False, demo=False):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None
    cfg.auth, cfg.trust_proxy, cfg.demo = auth, trust_proxy, demo
    return TestClient(create_app(cfg), client=("127.0.0.1", 50000))


def sign_in(c) -> str:
    """The owner's account, and the sign-in of their phone."""
    code = auth_api.current_setup_code(c)
    r = c.post("/api/auth/setup", json={"username": "alex", "password": PW, "person": "p1", "setup_code": code}, headers=APP)
    assert r.status_code == 200, r.text
    return r.json()["token"]


def ask(c, token, nonce=NONCE, *, client=HOME, headers=None, key=None):
    return TestClient(c.app, client=client).post(
        "/api/auth/proof", json={"nonce": nonce, "key": _h(token)[:16] if key is None else key}, headers=headers)


def expected(token, nonce=NONCE) -> str:
    full = hashlib.sha256(token.encode()).hexdigest()
    return hmac.new(full.encode("ascii"), b"ember-tide home " + nonce.encode("ascii"), hashlib.sha256).hexdigest()


def auth_of(c):
    return c.app.state.et_state.auth


def rows(c):
    return {t: auth_of(c)._q(f"SELECT * FROM {t} ORDER BY 1,2") for t in ("users", "sessions", "tokens", "invites")}


def test_the_right_proof_for_a_session(tmp_path):
    with make(tmp_path) as c:
        tok = sign_in(c)
        r = ask(c, tok)                                       # the question carries no sign-in and no X-Embertide header
        assert r.status_code == 200 and r.json() == {"proof": expected(tok)}
        assert "set-cookie" not in r.headers
        longest = "ab" * 32
        assert ask(c, tok, longest).json() == {"proof": expected(tok, longest)}
        assert ask(c, tok, longest).json() != r.json()                   # another number, another answer


def test_the_fixed_example(tmp_path):
    with make(tmp_path) as c:
        sign_in(c)
        auth_of(c)._x("UPDATE sessions SET hash=?", (_h(EXAMPLE["token"]),))
        r = ask(c, "", EXAMPLE["nonce"], key=EXAMPLE["key"])
        assert r.json() == {"proof": EXAMPLE["proof"]}


def test_an_unknown_key_gets_a_plain_no(tmp_path):
    with make(tmp_path) as c:
        sign_in(c)
        r = ask(c, "somebody else's")
        assert r.status_code == 404 and r.json() == {"detail": "This server doesn't know that sign-in."}


def test_a_bad_nonce_is_refused(tmp_path):
    with make(tmp_path) as c:
        tok = sign_in(c)
        for nonce in ("", "a" * 31, "a" * 65, "zz" * 16, "AB" * 16, "ab" * 16 + "\n", 5, None):
            assert ask(c, tok, nonce).status_code == 422, repr(nonce)


def test_the_key_is_exactly_sixteen_characters(tmp_path):
    with make(tmp_path) as c:
        tok = sign_in(c)
        for key in ("", _h(tok)[:8], _h(tok)[:15], _h(tok)[:17], _h(tok), "%" * 16):
            assert ask(c, tok, key=key).status_code == 422, key


def test_an_expired_or_ended_session_proves_nothing(tmp_path):
    with make(tmp_path) as c:
        tok = sign_in(c)
        auth_of(c)._x("UPDATE sessions SET expires=?", (time.time() - 1,))
        before = rows(c)
        assert ask(c, tok).status_code == 404
        assert rows(c) == before                                          # not even tidied away
        auth_of(c)._x("DELETE FROM sessions")
        assert ask(c, tok).status_code == 404


def test_a_device_key_while_its_session_lasts(tmp_path):
    with make(tmp_path) as c:
        tok = sign_in(c)
        bearer = {"Authorization": f"Bearer {tok}", **H}
        key = c.post("/api/auth/me/device-tokens", json={"scope": "watch"}, headers=bearer).json()["token"]
        assert ask(c, key).json() == {"proof": expected(key)}
        auth_of(c)._x("UPDATE sessions SET expires=?", (time.time() - 1,))
        before = rows(c)
        assert ask(c, key).status_code == 404
        assert rows(c) == before


def test_keys_for_ai_apps_and_scripts_are_not_sign_ins(tmp_path):
    with make(tmp_path) as c:
        sign_in(c)
        mcp = c.post("/api/auth/me/mcp-tokens", json={"scope": "read"}, headers=H).json()["token"]
        script = c.post("/api/auth/tokens", json={"name": "script"}, headers=H).json()["token"]
        assert mcp.startswith("et_m_") and ask(c, mcp).status_code == 404
        assert script.startswith("et_") and ask(c, script).status_code == 404


@pytest.mark.parametrize("trust_proxy", [False, True])
def test_only_straight_from_the_home_network(tmp_path, trust_proxy):
    """Otherwise a fake home address could pass the question on to the public address and hand back its answer."""
    with make(tmp_path, trust_proxy=trust_proxy) as c:
        tok = sign_in(c)
        assert ask(c, tok, client=("93.184.216.34", 50000)).status_code == 403
        for h in auth_api.PROXY_HEADERS:                                   # through a tunnel or proxy on the home network
            for said in ("93.184.216.34", "192.168.1.60"):
                r = ask(c, tok, headers={h: said})
                assert r.status_code == 403 and "proof" not in r.json(), h
        assert ask(c, tok, client=("172.18.0.1", 50000)).status_code == 200     # a phone at home, as seen inside Docker


def test_nothing_changes_and_nothing_is_logged(tmp_path, caplog):
    with make(tmp_path) as c:
        tok = sign_in(c)
        bearer = {"Authorization": f"Bearer {tok}", **H}
        key = c.post("/api/auth/me/device-tokens", json={"scope": "phone"}, headers=bearer).json()["token"]
        # an ordinary request would now move the session's expiry and the key's last use on
        auth_of(c)._x("UPDATE sessions SET seen=seen-90000, expires=expires-90000")
        auth_of(c)._x("UPDATE tokens SET last_used=NULL")
        before = rows(c)
        with caplog.at_level("DEBUG"):
            assert ask(c, tok).status_code == 200
            assert ask(c, key).status_code == 200
            assert ask(c, "unknown").status_code == 404
        assert rows(c) == before
        for secret in (tok, key, _h(tok)[:16], _h(key)[:16], _h("unknown")[:16], NONCE):
            assert secret not in caplog.text


def test_guessing_is_stopped_without_touching_the_password_sign_in(tmp_path):
    with make(tmp_path) as c:
        tok = sign_in(c)
        assert [ask(c, f"guess {i}").status_code for i in range(61)] == [404] * 60 + [429]
        assert ask(c, tok).status_code == 429
        assert ask(c, tok, client=("192.168.1.51", 50000)).status_code == 200       # only the address that guesses
        r = TestClient(c.app, client=HOME).post("/api/auth/login", json={"username": "alex", "password": PW})
        assert r.status_code == 200


def test_right_answers_dont_count_as_guesses(tmp_path):
    with make(tmp_path) as c:
        tok = sign_in(c)
        assert {ask(c, tok).status_code for _ in range(70)} == {200}


def test_no_proof_with_sign_in_off_or_in_the_demo(tmp_path):
    for name, how in (("open", {"auth": False}), ("demo", {"demo": True})):
        (tmp_path / name).mkdir()
        with make(tmp_path / name, **how) as c:
            assert ask(c, "anything").status_code == 404, name


def test_the_app_may_ask_from_its_own_page(tmp_path):
    with make(tmp_path) as c:
        r = c.options("/api/auth/proof", headers={"Origin": "https://localhost", "Access-Control-Request-Method": "POST",
                                                  "Access-Control-Request-Headers": "content-type"})
        assert r.status_code == 200 and r.headers["access-control-allow-origin"] == "https://localhost"


def test_healthz_says_that_this_server_proves_itself(tmp_path):
    with make(tmp_path) as c:
        assert c.get("/healthz").json()["proves"] is True
