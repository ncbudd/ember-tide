"""Ember & Tide without a server: the phone looks after its owner's side of an Orion bed through Orion's own cloud.

The night runs in Orion's cloud: `keeper.py` uploads the plan ahead as timeline events (and keeps the weekly Orion
schedule in step as a safety net), so the bed follows it with the phone off. While the phone is awake it watches the
bed and uploads again when the night turns out differently (in bed late, up, a flash, lying in).

- plan.py      a night's temperatures as a few steps, and as Orion's four schedule phases (pure functions)
- signin.py    "Sign in with Orion" (OAuth with PKCE), or a pasted API key
- bed.py       the bed driver: Orion's cloud, this owner's side only
- keeper.py    keeps the plan uploaded
- setup.py     finds the bed, the side and the current Orion week; first setup; giving the bed back
- api.py       what the setup screen and the app use
- practice.py  a pretend Orion cloud with a simulated bed (the practice bed, and every test)
"""
