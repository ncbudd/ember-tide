"""First-run setup takes the time zone from the browser when the server has none of its own."""

import logging

import pytest
from fastapi.testclient import TestClient

from embertide import auth_api, config
from embertide.app import create_app
from embertide.config import Config
from embertide.store import Store

PW = "correct horse battery"
CHOSEN = "chosen at first-run setup"


@pytest.fixture(autouse=True)
def bare_server(monkeypatch):
    """Nothing says which zone this server is in."""
    for k in ("ET_TZ", "TZ"):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setattr(config, "_system_zone", lambda: None)


def make(tmp_path, demo=False):
    cfg = Config()
    cfg.data_dir, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth, cfg.demo = tmp_path, "sim", tmp_path / "noweb", None, True, demo
    return TestClient(create_app(cfg), client=("127.0.0.1", 50000))


def setup(c, code=None, **extra):
    return c.post("/api/auth/setup", json={"username": "alex", "password": PW, "person": "p1",
                                           "setup_code": code or auth_api.current_setup_code(c), **extra})


def state(c):
    return c.get("/api/auth/state").json()


def region(c):
    r = c.get("/api/household/region")
    assert r.status_code == 200, r.text
    return r.json()


def saved(c):
    return c.app.state.et_state.controller.store.get("tz_choice")


def test_setup_takes_the_browsers_zone_and_keeps_it(tmp_path, caplog):
    with make(tmp_path) as c:
        assert state(c)["tz_missing"] is True
        assert setup(c, tz="America/Chicago").status_code == 200
        assert saved(c) == "America/Chicago"
        r = region(c)
        assert (r["timezone"], r["timezone_source"]) == ("America/Chicago", CHOSEN)
        assert r["now"].endswith(("-05:00", "-06:00"))
        ctl = c.app.state.et_state.controller
        assert {str(e.tz) for e in ctl.engines.values()} == {"America/Chicago"}      # they keep their own copy
        assert state(c)["tz_missing"] is False
    with caplog.at_level(logging.INFO, logger="embertide"), make(tmp_path) as c:
        st = c.app.state.et_state
        assert str(st.controller.clock.tz) == "America/Chicago"
        for cfg in (st.cfg, st.base_cfg):
            assert (cfg.tz, cfg.tz_source) == ("America/Chicago", CHOSEN)
        assert state(c)["tz_missing"] is False
    assert any("tz America/Chicago" in m for m in caplog.messages)


@pytest.mark.parametrize("name", ["UTC", "Etc/UTC", "UCT", "GMT", "Universal", "Zulu", "Etc/GMT", "Etc/GMT+0",
                                  "Etc/GMT-0", "Etc/GMT0", "Etc/UCT", "Etc/Universal", "Etc/Zulu"])
@pytest.mark.parametrize("from_tz", [True, False])
def test_a_utc_like_tz_or_system_zone_is_no_zone_of_its_own(tmp_path, monkeypatch, name, from_tz):
    if from_tz:
        monkeypatch.setenv("TZ", name)                       # Etc/UTC is what the Compose file gives by default
    else:
        monkeypatch.setattr(config, "_system_zone", lambda: name)
    assert config.zone_missing(Config())


def test_the_compose_default_gets_the_choice(tmp_path, monkeypatch):
    monkeypatch.setenv("TZ", "Etc/UTC")
    with make(tmp_path) as c:
        assert state(c)["tz_missing"] is True
        assert setup(c, tz="America/Chicago").status_code == 200
        assert region(c)["timezone"] == "America/Chicago"
    with make(tmp_path) as c:
        assert str(c.app.state.et_state.controller.clock.tz) == "America/Chicago"


@pytest.mark.parametrize("var,name", [("TZ", "Europe/Berlin"), ("ET_TZ", "UTC"), ("ET_TZ", "Europe/Berlin")])
def test_a_zone_of_its_own_is_never_overridden(tmp_path, monkeypatch, var, name):
    monkeypatch.setenv(var, name)
    with make(tmp_path) as c:
        assert state(c)["tz_missing"] is False
        assert setup(c, tz="America/Chicago").status_code == 200
        assert saved(c) is None
        assert (region(c)["timezone"], region(c)["timezone_source"]) == (name, var)


def test_a_real_system_zone_is_its_own(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "_system_zone", lambda: "Europe/Berlin")
    with make(tmp_path) as c:
        assert state(c)["tz_missing"] is False
        assert setup(c, tz="America/Chicago").status_code == 200
        assert saved(c) is None and region(c)["timezone"] == "Europe/Berlin"


@pytest.mark.parametrize("var,name", [("TZ", "Europe/Berlin"), ("ET_TZ", "UTC")])
def test_a_later_setting_wins_over_the_saved_choice(tmp_path, monkeypatch, var, name):
    with make(tmp_path) as c:
        assert setup(c, tz="America/Chicago").status_code == 200
    monkeypatch.setenv(var, name)
    with make(tmp_path) as c:
        assert str(c.app.state.et_state.controller.clock.tz) == name
        assert c.app.state.et_state.cfg.tz_source == var


@pytest.mark.parametrize("junk", ["../../etc/passwd", "/etc/localtime", "Not/AZone", "America", "", "x" * 200, "UTC",
                                  "Etc/UTC", "etc/utc", "America/Chicago\n", None, 5, ["America/Chicago"], "Factory", "Greenwich",
                                  "GMT0", "GMT+0", "Etc/Greenwich", "localtime", "posixrules", "posix/America/Chicago",
                                  "right/America/Chicago"])
def test_junk_is_ignored_and_setup_still_works(tmp_path, junk):
    with make(tmp_path) as c:
        assert setup(c, tz=junk).status_code == 200
        assert saved(c) is None
        assert region(c)["timezone"] == "UTC"


def test_a_second_setup_cannot_change_the_zone(tmp_path):
    with make(tmp_path) as c:
        assert setup(c, tz="America/Chicago").status_code == 200
        assert setup(c, code="ABCD-EFGH", tz="Europe/Berlin").status_code == 409
        assert saved(c) == "America/Chicago" and region(c)["timezone"] == "America/Chicago"
        assert state(c)["tz_missing"] is False


def test_a_night_begun_on_utc_hours_is_looked_at_again(tmp_path):
    """Set up in the evening: a night UTC's clock had already started isn't carried into the real zone."""
    with make(tmp_path) as c:
        ctl = c.app.state.et_state.controller
        for e in ctl.engines.values():
            e.s.key, e.s.started, e.s.in_bed = "2026-11-05", True, 1.0
        assert setup(c, tz="America/Chicago").status_code == 200
        assert [(e.s.started, e.s.in_bed) for e in ctl.engines.values()] == [(False, None)] * len(ctl.engines)
    with make(tmp_path) as c:                                                         # and it was saved that way
        ctl2 = c.app.state.et_state.controller
        assert not any(e.s.in_bed == 1.0 for e in ctl2.engines.values())


def test_a_zone_refused_by_the_server_never_fails_the_setup(tmp_path, monkeypatch):
    with make(tmp_path) as c:
        monkeypatch.setattr(config, "with_zone", lambda cfg, name: 1 / 0)
        r = setup(c, tz="America/Chicago")
        assert r.status_code == 200 and r.json()["ok"] is True


@pytest.mark.parametrize("junk", ["Not/AZone", 5, ["x"], {"a": 1}, "../../etc/passwd", "x" * 500, "localtime"])
def test_junk_in_the_store_is_ignored_at_start(tmp_path, junk):
    cfg = Config()
    cfg.data_dir = tmp_path
    Store(cfg.db_path).put("tz_choice", junk)
    with make(tmp_path) as c:
        assert str(c.app.state.et_state.controller.clock.tz) == "UTC" and state(c)["tz_missing"] is True


def test_no_tz_field_is_fine(tmp_path):
    with make(tmp_path) as c:
        assert setup(c).status_code == 200
        assert saved(c) is None and region(c)["timezone"] == "UTC"


def test_a_failed_setup_saves_nothing(tmp_path):
    with make(tmp_path) as c:
        assert setup(c, code="WRONG-CODE", tz="America/Chicago").status_code == 403
        assert c.post("/api/auth/setup", json={"username": "alex", "password": "short", "tz": "America/Chicago",
                                               "setup_code": auth_api.current_setup_code(c)}).status_code == 422
        assert saved(c) is None
        assert str(c.app.state.et_state.controller.clock.tz) == "UTC"
        assert state(c)["tz_missing"] is True


def test_demo_leaves_a_saved_choice_alone(tmp_path):
    cfg = Config()
    cfg.data_dir = tmp_path
    Store(cfg.db_path).put("tz_choice", "America/Chicago")
    with make(tmp_path, demo=True) as c:
        assert c.app.state.et_state.cfg.tz_source != CHOSEN


def test_solo_has_no_zone_to_ask_for(tmp_path):
    cfg = Config()
    cfg.bed = "phone"
    assert not config.zone_missing(cfg)
