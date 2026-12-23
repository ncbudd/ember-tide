"""Looking for a Pod, Home Assistant or an Ember & Tide server on the Wi-Fi this phone is on, so nobody has to know an address. Only when the person
taps "Look for it": every address of the home network is asked once whether something answers there."""

from __future__ import annotations

import asyncio
import ipaddress
import socket

import httpx

AT_ONCE, WAIT_S = 64, 0.7
WHAT = {"free-sleep": (3000, "/api/deviceStatus", lambda d: "waterLevel" in d or "left" in d and "right" in d),
        "server": (8790, "/healthz", lambda d: d.get("ok") is True and "version" in d),
        "ha-climate": (8123, "/auth/providers", lambda d: isinstance(d, (list, dict)))}


def home_network() -> list[str]:
    """The addresses around this phone's own one. Empty on mobile data or when there is no network."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("192.0.2.1", 9))                       # sends nothing: only asks which way it would go
            own = ipaddress.ip_address(s.getsockname()[0])
        except OSError:
            return []
    if not own.is_private or own.is_loopback or own in ipaddress.ip_network("100.64.0.0/10"):
        return []
    return [str(h) for h in ipaddress.ip_network(f"{own}/24", strict=False).hosts() if h != own]


async def _open(host: str, port: int) -> bool:
    try:
        _, w = await asyncio.wait_for(asyncio.open_connection(host, port), WAIT_S)
        w.close()
        return True
    except (OSError, asyncio.TimeoutError):
        return False


async def find(bed: str, out: httpx.AsyncBaseTransport, hosts: list[str] | None = None, reach=_open) -> list[str]:
    """Addresses (http://host:port) where this kind of bed really answers."""
    port, path, right = WHAT[bed]
    hosts = home_network() if hosts is None else hosts
    gate = asyncio.Semaphore(AT_ONCE)

    async def one(host: str) -> str | None:
        async with gate:
            if not await reach(host, port):
                return None
        try:
            async with httpx.AsyncClient(timeout=4.0, transport=out) as http:
                r = await http.get(f"http://{host}:{port}{path}")
                return f"http://{host}:{port}" if r.status_code == 200 and right(r.json()) else None
        except (httpx.HTTPError, ValueError, TypeError):
            return None
    return [a for a in await asyncio.gather(*[one(h) for h in hosts]) if a]
