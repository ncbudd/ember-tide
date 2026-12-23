# Ember & Tide Solo: the phone app without a server (experimental)

The same Python core and the same screens as everywhere else, inside one Android app, for people who don't want to run a server.
It is a separate app (`app.embertide.solo`) and never replaces the normal one. For people using it: [docs/solo.md](../../docs/solo.md).

How it works:

- **The bed keeps the plan where it can.** Orion gets tonight and the coming week as timeline events, plus the weekly schedule as a
  safety net (`core/embertide/solo/keeper.py`). A Pod with free-sleep and an OOLER get it as their own schedule (`pod.py`,
  `drivers/ooler_ble.py`). They follow it with the phone off.
- **Otherwise the phone moves the bed** all night: Sleepme's API, Home Assistant, a BedJet over Bluetooth (`live.py`).
- **Signing in** is Orion's or Home Assistant's own page in the phone's browser (OAuth with PKCE), or a key.
- **Only this phone.** The core listens on 127.0.0.1, and every request needs a key made when the app starts
  (`core/embertide/solo/phone.py`).
- **Moving to a server** (`leave.py`, `core/embertide/move_api.py`): everything is sealed with the code that the server shows. The
  phone lets go of the bed only after the server has it.

## Build

    cd web && npm ci && npm run build
    cd android-solo && python wheels/build_wheels.py arm64-v8a      # once: pydantic-core for Android (Rust, NDK 28)
    ./gradlew assembleDebug assembleRelease -PsoloWheels=<folder with the wheels> -PsoloPython=<python 3.13>

- `debug` only ever talks to **pretend beds** on this computer, and has its own icon and data. Start them from `core`:
  `PYTHONPATH=. python tests/orion_over_http.py 8895 --bed-in=30` (Orion) and `PYTHONPATH=".;tests" python tests/beds_over_http.py`
  (the others), then `adb reverse tcp:8895 tcp:8895` and so on. The pretend Orion's test key is `os_synthetic_key_1`, and
  `POST /_test {"in_bed": {"left": true}}` puts someone in bed. A second phone or emulator can play a BedJet or an OOLER over real
  Bluetooth: `PretendBt` in the debug build.
- **Updates** in the test build come from this computer: build it twice with other versions (`EMBERTIDE_SOLO_VERSION=0.1.2
  EMBERTIDE_SOLO_VERSION_CODE=102 ./gradlew assembleDebug …`), install the older one, then
  `python tests/releases_over_http.py 0.1.2 <the newer apk>` and `adb reverse tcp:8893 tcp:8893`.
- `release` talks to real beds. Built here it is signed with this computer's debug key and calls itself version `dev`.

## Release

It has its own versions and its own [CHANGELOG](CHANGELOG.md). Add a section there, merge, then tag that commit on `main`:

    git tag solo-v0.1.0 && git push origin solo-v0.1.0

`.github/workflows/solo-release.yml` builds it, runs its tests, signs it with the same key as the normal app (after the same approval as a
normal release) and makes a **pre-release**. It never becomes the "latest" release, so servers and the normal app don't see it. The
app finds newer `solo-v` versions by itself (`core/embertide/solo/newer.py`), downloads the file from this repository's releases, checks its
checksum, key and version, and hands it to Android's installer (`Update.kt`). So keep the file's name, and never change the signing key.

## Tests

`core/tests/test_solo_nights.py`, `test_solo_orion.py` and `test_solo_beds.py` are whole nights on a virtual clock against pretend beds;
`test_solo_app.py` is the phone's own API and `test_move.py` moves to a real server app. `ET_SOLO_NIGHTS=300` runs that many random nights.

## An iPhone app later

Everything that decides anything (planning, sign-in, setup, taking over, giving back, moving) is in `core/embertide/solo/` and the
screens in `web/src/solo*.tsx`. The Android part only starts the core, shows the page, opens the browser, talks Bluetooth (`Ble.kt`) and
keeps the phone awake at night: `window.EtSolo` in `MainActivity.kt` is the whole list of what a phone has to offer. iPhones don't let an
app run all night, so there the plan that the bed keeps does more of the work.
