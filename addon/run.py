"""Entrypoint for the Ember & Tide Home Assistant add-on."""

from __future__ import annotations

import json
import os
import re
import sqlite3
import sys
import urllib.request
from pathlib import Path
from urllib.parse import quote

DATA_DIR = Path("/data")
OPTIONS_PATH = DATA_DIR / "options.json"
SUPERVISOR_CORE_URL = "http://supervisor/core"
# nosemgrep: python.lang.security.audit.insecure-transport.urllib.insecure-request-object.insecure-request-object -- Supervisor's fixed address on Home Assistant's internal add-on network, which has no TLS
SUPERVISOR_MQTT_URL = "http://supervisor/services/mqtt"
APP_UID = 1000
APP_GID = 1000

_DIRECT_OPTIONS: tuple[tuple[str, str], ...] = (
    ("orion_api_key", "ET_ORION_API_KEY"),
    ("orion_serial", "ET_ORION_SERIAL"),
    ("sleepme_token", "ET_SLEEPME_TOKEN"),
    ("free_sleep_url", "ET_FREE_SLEEP_URL"),
    ("bed_entities", "ET_BED_ENTITIES"),
    ("mqtt_url", "ET_MQTT_URL"),
    ("public_url", "ET_PUBLIC_URL"),
)

_REQUIRED_FOR_BED: dict[str, tuple[str, str]] = {
    "orion-cloud": ("orion_api_key", "ET_ORION_API_KEY"),
    "sleepme": ("sleepme_token", "ET_SLEEPME_TOKEN"),
    "free-sleep": ("free_sleep_url", "ET_FREE_SLEEP_URL"),
    "ha-climate": ("bed_entities", "ET_BED_ENTITIES"),
    "orion-mqtt": ("mqtt_url", "ET_MQTT_URL"),
}

_PROTECTED_ENV = frozenset({"ET_DATA_DIR", "ET_PORT"})
_EXTRA_ENV_RE = re.compile(r"^(ET_[A-Z0-9_]+)=([^\r\n]*)$")


def _clean(value: object) -> str:
    if value is None:
        return ""
    return str(value).strip()


def _format_mqtt_url(service: dict) -> str | None:
    host = _clean(service.get("host"))
    if not host:
        return None
    use_ssl = bool(service.get("ssl"))
    scheme = "mqtts" if use_ssl else "mqtt"
    port = _clean(service.get("port")) or ("8883" if use_ssl else "1883")
    raw_user = service.get("username")
    raw_pass = service.get("password")
    user = "" if raw_user is None else str(raw_user)
    password = "" if raw_pass is None else str(raw_pass)
    if user or password:
        auth = f"{quote(user, safe='')}:{quote(password, safe='')}@"
    else:
        auth = ""
    host_part = f"[{host}]" if ":" in host and not host.startswith("[") else host
    return f"{scheme}://{auth}{host_part}:{port}"


def env_from_options(
    opts: dict,
    supervisor_token: str | None,
    mqtt_service: dict | None,
) -> tuple[dict[str, str], list[str]]:
    """Turn Home Assistant add-on options into ET_* environment additions and plain-English log notes."""
    env: dict[str, str] = {
        "ET_DATA_DIR": "/data",
        "ET_PORT": "8790",
        "ET_UPDATE_CHECK": "off",
        "ET_LOG_HINT": "Open Ember & Tide in Home Assistant (Settings, Apps) and look in its Log tab.",
    }
    notes: list[str] = []

    bed = _clean(opts.get("bed")) or "sim"
    env["ET_BED"] = bed

    for opt_key, env_key in _DIRECT_OPTIONS:
        val = _clean(opts.get(opt_key))
        if val:
            env[env_key] = val

    # Home Assistant is right here: with its address and token given, a bed it controls can also be picked in the app
    token = _clean(supervisor_token)
    if token or bed == "ha-climate":
        env["ET_HA_URL"] = SUPERVISOR_CORE_URL
        if token:
            env["ET_HA_TOKEN"] = token
        else:
            notes.append(
                "Home Assistant API access is missing (no Supervisor token); "
                "ha-climate cannot reach Home Assistant."
            )

    if bool(opts.get("home_assistant_mqtt", True)):
        mqtt_url = _format_mqtt_url(mqtt_service) if isinstance(mqtt_service, dict) else None
        if mqtt_url:
            env["ET_HA_MQTT_URL"] = mqtt_url
        else:
            notes.append(
                "Home Assistant MQTT service not found: install the Mosquitto broker add-on "
                "and the MQTT integration, then restart this add-on, to get Home Assistant entities."
            )

    req = _REQUIRED_FOR_BED.get(bed)
    if req is not None:
        opt_name, env_key = req
        if env_key not in env:
            notes.append(
                f"Bed is set to {bed}, but {opt_name} is empty. "
                f"Set {opt_name} in the add-on configuration and restart."
            )

    if bed == "orion-mqtt":
        notes.append(
            "Orion local mode (orion-mqtt) needs its own anonymous MQTT broker on port 1883; "
            "do not point the bed at Home Assistant's Mosquitto broker add-on."
        )

    extra_env = opts.get("extra_env")
    if isinstance(extra_env, list):
        for entry in extra_env:
            if not isinstance(entry, str):
                notes.append("Skipped invalid extra_env entry: expected a text item of the form ET_NAME=value.")
                continue
            match = _EXTRA_ENV_RE.match(entry)
            if not match:
                notes.append("Skipped invalid extra_env entry: entries must match ET_[A-Z0-9_]+=value.")
                continue
            name, value = match.group(1), match.group(2)
            if name in _PROTECTED_ENV:
                notes.append(f"Skipped extra_env entry for {name}: this add-on manages {name}.")
                continue
            env[name] = value

    return env, notes


def fetch_mqtt_service(supervisor_token: str | None) -> dict | None:
    """Ask Supervisor for the Home Assistant MQTT broker service details."""
    token = _clean(supervisor_token)
    if not token:
        return None
    # nosemgrep: python.lang.security.audit.insecure-transport.urllib.insecure-request-object.insecure-request-object, python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected -- fixed Supervisor address on Home Assistant's internal add-on network, which has no TLS; no user input in the URL
    req = urllib.request.Request(
        SUPERVISOR_MQTT_URL,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/json",
        },
    )
    try:
        # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected -- the fixed Supervisor request built above
        with urllib.request.urlopen(req, timeout=5) as resp:
            if getattr(resp, "status", None) != 200:
                return None
            payload = json.loads(resp.read().decode("utf-8"))
    except Exception:  # noqa: BLE001
        return None
    data = payload.get("data") if isinstance(payload, dict) else None
    return data if isinstance(data, dict) else None


def _try_chown(path: Path | str, uid: int = APP_UID, gid: int = APP_GID) -> None:
    if not hasattr(os, "chown"):
        return
    try:
        os.chown(path, uid, gid)
    except OSError:
        pass


def chown_tree(root: Path, uid: int = APP_UID, gid: int = APP_GID) -> None:
    """Recursively hand ownership of root to uid:gid, ignoring per-file errors."""
    if not hasattr(os, "chown"):
        return
    _try_chown(root, uid, gid)
    for dirpath, dirnames, filenames in os.walk(root):
        _try_chown(dirpath, uid, gid)
        for name in dirnames:
            _try_chown(os.path.join(dirpath, name), uid, gid)
        for name in filenames:
            _try_chown(os.path.join(dirpath, name), uid, gid)


def backup_database(data_dir: Path = DATA_DIR) -> int:
    """Write a consistent copy of embertide.db to embertide-backup.db for Home Assistant hot backups."""
    data_path = Path(data_dir)
    src_path = data_path / "embertide.db"
    dst_path = data_path / "embertide-backup.db"
    tmp_path = data_path / "embertide-backup.db.tmp"

    if not src_path.exists():
        print(f"[ember-tide] No database at {src_path} yet; skipping backup copy.", flush=True)
        return 0

    tmp_path.unlink(missing_ok=True)
    src = sqlite3.connect(src_path, timeout=30.0)
    try:
        dst = sqlite3.connect(tmp_path)
        try:
            src.backup(dst)
        finally:
            dst.close()
    finally:
        src.close()

    os.chmod(tmp_path, 0o600)
    os.replace(tmp_path, dst_path)
    os.chmod(dst_path, 0o600)
    for path in (dst_path, data_path / "embertide.db-wal", data_path / "embertide.db-shm"):
        if path.exists():
            _try_chown(path, APP_UID, APP_GID)
    print(f"[ember-tide] Wrote consistent database copy to {dst_path}.", flush=True)
    return 0


def _load_options(path: Path = OPTIONS_PATH) -> tuple[dict, list[str]]:
    if not path.exists():
        return {}, []
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}, [f"Could not read {path}; using default add-on options."]
    if not isinstance(data, dict):
        return {}, [f"{path} did not contain a JSON object; using default add-on options."]
    return data, []


def needs_setup(data_dir: Path) -> bool:
    """A first start (no database yet), or the server is still waiting for the setup code (it keeps it in a file until
    the owner account exists)."""
    return not (data_dir / "embertide.db").exists() or (data_dir / "setup-code").exists()


def main(argv: list[str] | None = None) -> None:
    args = sys.argv[1:] if argv is None else argv
    if "--backup" in args:
        raise SystemExit(backup_database(DATA_DIR))

    opts, load_notes = _load_options(OPTIONS_PATH)
    token = os.environ.get("SUPERVISOR_TOKEN") or None
    want_ha_mqtt = bool(opts.get("home_assistant_mqtt", True))
    mqtt_service = fetch_mqtt_service(token) if want_ha_mqtt else None

    additions, notes = env_from_options(opts, token, mqtt_service)
    for note in (*load_notes, *notes):
        print(f"[ember-tide] {note}", flush=True)

    if needs_setup(DATA_DIR):
        print(
            "[ember-tide] First time setting up? The one-time setup code appears in this log a few lines below; "
            "click Open Web UI on the add-on page and enter it there.",
            flush=True,
        )

    chown_tree(DATA_DIR, APP_UID, APP_GID)
    merged_env = {**os.environ, **additions}
    os.execvpe(
        "setpriv",
        ["setpriv", f"--reuid={APP_UID}", f"--regid={APP_GID}", "--clear-groups", "python", "-m", "embertide"],
        merged_env,
    )


if __name__ == "__main__":
    main()
