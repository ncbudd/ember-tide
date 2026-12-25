"""scripts/install.sh with a pretend docker and curl: the first install, running it again, and the doctor's answers."""

import os
import shutil
import sqlite3
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
SH = shutil.which("sh") or (r"C:\Program Files\Git\bin\sh.exe" if Path(r"C:\Program Files\Git\bin\sh.exe").exists() else None)
pytestmark = pytest.mark.skipif(SH is None, reason="no sh here")

DOCKER = r"""#!/bin/sh
echo "$*" >> "$FAKE/docker.log"
case "$*" in
  info) [ -z "${DOCKER_SAYS:-}" ] || echo "$DOCKER_SAYS" >&2; exit ${DOCKER_INFO:-0} ;;
  "version --format"*) echo "${DOCKER_ARCH:-arm64}" ;;
  "ps -aq"*) cat "$FAKE/other" 2>/dev/null ;;
  "inspect -f"*) cat "$FAKE/state" 2>/dev/null ;;
  "compose up -d") echo "${TZ:-none}" > "$FAKE/tz_seen"; echo running > "$FAKE/state"; [ -f "$FAKE/stuck" ] || touch "$FAKE/healthy" ;;
  "compose pull") [ -f "$FAKE/offline" ] && exit 1 ;;
  "compose stop"*) [ -f "$FAKE/stop_fails" ] && exit 1 ;;
  "compose --profile local-bed up -d") [ -f "$FAKE/up_fails" ] && exit 1 ;;
  "compose logs"*) cat "$FAKE/logs" 2>/dev/null ;;
  *"exec -T mosquitto"*) [ -f "$FAKE/broker_down" ] && exit 1 ;;
  "compose exec -T embertide python -c"*|"compose run --rm --no-deps -T embertide python -c"*)
    while [ "$1" != -c ]; do shift; done; ET_DATA_DIR="$FAKE/data" "$PY" -c "$2"; exit $? ;;
  *setup-code) [ -f "$FAKE/done" ] && echo "This home is already set up." || echo "First-time setup code: ABCD-EFGH" ;;
esac
exit 0
"""
CURL = r"""#!/bin/sh
for a in "$@"; do last="$prev"; prev="$a"; case "$a" in http*) url="$a" ;; esac; done
case "$url" in
  */deploy/mosquitto/*) [ -f "$FAKE/offline" ] && exit 6; cp "$ROOT_DIR/deploy/mosquitto/${url##*/}" "$prev" ;;
  *docker-compose.example.yml) cp "$ROOT_DIR/docker-compose.example.yml" "$prev" ;;
  *install.sh) [ -f "$FAKE/no_script" ] && exit 22; cp "$ROOT_DIR/scripts/install.sh" "$prev" ;;
  *healthz) [ -f "$FAKE/healthy" ] || exit 7 ;;
  *:"${BUSY_PORT:-none}"/) exit 0 ;;
  *) exit 7 ;;
esac
"""


@pytest.fixture
def box(tmp_path):
    fake = tmp_path / "fake"
    fake.mkdir()
    for name, text in {"docker": DOCKER, "curl": CURL, "timedatectl": "#!/bin/sh\necho America/Chicago\n",
                       "ip": "#!/bin/sh\necho '1.1.1.1 via 192.0.2.1 dev eth0 src 192.0.2.77 uid 1000'\n",
                       "sudo": "#!/bin/sh\nexit 1\n", "sleep": "#!/bin/sh\nexit 0\n"}.items():
        (fake / name).write_text(text, newline="\n")
        (fake / name).chmod(0o755)

    class Box:
        dir = tmp_path / "home" / "ember-tide"
        path = fake

        def run(self, *args, cwd=None, **env):
            e = {**os.environ, "FAKE": fake.as_posix(), "ROOT_DIR": ROOT.as_posix(), "PY": Path(sys.executable).as_posix(), "HOME": (tmp_path / "home").as_posix(),
                 "EMBERTIDE_WAIT": "9",
                 "EMBERTIDE_TTY": (fake / "tty").as_posix() if (fake / "tty").exists() else (fake / "no" / "tty").as_posix(),
                 "EMBERTIDE_ZONEINFO": (fake / "zoneinfo").as_posix(), **env}
            # the fakes come first inside the shell too (Git Bash puts its own folders in front of PATH)
            cmd = 'PATH="$(cd "$FAKE" && pwd):$PATH"; export PATH; '
            # NOT_HERE hides programs from the script's "command -v", as on a machine without them
            cmd += 'if [ -n "${NOT_HERE:-}" ]; then command() { case " $NOT_HERE " in *" $2 "*) return 1 ;; esac; type "$2" >/dev/null 2>&1; }; fi'
            cmd += '; . "$ROOT_DIR/scripts/install.sh"'
            r = subprocess.run([SH, "-c", cmd, "sh", *args], env=e, capture_output=True, text=True, encoding="utf-8", timeout=60, cwd=cwd,
                               stdin=subprocess.DEVNULL)
            return r.returncode, r.stdout + r.stderr

        def compose(self):
            return (self.dir / "docker-compose.yml").read_text(encoding="utf-8")

        def asked(self):
            return (fake / "docker.log").read_text().splitlines()
    return Box()


def test_first_install(box):
    code, out = box.run()
    assert code == 0, out
    assert "http://192.0.2.77:8790/#setup=ABCD-EFGH" in out
    assert "      TZ: ${TZ:-America/Chicago}\n" in box.compose() and '"8790:8790"' in box.compose()
    assert "compose up -d" in box.asked()
    assert (box.dir / "install.sh").exists()


def test_running_it_again_keeps_the_compose_file(box):
    box.run()
    f = box.dir / "docker-compose.yml"
    mine = box.compose().replace('"8790:8790"', '"9000:8790"') + "# mine\n"
    f.write_text(mine, encoding="utf-8")
    (box.path / "done").touch()
    code, out = box.run()
    assert code == 0 and box.compose() == mine
    assert "http://192.0.2.77:9000" in out and "#setup=" not in out


def test_a_busy_port_gets_the_next_one(box):
    code, out = box.run(BUSY_PORT="8790")
    assert code == 0 and '"8791:8790"' in box.compose() and "http://192.0.2.77:8791/" in out


@pytest.mark.parametrize("env, said", [({"DOCKER_INFO": "1"}, "not running"), ({"DOCKER_ARCH": "arm"}, "64-bit")])
def test_stops_before_changing_anything(box, env, said):
    code, out = box.run(**env)
    assert code == 1 and said in out and not box.dir.exists()


def test_an_install_somewhere_else_is_left_alone(box):
    (box.path / "other").write_text("abc123\n")
    code, out = box.run()
    assert code == 1 and "already installed" in out and "compose up -d" not in box.asked()


@pytest.mark.parametrize("state, logs, said", [
    ("exited", "embertide  | Ember & Tide can't write to its data folder /data (running as uid 1000).", "chown -R 1000:1000"),
    ("exited", "embertide  | ET_ORION_API_KEY is required for the orion-cloud driver", "choose the bed in the app"),
    ("exited", "embertide  | Traceback: something new", "something new"),
    ("running", "", "not answering yet"),
    ("", "", "hasn't been started"),
])
def test_the_doctor_names_the_problem(box, state, logs, said):
    box.run()
    (box.path / "healthy").unlink()
    (box.path / "state").write_text(state)
    (box.path / "logs").write_text(logs)
    code, out = box.run("doctor")
    assert code == 1 and said in out, out


def test_the_doctor_sees_a_wrong_time_zone_and_a_healthy_server(box):
    box.run()
    code, out = box.run("doctor")
    assert code == 0 and "Everything looks fine" in out
    f = box.dir / "docker-compose.yml"
    f.write_text(box.compose().replace("America/Chicago", "Etc/UTC"), encoding="utf-8")
    code, out = box.run("doctor")
    assert code == 1 and "time zone is UTC" in out


def test_a_start_that_never_gets_ready_ends_in_the_doctor(box):
    (box.path / "stuck").touch()
    code, out = box.run()
    assert code == 1 and "not answering yet" in out


def service(name):
    """The lines of one service in the example Compose file."""
    text = (ROOT / "docker-compose.example.yml").read_text(encoding="utf-8")
    return text.split(f"\n  {name}:\n", 1)[1].split("\n\n  ", 1)[0]


def test_logs_are_capped_and_the_data_helper_has_only_what_it_needs():
    for name in ("embertide", "mosquitto"):
        s = service(name)
        assert 'max-size: "10m"' in s and 'max-file: "3"' in s
    assert "pids_limit: 200" in service("embertide")
    helper = service("data-init")
    assert "network_mode: none" in helper and "cap_drop: [ALL]" in helper and "cap_add: [CHOWN, DAC_OVERRIDE]" in helper


def test_the_broker_needs_no_extra_rights():
    s = service("mosquitto")
    assert 'user: "1883:1883"' in s and "cap_drop: [ALL]" in s and "cap_add" not in s


def test_the_broker_settings_come_with_the_install_and_edits_stay(box):
    assert box.run()[0] == 0
    conf = box.dir / "deploy" / "mosquitto" / "broker.conf"
    assert conf.read_bytes() == (ROOT / "deploy" / "mosquitto" / "broker.conf").read_bytes()
    assert sorted(p.name for p in conf.parent.iterdir()) == ["acl", "acl-app", "acl-bed", "broker.conf", "mosquitto.conf"]
    conf.write_text("# mine\n", encoding="utf-8")
    (conf.parent / "acl-bed").unlink()
    assert box.run()[0] == 0
    assert conf.read_text(encoding="utf-8") == "# mine\n" and (conf.parent / "acl-bed").exists()


def test_local_broker_turns_the_profile_on_once(box):
    box.run()
    env = box.dir / ".env"
    env.write_text("ET_LLM_KEY=abc", encoding="utf-8")        # no newline at the end
    for _ in range(2):
        code, out = box.run("local-broker")
        assert code == 0, out
    assert env.read_text(encoding="utf-8") == "ET_LLM_KEY=abc\nCOMPOSE_PROFILES=local-bed\n"
    assert "compose --profile local-bed up -d" in box.asked()
    assert "mqtt://mosquitto:1884" in out and "bed-cutover.md" in out and "192.0.2.77" in out


def test_local_broker_says_when_the_broker_does_not_answer(box):
    box.run()
    (box.path / "broker_down").touch()
    code, out = box.run("local-broker")
    assert code == 1 and "isn't answering" in out
    f = box.dir / "docker-compose.yml"
    f.write_text(box.compose().replace('    user: "1883:1883"\n', ""), encoding="utf-8")
    code, out = box.run("local-broker")
    assert code == 1 and 'user: "1883:1883"' in out


def test_settings_in_env_are_not_overridden_by_the_compose_file():
    s = service("embertide")
    assert "TZ: ${TZ:-Etc/UTC}" in s and not [l for l in s.splitlines() if l.strip().startswith(("ET_BED:", "TZ: Etc"))]


def test_an_older_compose_file_and_a_time_zone_in_env_are_both_understood(box):
    box.run()
    f = box.dir / "docker-compose.yml"
    new = box.compose()
    f.write_text(new.replace("${TZ:-America/Chicago}", "Etc/UTC"), encoding="utf-8")       # written by an older installer
    code, out = box.run("doctor")
    assert code == 1 and "time zone is UTC" in out
    f.write_text(new.replace("${TZ:-America/Chicago}", "${TZ:-Etc/UTC}"), encoding="utf-8")
    assert box.run("doctor")[0] == 1
    (box.dir / ".env").write_text("TZ=Europe/London\n", encoding="utf-8")
    code, out = box.run("doctor")
    assert code == 0, out


def zones(box, says):
    (box.path / "timedatectl").write_text(f"#!/bin/sh\necho {says}\n", newline="\n")
    (box.path / "zoneinfo" / "Europe").mkdir(parents=True)
    (box.path / "zoneinfo" / "Europe" / "London").touch()


@pytest.mark.parametrize("says", ["UTC", "Etc/UTC", "GMT"])
def test_an_unknown_time_zone_is_asked_for(box, says):
    zones(box, says)
    (box.path / "tty").write_text("Europe/London\n", newline="\n")
    code, out = box.run()
    assert code == 0 and "${TZ:-Europe/London}" in box.compose(), out
    assert "time zone?" in (box.path / "tty").read_text()


@pytest.mark.parametrize("answer", ["", "Mars/Olympus", "../../etc"])
def test_without_a_usable_answer_utc_stays_and_is_said(box, answer):
    zones(box, "UTC")
    (box.path / "tty").write_text(answer + "\n", newline="\n")
    code, out = box.run()
    assert code == 0 and "${TZ:-Etc/UTC}" in box.compose() and "may be wrong" in out, out


def test_no_terminal_means_no_question(box):
    zones(box, "UTC")
    code, out = box.run()
    assert code == 0 and "${TZ:-Etc/UTC}" in box.compose() and "may be wrong" in out


def test_update_without_a_download_says_so_and_changes_nothing(box):
    box.run()
    (box.path / "offline").touch()
    code, out = box.run("update")
    assert code == 1 and "Couldn't download the newest version" in out
    assert "Everything looks fine" not in out and "Up to date" not in out


def test_update_refreshes_the_script_and_mentions_a_different_compose_file(box):
    box.run()
    (box.dir / "install.sh").write_text("#!/bin/sh\n# old\n", newline="\n")
    code, out = box.run("update")
    assert code == 0 and "Up to date" in out and "different from the current example" not in out, out
    assert (box.dir / "install.sh").read_bytes() == (ROOT / "scripts" / "install.sh").read_bytes()
    f = box.dir / "docker-compose.yml"
    mine = box.compose().replace("restart: unless-stopped", "restart: always")
    f.write_text(mine, encoding="utf-8")
    code, out = box.run("update")
    assert code == 0 and "different from the current example" in out and box.compose() == mine


def test_the_doctor_ignores_old_log_lines_when_the_server_is_fine(box):
    box.run()
    (box.path / "logs").write_text("embertide  | can't write to its data folder\nembertide  | X is required for the y driver\n")
    code, out = box.run("doctor")
    assert code == 0 and "Everything looks fine" in out, out


def fakes(box, **scripts):
    for name, text in scripts.items():
        (box.path / name).write_text("#!/bin/sh\n" + text + "\n", newline="\n")
        (box.path / name).chmod(0o755)


USER = 'case "$1" in -u) echo 1000 ;; *) echo sam ;; esac'


def test_a_user_outside_the_docker_group_is_told_that(box):
    fakes(box, id=USER, uname='case "$1" in -m) echo aarch64 ;; *) echo Linux ;; esac')
    code, out = box.run(DOCKER_INFO="1", DOCKER_SAYS="permission denied while trying to connect to the Docker daemon socket")
    assert code == 1 and "usermod -aG docker sam" in out and "not running" not in out, out
    assert "sudo sh" not in out and "log in again" in out, out


def test_no_sudo_is_said_before_offering_docker(box):
    fakes(box, id=USER, uname='case "$1" in -m) echo aarch64 ;; *) echo Linux ;; esac', getconf="echo 64")
    code, out = box.run(NOT_HERE="docker sudo")
    assert code == 1 and "no 'sudo'" in out and "su -" in out, out


@pytest.mark.parametrize("bits, machine", [("32", "aarch64"), ("64", "armv7l"), ("32", "i686")])
def test_a_32_bit_system_stops_before_docker_is_installed(box, bits, machine):
    fakes(box, uname=f'case "$1" in -m) echo {machine} ;; *) echo Linux ;; esac', getconf=f"echo {bits}")
    (box.path / "tty").write_text("y\n", newline="\n")
    code, out = box.run(NOT_HERE="docker")
    assert code == 1 and "64-bit" in out and "get.docker.com" not in out, out


def test_without_a_copy_of_the_script_the_messages_say_how_to_get_it(box):
    (box.path / "no_script").touch()
    code, out = box.run()
    assert code == 0 and "install.sh | EMBERTIDE_DIR=" in out and "sh -s doctor" in out
    assert not (box.dir / "install.sh").exists() and not (box.dir / ".install.new").exists()
    (box.path / "no_script").unlink()
    code, out = box.run()                                   # fetched on the next run
    assert code == 0 and (box.dir / "install.sh").exists() and "sh install.sh doctor" in out


def test_the_folder_you_are_in_comes_first(box, tmp_path):
    box.run()
    other = tmp_path / "other"
    other.mkdir()
    (other / "docker-compose.yml").write_text(box.compose().replace('"8790:8790"', '"9123:8790"'), encoding="utf-8")
    assert ":9123" in box.run("code", cwd=other)[1]
    assert ":8790" in box.run("code", cwd=tmp_path)[1]
    assert ":8790" in box.run("code", cwd=other, EMBERTIDE_DIR=box.dir.as_posix())[1]


@pytest.mark.parametrize("state", ["running", "exited"])
def test_backup_copies_the_database_and_the_keys(box, state):
    box.run()
    (box.path / "state").write_text(state)
    data = box.path / "data"
    data.mkdir()
    db = sqlite3.connect(data / "embertide.db")             # open with its write-ahead log, as under a running server
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("CREATE TABLE t (v)")
    db.execute("INSERT INTO t VALUES ('a night')")
    db.commit()
    (data / "cloud-secret.key").write_bytes(b"k" * 32)
    (data / "vapid-private.pem").write_text("pem")
    code, out = box.run("backup")
    db.close()
    assert code == 0, out
    (copy,) = (box.dir / "backups").iterdir()
    assert sorted(p.name for p in copy.iterdir()) == ["cloud-secret.key", "embertide.db", "vapid-private.pem"]
    got = sqlite3.connect(copy / "embertide.db")
    assert got.execute("SELECT v FROM t").fetchall() == [("a night",)]
    got.close()
    assert not list(data.glob(".backup-*.db")) and "To put it back" in out
    asked = "\n".join(box.asked())
    assert ("compose exec -T" if state == "running" else "compose run --rm --no-deps -T") in asked


def test_backup_with_nothing_to_copy_leaves_no_folder(box):
    box.run()
    (box.path / "data").mkdir()
    code, out = box.run("backup")
    assert code == 1 and "nothing to back up" in out and not list((box.dir / "backups").iterdir())


def test_a_tz_exported_in_the_shell_does_not_reach_compose(box):
    assert box.run(TZ=":/etc/localtime")[0] == 0
    assert (box.path / "tz_seen").read_text().strip() == "none"


def test_running_the_installer_again_gets_the_new_script_and_keeps_the_rest(box):
    box.run()
    script = box.dir / "install.sh"
    script.write_text("#!/bin/sh\n# old\n", newline="\n")
    (box.dir / ".env").write_bytes(b"ET_LLM_KEY=abc\n")
    (box.dir / "data").mkdir()
    (box.dir / "data" / "embertide.db").write_bytes(b"nights")
    compose = box.compose() + "# mine\n"
    (box.dir / "docker-compose.yml").write_text(compose, encoding="utf-8")
    code, out = box.run()
    assert code == 0, out
    assert script.read_bytes() == (ROOT / "scripts" / "install.sh").read_bytes()
    assert box.compose() == compose
    assert (box.dir / ".env").read_bytes() == b"ET_LLM_KEY=abc\n"
    assert (box.dir / "data" / "embertide.db").read_bytes() == b"nights"


def test_a_failed_script_download_keeps_the_old_one_and_the_install_goes_on(box):
    box.run()
    script = box.dir / "install.sh"
    script.write_text("#!/bin/sh\n# old\n", newline="\n")
    (box.path / "no_script").touch()
    code, out = box.run()
    assert code == 0 and "Ember & Tide is running" in out, out
    assert script.read_text() == "#!/bin/sh\n# old\n" and not (box.dir / ".install.new").exists()


def profiles(box):
    env = box.dir / ".env"
    return [l for l in env.read_bytes().splitlines() if l.startswith(b"COMPOSE_PROFILES=")] if env.exists() else []


@pytest.mark.parametrize("flag", ["broker_down", "up_fails"])
def test_a_broker_that_does_not_start_is_not_left_switched_on(box, flag):
    box.run()
    (box.path / flag).touch()
    code, out = box.run("local-broker")
    assert code == 1, out
    assert profiles(box) == []
    assert "compose --profile local-bed rm -sf mosquitto" in box.asked()
    (box.path / flag).unlink()
    code, out = box.run("local-broker")
    assert code == 0 and profiles(box) == [b"COMPOSE_PROFILES=local-bed"], out


def test_a_failed_start_does_not_remove_a_broker_that_was_already_switched_on(box):
    box.run()
    assert box.run("local-broker")[0] == 0
    (box.path / "up_fails").touch()
    assert box.run("local-broker")[0] == 1
    assert "compose --profile local-bed rm -sf mosquitto" not in box.asked()


def test_an_older_compose_file_stops_before_the_broker_is_started(box):
    box.run()
    f = box.dir / "docker-compose.yml"
    f.write_text(box.compose().replace('    user: "1883:1883"\n', ""), encoding="utf-8")
    code, out = box.run("local-broker")
    assert code == 1 and profiles(box) == [], out
    assert not [l for l in box.asked() if "--profile local-bed" in l]
    assert ('  Add this line under mosquitto:, with four spaces in front: user: "1883:1883"\n') in out


def test_a_compose_file_from_before_the_broker_lost_its_rights_still_starts_it(box):
    box.run()
    f = box.dir / "docker-compose.yml"
    head, broker = box.compose().split("\n  mosquitto:\n")
    broker = broker.replace('    user: "1883:1883"\n', "").replace("    cap_drop: [ALL]\n", "")
    f.write_text(head + "\n  mosquitto:\n" + broker, encoding="utf-8")
    code, out = box.run("local-broker")
    assert code == 0, out


def test_turning_the_broker_on_keeps_every_other_byte_in_env(box):
    box.run()
    env = box.dir / ".env"
    before = b"# f\xfcr the bed\nET_ORION_PASSWORD=synthetic-\xfc-pass\nET_LLM_KEY=abc\n"
    env.write_bytes(before)
    for _ in range(2):
        code, out = box.run("local-broker", LC_ALL="C.UTF-8")   # where a tool may take such a file for binary
        assert code == 0, out
    assert env.read_bytes() == before + b"COMPOSE_PROFILES=local-bed\n"
    assert not (box.dir / ".env.new").exists()


def test_other_profiles_in_env_are_kept(box):
    box.run()
    env = box.dir / ".env"
    env.write_bytes(b"COMPOSE_PROFILES=mine\nA=1")
    assert box.run("local-broker")[0] == 0
    assert env.read_bytes() == b"A=1\nCOMPOSE_PROFILES=mine,local-bed\n"


TZ_LINE = "      TZ: ${TZ:-America/Chicago}\n"


@pytest.mark.parametrize("line, env", [
    ("      - TZ=America/New_York\n", None),
    ('      - "TZ=America/New_York"\n', None),
    ("      OTHER: x\n", "TZ=America/New_York\n"),          # only in .env, handed over by env_file
    ("      OTHER: x\n", None),                             # not known at all
    ("      TZ: ${TZ:-Etc/UTC}\n", "export TZ=America/New_York\n"),
    ("      TZ: Etc/GMT+5\n", None),
    ("      TZ: Etc/GMT-10\n", None),
])
def test_the_doctor_does_not_call_another_zone_utc(box, line, env):
    box.run()
    text = box.compose().replace(TZ_LINE, line)
    if env is not None:
        text = text.replace("    environment:\n", "    env_file: .env\n    environment:\n")
        (box.dir / ".env").write_text(env, newline="\n")
    (box.dir / "docker-compose.yml").write_text(text, encoding="utf-8")
    code, out = box.run("doctor")
    assert code == 0 and "time zone is UTC" not in out, out


@pytest.mark.parametrize("zone", ["UTC", "UCT", "GMT", "Universal", "Zulu", "Etc/UTC", "Etc/UCT", "Etc/GMT", "Etc/GMT0", "Etc/GMT+0",
                                  "Etc/GMT-0", "Etc/Universal", "Etc/Zulu", "Etc/Greenwich", "Greenwich"])
def test_the_doctor_knows_every_name_of_utc(box, zone):
    box.run()
    (box.dir / "docker-compose.yml").write_text(box.compose().replace(TZ_LINE, f"      TZ: {zone}\n"), encoding="utf-8")
    code, out = box.run("doctor")
    assert code == 1 and "time zone is UTC" in out, out


@pytest.mark.parametrize("line, env", [("      - TZ=Etc/UTC\n", None), ("      OTHER: x\n", "export TZ=UTC\n"),
                                       ("      TZ: ${TZ}\n", None)])
def test_the_doctor_sees_utc_written_other_ways(box, line, env):
    box.run()
    text = box.compose().replace(TZ_LINE, line)
    if env is not None:
        text = text.replace("    environment:\n", "    env_file: .env\n    environment:\n")
        (box.dir / ".env").write_text(env, newline="\n")
    (box.dir / "docker-compose.yml").write_text(text, encoding="utf-8")
    code, out = box.run("doctor")
    assert code == 1 and "time zone is UTC" in out, out


def test_the_time_zone_advice_fits_the_compose_file(box):
    zones(box, "UTC")
    code, out = box.run()
    fix = "To change it, put a line like TZ=America/New_York (your own zone) in "
    assert fix in out and "docker compose up -d" in out, out
    code, out = box.run("doctor")
    assert code == 1 and fix in out and "/.env, then run: cd " in out, out
    f = box.dir / "docker-compose.yml"                      # an older file with a fixed zone: .env would do nothing
    f.write_text(box.compose().replace("${TZ:-Etc/UTC}", "Etc/UTC"), encoding="utf-8")
    code, out = box.run("doctor")
    assert code == 1 and fix not in out and "Change the TZ line in " in out, out


def picked_at_setup(box, zone):
    """The zone first-run setup keeps in the database, as the server stores it."""
    import json
    (box.path / "data").mkdir(exist_ok=True)
    db = sqlite3.connect(box.path / "data" / "embertide.db")
    db.execute("CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
    db.execute("INSERT OR REPLACE INTO kv(key,value) VALUES('tz_choice',?)", (json.dumps(zone),))
    db.commit()
    db.close()


def test_the_doctor_counts_the_time_zone_taken_at_first_run_setup(box):
    box.run()
    (box.dir / "docker-compose.yml").write_text(box.compose().replace(TZ_LINE, "      TZ: Etc/UTC\n"), encoding="utf-8")
    code, out = box.run("doctor")
    assert code == 1 and "time zone is UTC" in out and "Not set up in the browser yet?" in out, out
    picked_at_setup(box, "America/Denver")
    code, out = box.run("doctor")
    assert code == 0 and "time zone is UTC" not in out and "Everything looks fine" in out, out
    (box.path / "state").write_text("exited")               # not running: nothing to ask, the file's UTC is all that is known
    (box.path / "healthy").unlink()
    code, out = box.run("doctor")
    assert code == 1 and "time zone is UTC" in out, out


@pytest.mark.parametrize("line, zone", [("      ET_TZ: Etc/UTC\n", "America/Denver"),      # ET_TZ wins in the app too
                                        ("      TZ: Etc/UTC\n", "UTC"), ("      TZ: Etc/UTC\n", "x; rm -rf"), ("      TZ: Etc/UTC\n", None)])
def test_the_doctor_still_says_utc_when_setup_gave_no_usable_zone(box, line, zone):
    box.run()
    (box.dir / "docker-compose.yml").write_text(box.compose().replace(TZ_LINE, line), encoding="utf-8")
    picked_at_setup(box, zone)
    code, out = box.run("doctor")
    assert code == 1 and "time zone is UTC" in out, out
    assert ("Not set up in the browser yet?" in out) == ("ET_TZ" not in line), out


def restore_commands(out):
    return out.split("To put it back:\n", 1)[1]


@pytest.mark.parametrize("stops", [True, False])
def test_the_printed_restore_steps_keep_the_current_database_and_stop_at_a_failure(box, stops):
    box.run()
    data = box.path / "data"
    data.mkdir()
    db = sqlite3.connect(data / "embertide.db")
    db.execute("CREATE TABLE t (v)")
    db.commit()
    db.close()
    code, out = box.run("backup")
    assert code == 0, out
    live = box.dir / "data"
    live.mkdir()
    (live / "embertide.db").write_bytes(b"current")
    (live / "embertide.db-wal").write_bytes(b"newest")
    if not stops:
        (box.path / "stop_fails").touch()
    e = {**os.environ, "FAKE": box.path.as_posix(), "STEPS": restore_commands(out)}
    r = subprocess.run([SH, "-c", 'PATH="$(cd "$FAKE" && pwd):$PATH"; sudo() { "$@"; }; chown() { :; }; eval "$STEPS"'],
                       env=e, capture_output=True, text=True, encoding="utf-8", timeout=60)
    if not stops:
        assert r.returncode != 0 and (live / "embertide.db").read_bytes() == b"current" and (live / "embertide.db-wal").exists()
        assert not (live / "embertide.db.before-restore").exists()
        return
    assert r.returncode == 0, r.stdout + r.stderr
    assert (live / "embertide.db.before-restore").read_bytes() == b"current"
    assert (live / "embertide.db.before-restore-wal").read_bytes() == b"newest"
    assert (live / "embertide.db").read_bytes().startswith(b"SQLite format 3") and not (live / "embertide.db-wal").exists()
