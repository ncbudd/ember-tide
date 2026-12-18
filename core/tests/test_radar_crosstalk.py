"""Radar-backed crosstalk for a non-away side, and simultaneous-onset tie-breaking (2026-12-08)."""

from embertide.drivers.base import SensorFrame
from embertide.engine.presence import PresenceFilter


def _frames(l: tuple, r: tuple, clock: int) -> dict[str, SensorFrame]:
    return {
        "left": SensorFrame(status=l[0], hr=l[1], br=l[2], clock=(clock,)),
        "right": SensorFrame(status=r[0], hr=r[1], br=r[2], clock=(clock,)),
    }


def _feed(pf: PresenceFilter, t0: float, duration_s: int, l_fn, r_fn, step: int = 5, c0: int = 1) -> tuple[float, int]:
    t, c = t0, c0
    for i in range(duration_s // step + 1):
        t = t0 + i * step
        c = c0 + i
        pf.update(t, _frames(l_fn(i), r_fn(i), c))
    return t, c


def test_real_case_radar_empty_with_tracking_hr_is_echo():
    """2026-12-08: both pads light up together, left radar False, right radar True, left HR tracks right within 3 bpm
    (partner away but not marked away). Left is marked echo during onset and stays echo past ONSET_HOLD_S."""
    pf = PresenceFilter()
    pf.radar = {"left": False, "right": True}
    # slight beat-to-beat variation within 3 bpm so exact-copy _echo doesn't trigger
    l_fn = lambda i: (0, 60 + (i % 3), 15)      # noqa: E731
    r_fn = lambda i: (0, 62 + (i % 3), 16)      # noqa: E731
    t, c = _feed(pf, 1000.0, 360, l_fn, r_fn)
    assert pf.present("left") is False and pf.sides["left"].echo is True
    assert pf.present("right") is True and pf.sides["right"].echo is False
    # continues well past ONSET_HOLD_S (600 s): radar-backed crosstalk holds it
    _feed(pf, t + 5, 400, l_fn, r_fn, c0=c + 1)
    assert pf.present("left") is False and pf.sides["left"].echo is True
    assert pf.present("right") is True and pf.sides["right"].echo is False
    assert pf.xt == "unknown"                   # away-side xt state untouched when nobody is marked away


def test_two_real_sleepers_both_radars_true_neither_is_echo():
    """Two real sleepers with similar HR and both radars seeing someone: neither side is ever marked echo."""
    pf = PresenceFilter()
    pf.radar = {"left": True, "right": True}
    l_fn = lambda i: (0, 60 + (i % 2), 15)      # noqa: E731
    r_fn = lambda i: (0, 62 + (i % 2), 16)      # noqa: E731
    _feed(pf, 1000.0, 720, l_fn, r_fn)
    assert pf.present("left") is True and pf.sides["left"].echo is False
    assert pf.present("right") is True and pf.sides["right"].echo is False


def test_radar_empty_but_hr_apart_is_not_echo():
    """Left radar False, but left HR (80) is clearly apart from right HR (58): a dog or a person missed by the radar
    is not crosstalk."""
    pf = PresenceFilter()
    pf.radar = {"left": False, "right": True}
    l_fn = lambda i: (0, 80, 18)                # noqa: E731
    r_fn = lambda i: (0, 58, 14)                # noqa: E731
    _feed(pf, 1000.0, 720, l_fn, r_fn)
    assert pf.present("left") is True and pf.sides["left"].echo is False
    assert pf.present("right") is True and pf.sides["right"].echo is False


def test_radar_seeing_someone_for_two_minutes_clears_echo():
    """Once the left radar has seen someone for SEEN_S (2026-12-18: a shorter blip can be the partner moving beside
    the zone, so the unseen rule keeps the echo through it), the echo clears."""
    pf = PresenceFilter()
    pf.radar = {"left": False, "right": True}
    l_fn = lambda i: (0, 60 + (i % 2), 15)      # noqa: E731
    r_fn = lambda i: (0, 62 + (i % 2), 16)      # noqa: E731
    t, c = _feed(pf, 1000.0, 700, l_fn, r_fn)
    assert pf.present("left") is False and pf.sides["left"].echo is True
    pf.radar["left"] = True
    t, c = _feed(pf, t + 5, 60, l_fn, r_fn, c0=c + 1)
    assert pf.sides["left"].echo is True
    _feed(pf, t + 5, int(pf.SEEN_S), l_fn, r_fn, c0=c + 1)
    assert pf.sides["left"].echo is False and pf.present("left") is True


def test_hr_drifting_apart_clears_radar_crosstalk():
    """Once the heart rates drift apart below XT_LEAVE, radar-backed crosstalk drops."""
    pf = PresenceFilter()
    pf.radar = {"left": False, "right": True}
    t, c = _feed(pf, 1000.0, 700, lambda i: (0, 60, 15), lambda i: (0, 62, 16))
    assert pf.present("left") is False and pf.sides["left"].echo is True
    # now HR separates (e.g. dog gets on the left side at 82 bpm) for long enough to pull share below XT_LEAVE
    _feed(pf, t + 5, 450, lambda i: (0, 82, 20), lambda i: (0, 58, 14), c0=c + 1)
    assert pf.sides["left"].echo is False and pf.present("left") is True


def test_pet_side_is_never_marked_by_radar_crosstalk():
    """Never apply non-away radar crosstalk to a side in pet_sides."""
    pf = PresenceFilter()
    pf.radar = {"left": False, "right": True}
    pf.pet_sides = {"left"}
    _feed(pf, 1000.0, 720, lambda i: (0, 60, 15), lambda i: (0, 62, 16))
    assert pf.sides["left"].echo is False and pf.present("left") is True


def test_away_side_behaviour_unchanged():
    """Existing away_sides crosstalk still triggers after XT_MIN_PAIRS (~120 s) without waiting for RADAR_EMPTY_S."""
    pf = PresenceFilter()
    pf.away_sides = {"left"}
    # feed 200 s with left only so _onset_hold does not fire, then turn on radar False and right for 150 s (< 300 s)
    t, c = _feed(pf, 1000.0, 200, lambda i: (0, 60, 15), lambda i: (5, None, None))
    pf.radar = {"left": False, "right": True}
    _feed(pf, t + 5, 150, lambda i: (0, 60, 15), lambda i: (0, 62, 16), c0=c + 1)
    assert pf.xt == "tracks"
    assert pf.sides["left"].echo is True and pf.present("left") is False
    assert pf.present("right") is True


def test_onset_tie_break_with_and_without_radar():
    """Simultaneous onset (abs(a-b) <= 5 s) breaks the tie using radar; without radar, keeps today's behaviour."""
    pf = PresenceFilter()
    pf.radar = {"left": False, "right": True}
    pf.__dict__["_on_since"] = {"left": 1000.0, "right": 1003.0}     # left lit 3 s first, right is the real sleeper
    assert pf.echo_onset_ok("left") is True
    assert pf.echo_onset_ok("right") is False

    pf_no_radar = PresenceFilter()
    pf_no_radar.__dict__["_on_since"] = {"left": 1000.0, "right": 1003.0}
    assert pf_no_radar.echo_onset_ok("left") is False
    assert pf_no_radar.echo_onset_ok("right") is True                # without radar, later pad is the candidate


def test_running_night_is_never_marked_by_radar_crosstalk():
    """A side whose sleeper's night is already running (prefer) keeps its sleeper even if its radar drops out and the
    heart rates happen to match: the rule only keeps someone else's heartbeat from starting or crediting a night."""
    pf = PresenceFilter()
    pf.prefer = {"left"}
    pf.radar = {"left": False, "right": True}
    l_fn = lambda i: (0, 60 + (i % 3), 15)      # noqa: E731
    r_fn = lambda i: (0, 62 + (i % 3), 16)      # noqa: E731
    _feed(pf, 1000.0, 1200, l_fn, r_fn)
    assert pf.present("left") is True and pf.sides["left"].echo is False
    assert pf.present("right") is True
