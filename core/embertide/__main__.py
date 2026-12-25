import logging

import uvicorn

from .app import create_app
from .config import Config


def print_setup_code() -> None:
    """First time starting the server? Run `python -m embertide setup-code` (or `docker compose exec embertide …`)
    to print the one-time setup code needed to create the owner account."""
    from .auth import Auth
    from .store import Store
    cfg = Config()
    if not cfg.auth:
        print("Sign-in is off (ET_AUTH=off); no setup code is needed.")
        return
    store = Store(cfg.db_path)
    try:
        a = Auth(store, enabled=cfg.auth)
        if not a.setup_needed():
            print("This home is already set up. Sign in instead (or run reset-password <username> if locked out).")
            return
        print(f"First-time setup code: {a.setup_code()}")
    finally:
        store._db.close()


def reset_password(username: str) -> None:
    """Locked out? Run `python -m embertide reset-password <username>` on the server (or `docker exec … `)
    to get a one-time link that sets a new password."""
    from .auth import Auth
    from .store import Store
    cfg = Config()
    a = Auth(Store(cfg.db_path))
    u = next((x for x in a.users() if x["username"].lower() == username.lower()), None)
    if not u:
        names = ", ".join(x["username"] for x in a.users()) or "none yet"
        raise SystemExit(f"No account called {username!r}. Accounts: {names}")
    code = a.new_reset(u["id"], "cli")
    print(f"Open this within 24 hours to set a new password for {u['username']}:\n  http://<your-server>:{cfg.port}/join#{code}")


class RedactTokens(logging.Filter):
    """The phone app opens the live connection as /api/live?ticket=… (older builds: ?token=…); uvicorn logs that path on
    every connect. Never let a working sign-in token, live ticket, invite/reset/OAuth code, webhook secret or action
    code reach the logs."""
    import re as _re
    RX = _re.compile(
        r"((?:token|ticket|code)=)[^&\s\"']+|(/api/hooks/[^/\s\"'?]+/)[^/\s\"'?]+|(/api/notify/act/)[^/\s\"'?]+",
        _re.IGNORECASE,
    )

    def filter(self, record: logging.LogRecord) -> bool:
        try:
            msg = record.getMessage()
        except Exception:  # noqa: BLE001
            return True
        low = msg.lower()
        if any(k in low for k in ("token=", "ticket=", "code=", "/api/hooks/", "/api/notify/act/")):
            record.msg, record.args = self.RX.sub(lambda m: (m.group(1) or m.group(2) or m.group(3)) + "***", msg), ()
        return True


class QuietHealthcheck(logging.Filter):
    """The container's own health check asks for /healthz every 30 seconds; those lines only push useful ones out of
    the log. A failed one, or one from another machine, is still written."""

    def filter(self, record: logging.LogRecord) -> bool:
        a = record.args                  # uvicorn.access: (client, method, path, http version, status)
        if not isinstance(a, tuple) or len(a) != 5:
            return True
        client = str(a[0]).rsplit(":", 1)[0].strip("[]")
        return not (a[2] == "/healthz" and a[4] == 200 and client in ("127.0.0.1", "::1"))


def redact_uvicorn_logs() -> None:
    logging.getLogger("uvicorn.access").addFilter(QuietHealthcheck())
    f = RedactTokens()
    for name in ("uvicorn", "uvicorn.error", "uvicorn.access"):
        lg = logging.getLogger(name)
        lg.addFilter(f)
        for h in lg.handlers:
            h.addFilter(f)


def main() -> None:
    import os
    import sys
    # files the server makes in the data folder (database, keys, traces) are readable by its own user only
    os.umask(0o077)
    if len(sys.argv) >= 3 and sys.argv[1] == "reset-password":
        return reset_password(sys.argv[2])
    if len(sys.argv) >= 2 and sys.argv[1] == "setup-code":
        return print_setup_code()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    # httpx/httpcore log every request URL at INFO; those URLs can carry secrets (calendar feed links, HA addresses
    # with tokens in query strings), so keep them to warnings
    for noisy in ("httpx", "httpcore"):
        logging.getLogger(noisy).setLevel(logging.WARNING)
    loop = "auto"
    if sys.platform == "win32":
        # MQTT (paho via aiomqtt) needs add_reader(), which Windows' default Proactor loop lacks
        import asyncio
        asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())
        loop = "none"
    while serve(loop):
        logging.getLogger("embertide").info("starting again with the new bed")


def serve(loop: str = "auto") -> bool:
    """Run the server until it stops. True = it stopped to start again (a new bed was chosen in the app)."""
    cfg = Config()
    app = create_app(cfg)
    # open pages keep a live connection: after 5 s a stop no longer waits for them
    config = uvicorn.Config(app, host=cfg.host, port=cfg.port, log_level="info", loop=loop, timeout_graceful_shutdown=5)
    server = uvicorn.Server(config)                              # (Config sets up uvicorn's loggers; filter after it)
    redact_uvicorn_logs()
    again = False

    def restart() -> None:
        nonlocal again
        again = server.should_exit = True
    app.state.et_state.restart = restart
    server.run()
    return again and server.started


if __name__ == "__main__":
    main()
