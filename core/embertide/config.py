"""Configuration from environment variables (Docker-friendly). Everything has a safe default: with no
configuration at all you get the simulator, so the UI can be tried before touching a real bed."""

from __future__ import annotations

import os
import re
from dataclasses import dataclass, field, replace
from pathlib import Path


def _env(name: str, default: str | None = None) -> str | None:
    v = os.environ.get(name)
    return v if v not in (None, "") else default


def _system_zone() -> str | None:
    """The machine's own IANA zone when it can be read (Linux: /etc/timezone or the /etc/localtime link), else None."""
    try:
        t = Path("/etc/timezone").read_text(encoding="utf8").strip()
        if t:
            return t
    except OSError:
        pass
    try:
        target = os.path.realpath("/etc/localtime")
        if "zoneinfo/" in target:
            return target.split("zoneinfo/", 1)[1]
    except OSError:
        pass
    return None


def resolve_tz() -> tuple[str, str]:
    """(zone, where it came from): ET_TZ, then TZ, then the system zone, then UTC. A name that is not a real zone is
    skipped (with its source named in `source`), never silently replaced by a country's zone."""
    from zoneinfo import ZoneInfo
    for src, name in (("ET_TZ", _env("ET_TZ")), ("TZ", _env("TZ")), ("system", _system_zone())):
        if not name:
            continue
        try:
            ZoneInfo(name)
            return name, src
        except Exception:  # noqa: BLE001  (unknown zone or no tz database)
            continue
    return "UTC", "default (no time zone set: using UTC)"


# A server in one of these, and not told so by ET_TZ, has no zone of its own (the usual case in a plain container):
# first-run setup then takes the browser's (saved in the store under TZ_KEY).
_UTC_NAMES = frozenset(n.casefold() for n in (
    "UTC", "UCT", "GMT", "Universal", "Zulu", "Etc/UTC", "Etc/UCT", "Etc/GMT", "Etc/GMT+0", "Etc/GMT-0", "Etc/GMT0",
    "Etc/Universal", "Etc/Zulu", "GMT0", "GMT+0", "GMT-0", "Greenwich", "Etc/Greenwich", "Factory"))
_NOT_A_PLACE = ("localtime", "posixrules", "posix/", "right/")      # files a system's zone folder has besides the places
TZ_KEY = "tz_choice"
TZ_CHOSEN = "chosen at first-run setup"


def zone_missing(cfg: Config) -> bool:
    """Never in the phone app or the demo."""
    return not (cfg.solo or cfg.demo) and cfg.tz_source != "ET_TZ" and cfg.tz.casefold() in _UTC_NAMES


def usable_zone(name: object) -> bool:
    """A real zone name, not UTC-like, that is safe to hand to ZoneInfo (it may come from a visitor)."""
    from zoneinfo import ZoneInfo
    if not (isinstance(name, str) and len(name) <= 64 and re.fullmatch(r"[A-Za-z0-9_+-][A-Za-z0-9_+/-]*", name)):
        return False
    if name.casefold() in _UTC_NAMES or name.casefold().startswith(_NOT_A_PLACE):
        return False
    try:
        ZoneInfo(name)
    except Exception:  # noqa: BLE001  (unknown zone, a folder name or no tz database)
        return False
    return True


def with_zone(cfg: Config, name: object) -> Config:
    """cfg in the zone chosen at setup, or cfg itself when the server has its own or the name is no good."""
    if zone_missing(cfg) and usable_zone(name):
        return replace(cfg, tz=name, tz_source=TZ_CHOSEN)
    return cfg


# Where phone pushes go when this server has no Firebase key of its own. One constant so it is easy to change; a
# self-hoster points ET_PUSH_RELAY_URL at their own copy of relay/.
DEFAULT_PUSH_RELAY_URL = "https://embertide.homepush.dev"
DEFAULT_UPDATE_URL = "https://github.com/Ncbudd/ember-tide/releases/latest/download/latest.json"
DEFAULT_LOG_HINT = (
    "Docker: run docker compose logs embertide, or open the container's log in Docker Desktop, "
    "Portainer, Unraid or Synology. Home Assistant add-on: the add-on's Log tab."
)


def push_relay_url() -> str:
    return (_env("ET_PUSH_RELAY_URL", DEFAULT_PUSH_RELAY_URL) or DEFAULT_PUSH_RELAY_URL).rstrip("/")


def push_relay_enabled() -> bool:
    """ET_PUSH_RELAY: on by default; off/0/false/no turns the relay off. Read each time so tests and restarts agree."""
    return (_env("ET_PUSH_RELAY", "on") or "on").lower() not in ("off", "0", "false", "no")


@dataclass
class Config:
    data_dir: Path = field(default_factory=lambda: Path(_env("ET_DATA_DIR", "./data")))
    tz: str = field(default_factory=lambda: resolve_tz()[0])
    tz_source: str = field(default_factory=lambda: resolve_tz()[1])
    bed: str = field(default_factory=lambda: _env("ET_BED", "sim"))               # sim | orion-mqtt | orion-cloud | ha-climate
    mqtt_url: str = field(default_factory=lambda: _env("ET_MQTT_URL", "mqtt://localhost:1883"))
    orion_serial: str | None = field(default_factory=lambda: _env("ET_ORION_SERIAL"))
    orion_api_key: str | None = field(default_factory=lambda: _env("ET_ORION_API_KEY"))
    ha_url: str | None = field(default_factory=lambda: _env("ET_HA_URL"))
    ha_token: str | None = field(default_factory=lambda: _env("ET_HA_TOKEN"))
    bed_entities: str | None = field(default_factory=lambda: _env("ET_BED_ENTITIES"))
    bed_kind: str = field(default_factory=lambda: (_env("ET_BED_KIND", "auto") or "auto").lower())
    ha_neutral_c: float = field(default_factory=lambda: float(_env("ET_HA_NEUTRAL_C", "26.0")))
    sleepme_token: str | None = field(default_factory=lambda: _env("ET_SLEEPME_TOKEN"))          # Sleepme developer API token
    sleepme_devices: str | None = field(default_factory=lambda: _env("ET_SLEEPME_DEVICES"))      # left=<id>,right=<id> (optional)
    sleepme_trackers: str | None = None                                                      # the same for Sleep Trackers (bed_setup.with_choice)
    free_sleep_url: str | None = field(default_factory=lambda: _env("ET_FREE_SLEEP_URL"))        # http://<pod address>:3000
    sim_speed: float = field(default_factory=lambda: float(_env("ET_SIM_SPEED", "1")))
    host: str = field(default_factory=lambda: _env("ET_HOST", "0.0.0.0"))
    port: int = field(default_factory=lambda: int(_env("ET_PORT", "8790")))
    llm_url: str | None = field(default_factory=lambda: _env("ET_LLM_URL"))          # e.g. http://localhost:11434/v1
    llm_model: str = field(default_factory=lambda: _env("ET_LLM_MODEL", "qwen2.5:7b"))
    llm_key: str | None = field(default_factory=lambda: _env("ET_LLM_KEY"))
    # "openai" = any OpenAI-compatible endpoint at ET_LLM_URL (Ollama, LM Studio, a hosted API); "anthropic" = Claude
    # through the Anthropic SDK (key from ET_LLM_KEY or the SDK's own credentials; model defaults to claude-opus-5-5)
    llm_provider: str = field(default_factory=lambda: (_env("ET_LLM_PROVIDER", "openai") or "openai").lower())
    public_url: str | None = field(default_factory=lambda: _env("ET_PUBLIC_URL"))   # how phones reach this server, for notification buttons
    ha_mqtt_url: str | None = field(default_factory=lambda: _env("ET_HA_MQTT_URL"))           # mqtt://user:pass@homeassistant.local:1883
    ha_prefix: str = field(default_factory=lambda: _env("ET_HA_DISCOVERY_PREFIX", "homeassistant"))
    auth: bool = field(default_factory=lambda: (_env("ET_AUTH", "on") or "on").lower() not in ("off", "0", "false", "no"))
    trust_proxy: bool = field(default_factory=lambda: (_env("ET_TRUST_PROXY", "off") or "off").lower() in ("on", "1", "true", "yes"))
    proxy_cloudflare: bool = field(default_factory=lambda: (_env("ET_PROXY_CLOUDFLARE", "off") or "off").lower() in ("on", "1", "true", "yes"))
    mqtt_ca_file: str | None = field(default_factory=lambda: _env("ET_MQTT_CA_FILE"))                 # CA / certificate for an mqtts:// bed broker
    mqtt_tls_insecure: bool = field(default_factory=lambda: (_env("ET_MQTT_TLS_INSECURE", "off") or "off").lower() in ("on", "1", "true", "yes"))
    ha_mqtt_ca_file: str | None = field(default_factory=lambda: _env("ET_HA_MQTT_CA_FILE"))
    ha_mqtt_tls_insecure: bool = field(default_factory=lambda: (_env("ET_HA_MQTT_TLS_INSECURE", "off") or "off").lower() in ("on", "1", "true", "yes"))
    trusted_proxies: str = field(default_factory=lambda: _env("ET_TRUSTED_PROXIES", "") or "")      # CIDRs; empty = any private peer (required with ET_AUTH_HEADER)
    auth_header: str = field(default_factory=lambda: (_env("ET_AUTH_HEADER", "") or "").strip())      # forward-auth: header with the username
    auth_header_email: str = field(default_factory=lambda: (_env("ET_AUTH_HEADER_EMAIL", "") or "").strip())  # ...or the email
    push_relay: bool = field(default_factory=push_relay_enabled)               # phone pushes via the Ember & Tide relay when there is no own Firebase key
    push_relay_url: str = field(default_factory=push_relay_url)
    web_dir: Path | None = field(default_factory=lambda: Path(p) if (p := _env("ET_WEB_DIR")) else None)
    demo: bool = field(default_factory=lambda: (_env("ET_DEMO", "off") or "off").lower() in ("on", "1", "true", "yes"))
    update_check: bool = field(default_factory=lambda: (_env("ET_UPDATE_CHECK", "on") or "on").lower() not in ("off", "0", "false", "no"))
    update_url: str = field(default_factory=lambda: _env("ET_UPDATE_URL", DEFAULT_UPDATE_URL) or DEFAULT_UPDATE_URL)
    log_hint: str = field(default_factory=lambda: _env("ET_LOG_HINT", DEFAULT_LOG_HINT) or DEFAULT_LOG_HINT)

    def __post_init__(self) -> None:
        if self.solo:                                     # inside the phone app: this phone only, no accounts, no updates of its own
            self.host, self.auth, self.trust_proxy, self.update_check = "127.0.0.1", False, False, False
        if self.demo:
            self.bed = "sim"
            self.push_relay = False
            self.ha_mqtt_url = None
            self.llm_url = None
            self.update_check = False

    @property
    def solo(self) -> bool:
        return self.bed == "phone"

    @property
    def db_path(self) -> Path:
        return self.data_dir / "embertide.db"
