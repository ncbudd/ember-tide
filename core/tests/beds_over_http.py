"""The other pretend beds (tests/otherbeds.py) as real web servers, for trying the phone app on an emulator or in a browser.
Only for this computer: python tests/beds_over_http.py   Sleepme on 8896, a Pod with free-sleep on 8897, Home Assistant with
a sign-in page on 8898. POST /_test on any of them with {"online": false} unplugs it; GET /_test says what the bed is doing.

With --phone it also runs the phone's core itself on 8791 (http://127.0.0.1:8791/open?k=look), with a pretend BedJet and
OOLER near its Bluetooth: the whole app in this computer's browser."""

import asyncio
import json
import os
import sys
from html import escape
from pathlib import Path

import httpx
import uvicorn
from otherbeds import PretendHome, PretendPod, PretendRadio, PretendSleepme

from embertide.clock import Clock
from embertide.drivers.sim import SimBed


def app_for(m, sim):
    async def app(scope, receive, send):
        if scope["type"] != "http":
            return
        body = b""
        while True:
            x = await receive()
            body += x.get("body", b"")
            if not x.get("more_body"):
                break
        path, query = scope["path"], scope["query_string"].decode()

        async def reply(status, data, kind="application/json"):
            await send({"type": "http.response.start", "status": status, "headers": [(b"content-type", kind.encode())]})
            await send({"type": "http.response.body", "body": data.encode()})
        m.run()
        if path == "/_test":
            if body:
                for k, v in json.loads(body).items():
                    if k == "in_bed":
                        sim.presence = {"left": v}
                    else:
                        setattr(m, k, v)
            return await reply(200, json.dumps({"sides": {s: [bool(z.on), round(z.setpoint, 1)] for s, z in sim.z.items()}, "week": getattr(m, "week", None),
                                                "log": [list(map(str, x)) for x in m.log[-30:]]}))
        if path == "/auth/authorize":
            back = m.allow(f"http://pretend{path}?{query}")
            return await reply(200, f"""<!doctype html><meta name=viewport content="width=device-width"><title>Pretend Home Assistant</title>
<body style="font:20px system-ui;padding:32px"><h1>Pretend Home Assistant</h1><p>Test page. It asks for nothing.</p>
<p><a id=allow href="{escape(back)}" style="display:block;padding:18px;background:#246;color:#fff;text-align:center">Log in</a></p>""", "text/html")
        try:
            r = await m.handle_async_request(httpx.Request(scope["method"], f"http://pretend{path}?{query}", headers=[(k, v) for k, v in scope["headers"]], content=body))
            await reply(r.status_code, r.text)
        except httpx.ConnectError:
            await reply(502, "{}")
    return app


def bluetooth_for(boxes):
    """What the pretend BedJet and OOLER say, for a second emulator that plays one over real Bluetooth (web/android-solo
    PretendBt.kt): /<kind>/read|write|heard?char=<uuid>, and /<kind>/_test."""
    async def app(scope, receive, send):
        if scope["type"] != "http":
            return
        body = b""
        while True:
            x = await receive()
            body += x.get("body", b"")
            if not x.get("more_body"):
                break
        _, kind, what = scope["path"].split("/", 2)
        r, char = boxes[kind], scope["query_string"].decode().removeprefix("char=")
        at = next(iter(r.units))
        status, out = 200, b"{}"
        r.run()
        try:
            if what == "read":
                out = await r.read(at, char)
            elif what == "heard":
                out = (await r.heard(at, char))[0]
            elif what == "write":
                await r.write(at, char, body)
            else:
                out = json.dumps({"sides": {s: [bool(z.on), round(z.setpoint, 1)] for s, z in r.sim.z.items()}, "log": [[x[2][:8], x[3].hex()[:60]] for x in r.log[-30:]]}).encode()
        except Exception as e:  # noqa: BLE001
            status, out = 500, repr(e).encode()
        await send({"type": "http.response.start", "status": status, "headers": []})
        await send({"type": "http.response.body", "body": out})
    return app


async def main() -> None:
    clock = Clock("America/New_York")
    made = {}
    servers = []
    for port, make in ((8896, lambda c, s: PretendSleepme(c, s, tracker="left")), (8897, PretendPod), (8898, PretendHome)):
        sim = SimBed(clock)
        sim.presence = {}
        made[port] = make(clock, sim)
        servers.append(uvicorn.Server(uvicorn.Config(app_for(made[port], sim), host="127.0.0.1", port=port, log_level="warning")).serve())
    boxes = {k: PretendRadio(clock, SimBed(clock), k) for k in ("bedjet", "ooler")}
    servers.append(uvicorn.Server(uvicorn.Config(bluetooth_for(boxes), host="127.0.0.1", port=8899, log_level="warning")).serve())
    if "--phone" in sys.argv:
        from embertide.app import create_app
        from embertide.solo import find
        web = Path(__file__).parents[2] / "web" / "dist"
        os.environ.update(ET_SOLO_SECRET="look", ET_BED="phone", ET_PORT="8791", ET_TZ="America/New_York", ET_PUSH_RELAY="off", ET_WEB_DIR=str(web),
                          ET_SLEEPME_API="http://127.0.0.1:8896/v1")
        for bed, port in (("free-sleep", 8897), ("ha-climate", 8898)):
            find.WHAT[bed] = (port, *find.WHAT[bed][1:])
        core = create_app()
        servers.append(uvicorn.Server(uvicorn.Config(core, host="127.0.0.1", port=8791, log_level="warning")).serve())

        async def radio():
            while getattr(getattr(core.state, "et_state", None), "solo", None) is None:
                await asyncio.sleep(0.2)
            p = core.state.et_state.solo
            p.hosts, near = ["127.0.0.1"], {k: PretendRadio(clock, SimBed(clock), k) for k in ("bedjet", "ooler")}

            near["ooler"].units = {"BB:00:00:00:00:00": next(iter(near["ooler"].units.values()))}

            class Both:
                async def scan(self, prefixes, services, seconds):
                    await asyncio.sleep(1.5)
                    return [x for r in near.values() for x in await r.scan(prefixes, services, seconds)]

                async def read(self, address, char):
                    return await near["bedjet" if address[0] == "A" else "ooler"].read(address, char)

                async def write(self, address, char, data):
                    await near["bedjet" if address[0] == "A" else "ooler"].write(address, char, data)

                async def heard(self, address, char):
                    return await near["bedjet"].heard(address, char)

                async def release(self, address): ...
            p.ble = Both()
            while True:
                for r in near.values():
                    r.run()
                await asyncio.sleep(5)
        servers.append(radio())
    print("pretend beds: Sleepme 8896 (token practice-sleepme-token), Pod 8897, Home Assistant 8898", flush=True)
    await asyncio.gather(*servers)


if __name__ == "__main__":
    asyncio.run(main())
