"""scripts/install.sh with a pretend docker and curl: the first install, running it again, and the doctor's answers."""

import os
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
SH = shutil.which("sh") or (r"C:\Program Files\Git\bin\sh.exe" if Path(r"C:\Program Files\Git\bin\sh.exe").exists() else None)
pytestmark = pytest.mark.skipif(SH is None, reason="no sh here")

DOCKER = r"""#!/bin/sh
echo "$*" >> "$FAKE/docker.log"
case "$*" in
  info) exit ${DOCKER_INFO:-0} ;;
  "version --format"*) echo "${DOCKER_ARCH:-arm64}" ;;
  "ps -aq"*) cat "$FAKE/other" 2>/dev/null ;;
  "inspect -f"*) cat "$FAKE/state" 2>/dev/null ;;
  "compose up -d") echo running > "$FAKE/state"; [ -f "$FAKE/stuck" ] || touch "$FAKE/healthy" ;;
  "compose logs"*) cat "$FAKE/logs" 2>/dev/null ;;
  *setup-code) [ -f "$FAKE/done" ] && echo "This home is already set up." || echo "First-time setup code: ABCD-EFGH" ;;
esac
exit 0
"""
CURL = r"""#!/bin/sh
for a in "$@"; do last="$prev"; prev="$a"; case "$a" in http*) url="$a" ;; esac; done
case "$url" in
  *docker-compose.example.yml) cp "$ROOT_DIR/docker-compose.example.yml" "$prev" ;;
  *install.sh) cp "$ROOT_DIR/scripts/install.sh" "$prev" ;;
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

        def run(self, *args, **env):
            e = {**os.environ, "FAKE": fake.as_posix(), "ROOT_DIR": ROOT.as_posix(), "HOME": (tmp_path / "home").as_posix(),
                 "EMBERTIDE_WAIT": "9", **env}
            # the fakes come first inside the shell too (Git Bash puts its own folders in front of PATH)
            cmd = 'PATH="$(cd "$FAKE" && pwd):$PATH"; export PATH; . "$ROOT_DIR/scripts/install.sh"'
            r = subprocess.run([SH, "-c", cmd, "sh", *args], env=e, capture_output=True, text=True, encoding="utf-8", timeout=60,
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
    assert "      TZ: America/Chicago\n" in box.compose() and '"8790:8790"' in box.compose()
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


def test_the_broker_needs_no_extra_rights():
    s = service("mosquitto")
    assert 'user: "1883:1883"' in s and "cap_drop: [ALL]" in s and "cap_add" not in s
