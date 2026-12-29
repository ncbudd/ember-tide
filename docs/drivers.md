# Bed drivers

A **driver** is the only part of Ember & Tide that knows how to talk to a specific bed. The engine, the app and Studio
only use the contract in `core/embertide/drivers/base.py`, so supporting another heated or cooled mattress pad means
writing one class. Nothing else changes.

Built in:

| `ET_BED` | What it is |
|---|---|
| `sim` | The built-in simulator (the default). A pretend two-person bed with a scripted night, thermal lag and sensor noise. |
| `orion-mqtt` | The Orion topper through your own MQTT broker (see [bed-cutover.md](bed-cutover.md)). |
| `orion-cloud` | Orion's official cloud API ([docs.orionsleep.com](https://docs.orionsleep.com/api)) with your own API key (`ET_ORION_API_KEY`). |
| `ha-climate` | A bed controlled through Home Assistant `climate` entities, such as a BedJet, an OOLER or an Eight Sleep Pod (`ET_HA_URL`, `ET_HA_TOKEN`, `ET_BED_ENTITIES`). |
| `sleepme` | A Sleepme Dock Pro (ChiliPad Dock Pro) through Sleepme's official developer API (`ET_SLEEPME_TOKEN`). |
| `free-sleep` | An Eight Sleep Pod running [free-sleep](https://github.com/throwaway31265/free-sleep), fully local (`ET_FREE_SLEEP_URL`). |
| `python:package.module:ClassName` | Your own driver, loaded from any installed Python package (below). |

## Using the Orion app as well

This is for `orion-cloud`. It checks the bed about every 10 seconds.

Both can stay connected, but Ember & Tide is in charge: a temperature changed in the Orion app is set
back to Ember & Tide's plan within a few seconds, and a side the Orion app turns on outside a night is turned off again. In the Orion app,
turn off the schedule and Orion Intelligence so the two don't take turns, and make temperature changes in Ember & Tide (app, widget,
Home Assistant or dial). The Orion app stays useful for water, firmware updates and its sleep reports.

Orion's sleep stages show on the Sleep screen once Orion has closed its own recording of the night. Ember & Tide ending the
night (you got up, or "I'm up") turns your side off; by itself that does not end Orion's recording, which Orion closes some
time after the bed is empty. Until then the Sleep screen says that Orion is still recording. Two ways to have the stages
sooner:

- **Settings → Sleep data → End Orion's sleep tracking with my night** (off unless you turn it on; orion-cloud only). Once
  your night is over here and your side reads empty, Ember & Tide ends Orion's recording too, once a night, and reads the
  stages a minute or two later. After "I'm up" that is right away; when the night ended because the bed read empty,
  once the side has been empty for 40 minutes, in case the bed only lost sight of you. Orion's published API has no call for this, so it uses the one Orion's own app makes
  (`POST /v1/sleep-sessions/end` on the app's host, as the community documented it). It ends the session of the Orion
  account the bed is connected with (the key's or sign-in's owner), not a partner's, and Orion may change or remove it
  without notice: then the timeline says that it could not be ended and nothing else changes.
- End sleep tracking in the Orion app. The stages arrive within a couple of minutes.

A key made earlier on Orion's older API keys page still works for now, but Orion is retiring that API. Studio says "old API key" when it sees one: make a new key when you can.

## Home Assistant climate (BedJet, Eight Sleep and others)

> **New driver:** `ha-climate` has not yet been tried on a real BedJet. If you run it on real hardware, please open an issue and report how it goes.

This driver lets Ember & Tide control any bed exposed in Home Assistant as one or two `climate` entities: a BedJet (connected over Bluetooth through ESPHome or a community Home Assistant integration), an OOLER, an Eight Sleep Pod (see [Eight Sleep Pod](#eight-sleep-pod)) or anything else that shows up as a thermostat.

### What it needs

- A reachable Home Assistant instance (`ET_HA_URL`)
- A Home Assistant long-lived access token (`ET_HA_TOKEN`, kept secret in `.env`)
- One or two `climate.*` entities in Home Assistant (`ET_BED_ENTITIES`)

```yaml
ET_BED: ha-climate
ET_HA_URL: http://homeassistant.local:8123
ET_HA_TOKEN: your-long-lived-access-token
ET_BED_ENTITIES: left=climate.bedjet_left,right=climate.bedjet_right
ET_BED_KIND: auto
ET_HA_NEUTRAL_C: "26.0"
```

### Mapping sides to entities

- Set `ET_BED_ENTITIES` to `left=climate.a,right=climate.b` for a two-sided setup, or a single `climate.a` (which maps to `left` only). Only the configured sides appear as zones.
- Ember & Tide reads Home Assistant's unit system (`°C` or `°F`) from `/api/config` and converts temperatures automatically. It rounds to `0.5` °C or `1` °F, or to the entity's own `target_temp_step` when that is coarser (an Eight Sleep Pod takes whole degrees) and clamps to its `min_temp` / `max_temp`.
- If something else changes the bed's target while Ember & Tide has a side on (the bed's own app, schedule or remote), Ember & Tide notices within about two minutes and sets it back, the same as for any bed (differences under about 1 °C / 2 °F are left alone, since unit conversion and the bed's own rounding cause those). The server log says so once.
- This driver provides temperature control and measured temperature only (no bed occupancy or bio sensors). Add presence sensors in Studio, Devices if you want occupancy detection.

### BedJet notes

- **`ET_BED_KIND=auto`** (default) uses `bedjet` when `bedjet` appears in the entity ID or `friendly_name`, or when the entity looks like one (heat, cooling and fan speeds from 5% to 100% in steps of 5), and `thermostat` otherwise. Set `bedjet` or `thermostat` explicitly if needed.
- **Warm vs cool (`ET_HA_NEUTRAL_C`, default `26.0`)**: Requests warmer than `ET_HA_NEUTRAL_C` set `heat` with the target temperature, at most 104 °F (40 °C), which is as far as a BedJet's heat goes. Requests at or below `ET_HA_NEUTRAL_C` set `cool` (room-air fan on a BedJet; ESPHome calls it `fan_only`) and scale the fan speed linearly from `ET_HA_NEUTRAL_C` (~30% of `fan_modes`) up to the fastest fan speed at `16.0` °C or below, without sending a target temperature.
- **Fan speed**: each phase of a rhythm can have its own fan speed (Studio, Rhythm editor, the "Fan" column in the Phases table). "Automatic" keeps the behaviour described above: in cooling the fan follows the temperature, in heat it is left as it is. A speed changed on the BedJet's remote stays until the next phase that sets one.
- **Heat timer**: a BedJet ends heat by itself, after a time that depends on fan speed and temperature (typically under 4 hours). Ember & Tide sees that side switch off while the plan still wants it on and turns it back on, the same way it does for any bed. To stop it for the night, use Off tonight in the app rather than the BedJet's remote, or it will be switched back on.
- **What it reports**: a BedJet has no in-bed sensor. The community integration reports the temperature of the air coming out of it; ESPHome reports the room's unless you set `temperature_source: outlet`. The night starts from your other presence sensors (Studio, Devices) or the schedule.
- **One Bluetooth connection**: a BedJet accepts one Bluetooth connection at a time, so close its phone app while Home Assistant is connected.

### OOLER (ChiliPad) through Home Assistant

The [OOLER integration](https://github.com/PostLogical/ooler) (HACS, local Bluetooth, works with ESPHome Bluetooth
proxies) shows each OOLER as a `climate` entity, so `ha-climate` can run it: one OOLER per side, `ET_BED_KIND=thermostat`.
An OOLER takes its setpoint in whole °F (55 to 115 on the unit; the integration offers 54 to 116 °F, its ends meaning as cold or as warm as it goes) and ignores changes while it's off, which the driver handles by
turning it on before setting the temperature. Like a BedJet, it accepts one Bluetooth connection at a time.

## Sleepme Dock Pro

> **New driver:** `sleepme` has not yet been tried on a real Dock Pro. If you run it, please open an issue and say how it goes.

Uses Sleepme's own [developer API](https://docs.developer.sleep.me), so it needs the internet but no workarounds.

1. In the Sleepme app or at sleep.me, open **Account details → Developer API → Create new token** (the dock must already
   be set up in the Sleepme app). Copy the token.
2. Set it in `.env`:

```yaml
ET_BED: sleepme
ET_SLEEPME_TOKEN: your-sleepme-token
# ET_SLEEPME_DEVICES: left=<device id>,right=<device id>   # only if the sides come out swapped
```

- One Dock Pro is one side. With one dock it becomes the left side; with two, the first two docks on the account become
  left and right. If they come out swapped, set `ET_SLEEPME_DEVICES`; the server log lists each dock's name and id when it starts.
- Sleepme allows 10 requests a minute per account, so Ember & Tide reads each dock once a minute and sends one request
  per change. Changes made in the Sleepme app show up within a minute.
- It reports the water temperature and low water (Care reminds you). The dock has no in-bed sensor. A Sleep Tracker on the
  same account can say whether someone is in bed, as long as Sleepme's answer includes that (their published API doesn't
  list it). One dock and one tracker are matched by themselves. With two docks the server can't tell which tracker is
  whose, unless you moved over from the phone app, which brings that choice along. Without a tracker the night starts
  from your other presence sensors or the schedule.

## Eight Sleep Pod

> **New:** none of these ways has been tried on a real Pod yet. If you run one, please open an issue and say how it goes.

There are three ways to connect a Pod. Pick by how much you want to change on the Pod:

| | Through Eight Sleep's cloud | free-sleep | Eight+ Pod gateway |
|---|---|---|---|
| Changes to the Pod | None | Replaces its software (open the Pod) | Adds small services (open the Pod, root) |
| Pods | Any with an Eight Sleep account | Pod 3, 4 and 5 | Pod 3 only |
| Internet | Needed (Eight Sleep's servers) | Not needed | Not needed |
| How Ember & Tide connects | `ha-climate`, through Home Assistant | `free-sleep`, directly | `ha-climate`, through Home Assistant |
| Pod's own presence and heart rate | Home Assistant sensors you can add in Studio | Not read yet | Home Assistant sensors you can add in Studio |

### Any Pod, through Eight Sleep's cloud and Home Assistant

No changes to the Pod. The [Eight Sleep integration](https://github.com/lukas-clarke/eight_sleep) (HACS) signs in to
your Eight Sleep account inside Home Assistant and shows each side as a thermostat. Ember & Tide controls those
thermostats and never sees your Eight Sleep password.

1. In HACS, add [the Eight Sleep integration's repository](https://github.com/lukas-clarke/eight_sleep) as a custom
   repository, install **Eight Sleep**, restart Home Assistant and add the integration (see its README). Its README says
   to make sure neither side is in away mode while you set it up.
2. In Home Assistant, open **Settings → Devices & services → Eight Sleep** and note each side's `climate.` entity
   (names follow the sleeper, such as `climate.alex_s_eight_sleep_side_climate`).
3. Make a long-lived access token (your profile → Security), then set:

```yaml
ET_BED: ha-climate
ET_HA_URL: http://homeassistant.local:8123
ET_HA_TOKEN: your-long-lived-access-token
ET_BED_ENTITIES: left=climate.<left side>,right=climate.<right side>
```

- **Turn off Eight Sleep's Autopilot** in the Eight Sleep app. When the integration turns a side on, it uses the Pod's
  "smart" mode, where Eight Sleep's own schedule and Autopilot can move the temperature. Ember & Tide sets it back
  within about two minutes, but the two would keep taking turns.
- Temperatures go in whole degrees (55 to 110 °F, 13 to 43 °C). The "current temperature" is the Pod's heating level
  shown as degrees, not a reading from the bed's surface.
- It still runs through Eight Sleep's servers: changes take a few seconds, the integration refreshes every 30 to 60
  seconds, and if their cloud is down the bed can't be changed. Every temperature change is a request to their servers;
  Ember & Tide only sends one when the plan changes or the bed drifted.
- The integration also has bed presence, heart rate and HRV sensors. Add them in Studio, Devices if you like (its
  author notes presence isn't always reliable, so pair it with another presence sensor).

### Pod 3, 4 or 5 with free-sleep (fully local)

[free-sleep](https://github.com/throwaway31265/free-sleep) is a community project that replaces the Pod's software so it
runs without Eight Sleep's cloud. It works on the Pod 3 (with or without SD card), Pod 4 and Pod 5, and installing it means
opening the Pod and connecting to its board: follow its README, and know that it may affect your warranty. Once it runs,
it serves a small web page and API on your home network, and Ember & Tide talks to that directly:

```yaml
ET_BED: free-sleep
ET_FREE_SLEEP_URL: http://192.168.1.60:3000     # the Pod's address
```

- Both sides are controlled; temperatures go in whole °F, 55 to 110 (about 13 to 43 °C).
- free-sleep has no sign-in: anyone on your network can control the Pod. Keep it on a trusted network (free-sleep also
  has a script to block the Pod's internet access).
- If away mode is on for either side in free-sleep's own settings, free-sleep applies every change to both sides, and
  runs no schedule or alarm for the side that is away. Leave it off and use Ember & Tide's away instead.
- A side stays on for 12 hours at most. On a longer night Ember & Tide turns it on again while it is running.
- Heart rate and presence from the Pod aren't read yet; add your other presence sensors in Studio, Devices.
- Already use free-sleep in Home Assistant (the hass-free-sleep integration)? You can keep it for your dashboards, but
  point Ember & Tide at the Pod directly as above, so only one thing is controlling it.

### Pod 3 with the Eight+ Pod gateway (local, stock firmware)

The [Eight+](https://github.com/nexon3223/eight-plus) project has a gateway that runs on a rooted Pod 3, keeps Eight
Sleep's own software and publishes the Pod to Home Assistant over MQTT (rooting follows free-sleep's guide; see the
gateway's README). It creates `climate.eight_sleep_pod_left` and `climate.eight_sleep_pod_right`, plus presence, heart
rate, HRV and breathing sensors for each side.

```yaml
ET_BED: ha-climate
ET_HA_URL: http://homeassistant.local:8123
ET_HA_TOKEN: your-long-lived-access-token
ET_BED_ENTITIES: left=climate.eight_sleep_pod_left,right=climate.eight_sleep_pod_right
```

- Add the gateway's presence and heart rate sensors in Studio, Devices, so the night starts when you get into bed.
- If you also use the Eight+ Home Assistant app, turn off its schedule and Autopilot automations for the bed, so only
  one of them changes the temperature.

## No bed yet? Run it on the simulator

`ET_BED=sim` is a supported way to run Ember & Tide, not only a test mode. You get the whole app: rhythms, the phone app and
Studio, notifications, Home Assistant entities, Autopilot. Studio, Simulator moves the clock, puts people in bed and raises
faults. Add presence sensors and a calendar from your own stack in Studio, Devices, and switch to a real driver later by
changing `ET_BED`; your people, rhythms and settings stay.

## The contract

Your class is created as `YourClass(cfg, clock)` (`cfg` is the server's `Config`, `clock` is its `Clock`; ignore what you
do not need) and must provide:

| Member | Meaning |
|---|---|
| `id: str`, `name: str` | Short id (`"my-bed"`) and a name people see. |
| `zones: list[str]` | Normally `["left", "right"]`. |
| `capabilities: set[Cap]` | What the hardware really does (below). The app hides controls for anything missing. |
| `async start()` / `async stop()` | Open and close connections, start and cancel background tasks. |
| `latest() -> BedFrame or None` | The newest reading, instantly (never block or do I/O here). `None` until the first one. |
| `async set_zone(zone, *, on, temp_c=None) -> bool` | Turn a side on or off and/or set its temperature in Celsius. Return `True` once the bed confirmed it (or if it cannot tell). Raise `CommandError` with a plain reason when refused. |
| `async command(raw) -> str` | A raw console command for Studio's console; raise `CommandError("this bed has no console")` if there is none. |
| `status() -> dict` | Small dict for diagnostics: `driver`, `name`, `online`, `detail`. No secrets. |

Optional (offer one only if you also list its capability; raise `CommandError` when refused): `set_light(brightness=, rgb=)`
(`LED_DIM`, `LED_RGB`), `set_quiet_fan(on)` (`FAN_QUIET`), `restart()` (`REBOOT`), `start_water_fill()` (`WATER_FILL`).
`profile` (see `drivers/profiles.py`) supplies the care-list tasks and hub light guide; use `profiles.GENERIC` if unsure.
`untried: set[Cap]` marks capabilities you offer but have never run on a real unit; the app says so.

### Capabilities (`Cap`)

`ZONE_TEMP` (set a target), `ZONE_POWER` (on/off), `MEASURED_TEMP` (report the pad's temperature), `OCCUPANCY` (a presence
signal from the bed), `BIO_HR` and `BIO_BR` (heart and breathing rate), `LED_RGB`, `LED_DIM`, `FAN_QUIET`, `WATER_FILL`,
`REBOOT`, `RAW_CONSOLE`, `HUB_HEALTH`, `WATER_STATUS`, `FAULTS`. A bed with only temperature control is fine: list
`ZONE_TEMP`, `ZONE_POWER`, `MEASURED_TEMP`, and add presence sensors in Studio, Devices.

`FAN_SPEED` is for a bed that blows air and can set its fan on its own (a BedJet). A driver that lists it also takes
`fan_pct=None` in `set_zone`: the fan's speed in percent for this command, or `None` to choose it itself. Drivers that
don't list it are never called with it.

### Frames

`latest()` returns a `BedFrame`:

- `ts` (Unix seconds), `online` (False when the bed stopped talking), optional `system_state`, `firmware`, `quiet_mode`,
  `brightness`, `rgb`, `fault`.
- `zones`: `{zone: ZoneFrame(on, setpoint_c, measured_c, sensor=SensorFrame(status, hr, br, clock))}`. Temperatures are Celsius.
- `SensorFrame.status` follows the Sleepace convention (0 in bed, 5 empty, 255 invalid); leave the sensor empty if the bed has
  none. `SensorFrame.clock` is an opaque token that must change while the sensor is alive (a frozen sensor is detected by it).
- `hub`: optional `HubHealth` (water, faults, Wi-Fi, firmware) for beds with a control unit. Translate vendor flags into the
  generic fault codes in `hub.py`.

Safety limits live in the engine (every write passes them), so a driver just does what it is asked, but it should still
reject values the hardware cannot take.

## A minimal driver

This is `core/embertide/drivers/example_template.py`, which is tested; copy it:

```python
class ExampleBed:
    id = "example"
    name = "Example topper"
    capabilities = {Cap.ZONE_TEMP, Cap.ZONE_POWER, Cap.MEASURED_TEMP}
    profile = profiles.GENERIC
    zones = ["left", "right"]

    def __init__(self, cfg=None, clock=None):
        self._z = {z: {"on": False, "set": 24.0, "now": 24.0} for z in self.zones}

    async def start(self): ...
    async def stop(self): ...

    def latest(self):
        return BedFrame(ts=time.time(), online=True, zones={
            z: ZoneFrame(on=v["on"], setpoint_c=v["set"], measured_c=v["now"]) for z, v in self._z.items()})

    async def set_zone(self, zone, *, on, temp_c=None):
        v = self._z[zone]
        v["on"] = on
        if temp_c is not None:
            v["set"] = v["now"] = float(temp_c)
        return True

    async def command(self, raw):
        raise CommandError("this bed has no console")

    def status(self):
        return {"driver": self.id, "name": self.name, "online": True}
```

## Using your own driver

Put your package in the same Python as Ember & Tide (`pip install ./my-driver`, or mount it into the container and add it to
`PYTHONPATH`) and set:

```yaml
ET_BED: python:my_bed.driver:MyBed
```

If the module or class cannot be found, or the class lacks required members, the server stops at start with a one-line
reason. Only set this to code you trust: it runs inside the server.

## Testing a driver

1. Try the class by itself: build it, `await start()`, check `latest()` returns frames and `set_zone` changes them.
2. Run the whole app on it: `ET_BED=python:... ET_AUTH=off ET_DATA_DIR=./data-dev python -m embertide` and look at
   Tonight and Studio. Compare with `ET_BED=sim` for how a healthy bed looks.
3. Add tests next to `core/tests/test_drivers_registry.py`: create the app with `cfg.bed = "python:..."` and `TestClient`
   (see that file), and unit-test parsing of your bed's messages like `tests/test_orion_mqtt.py` does.
4. Never test against a real bed without limits you trust; start with low temperatures and watch it.

## Contributing a driver

Open an issue first to describe the bed and how it talks (local MQTT, HTTP, Bluetooth, cloud). A pull request adds
`core/embertide/drivers/<name>.py`, one line in the `DRIVERS` registry in `core/embertide/app.py`, tests with recorded sample
messages (no real serial numbers, addresses or accounts), a setup section in the docs and a line in `configuration.md`. Mark
anything you could not run on real hardware in `untried`. See [CONTRIBUTING.md](../CONTRIBUTING.md).
