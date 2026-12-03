"""The bed-and-watch comparison reads as words, not counters ("Bed: up 0x" was the old line)."""
from embertide.engine.compare import wakeups_line


def test_wake_ups_and_trips_out_of_bed_in_words():
    assert wakeups_line("Watch", 3, 0) == "In the night · Watch: woke 3 times · Bed: didn't get up"
    assert wakeups_line("Ring", 1, 2) == "In the night · Ring: woke once · Bed: got up 2 times"
    assert wakeups_line("Watch", 0, 1) == "In the night · Watch: no wake-ups · Bed: got up once"
