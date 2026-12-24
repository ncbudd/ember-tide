"""A pretend list of releases for the test build of the phone app, so its updates can be tried without publishing anything.

Only for this computer: python tests/releases_over_http.py 0.1.2 path/to/app.apk [port]   and then adb reverse tcp:8893 tcp:8893
POST /_test changes what happens: {"slow": 5} takes about that many seconds, {"status": 404} fails, {"damage": true} sends one
wrong byte, {"cut": true} stops half-way, {"apk": "other.apk"} serves another file, {"hide": true} has no newer version."""

import asyncio
import hashlib
import sys
from pathlib import Path

import uvicorn
from fastapi import FastAPI, Request
from fastapi.responses import RedirectResponse, Response, StreamingResponse

NAME = "ember-tide-solo-android.apk"


def make(version: str, apk: str) -> FastAPI:
    app, how = FastAPI(), {"apk": apk}
    log = app.state.asked = []

    @app.get("/releases")
    async def releases():
        log.append("list")
        data = Path(how["apk"]).read_bytes()
        file = {"name": NAME, "size": len(data), "digest": "sha256:" + hashlib.sha256(data).hexdigest()}
        return [{"tag_name": "v9.9.9", "draft": False, "prerelease": False, "assets": []},
                *([] if how.get("hide") else [{"tag_name": f"solo-v{version}", "draft": False, "prerelease": True, "assets": [file]}])]

    @app.get("/download/{tag}/{name}")
    async def download(tag: str, name: str):
        log.append(f"{tag}/{name}")                    # GitHub sends every download on to its storage
        return RedirectResponse("/storage", 302) if tag == f"solo-v{version}" and name == NAME else Response(status_code=404)

    @app.get("/storage")
    async def storage():
        if how.get("status"):
            return Response(status_code=how["status"])
        data = bytearray(Path(how["apk"]).read_bytes())
        if how.get("damage"):
            data[len(data) // 2] ^= 1
        size, step = len(data), len(data) // 50 + 1

        async def parts():
            for i in range(0, size // 2 if how.get("cut") else size, step):
                yield bytes(data[i:i + step])
                await asyncio.sleep(how.get("slow", 0) / 50)
        return StreamingResponse(parts(), media_type="application/octet-stream", headers={} if how.get("cut") else {"content-length": str(size)})

    @app.get("/_test")
    async def seen():
        return {"asked": log, "how": how}

    @app.post("/_test")
    async def change(r: Request):
        keep = how["apk"]
        how.clear()
        how.update({"apk": keep, **await r.json()})
        return how
    return app


if __name__ == "__main__":
    port = int(sys.argv[3]) if len(sys.argv) > 3 else 8893
    print(f"pretend releases on http://127.0.0.1:{port}", flush=True)
    uvicorn.run(make(sys.argv[1], sys.argv[2]), host="127.0.0.1", port=port, log_level="warning")
