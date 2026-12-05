"""Credential rows in the kv table are sealed at rest (store.SEALED_KEYS / SEALED_PATTERN)."""
import json
import logging
import sqlite3

from embertide.store import Store, is_sealed_key

SECRET = {"url": "http://ha.local:8123", "token": "very-secret-token-value"}


def raw(store: Store, key: str) -> str:
    return store._db.execute("SELECT value FROM kv WHERE key=?", (key,)).fetchone()[0]


def test_sealed_keys_are_not_readable_in_the_database(tmp_path):
    s = Store(tmp_path / "embertide.db")
    for key in ("ha_connection", "ai_settings", "notify", "oura_token:p1", "withings_app", "push_relay", "cloud_hooks"):
        s.put(key, SECRET)
        assert "very-secret" not in raw(s, key)
        assert s.get(key) == SECRET
    s.put("notify", [{"kind": "ntfy", "settings": {"token": "tk_abc"}}])
    assert "tk_abc" not in raw(s, "notify") and s.get("notify")[0]["settings"]["token"] == "tk_abc"
    s.put("ha_bridge", None)
    assert s.get("ha_bridge", "default") is None


def test_other_keys_stay_plain(tmp_path):
    s = Store(tmp_path / "embertide.db")
    s.put("household", {"name": "x"})
    assert json.loads(raw(s, "household")) == {"name": "x"}
    assert not is_sealed_key("notify_sent") and not is_sealed_key("feedback:p1:2026-12-01") and not is_sealed_key("care")
    assert not is_sealed_key("garmin_token:p2")              # Garmin seals its own token and keeps status readable
    assert is_sealed_key("oura_token:p2") and is_sealed_key("oura_app") and is_sealed_key("cloud_polls")


def test_survives_restart_with_the_same_key_file(tmp_path):
    Store(tmp_path / "embertide.db").put("ai_settings", SECRET)
    assert Store(tmp_path / "embertide.db").get("ai_settings") == SECRET
    assert (tmp_path / "cloud-secret.key").exists()


def test_old_plain_rows_still_read_and_are_sealed_at_startup(tmp_path):
    db = tmp_path / "embertide.db"
    Store(db)                                            # make the schema
    con = sqlite3.connect(db)
    with con:
        con.execute("INSERT INTO kv(key,value) VALUES(?,?)", ("ha_connection", json.dumps(SECRET)))
        con.execute("INSERT INTO kv(key,value) VALUES(?,?)", ("household", json.dumps({"a": 1})))
    con.close()
    s = Store(db)
    assert "very-secret" not in raw(s, "ha_connection")
    assert s.get("ha_connection") == SECRET
    assert json.loads(raw(s, "household")) == {"a": 1}


def test_a_sealed_value_copied_to_another_row_does_not_open(tmp_path, caplog):
    s = Store(tmp_path / "embertide.db")
    s.put("ai_settings", SECRET)
    with s._db:
        s._db.execute("INSERT INTO kv(key,value) VALUES(?,?)", ("ha_connection", raw(s, "ai_settings")))
    with caplog.at_level(logging.WARNING):
        assert s.get("ha_connection", "missing") == "missing"
    assert "very-secret" not in caplog.text


def test_lost_key_file_means_unset_not_a_crash(tmp_path):
    Store(tmp_path / "embertide.db").put("ai_settings", SECRET)
    (tmp_path / "cloud-secret.key").unlink()
    assert Store(tmp_path / "embertide.db").get("ai_settings") is None
