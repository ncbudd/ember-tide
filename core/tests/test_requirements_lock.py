"""The image installs from core/requirements-lock.txt with --require-hashes: every dependency in pyproject.toml must be
in it, or the image build fails (regenerate the lock with the command at its top)."""
import re
import tomllib
from pathlib import Path

CORE = Path(__file__).resolve().parents[1]


def _name(req: str) -> str:
    return re.split(r"[\s\[<>=!~;]", req.strip(), maxsplit=1)[0].lower().replace("_", "-")


def test_lock_covers_pyproject():
    meta = tomllib.loads((CORE / "pyproject.toml").read_text(encoding="utf-8"))["project"]
    wanted = {_name(r) for r in meta["dependencies"] + meta.get("optional-dependencies", {}).get("claude", [])}
    lock = (CORE / "requirements-lock.txt").read_text(encoding="utf-8")
    locked = {m.group(1).lower().replace("_", "-") for m in re.finditer(r"^([A-Za-z0-9_.-]+)==", lock, re.M)}
    assert wanted - locked == set()
    assert "hatchling" in locked


def test_every_lock_entry_has_a_hash():
    blocks = re.split(r"\n(?=[A-Za-z0-9_.-]+==)", (CORE / "requirements-lock.txt").read_text(encoding="utf-8"))
    for b in blocks:
        if re.match(r"[A-Za-z0-9_.-]+==", b):
            assert "--hash=sha256:" in b, b.splitlines()[0]
