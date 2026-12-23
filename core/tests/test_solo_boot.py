"""The start of the core inside the Android app (web/android-solo): its port is taken from the first moment."""
import importlib.util
import socket
import threading
import time
import urllib.request
from pathlib import Path

import pytest

BOOT = Path(__file__).parents[2] / "web/android-solo/app/src/main/python/solo_boot.py"
pytestmark = pytest.mark.skipif(not BOOT.exists(), reason="only with the app's sources")


@pytest.fixture
def boot(monkeypatch):
    spec = importlib.util.spec_from_file_location("solo_boot_test", BOOT)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    free = []
    for _ in range(3):
        s = socket.socket()
        s.bind(("127.0.0.1", 0))
        free.append(s)
    monkeypatch.setattr(m, "PORTS", tuple(s.getsockname()[1] for s in free))
    for s in free:
        s.close()
    yield m
    m.shut()


def test_nobody_gets_in_between(boot):
    """Another app that wants the same port while this one is still getting ready doesn't get it, and the other way round."""
    first = boot.free_port()
    assert first == boot.PORTS[0]
    with socket.socket() as other, pytest.raises(OSError):
        other.bind(("127.0.0.1", first))
        other.listen()
    boot.shut()
    with socket.socket() as other:
        other.bind(("127.0.0.1", first))
        other.listen()
        assert boot.free_port() == boot.PORTS[1]


def test_all_ports_taken_says_so_and_a_second_try_works(boot):
    held = []
    for p in boot.PORTS:
        s = socket.socket()
        s.bind(("127.0.0.1", p))
        s.listen()
        held.append(s)
    with pytest.raises(RuntimeError, match="no free port"):
        boot.free_port()
    held[1].close()
    assert boot.free_port() == boot.PORTS[1]
    for s in held:
        s.close()


def test_the_page_answers_on_the_port_that_was_kept(boot):
    """Someone who asks before the core is ready waits for the answer instead of being turned away."""
    import uvicorn

    async def app(scope, receive, send):
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": b"here"})

    port, got = boot.free_port(), []
    ask = threading.Thread(target=lambda: got.append(urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=15).read()))
    ask.start()
    time.sleep(.3)
    server = uvicorn.Server(uvicorn.Config(app, port=port, log_level="warning", lifespan="off", loop="asyncio", http="h11"))
    t = threading.Thread(target=lambda: server.run(sockets=[boot._door]))
    t.start()
    ask.join(20)
    server.should_exit = True
    t.join(20)
    assert got == [b"here"]
