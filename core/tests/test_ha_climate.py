"""Tests for the Home Assistant climate bed driver (BedJet and generic HA thermostats)."""

import asyncio
import json

import httpx
import pytest

from embertide.drivers.base import CommandError
from embertide.drivers.ha_climate import HaClimateBed, parse_entities

TOKEN = "test-ha-token-not-real"


def _state(state_val="off", **attrs):
    base = {"hvac_modes": ["off", "heat", "cool"], "min_temp": 16, "max_temp": 40, "current_temperature": 22.0, "temperature": 24.0}
    base.update(attrs)
    return {"entity_id": "climate.bed", "state": state_val, "attributes": base}


class FakeHA:
    def __init__(self, unit="°C", token=TOKEN, states=None):
        self.unit = unit
        self.token = token
        self.states = {}
        for eid, st in (states or {}).items():
            self.states[eid] = {**st, "entity_id": eid}
        self.calls: list[tuple[str, str, dict | None]] = []
        self.fail_post_status: int | None = None
        self.ignore_mode = False          # a unit that never reports the new mode (out of Bluetooth range)
        self.transport = httpx.MockTransport(self._handle)

    def _handle(self, request: httpx.Request) -> httpx.Response:
        if request.headers.get("authorization") != f"Bearer {self.token}":
            return httpx.Response(401)
        body = json.loads(request.content) if request.content else None
        path = request.url.path
        self.calls.append((request.method, path, body))
        if request.method == "GET" and path == "/api/config":
            return httpx.Response(200, json={"unit_system": {"temperature": self.unit}})
        if request.method == "GET" and path.startswith("/api/states/"):
            eid = path.rsplit("/", 1)[1]
            if eid in self.states:
                return httpx.Response(200, json=self.states[eid])
            return httpx.Response(404)
        if request.method == "POST" and path.startswith("/api/services/climate/"):
            if self.fail_post_status is not None:
                return httpx.Response(self.fail_post_status)
            service = path.rsplit("/", 1)[1]
            st = self.states[body["entity_id"]]
            if service == "set_hvac_mode":
                if not self.ignore_mode:
                    st["state"] = body["hvac_mode"]
            elif service == "set_temperature":
                st["attributes"]["temperature"] = body["temperature"]
            elif service == "set_fan_mode":
                st["attributes"]["fan_mode"] = body["fan_mode"]
            return httpx.Response(200, json=[])
        return httpx.Response(404)


def test_parse_entities():
    assert parse_entities("climate.bed") == {"left": "climate.bed"}
    assert parse_entities(" right = climate.b , left = climate.a ") == {"left": "climate.a", "right": "climate.b"}
    for bad in ("center=climate.a", "sensor.temp", "left=switch.bed", ""):
        with pytest.raises(ValueError):
            parse_entities(bad)


def test_fahrenheit_conversion():
    ha = FakeHA(unit="°F", states={"climate.bed": _state("heat", current_temperature=80, temperature=75, min_temp=66, max_temp=104)})
    d = HaClimateBed("http://ha.test:8123/", TOKEN, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert d.latest().zones["left"].measured_c == pytest.approx(26.7, abs=0.1)
            assert await d.set_zone("left", on=True, temp_c=35.0) is True
            temp_calls = [b for m, p, b in ha.calls if m == "POST" and p.endswith("/set_temperature")]
            assert temp_calls == [{"entity_id": "climate.bed", "temperature": 95}]
        finally:
            await d.stop()

    asyncio.run(run())


def test_celsius_passthrough():
    ha = FakeHA(unit="°C", states={"climate.bed": _state("heat", current_temperature=24.5, temperature=28.0)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            zf = d.latest().zones["left"]
            assert zf.measured_c == 24.5 and zf.setpoint_c == 28.0
            assert await d.set_zone("left", on=True, temp_c=30.2) is True
            temp_calls = [b for m, p, b in ha.calls if m == "POST" and p.endswith("/set_temperature")]
            assert temp_calls == [{"entity_id": "climate.bed", "temperature": 30.0}]
        finally:
            await d.stop()

    asyncio.run(run())


def test_thermostat_heat_cool():
    ha = FakeHA(states={"climate.pad": _state("off", hvac_modes=["off", "heat_cool", "heat", "cool"], friendly_name="Mattress Pad")})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.pad"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=22.0) is True
            posts = [(p.rsplit("/", 1)[1], b) for m, p, b in ha.calls if m == "POST"]
            assert posts == [
                ("set_hvac_mode", {"entity_id": "climate.pad", "hvac_mode": "heat_cool"}),
                ("set_temperature", {"entity_id": "climate.pad", "temperature": 22.0}),
            ]
        finally:
            await d.stop()

    asyncio.run(run())


def test_bedjet_warm_clamped():
    ha = FakeHA(states={"climate.bedjet_left": _state("off", min_temp=19, max_temp=40, fan_modes=["10%", "50%", "100%"])})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=44.0) is True
            posts = [(p.rsplit("/", 1)[1], b) for m, p, b in ha.calls if m == "POST"]
            assert posts == [
                ("set_hvac_mode", {"entity_id": "climate.bedjet_left", "hvac_mode": "heat"}),
                ("set_temperature", {"entity_id": "climate.bedjet_left", "temperature": 40.0}),
            ]
        finally:
            await d.stop()

    asyncio.run(run())


def test_bedjet_cool_fan_speed_and_no_temp():
    fans = ["5%", "25%", "50%", "75%", "100%"]
    ha = FakeHA(states={"climate.bedjet_left": _state("off", fan_modes=fans)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=24.0) is True
            assert not any(p.endswith("/set_temperature") for _, p, _ in ha.calls)
            fan1 = next(b["fan_mode"] for _, p, b in ha.calls if p.endswith("/set_fan_mode"))

            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=16.0) is True
            assert not any(p.endswith("/set_temperature") for _, p, _ in ha.calls)
            fan2 = next(b["fan_mode"] for _, p, b in ha.calls if p.endswith("/set_fan_mode"))
            assert fans.index(fan2) > fans.index(fan1) and fan2 == "100%"
        finally:
            await d.stop()

    asyncio.run(run())


def test_bedjet_cool_reports_own_setpoint():
    ha = FakeHA(states={"climate.bedjet_left": _state("cool", temperature=30.0, fan_modes=["5%", "50%", "100%"])})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            await d.set_zone("left", on=True, temp_c=19.0)
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == 19.0
        finally:
            await d.stop()

    asyncio.run(run())


def test_off():
    ha = FakeHA(states={"climate.bed": _state("heat", temperature=30.0)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert await d.set_zone("left", on=False) is True
            assert any(p.endswith("/set_hvac_mode") and b["hvac_mode"] == "off" for _, p, b in ha.calls if b)
            assert d.latest().zones["left"].on is False
        finally:
            await d.stop()

    asyncio.run(run())


def test_unexpected_off_is_left_to_the_engine():
    """A BedJet ending heat by itself (its timer) or a remote press: the driver reports it and sends nothing on its own;
    the engine decides whether to turn it back on."""
    ha = FakeHA(states={"climate.bedjet_left": _state("off", min_temp=19, max_temp=40)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            await d.set_zone("left", on=True, temp_c=32.0)
            ha.states["climate.bedjet_left"]["state"] = "off"
            ha.calls.clear()
            await d._poll_once()
            assert not [c for c in ha.calls if c[0] == "POST"]
            assert d.latest().zones["left"].on is False
        finally:
            await d.stop()

    asyncio.run(run())


def test_unconfirmed_change_returns_false():
    ha = FakeHA(states={"climate.bed": _state("off")})
    ha.ignore_mode = True
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bed"}, confirm_s=0, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert await d.set_zone("left", on=True, temp_c=30.0) is False
        finally:
            await d.stop()

    asyncio.run(run())


def test_fan_only_when_there_is_no_cool_mode():
    ha = FakeHA(states={"climate.bedjet": _state("off", hvac_modes=["off", "heat", "fan_only"], fan_modes=["low", "high"])})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert await d.set_zone("left", on=True, temp_c=18.0) is True
            assert ha.states["climate.bedjet"]["state"] == "fan_only"
            assert ha.states["climate.bedjet"]["attributes"]["fan_mode"] == "high"
        finally:
            await d.stop()

    asyncio.run(run())


def test_unavailable_entity():
    ha = FakeHA(states={"climate.bed": _state("unavailable")})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert d.latest().online is False
            assert d.latest().zones["left"].on is None
        finally:
            await d.stop()

    asyncio.run(run())


def test_401_masks_token():
    secret = "secret-ha-token-123"
    ha = FakeHA(token="different-token", states={"climate.bed": _state("off")})
    d = HaClimateBed("http://ha.test:8123", secret, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            st = d.status()
            assert "token" in st["detail"].lower()
            assert secret not in str(st)
        finally:
            await d.stop()

    asyncio.run(run())


def test_set_zone_http_500_raises_command_error():
    ha = FakeHA(states={"climate.bed": _state("off")})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            ha.fail_post_status = 500
            with pytest.raises(CommandError):
                await d.set_zone("left", on=True, temp_c=30.0)
        finally:
            await d.stop()

    asyncio.run(run())


def _clock(monkeypatch, start=1_000_000.0):
    import embertide.drivers.ha_climate as hc
    now = [start]
    monkeypatch.setattr(hc, "_now", lambda: now[0])
    return now


def test_change_outside_is_reported_after_grace(monkeypatch):
    """Eight Sleep's own schedule or app moves the side: once the grace period has passed, the frame shows the bed's
    real target so the engine sends ours again; inside the grace period a lagging cloud value is ignored."""
    now = _clock(monkeypatch)
    ha = FakeHA(unit="°F", states={"climate.pod_left": _state("off", hvac_modes=["heat_cool", "off"], min_temp=55, max_temp=110,
                                                              target_temp_step=1, current_temperature=80)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.pod_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert await d.set_zone("left", on=True, temp_c=20.0) is True          # 68 °F
            ha.states["climate.pod_left"]["attributes"]["temperature"] = 75
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == 20.0                    # still inside the grace period
            now[0] += 120
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == pytest.approx((75 - 32) * 5 / 9)
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=20.0) is True          # the engine sends it again
            assert ("POST", "/api/services/climate/set_temperature", {"entity_id": "climate.pod_left", "temperature": 68}) in ha.calls
            now[0] += 120
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == 20.0
        finally:
            await d.stop()

    asyncio.run(run())


def test_clamped_target_is_not_a_change(monkeypatch):
    """A target past the entity's limits is sent clamped; HA showing the clamped value must not loop as a change."""
    now = _clock(monkeypatch)
    ha = FakeHA(states={"climate.bed": _state("off", hvac_modes=["heat_cool", "off"], min_temp=16, max_temp=30)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            await d.set_zone("left", on=True, temp_c=35.0)
            now[0] += 300
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == 35.0
        finally:
            await d.stop()

    asyncio.run(run())


def test_whole_degree_step_in_celsius(monkeypatch):
    """Eight Sleep takes whole degrees in °C too: send what it can show, so it never looks changed."""
    now = _clock(monkeypatch)
    ha = FakeHA(states={"climate.pod_left": _state("off", hvac_modes=["heat_cool", "off"], min_temp=13, max_temp=43, target_temp_step=1)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.pod_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            await d.set_zone("left", on=True, temp_c=22.6)
            temps = [b["temperature"] for m, p, b in ha.calls if m == "POST" and p.endswith("/set_temperature")]
            assert temps == [23.0]
            now[0] += 300
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == 22.6
        finally:
            await d.stop()

    asyncio.run(run())


def test_bedjet_cool_is_never_a_change(monkeypatch):
    now = _clock(monkeypatch)
    ha = FakeHA(states={"climate.bedjet_left": _state("off", temperature=30.0, fan_modes=["5%", "50%", "100%"])})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            await d.set_zone("left", on=True, temp_c=34.0)                         # heat: a temperature is sent
            await d.set_zone("left", on=True, temp_c=19.0)                         # cool: fan speed, HA's temperature isn't ours
            now[0] += 300
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == 19.0
        finally:
            await d.stop()

    asyncio.run(run())


def test_rounding_and_off_step_limits_never_loop(monkeypatch):
    """A °F-native bed in a °C Home Assistant: an off-step limit (72 °F = 22.2 °C) snapped by the bed to 23 °C, or the
    bed's own rounding, is a small difference and must not count as a change from outside."""
    now = _clock(monkeypatch)
    ha = FakeHA(states={"climate.bed": _state("off", hvac_modes=["heat_cool", "off"], min_temp=22.2, max_temp=37.8, target_temp_step=1)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            await d.set_zone("left", on=True, temp_c=18.0)
            assert [b["temperature"] for m, p, b in ha.calls if p.endswith("/set_temperature")] == [22.2]
            ha.states["climate.bed"]["attributes"]["temperature"] = 23.0
            now[0] += 300
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == 18.0
        finally:
            await d.stop()

    asyncio.run(run())


def test_finer_step_than_default_is_ignored():
    """HA doesn't convert target_temp_step between units: a 0.1 step on a °F system still sends whole °F."""
    ha = FakeHA(unit="°F", states={"climate.bed": _state("off", hvac_modes=["heat_cool", "off"], min_temp=55, max_temp=110, target_temp_step=0.1)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bed"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            await d.set_zone("left", on=True, temp_c=20.3)
            assert [b["temperature"] for m, p, b in ha.calls if p.endswith("/set_temperature")] == [69]
        finally:
            await d.stop()

    asyncio.run(run())


def test_a_thermostat_already_in_the_mode_only_gets_the_temperature():
    """Each set_hvac_mode is a cloud write with Eight Sleep: it turns the side on again and puts the old target back."""
    ha = FakeHA(states={"climate.pad": _state("off", hvac_modes=["off", "heat_cool"], friendly_name="Mattress Pad")})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.pad"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            ha.calls.clear()
            posts = lambda: [p.rsplit("/", 1)[1] for m, p, _ in ha.calls if m == "POST"]    # noqa: E731
            assert await d.set_zone("left", on=True, temp_c=22.0) is True
            assert posts() == ["set_hvac_mode", "set_temperature"]          # off: turned on first
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=24.0) is True
            assert posts() == ["set_temperature"]
            ha.states["climate.pad"]["state"] = "off"                       # turned off elsewhere
            await d._poll_once()
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=24.0) is True
            assert posts() == ["set_hvac_mode", "set_temperature"]
        finally:
            await d.stop()

    asyncio.run(run())


# ---------- a BedJet as the two integrations show it ----------
def _jet_ha(shape, unit="°C", name="Bed air"):
    from otherbeds import HaBedJet

    class JetHA(FakeHA):
        def __init__(self):
            super().__init__(unit=unit)
            self.jet = HaBedJet(shape, unit, name)

        def _handle(self, request):
            path = request.url.path
            body = json.loads(request.content) if request.content else None
            self.calls.append((request.method, path, body))
            if path == "/api/config":
                return httpx.Response(200, json={"unit_system": {"temperature": self.unit}})
            if path.startswith("/api/states/"):
                return httpx.Response(200, json=self.jet.state(path.rsplit("/", 1)[1]))
            return httpx.Response(self.jet.call(path.rsplit("/", 1)[1], body), json=[])
    return JetHA()


@pytest.mark.parametrize("unit", ["°C", "°F"])
@pytest.mark.parametrize("shape", ["ha-bedjet", "esphome"])
def test_bedjet_cool_then_warm(shape, unit):
    ha = _jet_ha(shape, unit)
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert await d.set_zone("left", on=True, temp_c=20.0) is True
            await d._poll_once()
            assert d.temp_range_c() == (16.0, 40.0)                # not the limits of the mode it happens to be in
            assert await d.set_zone("left", on=True, temp_c=40.0) is True
            assert ha.jet.mode == "heat" and ha.jet.target == pytest.approx(40.0, abs=0.3) and not ha.jet.refused
            assert await d.set_zone("left", on=True, temp_c=43.0) is True      # more than a BedJet does
            assert ha.jet.target == pytest.approx(40.0, abs=0.3) and not ha.jet.refused
        finally:
            await d.stop()

    asyncio.run(run())


@pytest.mark.parametrize("shape", ["ha-bedjet", "esphome"])
def test_a_renamed_bedjet_is_still_a_bedjet(shape):
    ha = _jet_ha(shape, name="Bedroom air")
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedroom_air"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert d._kind_for("left") == "bedjet"
        finally:
            await d.stop()

    asyncio.run(run())


@pytest.mark.parametrize("attrs", [
    {"hvac_modes": ["off", "heat", "cool", "fan_only", "dry"], "fan_modes": ["auto", "low", "medium", "high"]},
    {"hvac_modes": ["off", "fan_only"], "fan_modes": [f"{i}%" for i in range(5, 101, 5)]},     # a fan alone
    {"hvac_modes": ["off", "heat", "cool"], "fan_modes": ["33%", "66%", "100%"]},
])
def test_an_ordinary_thermostat_is_not_a_bedjet(attrs):
    ha = FakeHA(states={"climate.hall": _state("off", **attrs)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.hall"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert d._kind_for("left") == "thermostat"
        finally:
            await d.stop()

    asyncio.run(run())


# ---------- a fan speed of its own (a BedJet's, for each phase of a rhythm) ----------
FANS = [f"{i}%" for i in range(5, 101, 5)]


def _posts(ha):
    return [(p.rsplit("/", 1)[1], b) for m, p, b in ha.calls if m == "POST"]


def _fan_posts(ha):
    return [b["fan_mode"] for s, b in _posts(ha) if s == "set_fan_mode"]


def test_bedjet_heat_with_a_fan_speed():
    ha = FakeHA(states={"climate.bedjet_left": _state("off", min_temp=19, max_temp=40, fan_modes=FANS)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=30.0, fan_pct=50) is True
            assert _posts(ha) == [
                ("set_hvac_mode", {"entity_id": "climate.bedjet_left", "hvac_mode": "heat"}),
                ("set_temperature", {"entity_id": "climate.bedjet_left", "temperature": 30.0}),
                ("set_fan_mode", {"entity_id": "climate.bedjet_left", "fan_mode": "50%"}),
            ]
            assert d.latest().zones["left"].setpoint_c == 30.0
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=31.0) is True          # none given: the fan is left as it is
            assert [s for s, _ in _posts(ha)] == ["set_hvac_mode", "set_temperature"]
            assert ha.states["climate.bedjet_left"]["attributes"]["fan_mode"] == "50%"
        finally:
            await d.stop()

    asyncio.run(run())


def test_bedjet_cool_with_a_fan_speed_instead_of_the_temperatures():
    ha = FakeHA(states={"climate.bedjet_left": _state("off", fan_modes=FANS)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=20.0) is True          # none given: from the temperature, as before
            assert _posts(ha) == [("set_hvac_mode", {"entity_id": "climate.bedjet_left", "hvac_mode": "cool"}),
                                  ("set_fan_mode", {"entity_id": "climate.bedjet_left", "fan_mode": "75%"})]
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=20.0, fan_pct=30) is True
            assert _posts(ha) == [("set_hvac_mode", {"entity_id": "climate.bedjet_left", "hvac_mode": "cool"}),
                                  ("set_fan_mode", {"entity_id": "climate.bedjet_left", "fan_mode": "30%"})]
            await d._poll_once()
            assert d.latest().zones["left"].setpoint_c == 20.0                     # what was asked for: nothing to send again
        finally:
            await d.stop()

    asyncio.run(run())


def test_the_nearest_fan_mode():
    from embertide.drivers.ha_climate import fan_mode_near
    assert fan_mode_near(35, ["10%", "50%", "100%"]) == "50%"
    assert fan_mode_near(30, ["10%", "50%", "100%"]) == "50%"                      # between two: the higher
    assert fan_mode_near(29, ["10%", "50%", "100%"]) == "10%"
    assert fan_mode_near(5, FANS) == "5%" and fan_mode_near(100, FANS) == "100%" and fan_mode_near(42, FANS) == "40%"
    assert fan_mode_near(60, ["25", "50", "75"]) == "50" and fan_mode_near(60, [25, 50, 75]) == "50"   # plain numbers
    assert fan_mode_near(90, ["100%", "50%", "10%"]) == "100%"                     # in any order
    # names: by their place in the list
    assert [fan_mode_near(p, ["low", "medium", "high"]) for p in (10, 40, 50, 80, 100)] == ["low", "medium", "medium", "high", "high"]
    assert fan_mode_near(20, ["low", "high"]) == "low" and fan_mode_near(70, ["low", "high"]) == "high"
    assert fan_mode_near(50, []) is None


def test_bedjet_fan_speed_when_the_exact_one_is_missing():
    ha = FakeHA(states={"climate.bedjet_left": _state("off", min_temp=19, max_temp=40, fan_modes=["10%", "50%", "100%"])})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert await d.set_zone("left", on=True, temp_c=30.0, fan_pct=40) is True
            assert await d.set_zone("left", on=True, temp_c=20.0, fan_pct=90) is True
            assert _fan_posts(ha) == ["50%", "100%"]
        finally:
            await d.stop()

    asyncio.run(run())


def test_bedjet_fan_speed_with_named_modes():
    ha = FakeHA(states={"climate.bedjet": _state("off", hvac_modes=["off", "heat", "fan_only"], fan_modes=["low", "medium", "high"])})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            assert await d.set_zone("left", on=True, temp_c=18.0, fan_pct=10) is True      # by itself it would be "high"
            assert ha.states["climate.bedjet"]["state"] == "fan_only"
            assert await d.set_zone("left", on=True, temp_c=30.0, fan_pct=50) is True
            assert _fan_posts(ha) == ["low", "medium"]
        finally:
            await d.stop()

    asyncio.run(run())


def test_fan_speed_is_ignored_for_off_and_on_without_a_temperature():
    ha = FakeHA(states={"climate.bedjet_left": _state("heat", temperature=30.0, fan_modes=FANS)})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)

    async def run():
        try:
            await d._poll_once()
            ha.calls.clear()
            assert await d.set_zone("left", on=True, fan_pct=50) is True
            assert await d.set_zone("left", on=False, fan_pct=50) is True
            assert [s for s, _ in _posts(ha)] == ["set_hvac_mode", "set_hvac_mode"]
        finally:
            await d.stop()

    asyncio.run(run())


def test_a_thermostat_ignores_the_fan_speed_and_never_lists_it():
    from embertide.drivers.base import Cap
    ha = FakeHA(states={"climate.pad": _state("off", hvac_modes=["off", "heat_cool", "heat", "cool"], friendly_name="Mattress Pad",
                                              fan_modes=["low", "high"])})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.pad"}, transport=ha.transport)
    # said to be a thermostat: not even one that looks like a BedJet in every way
    ha2 = FakeHA(states={"climate.bedjet_left": _state("off", fan_modes=FANS)})
    d2 = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, kind="thermostat", transport=ha2.transport)

    async def run():
        try:
            await d._poll_once()
            ha.calls.clear()
            assert await d.set_zone("left", on=True, temp_c=22.0, fan_pct=50) is True
            assert _posts(ha) == [
                ("set_hvac_mode", {"entity_id": "climate.pad", "hvac_mode": "heat_cool"}),
                ("set_temperature", {"entity_id": "climate.pad", "temperature": 22.0}),
            ]
            assert Cap.FAN_SPEED not in d.capabilities
            await d2._poll_once()
            assert await d2.set_zone("left", on=True, temp_c=20.0, fan_pct=50) is True
            assert not _fan_posts(ha2) and Cap.FAN_SPEED not in d2.capabilities
        finally:
            await d.stop()
            await d2.stop()

    asyncio.run(run())


def test_a_bedjet_lists_the_fan_speed_once_its_fan_modes_are_read():
    from embertide.drivers.base import Cap
    ha = FakeHA(states={"climate.bedjet_left": _state("unavailable", hvac_modes=None), "climate.air": _state("off", fan_modes=["low", "high"]),
                        "climate.bare": _state("off")})
    d = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bedjet_left"}, transport=ha.transport)
    said = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.air"}, kind="bedjet", transport=ha.transport)
    bare = HaClimateBed("http://ha.test:8123", TOKEN, {"left": "climate.bare"}, kind="bedjet", transport=ha.transport)

    async def run():
        try:
            assert Cap.FAN_SPEED not in d.capabilities
            await d._poll_once()
            assert Cap.FAN_SPEED not in d.capabilities                             # unavailable: nothing is known about it yet
            ha.states["climate.bedjet_left"] = _state("off", fan_modes=FANS)
            await d._poll_once()
            assert Cap.FAN_SPEED in d.capabilities and Cap.FAN_SPEED in d.untried
            ha.states["climate.bedjet_left"] = _state("unavailable", hvac_modes=None)
            await d._poll_once()
            assert Cap.FAN_SPEED in d.capabilities                                 # out of reach for a moment: still a BedJet
            await said._poll_once()
            assert Cap.FAN_SPEED in said.capabilities                              # ET_BED_KIND=bedjet: as soon as it has fan modes
            await bare._poll_once()
            assert Cap.FAN_SPEED not in bare.capabilities                          # ... and never without any
            # each bed its own: the other beds and the class are as they were
            assert Cap.FAN_SPEED not in HaClimateBed.capabilities and Cap.FAN_SPEED not in HaClimateBed.untried
        finally:
            await d.stop()
            await said.stop()
            await bare.stop()

    asyncio.run(run())
