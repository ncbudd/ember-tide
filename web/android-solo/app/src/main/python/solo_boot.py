"""Starts the core inside the Android app. Called by CoreService.kt on a thread of its own; returns when it is stopped."""

import asyncio
import json
import logging
import os
import socket
import threading

PORTS = (8791, 8792, 8793, 8794)
_server = None
_app = None
_lock = threading.Lock()
_door: socket.socket | None = None


def free_port() -> int:
    """Takes a port for the page and keeps it: getting ready takes seconds, and another app could take it meanwhile."""
    global _door
    shut()
    for p in PORTS:
        s = socket.socket()
        try:
            if os.name != "nt":                                 # a port just closed is free (on Windows this would share a taken one)
                s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.bind(("127.0.0.1", p))
            s.listen(64)                                        # only now is it really taken; who comes early waits
        except OSError:
            s.close()
            continue
        _door = s
        return p
    raise RuntimeError("no free port on this phone")


def shut() -> None:
    global _door
    if _door is not None:
        _door.close()
        _door = None


class Radio:
    """embertide/drivers/ble.py's Radio on top of Ble.kt, whose calls wait: each runs on a worker thread."""

    def __init__(self, ble) -> None:
        self.ble = ble

    async def _ask(self, fn, *args):
        from embertide.drivers.ble import BleError
        try:
            return await asyncio.to_thread(fn, *args)
        except Exception as e:  # noqa: BLE001  (a Java exception; its message is a plain sentence)
            said = getattr(e, "getMessage", lambda: None)()
            raise BleError(str(said or type(e).__name__)[:160]) from None

    async def scan(self, prefixes, services, seconds) -> list[dict]:
        return json.loads(str(await self._ask(self.ble.scan, ",".join(prefixes), ",".join(services), float(seconds))))

    async def read(self, address, char) -> bytes:
        return bytes.fromhex(str(await self._ask(self.ble.read, address, char)))

    async def write(self, address, char, data) -> None:
        await self._ask(self.ble.write, address, char, data.hex())

    async def heard(self, address, char):
        got = await self._ask(self.ble.heard, address, char)
        if got is None:
            return None
        d = json.loads(str(got))
        return bytes.fromhex(d["data"]), float(d["age"])

    async def release(self, address) -> None:
        await self._ask(self.ble.release, address)


def run(files: str, port: int, secret: str, tz: str, listener, extra: str = "{}", ble=None) -> None:
    try:
        _run(files, port, secret, tz, listener, extra, ble)
    finally:
        shut()


def _run(files: str, port: int, secret: str, tz: str, listener, extra: str, ble) -> None:
    global _server, _app
    os.environ.update(ET_BED="phone", ET_DATA_DIR=os.path.join(files, "embertide"), ET_PORT=str(port), ET_SOLO_SECRET=secret, ET_TZ=tz,
                      ET_PUSH_RELAY="off", ET_TRACE="off", ET_LOG_HINT="This phone", **json.loads(extra))
    os.umask(0o077)
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
    for noisy in ("httpx", "httpcore", "uvicorn.access"):
        logging.getLogger(noisy).setLevel(logging.WARNING)
    import solo_web
    os.environ["ET_WEB_DIR"] = os.path.join(os.path.dirname(solo_web.__file__), "dist")
    import uvicorn
    from embertide.__main__ import redact_uvicorn_logs
    from embertide.app import create_app
    from embertide.solo import phone
    phone.RADIO = Radio(ble) if ble is not None else None
    _app = create_app()
    server = uvicorn.Server(uvicorn.Config(_app, host="127.0.0.1", port=port, log_level="warning", loop="asyncio", http="h11",
                                           ws="websockets-sansio", timeout_graceful_shutdown=2))
    redact_uvicorn_logs()
    _app.state.solo_listener = listener

    def tell() -> None:
        try:
            listener.signedIn()
        except Exception:  # noqa: BLE001
            logging.getLogger("embertide").exception("could not tell the app")
    _app.state.solo_signed_in = tell
    _server = server
    server.run(sockets=[_door])


def ready() -> bool:
    return bool(_server is not None and _server.started)


def _solo():
    return getattr(getattr(_app.state, "et_state", None), "solo", None) if _app is not None else None


def opened(yes: bool) -> None:
    """The app is on the screen, or no longer."""
    p = _solo()
    if p is None or p.keeper is None:
        return
    if p.on_signed_in is None:
        p.on_signed_in = _app.state.solo_signed_in
    p.keeper.open_until = p.clock.now_ts() + (3600 if yes else 0)


def charger(on: bool) -> None:
    """The phone is on its charger, or not. The core decides on its own thread's time: this only leaves a note."""
    p = _solo()
    if p is not None and p.keeper is not None:
        p.plugged = bool(on)


def status() -> str:
    """For the notification and the wake lock."""
    p = _solo()
    if p is None or p.keeper is None or not ready():
        return json.dumps({"ready": False})
    if p.on_signed_in is None:
        p.on_signed_in = _app.state.solo_signed_in
    return json.dumps({"ready": True, **p.phone_view(p.clock.now_ts())})


def stop() -> None:
    if _server is not None:
        _server.should_exit = True
