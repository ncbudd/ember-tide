"""The pretend Orion (embertide/solo/practice.py) as a real web server with a sign-in page, for trying the phone app on an
emulator or in a browser. Only for this computer: python tests/orion_over_http.py [port] [--both] [--bed-in=20]
Its test key is os_synthetic_key_1 and its sign-in page asks for nothing. POST /_test with {"offline": true} and so on
changes it; GET /_test says what the bed is doing."""

import json
import sys
from datetime import datetime, timedelta
from html import escape
from urllib.parse import parse_qs

import httpx
import uvicorn

from embertide.clock import Clock
from embertide.drivers.sim import SimBed
from embertide.solo.practice import PracticeOrion, _week

KEY = "os_synthetic_key_1"


def app_for(o: PracticeOrion, clock):
    async def app(scope, receive, send):
        if scope["type"] != "http":
            return
        body = b""
        while True:
            m = await receive()
            body += m.get("body", b"")
            if not m.get("more_body"):
                break
        path, query = scope["path"], scope["query_string"].decode()
        h = {k.decode().lower(): v.decode() for k, v in scope["headers"]}

        async def reply(status, data, kind="application/json", extra=()):
            out = data if isinstance(data, bytes) else data.encode()
            await send({"type": "http.response.start", "status": status, "headers": [(b"content-type", kind.encode()), *extra]})
            await send({"type": "http.response.body", "body": out})
        if path == "/oauth/authorize":
            url = "http://pretend/oauth/authorize?" + query
            app_name = escape(parse_qs(query).get("client_id", ["?"])[0])
            return await reply(200, f"""<!doctype html><meta name=viewport content="width=device-width"><title>Pretend Orion</title>
<body style="font:20px system-ui;padding:32px"><h1>Pretend Orion</h1><p>Test page. Let app {app_name} control your bed?</p>
<p><a id=allow href="{escape(o.allow(url))}" style="display:block;padding:18px;background:#246;color:#fff;text-align:center">Allow</a></p>
<p><a id=deny href="{escape(o.allow(url, allow=False))}" style="display:block;padding:18px;text-align:center">Cancel</a></p>""", "text/html")
        if path == "/_test":
            if scope["method"] == "POST":
                d = json.loads(body or b"{}")
                for k, v in d.items():
                    if k == "in_bed":
                        for z, yes in v.items():
                            o.bed.set_presence(z, yes)
                    elif k == "end_sessions":
                        o.end_sessions()
                    elif k in ("offline", "bed_online", "set_zone_moves_night"):
                        setattr(o, k, v)
            o.run()
            now = clock.now_ts()
            return await reply(200, json.dumps({
                "events": sorted([[round((e["at"] - now) / 60, 1), e["zones"]] for e in o.events], key=str)[:400], "week": o.week, "log": [list(map(str, x)) for x in o.log[-40:]],
                "requests": len(o.log), "ran": [list(map(str, x)) for x in o.ran[-20:]]}, default=str))
        if o.offline:
            return await reply(503, "{}")
        host = "auth.orionsleep.com" if path.startswith("/oauth") else "api.orionsleep.com"
        status, data, more = o.answer(scope["method"], host, path, {k: v[0] for k, v in parse_qs(query).items()}, body, httpx.Headers(h))
        await reply(status, json.dumps(data), extra=[(k.lower().encode(), str(v).encode()) for k, v in more.items()])
    return app


if __name__ == "__main__":
    args = sys.argv[1:]
    port = int(next((a for a in args if a.isdigit()), "8895"))
    clock = Clock("America/New_York")
    o = PracticeOrion(clock, SimBed(clock), owners={"zone_a": "user-a", "zone_b": "user-a"} if "--both" in args else None)
    o.keys[KEY] = "user-a"
    soon = next((int(a.split("=")[1]) for a in args if a.startswith("--bed-in=")), None)
    if soon is not None:                                             # a night that starts within minutes, to watch it live
        t = datetime.fromtimestamp(clock.now_ts(), clock.tz)
        o.week["user-a"] = _week(*((t + timedelta(minutes=soon + m)).strftime("%H:%M") for m in (0, 20, 400, 460)))
    o.iss = f"http://127.0.0.1:{port}"
    print(f"pretend Orion on http://127.0.0.1:{port}", flush=True)
    uvicorn.run(app_for(o, clock), host="127.0.0.1", port=port, log_level="warning")
