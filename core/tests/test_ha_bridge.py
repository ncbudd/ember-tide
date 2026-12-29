"""Home Assistant bridge: the entities it announces, the states it publishes, and the commands it accepts."""

import socket

import pytest

from embertide.ha_bridge import HaBridge, broker_error
from embertide.units import f_to_c
from test_scenarios import Night


async def test_discovery_covers_what_the_dials_need(tmp_path):
    n = Night(tmp_path, "2026-11-05T23:30")
    b = HaBridge(n.c, "mqtt://x")
    ids = {c["default_entity_id"] for t, c in b.discovery()}
    for who in ("left", "right"):
        for e in (f"climate.embertide_{who}", f"button.embertide_{who}_hot_flash", f"button.embertide_{who}_cold_flash",
                  f"sensor.embertide_{who}_phase", f"binary_sensor.embertide_{who}_in_bed",
                  f"number.embertide_{who}_wind_down_temp", f"number.embertide_{who}_deep_temp"):
            assert e in ids, e
    clim = next(c for t, c in b.discovery() if t.endswith("climate/embertide_left/config"))
    assert clim["modes"] == ["off", "heat_cool"] and clim["temperature_unit"] == "F"
    assert all(c["unique_id"] for _, c in b.discovery())


async def test_object_ids_survive_a_rename(tmp_path):
    n = Night(tmp_path, "2026-11-05T23:30")
    b = HaBridge(n.c, "mqtt://x")
    assert b.oid(n.p1) == "embertide_left"
    n.p1.name = "Jordan"
    assert b.oid(n.p1) == "embertide_left"            # the dial's entity IDs don't change under it


async def test_states_follow_the_night(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    b = HaBridge(n.c, "mqtt://x")
    st = b.states(n.c.snapshot())
    assert st["embertide/p1/mode"] == "heat_cool"
    assert st["embertide/p1/phase"] == "Deep" and st["embertide/p1/target"] == "63"
    assert st["embertide/p1/in_bed"] == "ON"
    assert st["embertide/p1/action"] in ("cooling", "idle", "heating")
    assert st["embertide/p1/phase_temp/deep"] == "63"


async def test_the_dial_hears_how_much_time_extending_adds(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    n.p1.settings.hot_flash.extend_min, n.p1.settings.cold_flash.extend_min = 10, 3
    b = HaBridge(n.c, "mqtt://x")
    assert "sensor.embertide_left_flash_extend" in {c["default_entity_id"] for _, c in b.discovery()}
    assert b.states(n.c.snapshot())["embertide/p1/flash_extend"] == "10"
    await b.handle("embertide/p1/set/flash", "cold")
    end = n.e(n.p1).s.flash.end
    assert b.states(n.c.snapshot())["embertide/p1/flash_extend"] == "3"               # the running flash's own setting
    await b.handle("embertide/p1/set/flash", "extend")
    assert n.e(n.p1).s.flash.end - end == 3 * 60                                       # and that is what the button adds


async def test_commands_from_home_assistant(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    b = HaBridge(n.c, "mqtt://x")
    e = n.e(n.p1)
    assert await b.handle("embertide/p1/set/target", "66") == "target 66"          # the dial turning
    assert e.s.target_c == pytest.approx(f_to_c(66), abs=0.05)
    assert await b.handle("embertide/p1/set/flash", "hot")                          # the dial's hot flash
    assert e.s.flash and e.s.flash.kind == "hot"
    await b.handle("embertide/p1/set/flash", "stop")
    assert await b.handle("embertide/p1/set/mode", "off") == "side off tonight"     # the dial's power button
    assert e.s.skip
    assert await b.handle("embertide/p1/set/mode", "heat_cool")
    assert not e.s.skip
    assert await b.handle("embertide/p1/set/phase_temp/deep", "61") == "Deep = 61"  # the offsets page
    assert next(p for p in n.p1.rhythms[0].phases if p.id == "deep").temp_c == pytest.approx(f_to_c(61), abs=0.01)
    # junk is ignored, never half-applied
    assert await b.handle("embertide/p1/set/target", "warm") is None
    assert await b.handle("embertide/p1/set/target", "500") is None
    assert await b.handle("embertide/nobody/set/target", "66") is None
    assert await b.handle("embertide/p1/set/phase_temp/nope", "61") is None
    assert await b.handle("other/p1/set/target", "66") is None


async def test_turning_on_in_the_daytime_means_on_by_hand(tmp_path):
    n = Night(tmp_path, "2026-11-05T14:00")
    await n.step(1)
    b = HaBridge(n.c, "mqtt://x")
    assert await b.handle("embertide/p1/set/mode", "heat_cool") == "side on by hand"
    await n.step(2)
    assert n.side("left").on


async def test_turning_on_in_the_morning_after_night_done_means_on_by_hand(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    n.present("left", False)
    await n.until("2026-11-06T09:48")
    e = n.e(n.p1)
    assert e.s.state == "done" and not n.side("left").on
    n.present("left", True)
    b = HaBridge(n.c, "mqtt://x")
    assert await b.handle("embertide/p1/set/mode", "heat") == "side on by hand"
    await n.step(2)
    assert n.side("left").on and e.s.override is not None and e.s.override.manual
    assert not n.events("adjust_ended")


async def test_off_after_a_morning_turn_on_switches_the_side_off_and_keeps_the_coming_night(tmp_path):
    """Reported: the night ended, an automation turned the side back on, and four "off" commands were logged but the
    bed stayed on until noon. Off must reach the bed at once, and it is about what is on now, not about tonight."""
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T06:00")
    n.present("left", False)
    await n.until("2026-11-06T09:48")
    e = n.e(n.p1)
    assert e.s.state == "done" and not n.side("left").on
    n.present("left", True)
    b = HaBridge(n.c, "mqtt://x")
    assert await b.handle("embertide/p1/set/mode", "heat_cool") == "side on by hand"
    assert await b.handle("embertide/p1/set/target", "104")
    await n.step(2)
    assert n.side("left").on and b.states(n.c.snapshot())["embertide/p1/mode"] == "heat_cool"
    assert await b.handle("embertide/p1/set/mode", "off") == "side off"
    await n.step(2)
    assert not n.side("left").on and b.states(n.c.snapshot())["embertide/p1/mode"] == "off"
    assert e.s.override is None and not e.s.skip and not e.s.skip_next
    assert [x.get("source") for x in n.events("adjust_cleared")] == ["ha"]
    n.present("left", False)
    await n.until("2026-11-06T22:25")                  # the coming night runs as planned
    n.present("left", True)
    await n.step(15)
    assert n.side("left").on and e.s.state == "rhythm" and not n.events("tonight_skip")


async def test_off_after_a_daytime_turn_on_keeps_the_coming_night(tmp_path):
    n = Night(tmp_path, "2026-11-05T14:00")
    await n.step(1)
    b = HaBridge(n.c, "mqtt://x")
    e = n.e(n.p1)
    assert await b.handle("embertide/p1/set/mode", "heat_cool") == "side on by hand"
    await n.step(2)
    assert n.side("left").on
    assert await b.handle("embertide/p1/set/mode", "off") == "side off"
    await n.step(2)
    assert not n.side("left").on and not e.s.skip
    assert await b.handle("embertide/p1/set/mode", "off") == "side off tonight"    # nothing on by hand now: this one is about tonight
    assert e.s.skip and [x.get("source") for x in n.events("tonight_skip")] == ["ha"]


async def test_live_broker_round_trip(tmp_path):
    """Against a real MQTT broker: discovery is retained, states arrive, a command comes back in."""
    amqtt = pytest.importorskip("amqtt.broker")
    import asyncio
    import json
    import socket

    import aiomqtt
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    broker = amqtt.Broker({"listeners": {"default": {"type": "tcp", "bind": f"127.0.0.1:{port}"}},
                           "plugins": {"amqtt.plugins.authentication.AnonymousAuthPlugin": {"allow_anonymous": True}}})
    await broker.start()
    try:
        n = Night(tmp_path, "2026-11-05T22:20")
        n.present("left", True)
        await n.until("2026-11-06T00:30")
        b = HaBridge(n.c, f"mqtt://127.0.0.1:{port}")
        await b.start()
        for _ in range(50):
            if b.state == "connected":
                break
            await asyncio.sleep(0.1)
        assert b.state == "connected"
        await b.publish_state(n.c.snapshot())
        async with aiomqtt.Client("127.0.0.1", port) as ha:                          # plays Home Assistant
            await ha.subscribe("homeassistant/climate/+/config")
            await ha.subscribe("embertide/p1/phase")
            got = {}
            async with asyncio.timeout(5):
                async for m in ha.messages:
                    got[str(m.topic)] = bytes(m.payload).decode()
                    if "homeassistant/climate/embertide_left/config" in got and "embertide/p1/phase" in got:
                        break
            assert json.loads(got["homeassistant/climate/embertide_left/config"])["default_entity_id"] == "climate.embertide_left"
            assert got["embertide/p1/phase"] == "Deep"
            await ha.publish("embertide/p1/set/target", b"67")
            for _ in range(50):
                if b.handled:
                    break
                await asyncio.sleep(0.1)
        assert b.handled == 1 and n.e(n.p1).s.target_c == pytest.approx(f_to_c(67), abs=0.05)
        await b.stop()
    finally:
        await broker.shutdown()


def test_saved_mqtt_password_is_kept_not_echoed(tmp_path):
    from fastapi.testclient import TestClient
    from embertide.app import create_app
    from embertide.config import Config
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth, cfg.ha_mqtt_url = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, False, None
    H = {"X-Embertide": "1"}
    with TestClient(create_app(cfg)) as c:
        r = c.put("/api/integrations/ha", json={"host": "127.0.0.1", "port": 9, "username": "embertide", "password": "p@ss w0rd!"}, headers=H).json()
        assert r["password_saved"] and "p@ss" not in str(r)
        c.put("/api/integrations/ha", json={"host": "127.0.0.1", "port": 9, "username": "embertide", "password": "", "keep_password": True}, headers=H)
        assert c.app.state.ha.url == "mqtt://embertide:p%40ss%20w0rd%21@127.0.0.1:9"     # kept, special characters intact  (publish-check: ok, fake)
        for junk in ("   ", "/", "a#b", "home assistant"):         # would announce outside Home Assistant's discovery topic
            assert c.put("/api/integrations/ha", json={"host": "", "prefix": junk}, headers=H).status_code == 422
        c.put("/api/integrations/ha", json={"host": "", "port": 1883}, headers=H)


async def test_feel_buttons_from_a_dial(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    b = HaBridge(n.c, "mqtt://x")
    assert "button.embertide_left_feel_too_hot" in {c["default_entity_id"] for _, c in b.discovery()}
    before = n.e(n.p1).s.target_c
    assert await b.handle("embertide/p1/set/feel", "too_hot") == "feels too warm"
    assert n.events("feel")[-1]["feel"] == "too_hot" and n.events("feel")[-1]["source"] == "ha"
    assert n.e(n.p1).s.target_c == before                  # logged for Autopilot, nothing changed
    assert await b.handle("embertide/p1/set/feel", "lukewarm") is None


async def test_dial_helpers_tonight_plan_flash_pause(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    b = HaBridge(n.c, "mqtt://x")
    e = n.e(n.p1)
    e.flash("hot", n.clock.now_ts())
    await n.step(1)
    st = b.states(n.c.snapshot())
    assert st["embertide/p1/flash_end"] != "None" and st["embertide/p1/plan"] == "63"
    rows = st["embertide/p1/tonight"].split(";")
    assert rows[0].startswith("now|Deep|") and rows[-1].endswith("|Side off|") and len(st["embertide/p1/tonight"]) <= 250
    assert st["embertide/p1/sharing"] == "flash"                  # default: partner may flash, not adjust
    assert st["embertide/p1/color"] == "#5fb8b0"                  # left side default (teal)
    n.p1.settings.color = "rose"
    assert b.states(n.c.snapshot())["embertide/p1/color"] == "#ec8fae"
    assert await b.handle("embertide/p1/set/tonight", "pause") == "tonight pause"
    assert e.s.pause_until is not None
    assert await b.handle("embertide/p1/set/tonight", "explode") is None


async def test_on_by_hand_is_never_called_off(tmp_path):
    n = Night(tmp_path, "2026-11-05T14:00")
    await n.step(1)
    b = HaBridge(n.c, "mqtt://x")
    await b.handle("embertide/p1/set/target", "62")
    await n.step(1)
    st = b.states(n.c.snapshot())
    assert st["embertide/p1/mode"] == "heat_cool" and st["embertide/p1/phase"] == "On"


async def test_morning_checkin_from_the_dial(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    b = HaBridge(n.c, "mqtt://x")
    assert b.states(n.c.snapshot())["embertide/p1/checkin"] == "none"      # during the night: no
    assert b.states(n.c.snapshot())["embertide/p1/name"] == "Left"
    n.present("left", False)
    await n.until("2026-11-06T08:00")                                        # night over (wake 06:30 + after-wake)
    assert b.states(n.c.snapshot())["embertide/p1/checkin"] == "due"
    assert await b.handle("embertide/p1/set/feel", "too_hot") == "morning check-in: warm"
    assert n.store.get("feedback:p1:2026-11-05")["temp"] == "warm"
    await n.step(1)
    assert b.states(n.c.snapshot())["embertide/p1/checkin"] == "none"      # answered: not asked again


async def test_ha_phase_temp_clamps_to_the_beds_range(tmp_path):
    from embertide.models import bed_range
    n = Night(tmp_path, "2026-11-05T22:40")
    n.p1.settings.units = "C"
    b = HaBridge(n.c, "mqtt://x")
    await b.handle("embertide/p1/set/phase_temp/deep", "42")                     # inside the bed's range: as asked
    deep = next(ph for rh in n.p1.rhythms if rh.id == "weeknights" for ph in rh.phases if ph.id == "deep")
    assert deep.temp_c == 42.0
    await b.handle("embertide/p1/set/phase_temp/deep", "47")                     # past it: the bed's edge
    assert deep.temp_c == bed_range()[1]


async def test_fahrenheit_uses_whole_degree_steps_on_climate_and_numbers(tmp_path):
    n = Night(tmp_path, "2026-11-05T22:20")
    n.p1.settings.units = "F"
    n.present("left", True)
    await n.until("2026-11-06T00:30")
    b = HaBridge(n.c, "mqtt://x")
    clim = next(c for t, c in b.discovery() if t.endswith("climate/embertide_left/config"))
    deep_num = next(c for t, c in b.discovery() if t.endswith("number/embertide_left_deep_temp/config"))
    assert clim["temp_step"] == 1 and clim["precision"] == 1.0
    assert deep_num["step"] == 1
    assert await b.handle("embertide/p1/set/target", "70") == "target 70"
    await n.step(1)
    assert b.states(n.c.snapshot())["embertide/p1/target"] == "70"


def test_broker_error_uses_plain_words():
    assert broker_error(socket.gaierror(11001, "getaddrinfo failed")) == "can't find that address"
    assert broker_error("[Errno -2] Name or service not known") == "can't find that address"
    assert broker_error("[Errno 8] nodename nor servname provided, or not known") == "can't find that address"
    assert broker_error(ConnectionRefusedError("[Errno 111] Connection refused")) == "the broker refused the connection"
    assert broker_error(TimeoutError("timed out")) == "no answer from the broker"
    assert broker_error("Not authorised to connect") == "the broker turned down the user name or password"
    assert broker_error("Connection Refused: bad user name or password") == "the broker turned down the user name or password"
    assert broker_error("Not authorized (5)") == "the broker turned down the user name or password"
    assert broker_error(OSError("[Errno 101] Network is unreachable")) == "retrying"


class FakeClient:
    """Keeps what the bridge publishes: topic → last payload, and every topic in order."""
    def __init__(self):
        self.kept, self.sent = {}, []

    async def publish(self, topic, payload, retain=False):
        self.kept[topic] = payload
        self.sent.append(topic)


CLIMATE = "homeassistant/climate/embertide_left/config"


async def _announced(tmp_path):
    import json
    n = Night(tmp_path, "2026-11-05T23:30")
    await n.step(1)
    b = HaBridge(n.c, "mqtt://x")
    b._client = FakeClient()
    await b.announce()
    await b.publish_state(n.c.snapshot())
    return n, b, lambda topic: json.loads(b._client.kept[topic])


async def test_switching_units_tells_home_assistant(tmp_path):
    n, b, cfg = await _announced(tmp_path)
    assert cfg(CLIMATE)["temperature_unit"] == "F"
    n.p1.settings.units = "C"
    b.status()                                            # Studio polling the status page must not swallow the change
    await b.publish_state(n.c.snapshot())
    assert cfg(CLIMATE)["temperature_unit"] == "C" and cfg(CLIMATE)["max_temp"] < 50


async def test_a_removed_phase_leaves_home_assistant(tmp_path):
    n, b, _ = await _announced(tmp_path)
    topic = "homeassistant/number/embertide_left_late_temp/config"
    assert b._client.kept[topic]
    for r in n.p1.rhythms:
        r.phases = [p for p in r.phases if p.id != "late"]
    await b.publish_state(n.c.snapshot())
    assert b._client.kept[topic] == b""


async def test_nothing_is_announced_again_when_nothing_changed(tmp_path):
    n, b, _ = await _announced(tmp_path)
    b._client.sent.clear()
    await b.publish_state(n.c.snapshot())
    assert not [t for t in b._client.sent if t.endswith("/config")]


async def test_removed_entities_stay_removed(tmp_path):
    n, b, _ = await _announced(tmp_path)
    await b.unannounce()
    n.p1.settings.units = "C"
    await b.publish_state(n.c.snapshot())
    assert b._client.kept[CLIMATE] == b""


async def test_an_old_connections_offline_is_corrected(tmp_path):
    """After a dropped connection the broker sends the old session's "offline" once it times out, after we said online."""
    _, b, _ = await _announced(tmp_path)
    await b.on_message("embertide/status", "offline")
    assert b._client.kept["embertide/status"] == b"online"
    b._client.sent.clear()
    await b.on_message("embertide/status", "online")      # our own message coming back is not answered
    b._stopping = True
    await b.on_message("embertide/status", "offline")     # nor is the goodbye when the bridge is turned off
    assert not b._client.sent


@pytest.mark.parametrize("home", [None, False])
async def test_turning_on_late_starts_the_night(tmp_path, home):
    """Home hours after the rhythm gave up waiting (missed), or still marked away: the dial's power button turns the side on."""
    n = Night(tmp_path, "2026-11-05T22:20")
    n.present("left", False)
    if home is not None:
        n.c.home["p1"] = home
    e = n.e(n.p1)
    want = "missed" if home is None else "away"
    for _ in range(12 * 60):
        await n.step(1)
        if e.s.state == want:
            break
    assert e.s.state == want
    b = HaBridge(n.c, "mqtt://x")
    assert await b.handle("embertide/p1/set/mode", "heat_cool") == "night started"
    await n.step(2)
    assert n.side("left").on


async def test_the_dial_clock_follows_the_person(tmp_path):
    n = Night(tmp_path, "2026-11-05T23:30")
    b = HaBridge(n.c, "mqtt://x")
    assert "sensor.embertide_left_clock" in {c["default_entity_id"] for _, c in b.discovery()}
    said = {}
    for units, clock in (("F", "auto"), ("C", "auto"), ("F", "24"), ("C", "12")):
        n.p1.settings.units, n.p1.settings.clock = units, clock
        said[units, clock] = b.states(n.c.snapshot())["embertide/p1/clock"]
    assert said == {("F", "auto"): "12", ("C", "auto"): "24", ("F", "24"): "24", ("C", "12"): "12"}
