"""Starts the core inside the Android app. Called by CoreService.kt on a thread of its own; returns when it is stopped."""

import json
import logging
import os
import socket
import threading

PORTS = (8791, 8792, 8793, 8794)
_server = None
_app = None
_lock = threading.Lock()


def free_port() -> int:
    for p in PORTS:
        with socket.socket() as s:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)       # like the server itself: a port just closed is free
            try:
                s.bind(("127.0.0.1", p))
                return p
            except OSError:
                continue
    raise RuntimeError("no free port on this phone")


def run(files: str, port: int, secret: str, tz: str, listener, extra: str = "{}") -> None:
    global _server, _app
    os.environ.update(ET_BED="orion-solo", ET_DATA_DIR=os.path.join(files, "embertide"), ET_PORT=str(port), ET_SOLO_SECRET=secret, ET_TZ=tz,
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
    server.run()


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


def status() -> str:
    """For the notification and the wake lock."""
    p = _solo()
    if p is None or p.keeper is None or not ready():
        return json.dumps({"ready": False})
    if p.on_signed_in is None:
        p.on_signed_in = _app.state.solo_signed_in
    return json.dumps({"ready": True, **p.keeper.phone_view(p.clock.now_ts())})


def stop() -> None:
    if _server is not None:
        _server.should_exit = True
