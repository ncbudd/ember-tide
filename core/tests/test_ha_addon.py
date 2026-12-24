"""Tests for the Home Assistant add-on entrypoint and metadata."""

from __future__ import annotations

import importlib.util
import os
import re
import sqlite3
from pathlib import Path

import pytest
import yaml

from embertide import __version__
from embertide.mqtt_url import parse_mqtt_url

REPO_ROOT = Path(__file__).resolve().parents[2]
ADDON_DIR = REPO_ROOT / "addon"


def _load_run_module():
    path = ADDON_DIR / "run.py"
    spec = importlib.util.spec_from_file_location("embertide_ha_addon_run", path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_env_sim_defaults():
    run = _load_run_module()
    env, notes = run.env_from_options({"bed": "sim", "home_assistant_mqtt": False}, None, None)
    assert env == {
        "ET_DATA_DIR": "/data",
        "ET_PORT": "8790",
        "ET_UPDATE_CHECK": "off",
        "ET_LOG_HINT": "Open Ember & Tide in Home Assistant (Settings, Apps) and look in its Log tab.",
        "ET_BED": "sim",
    }
    assert notes == []


def test_env_orion_cloud_key_passthrough_no_secret_in_notes():
    run = _load_run_module()
    secret = "os_live_super_secret_key_123"
    env, notes = run.env_from_options(
        {
            "bed": "orion-cloud",
            "orion_api_key": f"  {secret}  ",
            "public_url": "  https://sleep.example.com  ",
            "orion_serial": "   ",
            "home_assistant_mqtt": False,
        },
        None,
        None,
    )
    assert env["ET_BED"] == "orion-cloud"
    assert env["ET_ORION_API_KEY"] == secret
    assert env["ET_PUBLIC_URL"] == "https://sleep.example.com"
    assert "ET_ORION_SERIAL" not in env
    assert notes == []
    assert all(secret not in n for n in notes)


def test_env_ha_climate_uses_supervisor_proxy():
    run = _load_run_module()
    token = "supervisor_secret_token"
    env, notes = run.env_from_options(
        {
            "bed": "ha-climate",
            "bed_entities": "left=climate.bedjet_left,right=climate.bedjet_right",
            "home_assistant_mqtt": False,
        },
        token,
        None,
    )
    assert env["ET_BED"] == "ha-climate"
    assert env["ET_HA_URL"] == "http://supervisor/core"
    assert env["ET_HA_TOKEN"] == token
    assert env["ET_BED_ENTITIES"] == "left=climate.bedjet_left,right=climate.bedjet_right"
    assert notes == []


def test_env_ha_climate_missing_token_note():
    run = _load_run_module()
    env, notes = run.env_from_options(
        {"bed": "ha-climate", "bed_entities": "climate.bed", "home_assistant_mqtt": False},
        None,
        None,
    )
    assert env["ET_HA_URL"] == "http://supervisor/core"
    assert "ET_HA_TOKEN" not in env
    assert any("Home Assistant API" in n for n in notes)


def test_env_mqtt_url_quotes_special_chars_and_uses_mqtts_for_ssl():
    run = _load_run_module()
    password = "test@ss:word/with/chars"
    mqtt_svc = {
        "host": "core-mosquitto",
        "port": 8883,
        "username": "ha:user/1",
        "password": password,
        "ssl": True,
    }
    env, notes = run.env_from_options({"bed": "sim", "home_assistant_mqtt": True}, "tok", mqtt_svc)
    url = env["ET_HA_MQTT_URL"]
    assert url.startswith("mqtts://")
    assert "%40" in url and "%3A" in url and "%2F" in url
    parsed = parse_mqtt_url(url)
    assert parsed.tls is True
    assert parsed.host == "core-mosquitto"
    assert parsed.port == 8883
    assert parsed.username == "ha:user/1"
    assert parsed.password == password
    assert notes == []
    assert all(password not in n for n in notes)


def test_env_mqtt_plain_when_ssl_false():
    run = _load_run_module()
    mqtt_svc = {
        "host": "core-mosquitto",
        "port": 1883,
        "username": "addons",
        "password": "password",
        "ssl": False,
    }
    env, notes = run.env_from_options({"bed": "sim", "home_assistant_mqtt": True}, "tok", mqtt_svc)
    assert env["ET_HA_MQTT_URL"] == "mqtt://addons:password@core-mosquitto:1883"
    assert notes == []


def test_env_missing_mqtt_service_emits_note():
    run = _load_run_module()
    env, notes = run.env_from_options({"bed": "sim", "home_assistant_mqtt": True}, "tok", None)
    assert "ET_HA_MQTT_URL" not in env
    assert any("Mosquitto" in n and "MQTT integration" in n for n in notes)


def test_env_extra_env_rules_and_secret_safety():
    run = _load_run_module()
    env, notes = run.env_from_options(
        {
            "bed": "sim",
            "home_assistant_mqtt": False,
            "extra_env": [
                "ET_BED_KIND=thermostat",
                "ET_DATA_DIR=/tmp/override",
                "ET_PORT=9999",
                "OTHER_VAR=secret_value_one",
                "malformed_secret_two",
                "ET_lower=bad_secret_three",
            ],
        },
        None,
        None,
    )
    assert env["ET_BED_KIND"] == "thermostat"
    assert env["ET_DATA_DIR"] == "/data"
    assert env["ET_PORT"] == "8790"
    assert "OTHER_VAR" not in env
    assert "ET_lower" not in env
    assert any("ET_DATA_DIR" in n for n in notes)
    assert any("ET_PORT" in n for n in notes)
    assert len(notes) == 5
    for leaked in ("/tmp/override", "9999", "secret_value_one", "malformed_secret_two", "bad_secret_three"):
        assert all(leaked not in n for n in notes)


@pytest.mark.parametrize(
    ("bed", "missing_opt"),
    [
        ("orion-cloud", "orion_api_key"),
        ("sleepme", "sleepme_token"),
        ("free-sleep", "free_sleep_url"),
        ("ha-climate", "bed_entities"),
        ("orion-mqtt", "mqtt_url"),
    ],
)
def test_env_missing_option_notes(bed: str, missing_opt: str):
    run = _load_run_module()
    env, notes = run.env_from_options({"bed": bed, "home_assistant_mqtt": False}, "tok", None)
    assert env["ET_BED"] == bed
    assert any(missing_opt in n for n in notes)
    if bed == "orion-mqtt":
        assert any("1883" in n and "Mosquitto" in n for n in notes)


def test_addon_metadata_and_versions_consistent():
    repo = yaml.safe_load((REPO_ROOT / "repository.yaml").read_text(encoding="utf-8"))
    cfg = yaml.safe_load((ADDON_DIR / "config.yaml").read_text(encoding="utf-8"))
    dockerfile = (ADDON_DIR / "Dockerfile").read_text(encoding="utf-8")
    en = yaml.safe_load((ADDON_DIR / "translations" / "en.yaml").read_text(encoding="utf-8"))

    assert repo["name"] == "Ember & Tide"
    assert repo["url"] == "https://github.com/ncbudd/ember-tide"
    assert repo["maintainer"] == "Ncbudd"

    version = cfg["version"]
    assert isinstance(version, str)
    assert re.fullmatch(r"\d+\.\d+\.\d+", version), f"Expected x.y.z version string, got {version!r}"

    addon_ver = tuple(int(p) for p in version.split("."))
    core_ver = tuple(int(p) for p in __version__.split("."))
    assert addon_ver <= core_ver, f"Add-on version {version} is newer than core {__version__}"

    assert cfg["arch"] == ["aarch64", "amd64"]
    assert not cfg.get("ingress", False)

    froms = re.findall(r"^FROM\s+(\S+)", dockerfile, re.M)
    assert froms == [f"ghcr.io/ncbudd/ember-tide:{version}"], f"Dockerfile FROM must be the published image {version}: {froms}"
    assert not (ADDON_DIR / "build.yaml").exists()      # deprecated by Supervisor 2026.12: the base image is in the Dockerfile

    schema_keys = set(cfg["schema"].keys())
    trans_cfg = en["configuration"]
    assert schema_keys == set(trans_cfg.keys())
    for key in schema_keys:
        entry = trans_cfg[key]
        assert isinstance(entry.get("name"), str) and entry["name"].strip()
        assert isinstance(entry.get("description"), str) and entry["description"].strip()


def test_backup_database_missing_db_exits_zero(tmp_path: Path, capsys):
    run = _load_run_module()
    assert run.backup_database(tmp_path) == 0
    assert not (tmp_path / "embertide-backup.db").exists()
    out = capsys.readouterr().out
    assert "[ember-tide]" in out


def test_backup_database_copies_wal_db_consistently(tmp_path: Path):
    run = _load_run_module()
    db_path = tmp_path / "embertide.db"
    conn = sqlite3.connect(db_path)
    try:
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("CREATE TABLE nights (id INTEGER PRIMARY KEY, label TEXT)")
        conn.execute("INSERT INTO nights (id, label) VALUES (1, 'cool')")
        conn.execute("INSERT INTO nights (id, label) VALUES (2, 'warm')")
        conn.commit()

        # Run hot backup while the WAL-mode database connection is still open.
        assert run.backup_database(tmp_path) == 0
    finally:
        conn.close()

    backup_path = tmp_path / "embertide-backup.db"
    assert backup_path.exists()
    assert not (tmp_path / "embertide-backup.db.tmp").exists()
    if os.name != "nt":
        assert (backup_path.stat().st_mode & 0o777) == 0o600

    check = sqlite3.connect(backup_path)
    try:
        rows = check.execute("SELECT id, label FROM nights ORDER BY id").fetchall()
    finally:
        check.close()
    assert rows == [(1, "cool"), (2, "warm")]


def test_the_server_image_still_runs_as_uid_1000():
    # .trivyignore skips DS-0002 for the add-on's root start; this keeps the main image covered
    users = re.findall(r"^USER\s+(\S+)", (REPO_ROOT / "Dockerfile").read_text(encoding="utf-8"), re.M)
    assert users and users[-1] == "1000:1000"


def test_the_addon_drops_root_before_starting_the_server():
    run = _load_run_module()
    src = (ADDON_DIR / "run.py").read_text(encoding="utf-8")
    assert run.APP_UID == 1000 and run.APP_GID == 1000
    assert '"setpriv"' in src and "--clear-groups" in src and "--reuid=" in src and "--regid=" in src


@pytest.mark.parametrize("files, said", [((), True), (("embertide.db", "setup-code"), True), (("embertide.db",), False)])
def test_the_setup_hint_is_only_printed_before_setup(tmp_path: Path, capsys, monkeypatch, files, said):
    run = _load_run_module()
    for name in files:
        (tmp_path / name).touch()
    monkeypatch.setattr(run, "DATA_DIR", tmp_path)
    monkeypatch.setattr(run, "OPTIONS_PATH", tmp_path / "options.json")
    monkeypatch.setattr(run, "chown_tree", lambda *a: None)
    monkeypatch.setattr(run.os, "execvpe", lambda *a: None)
    monkeypatch.delenv("SUPERVISOR_TOKEN", raising=False)
    run.main([])
    assert ("First time setting up" in capsys.readouterr().out) is said
