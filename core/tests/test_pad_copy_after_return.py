"""Both pads back within seconds of each other, reading alike (engine/presence.py `echo_onset_ok`)."""

from embertide.engine.presence import PresenceFilter, SensorFrame


def test_a_sleeper_whose_night_is_running_is_never_the_copy_after_the_pads_come_back():
    """After a restart or a bed reboot both pads come back within a couple of seconds, reading alike (one sleeper,
    seen on both pads). The side whose night is running in bed is the real one, also when its pad was read second
    (it was held as the copy for up to 10 minutes, so its side went "out of bed")."""
    for real, other in (("left", "right"), ("right", "left")):
        pf = PresenceFilter()
        pf.prefer = {real}
        seen = []
        for i in range(600):
            t = 1000.0 + i
            fr = {other: SensorFrame(status=0, hr=59 + (i // 7) % 2, br=13, clock=(i,))}
            fr[real] = SensorFrame(status=0 if i >= 2 else 5, hr=58 + (i // 5) % 2, br=13, clock=(i,))
            pf.update(t, fr)
            if i >= 10:
                seen.append(pf.present(real))
        assert all(v is True for v in seen), (real, seen.count(False))
