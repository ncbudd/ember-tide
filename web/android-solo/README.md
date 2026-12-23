# Ember & Tide without a server (test app)

The same Python core and the same screens as everywhere else, inside one Android app. For Orion owners who don't want to
run a server. It is a separate app (`app.embertide.solo`) and never replaces the normal one.

How it works:

- **Orion runs the night.** The app plans it, then keeps the plan at Orion: tonight and the coming week as timeline
  events, plus the weekly schedule as a safety net. The bed follows it with the phone off, broken or without internet.
- **The phone keeps the plan current.** While it is on, it notices when you get in and out of bed, and everything you
  change, and sends the new plan (`core/embertide/solo/keeper.py`).
- **Signing in** is Orion's own page in the phone's browser (OAuth with PKCE), or an Orion key.
- **Only this phone.** The core listens on 127.0.0.1, and every request needs a key made when the app starts
  (`core/embertide/solo/phone.py`).

## Build

    cd web && npm ci && npm run build
    cd android-solo && python wheels/build_wheels.py arm64-v8a      # once: pydantic-core for Android (Rust, NDK 28)
    ./gradlew assembleDebug assembleRelease -PsoloWheels=<folder with the wheels> -PsoloPython=<python 3.13>

- `debug` only ever talks to a **pretend Orion** on this computer, and has its own icon and data:
  `cd core && PYTHONPATH=. python tests/orion_over_http.py 8895 --bed-in=30`, then `adb reverse tcp:8895 tcp:8895`.
  Its test key is `os_practice_key_1`. `POST /_test {"in_bed": {"left": true}}` puts someone in bed.
- `release` talks to the real Orion. It is signed with this computer's debug key: for testing, not for the store.

## Tests

`core/tests/test_solo_nights.py` and `test_solo_orion.py` are whole nights on a virtual clock against the pretend Orion;
`test_solo_app.py` is the phone's own API. `ET_SOLO_NIGHTS=300` runs that many random nights.

## An iPhone app later

Everything that decides anything (planning, sign-in, setup, taking over, giving back) is in `core/embertide/solo/` and the
screens in `web/src/solo.tsx`. The Android part only starts the core, shows the page, opens the browser and keeps the phone
awake at night: `window.EtSolo` in `MainActivity.kt` is the whole list of what a phone has to offer. iPhones don't let an
app run all night, so there Orion's copy of the plan does more of the work.
