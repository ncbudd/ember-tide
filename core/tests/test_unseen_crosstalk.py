"""Unseen crosstalk (2026-12-18): one person in bed, the other pad reads "in bed" (no heartbeat of its own, or theirs a
few beats off) while that side's radar has seen nobody since the pad came on. That pad is the echo after UNSEEN_S;
never once its radar has seen someone, never on a running night."""

import itertools

from embertide.drivers.base import SensorFrame
from embertide.engine.presence import PresenceFilter


def _feed(pf: PresenceFilter, t0: float, seconds: int, left, right, c0: int = 1, step: int = 5) -> tuple[float, int]:
    """left/right: a reading tuple, or a function of the step number returning one."""
    t, c = t0, c0
    for i in range(seconds // step + 1):
        t, c = t0 + i * step, c0 + i
        lv, rv = (left(i) if callable(left) else left), (right(i) if callable(right) else right)
        pf.update(t, {"left": SensorFrame(status=lv[0], hr=lv[1], br=lv[2], clock=(c,)),
                      "right": SensorFrame(status=rv[0], hr=rv[1], br=rv[2], clock=(c,))})
    return t, c


HIM = (0, 68, 16)            # in bed with his own heartbeat
SILENT = (0, None, None)      # "in bed", but no heartbeat found
EMPTY = (5, None, None)
# 2026-12-18 17:22-17:29: her pad's heart rate next to his, a few beats off (2-15 bpm)
_HIS = [66, 71, 68, 70, 70, 72, 72, 73, 73, 59, 59, 59]
_HERS = [64, 61, 64, 68, 67, 68, 66, 70, 69, 74, 71, 71]
HIS = lambda i: (0, _HIS[i % 12], 16)       # noqa: E731
OFFSET = lambda i: (0, _HERS[i % 12], 15)   # noqa: E731


def _settled(radar: dict, prefer: set | None = None) -> tuple[PresenceFilter, float, int]:
    """He has been in bed alone for 10 minutes; then her pad comes on."""
    pf = PresenceFilter()
    pf.radar = dict(radar)
    pf.prefer = set(prefer or ())
    t, c = _feed(pf, 1000.0, 600, HIM, EMPTY)
    return pf, t + 5, c + 1


def test_a_silent_pad_next_to_him_is_an_echo_after_90_s():
    pf, t, c = _settled({"left": True, "right": False})
    t, c = _feed(pf, t, 60, HIM, SILENT, c0=c)
    assert pf.present("right") is True              # not yet
    _feed(pf, t + 5, 40, HIM, SILENT, c0=c + 1)
    assert pf.present("right") is False and pf.sides["right"].echo is True
    assert pf.present("left") is True and pf.sides["left"].echo is False


def test_the_real_case_his_heartbeat_a_few_beats_off_on_her_pad():
    pf, t, c = _settled({"left": True, "right": False})
    _feed(pf, t, 900, HIS, OFFSET, c0=c)
    assert pf.present("right") is False and pf.sides["right"].echo is True
    assert pf.present("left") is True


def test_both_pads_coming_on_together_when_he_lies_down():
    pf = PresenceFilter()
    pf.radar = {"left": True, "right": False}
    _feed(pf, 1000.0, 600, HIS, OFFSET)
    assert pf.present("right") is False and pf.present("left") is True


def test_her_radar_seeing_her_for_two_minutes_ends_it():
    pf, t, c = _settled({"left": True, "right": False})
    t, c = _feed(pf, t, 200, HIM, SILENT, c0=c)
    assert pf.sides["right"].echo is True
    pf.radar["right"] = True
    t, c = _feed(pf, t + 5, 100, HIM, SILENT, c0=c + 1)
    assert pf.sides["right"].echo is True             # not yet: could be him moving beside her zone
    _feed(pf, t + 5, 20, HIM, SILENT, c0=c + 1)
    assert pf.sides["right"].echo is False and pf.present("right") is True


def test_a_radar_blip_while_he_moves_doesnt_count_as_her():
    """2026-12-18 17:22:55: her zone lit for 16 s (about 60 s with the radar's hold) while he lay there alone."""
    pf, t, c = _settled({"left": True, "right": False})
    t, c = _feed(pf, t, 30, HIS, OFFSET, c0=c)
    pf.radar["right"] = True
    t, c = _feed(pf, t + 5, 75, HIS, OFFSET, c0=c + 1)
    pf.radar["right"] = False
    _feed(pf, t + 5, 600, HIS, OFFSET, c0=c + 1)
    assert pf.present("right") is False and pf.sides["right"].echo is True


def test_her_real_bedtime_radar_sees_her_once_then_loses_her_for_an_hour():
    """Every night she really went to bed her radar saw her within a minute, then lost her for long stretches (up to
    42 min on 12-17). Seen once since her pad came on = her, for as long as the pad stays on."""
    pf, t, c = _settled({"left": True, "right": True})
    t, c = _feed(pf, t, 150, HIS, OFFSET, c0=c)           # her radar sees her getting in
    t, c = _feed(pf, t + 5, 60, HIS, OFFSET, c0=c + 1)
    assert pf.present("right") is True
    pf.prefer = {"right"}                                   # 3 min lying down: her night has started
    pf.radar["right"] = False
    _feed(pf, t + 5, 3600, HIS, OFFSET, c0=c + 1)
    assert pf.present("right") is True and pf.sides["right"].echo is False


def test_seen_at_bedtime_this_rule_never_fires_even_before_her_night_starts():
    pf, t, c = _settled({"left": True, "right": True})
    t, c = _feed(pf, t, 150, HIS, OFFSET, c0=c)
    pf.radar["right"] = False
    for _ in range(12):
        t, c = _feed(pf, t + 5, 300, HIS, OFFSET, c0=c + 1)
        assert "right" not in pf._unseen


def test_a_short_blip_off_the_pad_keeps_what_the_radar_saw():
    pf, t, c = _settled({"left": True, "right": True})
    t, c = _feed(pf, t, 150, HIS, OFFSET, c0=c)           # her radar sees her getting in
    t, c = _feed(pf, t + 5, 60, HIS, OFFSET, c0=c + 1)
    assert pf.present("right") is True
    pf.prefer = {"right"}                                   # 3 min lying down: her night has started
    pf.radar["right"] = False
    t, c = _feed(pf, t + 5, 600, HIS, OFFSET, c0=c + 1)
    t, c = _feed(pf, t + 5, 60, HIS, EMPTY, c0=c + 1)         # a minute off: turning over, a bathroom dash
    _feed(pf, t + 5, 600, HIS, OFFSET, c0=c + 1)
    assert pf.present("right") is True and pf.sides["right"].echo is False


def test_after_she_has_left_a_new_unseen_start_is_an_echo_again():
    pf, t, c = _settled({"left": True, "right": True})
    t, c = _feed(pf, t, 150, HIS, OFFSET, c0=c)           # her radar sees her getting in
    t, c = _feed(pf, t + 5, 60, HIS, OFFSET, c0=c + 1)
    assert pf.present("right") is True
    pf.prefer = {"right"}                                   # 3 min lying down: her night has started
    pf.radar["right"] = False
    pf.prefer = set()                                       # out of bed: her night no longer counts as in bed
    t, c = _feed(pf, t + 5, 300, HIS, EMPTY, c0=c + 1)        # gone 5 minutes
    _feed(pf, t + 5, 200, HIS, OFFSET, c0=c + 1)              # her pad lights up again, radar still sees nobody
    assert pf.present("right") is False and pf.sides["right"].echo is True


def test_a_heartbeat_clearly_apart_from_his_is_someone_else():
    pf, t, c = _settled({"left": True, "right": False})
    _feed(pf, t, 720, (0, 58, 14), (0, 80, 18), c0=c)
    assert pf.present("right") is True and pf.sides["right"].echo is False


def test_never_against_a_side_whose_night_is_running():
    pf, t, c = _settled({"left": True, "right": False}, prefer={"right"})
    _feed(pf, t, 600, HIS, OFFSET, c0=c)
    assert pf.present("right") is True and pf.sides["right"].echo is False


def test_never_on_an_away_or_pet_side_rule_of_its_own():
    for attr in ("away_sides", "pet_sides"):
        pf, t, c = _settled({"left": True, "right": False})
        setattr(pf, attr, {"right"})
        _feed(pf, t, 600, HIM, SILENT, c0=c)
        assert "right" not in pf._unseen


def test_no_radar_on_that_side_changes_nothing():
    pf, t, c = _settled({"left": True})
    _feed(pf, t, 600, HIM, SILENT, c0=c)
    assert pf.present("right") is True and pf.sides["right"].echo is False


def test_his_radar_saying_empty_too_changes_nothing():
    """Both radars empty: nothing says which pad has the person."""
    pf, t, c = _settled({"left": False, "right": False})
    _feed(pf, t, 600, HIM, SILENT, c0=c)
    assert pf.present("right") is True and pf.sides["right"].echo is False


def test_only_one_side_is_ever_the_echo():
    for radar in itertools.product((True, False, None), repeat=2):
        pf = PresenceFilter()
        pf.radar = {k: v for k, v in zip(("left", "right"), radar) if v is not None}
        _feed(pf, 1000.0, 600, SILENT, SILENT)
        assert not (pf.sides["left"].echo and pf.sides["right"].echo)


def test_two_people_getting_in_with_flickering_radars_neither_is_an_echo():
    """2026-12-12 23:48: both in bed, each radar catching its sleeper on and off, never 2 minutes straight."""
    pf = PresenceFilter()
    pattern = [(True, False), (True, True), (False, True), (True, True), (True, False), (False, True)]
    t, c = 1000.0, 1
    for k in range(40):
        l, r = pattern[k % len(pattern)]
        pf.radar = {"left": l, "right": r}
        t, c = _feed(pf, t + 5, 40, (0, 61, 14), (0, 72, 16), c0=c + 1)
        assert not pf._unseen, k
    assert pf.present("left") is True and pf.present("right") is True


def test_his_silent_pad_taken_for_the_copy_of_hers_is_put_right():
    """Nov: his pad lost his heartbeat and hers carried it, so the older rules made HIS pad the echo. His radar saw
    him, hers saw nobody: hers is the echo, his the real one."""
    pf = PresenceFilter()
    pf.radar = {"left": False, "right": True}
    t, c = _feed(pf, 1000.0, 600, (0, 63, 15), EMPTY)
    pf.sides["right"].echo = False
    t, c = _feed(pf, t + 5, 30, (0, 63, 15), (0, 63, 15), c0=c + 1)
    t, c = _feed(pf, t + 5, 600, (0, 63, 15), SILENT, c0=c + 1)
    assert pf.present("left") is False and pf.sides["left"].echo is True
    assert pf.present("right") is True and pf.sides["right"].echo is False
