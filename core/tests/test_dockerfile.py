"""What the Docker image has to keep doing."""

from pathlib import Path

DOCKERFILE = (Path(__file__).resolve().parents[2] / "Dockerfile").read_text(encoding="utf-8")


def test_modules_are_compiled_while_the_filesystem_can_still_be_written():
    assert DOCKERFILE.index("COPY core/embertide") < DOCKERFILE.index("compileall") < DOCKERFILE.index("USER 1000:1000")


def test_the_user_is_made_before_the_app_is_copied_in():
    assert DOCKERFILE.index("useradd") < DOCKERFILE.index("COPY core/")
