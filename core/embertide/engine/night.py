"""One person's night: when the side pre-conditions, when the rhythm starts (in bed, on their side, inside the
window), overrides, flashes, absences, and what temperature the side should be right now."""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from zoneinfo import ZoneInfo

from ..models import FlashSettings, Person, bed_range, clamp_to_bed
from .rhythm import LATE_WAIT_S, ResolvedNight, fitted_late, late_wait_room, next_phase, night_date, pick_rhythm, resolve, target_at


class NightNotRunning(ValueError):
    """"I'm up" while no night is running."""


@dataclass
class Flash:
    kind: str            # "hot" | "cold"
    start: float
    end: float
    target_c: float
    ease_s: float
    max_end: float
    source: str = "app"


@dataclass
class Override:
    set_ts: float
    until: str           # "next_phase" | "night"
    phase_id: str | None
    temp_c: float | None = None
    delta_c: float | None = None
    source: str = "app"
    end_ts: float | None = None   # a timer (e.g. a nap): the change ends here
    manual: bool = False          # the side was turned on by hand while the rhythm had it off


@dataclass
class NightState:
    key: str | None = None
    started: bool = False
    in_bed: float | None = None
    presence_since: float | None = None
    absent_since: float | None = None
    skip: bool = False
    skip_next: bool = False
    unknown_since: float | None = None   # when this side's presence became unknown     # "off tonight" pressed after this night already ended: applies to the coming night
    pause_until: float | None = None
    wake_override: float | None = None
    wake_by_hand: bool = False           # set from the app ("wake me at"): the phone's alarm doesn't move it
    wake_from_alarm: float | None = None # the alarm the wake currently follows
    wake_source: str | None = None       # "calendar" or "hand" when overridden in context
    home: bool | None = None
    flash: Flash | None = None
    override: Override | None = None
    state: str = "day"
    phase_id: str | None = None
    base_c: float | None = None
    target_c: float | None = None
    fan_pct: int | None = None           # what the fan should run at right now (beds that blow air); None = the bed's own choice
    started_by: str | None = None        # "presence" | "schedule" | "hand": how tonight's night started
    # started by hand while this side was empty (e.g. "Start anyway" on the away notification): the side gets ready and
    # the night's timeline waits at its start; it counts from getting in, confirmed like a start by getting in.
    # The button's time while waiting, else None. Getting in within HAND_GRACE_S of the button counts from the button
    hand_wait: float | None = None
    out_since: float | None = None       # when the current time out of bed began (absent_since, never moved by a restart)
    # a night given up early that waits to start again from the beginning: {"in_bed": the old anchor, "up_since": ...}
    reanchor: dict | None = None
    # in bed before the usual bedtime: when the night moved on from "Fall asleep" (a sign of sleep, or bedtime), and why
    sleep_at: float | None = None
    sleep_why: str | None = None
    # in bed at or after bedtime: None until "Deep" is due, "held" while it waits because they're still awake, "done"
    late_wait: str | None = None
    # lying in past the night's end: still in bed when the night ended, the wake target keeps running until they get up
    lie_in: bool = False
    lie_in_over: bool = False            # it ended (got up / cap): getting back in doesn't start another
    lie_in_off_since: float | None = None   # up during the lie-in: the side went off then; back in bed soon, it carries on
    # the night ended because the bed read empty ("got up"): since when it did. Seen in bed again soon after, the side
    # comes back on (see _back_in_bed); `back_on` while it is on for that reason (when that began)
    up_since: float | None = None
    back_on: float | None = None
    snoozed_until: float | None = None   # a later alarm after the followed one rang (a snooze or an extended alarm)
    alarms_seen: list = field(default_factory=list)  # later alarms the phone showed after the followed one rang, still in bed
    ended: bool = False                  # "I'm up": the night was ended by hand (the dial, the app, a watch)
    # the person's own phone / watch (the "phone:bedside" and "watch:me" votes): ever voted this night, since when
    # neither has, and whether the pad was empty for a while after that. Used only to end a lie-in (see _lie_in)
    personal_seen: bool = False
    personal_gone_since: float | None = None
    personal_gap: bool = False
    # out of bed as far as the bed can tell: since when their own bed radar has seen nobody either (None = it sees
    # them), and whether that has lasted, so that they really left. Used only while lying in (see _still_seen)
    radar_gone_since: float | None = None
    radar_gone: bool = False
    empty_on_since: float | None = None  # when target became non-None while nobody was present
    empty_off: bool = False              # empty-side cutoff tripped (suppresses target until user/presence resets)
    events: list[dict] = field(default_factory=list)

    def to_dict(self) -> dict:
        d = asdict(self)
        d.pop("events", None)
        return d


class NightEngine:
    def __init__(self, person: Person, tz: ZoneInfo) -> None:
        self.person = person
        self.tz = tz
        self.s = NightState()
        self.night: ResolvedNight | None = None
        self.busy_until: float | None = None       # set by the controller from calendar context
        self.last_present: bool | None = None      # presence at the last tick
        self.away = False                          # away for a while (engine/away.py), set by the controller each tick
        # settling in (controller._start_gate): False = the bed radar / phone don't back this side's presence yet, so
        # lying there doesn't start the night; None = no opinion (no radar), the usual start
        self.start_gate: bool | None = None
        # cold / warm room (engine/padlag.py), set by the controller each tick: the bedroom now, this side's learned
        # warm/cool speed, and "don't warm early" (a too warm tap lately)
        self.room_c: float | None = None
        self.pad_model: dict = {}
        self.hold_warm = False
        self.lead_s = 0.0                          # how early the coming change started (for the snapshot)
        # a sign that they are going to sleep, set by the controller each tick: (when, why) or None (engine/sleepsign.py)
        self.sleep_sign: tuple[float, str] | None = None
        self.awake: str | None = None              # what shows they're still awake: "moving", "light" or None
        self.quiet_since: float | None = None      # since when nothing has (a late night, _late_tick)
        self._not_live_since: float | None = None  # lying in with nothing live from the bed or their devices, since when
        self.pet_here = False                      # a pet on this side now or lately (PET_RECENT_S): movement may be the pet's
        # the person's own devices this tick, set by the controller: {"voting": the phone by the bed or the watch says
        # they are in bed, "disagree": the watch and the pad clearly don't match}; None = no information
        self.personal: dict | None = None
        # does the bed radar on this side see someone right now, set by the controller each tick (None = no radar, no
        # reading, or what it sees is taken for the pet)
        self.radar_sees: bool | None = None
        self.has_pet = True                        # a pet lives here (the controller knows; without one, assume so)

    # ---------- actions ----------
    def flash(self, kind: str, now: float, minutes: int | None = None, source: str = "app") -> Flash:
        cfg: FlashSettings = self.person.settings.hot_flash if kind == "hot" else self.person.settings.cold_flash
        base = self.s.base_c if self.s.base_c is not None else cfg.target_c
        target = cfg.target_c if not cfg.relative else base + (-cfg.delta_c if kind == "hot" else cfg.delta_c)
        dur = (minutes or cfg.duration_min) * 60
        self.s.empty_off, self.s.empty_on_since = False, None
        self.s.flash = Flash(kind, now, now + dur, round(target, 2), cfg.ease_min * 60, now + cfg.max_total_min * 60, source)
        self._ev(now, f"{kind}_flash", source=source, minutes=dur / 60, target_c=self.s.flash.target_c, phase=self.s.phase_id)
        return self.s.flash

    def extend_flash(self, now: float, minutes: int | None = None, source: str = "app") -> None:
        f = self.s.flash
        if not f or now >= f.end + f.ease_s:
            return
        cfg = self.person.settings.hot_flash if f.kind == "hot" else self.person.settings.cold_flash
        f.end = min(f.max_end, max(f.end, now) + (minutes or cfg.extend_min) * 60)
        self._ev(now, "flash_extended", until=f.end, source=source)

    def stop_flash(self, now: float, source: str = "app") -> None:
        if self.s.flash:
            # jump to the ease-back immediately
            self.s.flash.end = min(self.s.flash.end, now)
            self._ev(now, "flash_stopped", source=source)

    def adjust(self, now: float, *, delta_c: float | None = None, temp_c: float | None = None, until: str = "next_phase",
               source: str = "app", minutes: int | None = None) -> None:
        step, set_to = delta_c, temp_c
        self.s.empty_off, self.s.empty_on_since = False, None
        resumed = False
        if self.s.skip or (self.s.pause_until and now < self.s.pause_until):
            # pressing + or − while paused / off for the night means "I want my side back": resume, then apply the step
            self.s.skip, self.s.pause_until = False, None
            resumed = True
            self._ev(now, "tonight_resume", source=source, reason="adjusted while off")
        if self.s.skip_next:
            # ... and the same after "Off" was pressed once the night was over: that Off is for the coming night, and
            # turning the side back on takes it back (reported: the next night silently never ran)
            self.s.skip_next = False
            self._ev(now, "tonight_resume", source=source, reason="adjusted while off", coming=True)
        if resumed:
            # where the rhythm has the side now that it is back: without this the side still looked off, so a temperature
            # set while paused (a dial's knob, "set my side to 68") counted as a by-hand session and was dropped a moment
            # later when the rhythm took over, and a step was tied to no phase and stayed for the whole night
            self.tick(now, self.last_present, self.s.home)
        cur = self.s.override
        if delta_c is not None and cur and cur.delta_c is not None and cur.until == until:
            delta_c = cur.delta_c + delta_c
        if delta_c is not None and cur and cur.temp_c is not None and cur.until == until:
            temp_c, delta_c = cur.temp_c + delta_c, None
        # never past what the bed can do: Warmer at the top (or Cooler at the bottom) changes nothing, and nothing
        # piles up out of sight that the other button would first have to undo
        if temp_c is not None:
            temp_c = clamp_to_bed(temp_c)
        elif delta_c is not None and self.s.base_c is not None:
            lo, hi = bed_range()
            delta_c = round(max(lo - self.s.base_c, min(hi - self.s.base_c, delta_c)), 2)
        merged = cur is not None and step is not None and cur.until == until and cur.phase_id == self.s.phase_id
        # turned on by hand while the rhythm has the side off (a nap, an early night): it runs until the timer, or
        # until the rhythm itself starts, and never carries on into the night
        # off because of the rhythm, not the person (a side that was off or paused a moment ago was just resumed above)
        idle = self.s.base_c is None and self.s.state not in ("skipped", "paused")
        manual = (cur.manual if merged else False) or (idle and temp_c is not None)
        end_ts = now + minutes * 60 if minutes else (cur.end_ts if merged else None)
        self.s.override = Override(cur.set_ts if merged else now, until, self.s.phase_id, temp_c=temp_c, delta_c=delta_c,
                                   source=source, end_ts=end_ts, manual=manual)
        self._ev(now, "adjust", source=source, delta_c=step, temp_c=set_to, until=until, phase=self.s.phase_id,
                 total_delta_c=self.s.override.delta_c, total_temp_c=self.s.override.temp_c, minutes=minutes, manual=manual)

    def begin_here(self, now: float, present: bool | None) -> None:
        """The first use of a side that nobody had set up. Its night was never followed, so what was just pressed is put
        on top of where that night is now: a side without a day would drop it as something from before."""
        from dataclasses import replace
        from datetime import datetime
        self.s.key = night_date(datetime.fromtimestamp(now, self.tz)).isoformat()
        if self.s.started:                        # "start now" was pressed: that is where it is
            return
        o, f = self.s.override, self.s.flash
        self.s.override = self.s.flash = None
        self.tick(now, present)
        self.s.flash = f
        if o:
            self.s.override = replace(o, phase_id=self.s.phase_id, manual=self.s.base_c is None and o.temp_c is not None)

    def clear_override(self, now: float, source: str = "app") -> None:
        o = self.s.override
        self.s.override = None
        self.s.up_since, self.s.back_on = None, None      # turned off by hand: being in bed doesn't turn it on again
        if o and o.manual:
            # A side that was on by hand is being turned off (the watch, the widget, a notification button, the
            # keyboard all say "Turn off" for this): off means off, even mid-flash. Undoing a change during the night
            # is not this: the rhythm carries on there, and so does a flash.
            self._end_flash(now, source)
        self._ev(now, "adjust_cleared", source=source)

    def running(self) -> bool:
        """A night is under way that "I'm up" can end: started and not yet done. A side switched off or paused after the
        night began still counts, so ending it records the night (and lets the morning summary go out)."""
        s = self.s
        return bool(s.started and not s.ended and s.state in ("rhythm", "out_of_bed_hold", "out_of_bed", "paused", "skipped"))

    def end_night(self, now: float, source: str = "app", reason: str = "ended by hand") -> None:
        """End the CURRENT night now (up for the day): any lie-in stops, the side goes off, the night is recorded as done
        (engine tick). Tonight's night, `skip_next`, is not touched."""
        s = self.s
        if s.lie_in:
            self._ev(now, "lie_in_ended", reason=reason)
        s.lie_in, s.lie_in_over, s.lie_in_off_since, s.ended = False, True, None, True
        s.up_since, s.back_on = None, None
        s.skip, s.pause_until = False, None      # a pause or "off" pressed earlier mustn't hide the end (or hold the morning summary)
        self._end_flash(now, source)

    def tonight(self, now: float, action: str, minutes: int | None = None, source: str = "app") -> None:
        if action == "end":
            if not self.running():
                raise NightNotRunning("There is no night running to end right now.")
            self.end_night(now, source)
        elif action == "skip":
            if self.s.lie_in or (self.running() and self.night is not None and self.s.phase_id == "wake"):
                self.end_night(now, source, "off pressed")   # in the morning "off" means "I'm up", not "skip tonight"
                action = "end"
            elif self.night_over(now):
                again = self.s.skip_next
                self.s.skip_next = True              # this morning's night is over; "tonight" means the next one
                self.s.up_since = None               # ... and Off means off: still being in bed doesn't turn it back on
                o = self.s.override
                if o and o.manual:                   # ... but a side turned back on by hand after it ended goes off now
                    self.clear_override(now, source)
                    again = False
                again = again and not self._flash_on(now)
                self._end_flash(now, source)
                if again:
                    return                           # already off for the coming night and nothing was on: nothing new
            else:
                again = self.s.skip and not self._flash_on(now)
                self.s.skip = True
                self._end_flash(now, source)         # "off" means off, even mid-flash
                if again:
                    return                           # (a repeated Off, e.g. an automation sending it four times)
        elif action == "resume":
            self.s.skip, self.s.skip_next, self.s.pause_until = False, False, None
            self.s.empty_off, self.s.empty_on_since = False, None
            if self.s.started and self.s.state == "out_of_bed":
                # off after the out-of-bed hold (or the bed lost whoever was there): carry on with the night now. If the
                # side stays empty, the hold runs again and turns it off once more
                self.s.absent_since = now
        elif action == "start_now":
            self.s.skip, self.s.skip_next, self.s.started, self.s.in_bed = False, False, True, now
            self.s.hand_wait = now if self.last_present is False else None
            self.s.pause_until, self.s.ended, self.s.lie_in_over = None, False, False
            self.s.absent_since = self.s.out_since = None
            self.s.empty_off, self.s.empty_on_since = False, None
            self._began(now, "hand")
        elif action in ("pause", "delay"):
            self.s.pause_until = now + (minutes or 60) * 60
            self._end_flash(now, source)
        self._ev(now, f"tonight_{action}", minutes=minutes, source=source)

    def night_over(self, now: float) -> bool:
        """This night is finished (ended by hand, or past its end and nobody lying in): "Off" pressed now is about the
        coming night (`skip_next`), not this one."""
        if self.s.lie_in or (self.running() and self.night is not None and self.s.phase_id == "wake"):
            return False
        return bool(self.s.ended or (self.night is not None and now >= self.night.end))

    @property
    def off_tonight(self) -> bool:
        """The coming night (or the one under way) is switched off: "Off tonight" was pressed for it."""
        return bool(self.s.skip_next or (self.s.skip and self.s.state != "done"))

    def _flash_on(self, now: float) -> bool:
        f = self.s.flash
        return bool(f and now < f.end + f.ease_s)

    def _end_flash(self, now: float, source: str = "app") -> None:
        f = self.s.flash
        if f and now < f.end + f.ease_s:
            self.s.flash = None
            if now < f.end:                              # still running (not already stopped and easing back): note it once
                self._ev(now, "flash_stopped", reason="turned off", source=source)

    # ---------- the phone's alarm ----------
    ALARM_EARLIER_S = 4 * 3600         # an alarm up to 4 h before the planned wake moves it earlier
    ALARM_LATER_S = 3 * 3600           # and up to 3 h after (a later alarm set to sleep in) moves it later, until one rings

    HAND_GRACE_S = 15 * 60             # started by hand on an empty side: getting in this soon after counts from the button

    SNOOZE_S = 30 * 60                                   # a later alarm this soon after the first one rang = snooze

    def _wake_day(self, now: float):
        """(tonight's date, its planned wake) for following an alarm or the calendar, or None when it can't apply now:
        no rhythm, or last night still running past noon (a lie-in) while the date already says tonight."""
        from datetime import datetime
        d = night_date(datetime.fromtimestamp(now, self.tz))
        if self.night is not None and self.night.date != d:
            return None
        rhythm = pick_rhythm(self.person.rhythms, d)
        if rhythm is None:
            return None
        return d, resolve(rhythm, d, self.tz).wake

    def follow_alarm(self, now: float, alarm: float | None, reported: bool = False) -> bool:
        """Line tonight's wake up with the phone's next alarm (Settings: "Wake with my alarm"). Returns True when the
        wake moved. A wake set by hand in the app wins; an alarm far from tonight's planned wake is someone else's day.
        `reported`: the phone sent its next alarm lately. Then "no alarm" (None: none set, or the next one a day or more
        away) means the followed alarm was turned off before it rang, and the planned wake comes back. A phone that has
        gone quiet says nothing either way."""
        s = self.s
        if s.wake_by_hand or s.ended:
            return False
        fa = s.wake_from_alarm
        if not getattr(self.person.settings, "wake_with_alarm", True):
            if fa and now < fa and s.wake_override == fa:           # switched off: an alarm it followed lets go
                s.wake_override, s.wake_from_alarm, s.wake_source = None, None, None
                self._ev(now, "wake_alarm_cleared", was=fa, reason="setting off")
                return True
            return False

        def drop(**why) -> bool:
            # the followed alarm was turned off before it rang
            if s.wake_override == fa:
                s.wake_override, s.wake_from_alarm, s.wake_source = None, None, None
                self._ev(now, "wake_alarm_cleared", was=fa, **why)
                return True
            s.wake_from_alarm = None                 # the wake came from the calendar: keep it, forget the alarm
            return False
        if alarm is None:
            if reported and fa and now < fa:
                return drop(reason="no alarm")
            return False
        day = self._wake_day(now)
        if day is None or alarm <= now:
            return False
        planned = day[1]
        if not (planned - self.ALARM_EARLIER_S <= alarm <= planned + self.ALARM_LATER_S):
            # the alarm this wake came from was turned off before it rang (the phone's next alarm is now a later,
            # other day's one): back to the planned wake, so sleeping in really is sleeping in. An earlier odd alarm
            # (a 3 AM reminder) means nothing about the morning one, which is still set.
            if fa and now < fa < alarm:
                return drop(planned=planned)
            return False
        if fa == alarm:
            return False
        morning = s.wake_override if s.wake_override is not None else planned
        if morning <= now and alarm > morning:
            # the wake already came (the followed alarm rang, or the planned wake passed): the morning has begun and
            # the wake holds. A later alarm the phone shows meanwhile is a snooze or a backup alarm, never a reason to
            # push the wake later: that put the side back into its night phases, so getting up was read as a trip to
            # the bathroom and the side kept running (and the phone's next alarm flipped between the snooze and the
            # backup alarm, 2026-11-27). Staying in bed is the lie-in's job. Only a NEW alarm, set after they got up
            # (the night over), followed once they lie back down, means going back to bed.
            up = s.state == "done" or s.lie_in_over
            if not up or alarm in s.alarms_seen or not self.last_present:
                if not up and alarm not in s.alarms_seen:
                    s.alarms_seen = (s.alarms_seen + [alarm])[-12:]
                if fa and fa <= now and alarm <= fa + self.SNOOZE_S and s.snoozed_until != alarm:
                    s.snoozed_until = alarm
                    self._ev(now, "alarm_snoozed", until=alarm, alarm=fa)
                return False
            s.alarms_seen = []
        elif s.wake_source == "calendar" and s.wake_override is not None and alarm > s.wake_override:
            s.wake_from_alarm = alarm                # an early start in the calendar already wakes them earlier
            return False
        s.wake_override, s.wake_from_alarm, s.wake_source = alarm, alarm, None
        self._ev(now, "wake_from_alarm", wake=alarm, planned=planned)
        return True

    # ---------- an early start in the calendar ----------
    CALENDAR_LEAD_S = 45 * 60          # warm wake this long before the first event (the app's "Wake up earlier" button)

    def follow_calendar(self, now: float, early_start: float | None) -> bool:
        """Move tonight's wake earlier for an early first event tomorrow morning (the phone's or an HA calendar),
        Settings: "Wake earlier for early events". Only ever earlier than the wake it would otherwise have (an earlier
        alarm wins), at most ALARM_EARLIER_S before the planned wake, and never once the morning has begun. A wake set
        by hand wins. When the event goes away (or the setting is switched off) before the wake, the wake goes back to
        the alarm's, if one is followed, or the planned one."""
        s = self.s
        if s.wake_by_hand or s.ended or s.lie_in or s.lie_in_over or s.state == "done":
            return False
        day = self._wake_day(now)
        if day is None:
            return False
        planned = day[1]
        if (s.wake_override if s.wake_override is not None else planned) <= now:
            return False                                 # the morning has begun: the wake stays where it came
        cur = s.wake_override if s.wake_source == "calendar" else None
        # the wake without the calendar: the followed alarm's, or the planned one
        fa = s.wake_from_alarm if (s.wake_from_alarm and s.wake_from_alarm > now
                                   and (cur is not None or s.wake_override == s.wake_from_alarm)) else None
        base = fa or planned
        on = getattr(self.person.settings, "wake_with_calendar", True)
        want = early_start - self.CALENDAR_LEAD_S if (early_start and on) else None
        if want is not None and now < want and planned - self.ALARM_EARLIER_S <= want < base - 60:
            if cur is not None and abs(cur - want) < 60:
                return False
            s.wake_override, s.wake_source = want, "calendar"
            self._ev(now, "wake_from_calendar", wake=want, event=early_start, planned=planned)
            return True
        if cur is not None:                              # the event went away or moved later, or the setting was turned off
            s.wake_override, s.wake_source = fa, None
            if fa is None:
                s.wake_from_alarm = None
            self._ev(now, "wake_calendar_cleared", was=cur)
            return True
        return False

    # ---------- lying in ----------
    # the wake target runs on while they're still in bed (getting up ends it: LIE_IN_UP_S, LIE_IN_BACK_S), up to this long past the
    # night's end only as a safety net for a sensor stuck on "occupied" (2026-11-15: a 45-minute cap turned the side off
    # at 10:30 while its sleeper was still asleep until 11:42)
    LIE_IN_MAX_S = 4 * 3600
    # ... but only on live evidence (the bed strip reading them, or their watch/phone): with nothing but a frozen
    # "occupied" left behind (a broker down, the pad dead) it stops this long past the end, as before
    LIE_IN_FROZEN_S = 45 * 60
    # ... and only once the live evidence has been missing this long in a row: a reading that drops out for a few
    # seconds (the strip's clock standing still for one poll) is not "nothing live" (reported: a lie-in ended at 9:17
    # on such a dropout with its sleeper still in bed, and the side went off)
    LIE_IN_FROZEN_GRACE_S = 5 * 60
    LIE_IN_AFTER_ALARM_S = 15 * 60
    # out of bed this long: the side goes off (short: it must not heat an empty bed). The person's own number of
    # minutes, if they set one (settings.lie_in_up_min), takes its place
    LIE_IN_UP_S = 3 * 60
    # ... and it is not over yet: back in bed within this long after that, the wake temperature carries on (the
    # bathroom, a look at a child). Still out when it has passed: they got up, the night is done
    LIE_IN_BACK_S = 15 * 60
    LIE_IN_UP_SNOOZE_S = 10 * 60  # while a snoozed alarm is still to come, the side stays on through a longer break
    # ... and while their own bed radar still sees them: then the strip has lost them, they are not up. In real nights
    # it kept seeing them through gaps of 6 to 32 minutes, and mostly saw nobody on mornings they really got up.
    # Not for longer than this, so that a radar stuck on "someone" can't keep an empty bed warm
    LIE_IN_SEEN_S = 30 * 60
    LIE_IN_RADAR_BREAK_S = 60     # the radar seeing nobody this long means they left; a shorter blink doesn't

    def _track_radar(self, now: float) -> None:
        s = self.s
        if s.absent_since is None:
            s.radar_gone_since, s.radar_gone = None, False
        elif self.radar_sees:
            s.radar_gone_since = None
        else:
            s.radar_gone_since = s.radar_gone_since or now
            if now - s.radar_gone_since >= self.LIE_IN_RADAR_BREAK_S:
                s.radar_gone = True

    def _still_seen(self, now: float) -> bool:
        """The bed reads empty, but their own radar has seen them ever since (for LIE_IN_SEEN_S at most)."""
        s = self.s
        return (s.absent_since is not None and not s.radar_gone and self.radar_sees is not None
                and now - s.absent_since < self.LIE_IN_SEEN_S)

    def _lie_in_up_s(self, now: float) -> float:
        own = getattr(self.person.settings, "lie_in_up_min", None)
        up = own * 60 if own else self.LIE_IN_UP_S
        if self._still_seen(now):
            up = max(up, self.LIE_IN_SEEN_S)
        sn = self.s.snoozed_until
        return max(up, self.LIE_IN_UP_SNOOZE_S) if sn and now < sn + self.LIE_IN_AFTER_ALARM_S else up

    # The person's phone (by the bed) and watch (matching the pad's heart rate) both stop vouching for this side, after
    # having done so earlier in the night, while something stays on the pad (a dog on the warm side: the pad still reads
    # "occupied" with a heart rate and the radar keeps seeing it). From a real night's trace: the phone vote dropped out
    # and the watch vote dropped out when the person walked away (they vanish, they do not vote 0); the pad was empty
    # ~9 min, then the dog got on (pad hr 49-70, jumping about; the watch's last reading frozen at 61, state "unsure",
    # no usable diff). While asleep and present the personal votes also drop for 5-10 min at a time (watch batches),
    # so "gone" alone is not enough: the pad must also have been empty for LIE_IN_GAP_S, or the watch and pad
    # clearly disagree. Without any phone/watch signal earlier, nothing here applies.
    # It is about something lying there that isn't them. While the pad reads empty the usual minutes count, as for
    # everyone else (reported: a lie-in ended a minute after the strip lost its sleeper, whose phone was in their hand
    # and whose watch was between two batches); a gap their radar saw them through is no departure; and whoever lies
    # down after a real one gets a few minutes for the watch or phone to say it is them again (the bathroom). Without a
    # pet in the household only a watch that clearly disagrees counts.
    LIE_IN_PERSONAL_GONE_S = 3 * 60   # both personal votes absent (or 0) this long
    LIE_IN_GAP_S = 60                 # the pad empty at least this long after they dropped out
    LIE_IN_PERSONAL_BACK_S = 10 * 60  # someone on the pad again this long with neither speaking for them

    def _someone_else(self, now: float, present: bool | None) -> bool:
        s = self.s
        if (present is False or not s.personal_seen or s.personal_gone_since is None
                or now - s.personal_gone_since < self.LIE_IN_PERSONAL_GONE_S):
            return False
        if (self.personal or {}).get("disagree"):
            return True
        return (s.personal_gap and self.has_pet and s.presence_since is not None
                and now - s.presence_since >= self.LIE_IN_PERSONAL_BACK_S)

    def _lie_in(self, now: float, n: ResolvedNight, present: bool | None, active: float | None, away: bool) -> bool:
        """Past the night's end but still in bed: keep the wake target going until they get up. Needs positive presence
        when the night ends; unknown presence, away, an empty side: the night ends on time as always."""
        s = self.s
        if not s.started or s.skip or away or now < n.end or (s.pause_until and now < s.pause_until) or s.lie_in_over:
            self._not_live_since = None                  # (not lying in: an old count never carries into the next one)
            s.lie_in_off_since = None
            return False
        live = getattr(self, "live_in_bed", True)       # (engines driven without a controller: tests, tools)
        since = None if live else (self._not_live_since or now)
        self._not_live_since = since
        cap = n.end + self.LIE_IN_MAX_S
        if since is not None and now - since >= self.LIE_IN_FROZEN_GRACE_S and now >= n.end + self.LIE_IN_FROZEN_S:
            cap = now                                    # nothing live says they're there: end it as before
        if not s.lie_in:
            # seen empty only just now (the pad reads empty for a few seconds a dozen times a night; a turn onto the
            # other side): that is not "up" yet, as anywhere else in the night, so the answer waits a few minutes.
            # (Decided on that one reading, the lie-in never started: the side went off under someone asleep until ten.)
            # Nor is it while their own radar still sees them.
            if (present is False and s.absent_since is not None and now < cap
                    and (self._still_seen(now) or now - s.absent_since < min(self._lie_in_up_s(now), self.LIE_IN_UP_S))):
                return True
            if not (present or active is not None) or now >= cap:
                s.lie_in_over = True
                if present is False and now < cap:
                    s.up_since = s.absent_since
                return False
            s.lie_in = True
            s.personal_gap = False                       # only a departure DURING the lie-in counts (a dead watch earlier
            if s.personal_gone_since is not None:        # in the night must not end it the moment it starts)
                s.personal_gone_since = now
            self._ev(now, "lie_in_started", end=n.end, until=cap)
        out = None if s.absent_since is None else now - s.absent_since
        if out is None:
            if s.lie_in_off_since is not None:
                self._ev(now, "lie_in_resumed")                           # back in bed: the wake temperature again
            s.lie_in_off_since = None
        elif s.lie_in_off_since is None and out >= self._lie_in_up_s(now):
            s.lie_in_off_since = now                                      # the side goes off (tick: "out_of_bed")
            self._ev(now, "lie_in_paused", up_since=s.absent_since)
        # (the time to come back runs from when the side went off, whatever a snooze did to the minutes before that)
        gone = s.lie_in_off_since is not None and now - s.lie_in_off_since >= self.LIE_IN_BACK_S
        if now >= cap or gone:
            up_since = s.absent_since if now < cap else None
            s.lie_in, s.lie_in_over, s.lie_in_off_since = False, True, None
            s.up_since = up_since
            self._ev(now, "lie_in_ended", reason="cap" if now >= cap else "got up", **({"up_since": up_since} if up_since else {}))
            return False
        if self._someone_else(now, present):
            s.lie_in, s.lie_in_over, s.lie_in_off_since = False, True, None
            self._ev(now, "lie_in_ended", reason="your phone and watch left the bed")
            return False
        return True

    # ---------- back in bed after "got up" ----------
    # The bed strip sometimes loses someone who is still lying there, for half an hour and more (52 real nights: ten
    # times, mostly 25-40 minutes, with nothing in its readings beforehand that tells it from getting up; reported: a
    # lie-in ended on 48 minutes of "empty" with its sleeper in bed). Getting up and being lost look the same, so the
    # side still goes off and the night still ends. But it is no longer final: seen in bed again within LIE_IN_AGAIN_S
    # of leaving, and staying LIE_IN_AGAIN_STAY_S, the side comes back on at the wake temperature, as it does when the
    # strip finds someone again during the night. It goes off when they leave (the lie-in's own minutes), at the
    # lie-in's limit, or at noon. Never after "I'm up", Off, or a side turned off by hand.
    LIE_IN_AGAIN_S = 60 * 60
    LIE_IN_AGAIN_STAY_S = 5 * 60

    def _back_in_bed(self, now: float, n: ResolvedNight, present: bool | None, away: bool) -> None:
        s = self.s
        if s.back_on is not None:
            o = s.override
            gone = present is False and s.absent_since is not None and now - s.absent_since >= self._lie_in_up_s(now)
            # nothing says whether anyone is there any more (the strip silent or frozen): not kept on blind
            blind = present is None and s.unknown_since is not None and now - s.unknown_since >= self.LIE_IN_FROZEN_GRACE_S
            if not (o and o.manual and o.set_ts == s.back_on):
                s.back_on = None                             # set anew by hand, or its time ran out: no longer ours
            elif gone or blind:
                s.override, s.back_on, s.up_since = None, None, s.absent_since if gone else None
                self._ev(now, "back_in_bed_ended", **({"up_since": s.absent_since} if gone else {"reason": "no reading"}))
            return
        if s.up_since is None:
            return
        from datetime import datetime, time, timedelta
        noon = datetime.combine(n.date + timedelta(days=1), time(12), self.tz).timestamp()    # the day changes there
        until = min(n.end + self.LIE_IN_MAX_S, noon)
        if now >= until or now - s.up_since > self.LIE_IN_AGAIN_S + self.LIE_IN_AGAIN_STAY_S or away or s.ended:
            s.up_since = None
            return
        if (not present or s.presence_since is None or s.presence_since - s.up_since > self.LIE_IN_AGAIN_S
                or now - s.presence_since < self.LIE_IN_AGAIN_STAY_S or s.override or s.flash or s.skip_next):
            return
        temp, _ = target_at(n, n.end - 1)                    # what the lie-in ran at
        if temp is None:
            return
        # like a side turned on by hand in the morning, so Warmer, Cooler and "Turn off" work on it as they do there
        s.override = Override(now, "next_phase", None, temp_c=clamp_to_bed(temp), source="back in bed", end_ts=until, manual=True)
        s.back_on = now
        s.empty_off, s.empty_on_since = False, None
        self._ev(now, "back_in_bed", temp_c=s.override.temp_c, up_since=s.up_since, until=until)

    def _track_personal(self, now: float, present: bool | None) -> None:
        s, pv = self.s, self.personal
        if pv is None or not s.started:
            return
        if pv.get("voting"):
            s.personal_seen, s.personal_gone_since, s.personal_gap = True, None, False
        elif s.personal_seen:
            s.personal_gone_since = s.personal_gone_since or now
            if (present is False and s.absent_since is not None and now - s.absent_since >= self.LIE_IN_GAP_S
                    and not self._still_seen(now)):
                s.personal_gap = True

    # ---------- tick ----------
    # Empty-bed safety cutoff: turn off a side heated/cooled for 2 hours with nobody on it (outside guest mode /
    # pre-conditioning, and never during the first 30 minutes of a hot/cold flash).
    EMPTY_SIDE_CUTOFF_S = 2 * 3600
    EMPTY_FLASH_GRACE_S = 30 * 60

    def tick(self, now: float, present: bool | None, home: bool | None = None, active: float | None = None) -> float | None:
        """`active` = since when the people in bed have been awake and moving (engine/active.py), else None."""
        self.last_present = present                # follow_alarm reads it on the next tick (back in bed after getting up?)
        from datetime import date, datetime
        dt = datetime.fromtimestamp(now, self.tz)
        d = night_date(dt)
        key = d.isoformat()
        if key != self.s.key:
            # Keep the running night past noon until it finishes (ended, state == "done", or past the lie-in cap),
            # rather than wiping a late-ending night or active lie-in at 12:00.
            keep_prev = False
            open_night = self.s.key is not None and self.s.started and not self.s.ended and self.s.state != "done"
            prev_n = None
            if open_night:
                prev_d = date.fromisoformat(self.s.key)
                prev_n = self.night
                if prev_n is None or prev_n.date != prev_d:
                    prev_rh = pick_rhythm(self.person.rhythms, prev_d)
                    prev_n = self._resolve(prev_rh, prev_d) if prev_rh else None
                if prev_n is not None and now < prev_n.end + self.LIE_IN_MAX_S:
                    keep_prev = True
                    d, key = prev_d, self.s.key
            if not keep_prev:
                closing: list[tuple] = []
                if open_night and prev_n is not None:
                    # still open when its day is over (a lie-in that reached its limit after noon, or the server was
                    # off since the night): close it here, or nothing ever does and its summary stays "in progress".
                    # Noted at the time it was over, which can be long before now, not inside the coming night.
                    at = min(now, prev_n.end + self.LIE_IN_MAX_S)
                    if self.s.lie_in:
                        closing.append((at, "lie_in_ended", {"reason": "cap"}))
                    closing.append((at, "night_done", {"end": prev_n.end}))
                keep_flash, skip_next = self.s.flash, self.s.skip_next
                keep_override, keep_empty = None, None
                if self.s.key is not None and self.s.override and self.s.override.manual and self.s.state == "done":
                    prev_d = date.fromisoformat(self.s.key)
                    if (d - prev_d).days == 1:
                        prev_n = self.night if (self.night is not None and self.night.date == prev_d) else None
                        if prev_n is None:
                            prev_rh = pick_rhythm(self.person.rhythms, prev_d)
                            prev_n = self._resolve(prev_rh, prev_d) if prev_rh else None
                        if self._morning_manual(self.s.override, prev_n):
                            keep_override, keep_empty = self.s.override, self.s.empty_on_since
                self.s = NightState(key=key, flash=keep_flash, override=keep_override, empty_on_since=keep_empty,
                                    skip=skip_next or (self.s.key is None and self.s.skip))
                for at, kind, data in closing:         # (noted on the new state: it is the one that gets stored)
                    self._ev(at, kind, **data)
        self.s.home = home                               # None = unknown (no devices, no manual switch)
        rhythm = pick_rhythm(self.person.rhythms, d)
        if rhythm is None:
            self.s.state, self.s.target_c, self.s.fan_pct = "no_rhythm", None, None
            return None
        sched = rhythm.schedule
        n = self._resolve(rhythm, d)
        self.night = n
        if self._given_up_early(now, n, sched, present, active):
            # back in bed after giving the night up early (a false start in the evening): it starts again from the
            # beginning, through the same start as a first one, instead of resuming hours along its timeline
            self._start_again(now)
            n = self._resolve(rhythm, d)
            self.night = n

        # presence bookkeeping
        if active is not None:
            # awake and moving, not sleeping yet: a night that hasn't started waits until they settle; one that only
            # just started keeps its "Fall asleep" phase from moving on; nobody counts as out of bed (they may be on
            # the other side)
            if not self.s.started:
                self.s.presence_since = None
            elif self.s.in_bed is not None and self.s.in_bed >= active - 900 and now > self.s.in_bed:
                self.s.in_bed = now
            self.s.absent_since = self.s.out_since = None
            self.s.empty_on_since, self.s.empty_off = None, False
        elif present:
            self.s.presence_since = self.s.presence_since or now
            self.s.absent_since = self.s.out_since = None
            self.s.empty_on_since, self.s.empty_off = None, False
        elif present is False:
            self.s.presence_since = None
            if self.s.started:
                if self.s.absent_since is None:
                    self.s.out_since = now
                self.s.absent_since = self.s.absent_since or now
        if self.s.hand_wait is not None and (not self.s.started or self.s.ended or self.s.state == "done"):
            self.s.hand_wait = None
        if self.s.hand_wait is not None:
            pressed = self.s.hand_wait
            if present and self.s.presence_since is not None and now - self.s.presence_since >= confirm_min(self.person, sched) * 60:
                self.s.hand_wait = None
                if self.s.presence_since - pressed > self.HAND_GRACE_S:
                    # got in well after a start by hand: the night counts from getting in, not from the button
                    self.s.in_bed = self.s.presence_since
                    self.s.absent_since = self.s.out_since = None
                    self.s.sleep_at = self.s.sleep_why = self.s.late_wait = None
                    self._ev(now, "rhythm_started", in_bed=self.s.in_bed, after_hand=True)
                    n = self._resolve(rhythm, d)
                    self.night = n
            elif not present and active is None and now - pressed > self.HAND_GRACE_S:
                self.s.in_bed = now                      # still nobody there: the timeline stays at its start
                n = self._resolve(rhythm, d)
                self.night = n
        away = bool(getattr(self, "away", False))      # away for a while (engine/away.py): nothing starts it
        if (not self.s.started and not away and self.start_gate is not False and sched.start_on_presence and present
                and self.s.presence_since
                and n.window_start <= now < n.wake - 3600 and now - self.s.presence_since >= confirm_min(self.person, sched) * 60):
            # earliest start = window_start; after window_end the empty side stops pre-conditioning, but getting in still
            # starts the night (a 2:40 AM arrival should get a working bed), up to an hour before wake
            self.s.started, self.s.in_bed = True, max(self.s.presence_since, n.window_start)
            self.s.sleep_at = self.s.sleep_why = self.s.late_wait = None
            late = fitted_late(rhythm, d, self.tz, self.s.in_bed, self.s.wake_override)
            self._ev(now, "rhythm_started", in_bed=self.s.in_bed, **({"fitted": True} if late else {}),
                     **({"restarted": True} if self.s.reanchor else {}))
            self._began(now, "presence")
            n = self._resolve(rhythm, d)
            self.night = n
            o = self.s.override
            if o and o.until == "next_phase":
                # a change made while settling in is meant for the night you're starting, not the phase that just ended
                _, ph = target_at(n, now)
                o.phase_id = ph.id if ph else o.phase_id
        if not self.s.started and not away and not sched.start_on_presence and n.bedtime <= now < n.end:      # (one that is over never starts)
            self.s.started, self.s.in_bed = True, n.bedtime
            self._began(now, "schedule")
        if present is None and active is None:
            self.s.unknown_since = self.s.unknown_since or now
        else:
            self.s.unknown_since = None
        busy = getattr(self, "busy_until", None)
        if (not self.s.started and not away and sched.start_on_presence and self.s.home is not False and now >= n.bedtime
                and self.s.unknown_since is not None and now - self.s.unknown_since >= 600 and now < n.wake - 3600
                and not (busy and now < busy)):              # out at a late event: wait for it (plus travel) to end
            # the bed can't tell us whether anyone is in this side (sensor silent or frozen): don't leave the person
            # with a cold or warm bed all night, fall back to the schedule
            self.s.started, self.s.in_bed = True, n.bedtime
            n = resolve(rhythm, d, self.tz, in_bed=self.s.in_bed, wake=self.s.wake_override)
            self.night = n
            self._ev(now, "rhythm_started", in_bed=self.s.in_bed, reason="no presence data, started on schedule",
                     **({"restarted": True} if self.s.reanchor else {}))
            self._began(now, "schedule")
        n = self._sleep_tick(now, rhythm, d, n, present, active)

        self._track_radar(now)
        self._track_personal(now, present)
        s_ended = self.s.ended
        base: float | None
        phase = None
        fan: int | None = None                           # the fan's speed of the phase whose temperature runs
        if self.s.skip and self.s.started and now >= n.end and not self.s.lie_in:
            state, base = "done", None                   # switched off during the night: it still ends at its end
        elif self.s.skip:
            state, base = "skipped", None
        elif self.s.pause_until and now < self.s.pause_until:
            state, base = "paused", None
        elif s_ended or (now >= n.end and not self._lie_in(now, n, present, active, away)):
            state, base = "done", None
        elif away:
            state, base = "away", None
        elif self.s.started:
            if self.s.lie_in and self.s.lie_in_off_since is not None and now >= n.end:
                state, base = "out_of_bed", None         # up during a lie-in (see _lie_in): off until they're back
            elif self.s.absent_since and now - self.s.absent_since > sched.absent_hold_min * 60 and self._short_start(now, n, sched):
                # up soon after the night started (a pet that started it, a short rest in the evening), still inside the
                # bedtime window: keep the side ready for bed at the getting-in temperature instead of turning it off.
                # Coming back follows the usual rules (back within the hour resumes, later starts afresh)
                state = "out_of_bed_hold"
                base, held = target_at(n, self.s.in_bed + 1)        # what getting in feels like ("Fall asleep")
                phase = None              # no part of the night is running: a change made now is for the night ahead
                fan = held.fan_pct if held else None
            elif self.s.absent_since and now - self.s.absent_since > sched.absent_hold_min * 60:
                state, base = "out_of_bed", None
            else:
                base, ph = target_at(n, min(now, n.end - 1))     # past the end (lying in): the wake phase carries on
                phase = ph.id if ph else None
                fan = ph.fan_pct if ph else None
                state = "out_of_bed_hold" if self.s.absent_since else "rhythm"
                base = self._lead(n, now, base, ph)
        elif now < n.precool - self._precool_lead(n):
            state, base = "day", None
        elif self.s.home is False:
            state, base = "away", None
        elif now > n.window_end + sched.absent_hold_min * 60:
            state, base = "missed", None
        else:
            state, base = "waiting", n.phases[0].temp_c if n.phases else None
            phase = n.phases[0].id if n.phases else None
            fan = n.phases[0].fan_pct if n.phases else None

        if state == "waiting" and self.s.state != "waiting":
            self.s.empty_off, self.s.empty_on_since = False, None   # a cutoff from the afternoon doesn't stop pre-conditioning
        if state == "done" and self.s.state != "done" and self.s.started:
            # when the night really ended (the alarm can move it before the schedule's end): the summary counts
            # getting up only until here
            self._ev(now, "night_done", end=min(n.end, now), **({"by_hand": True} if self.s.ended else {}))
        just_done = state == "done" and self.s.state != "done"      # a flash started after that is wanted: back in bed for a while
        self.s.state, self.s.phase_id, self.s.base_c = state, phase, base
        if state in ("out_of_bed", "away") or just_done:
            self._end_flash(now, "away" if state == "away" else "system")
        if state == "done" and self.s.started and (self.s.up_since is not None or self.s.back_on is not None):
            self._back_in_bed(now, n, present, away)
        elif state != "done":
            self.s.up_since, self.s.back_on = None, None
        target = base

        o = self.s.override
        if o and o.end_ts is not None and now >= o.end_ts:
            self.s.override = o = None
            self._ev(now, "adjust_ended", reason="timer")
        if o and o.manual and base is not None:
            self.s.override = o = None                   # the rhythm has started: it takes over from the by-hand session
            self._ev(now, "adjust_ended", reason="rhythm started")
        if o and o.manual:
            # a by-hand session never runs past the rhythm's start, even when the rhythm doesn't take over (away,
            # missed, no presence): without this it kept an empty side running until the noon day change
            end = self.override_end(n)
            if end is not None and now >= end:
                self.s.override = o = None
                self._ev(now, "adjust_ended", reason="rhythm start passed")
        if o:
            if o.until == "next_phase" and phase is not None and o.phase_id is not None and phase != o.phase_id:
                self.s.override = o = None
            elif base is not None:
                target = o.temp_c if o.temp_c is not None else base + (o.delta_c or 0)
            elif o.manual and o.temp_c is not None and (
                state not in ("skipped", "paused", "out_of_bed", "done", "away", "missed")
                or self._morning_manual(o, n)
            ):
                # only a by-hand "turn my side on" fills the time the rhythm has the side off (off/paused/inactive
                # states always win, except a session started after the night is done); a temperature set DURING the
                # night or while out of bed never keeps an empty side running
                target = o.temp_c

        f = self.s.flash
        if f:
            if now < f.end:
                target = f.target_c
            elif now < f.end + f.ease_s and target is not None:
                frac = (now - f.end) / f.ease_s
                target = f.target_c + (target - f.target_c) * frac
            elif now < f.end + f.ease_s and target is None:
                target = None
            else:
                self.s.flash = None

        # Empty-bed safety cutoff lives in NightEngine.tick() because fused presence, absence tracking, flashes,
        # and event emission live here, while guest mode runs in Controller._guest_tick() and is excluded automatically.
        # Skip pre-conditioning ("waiting"), which intentionally waits through the bedtime window for a late arrival.
        if self.s.empty_off:
            target = None
        elif (present is False and target is not None and state != "waiting"
              and not (self.s.override and self.s.override.manual and self.s.override.end_ts)):
            # (a by-hand session with a timer the person chose runs its timer: "left on?" reminds them about it)
            if self.s.empty_on_since is None:
                # once the night is over, a side turned on by hand counts as empty from now (as in the afternoon), not
                # from getting up: otherwise a morning Turn on more than two hours after getting up went off at once
                self.s.empty_on_since = (self.s.absent_since if (self.s.started and self.s.absent_since is not None
                                                                 and state != "done") else now)
            flash_grace = bool(self.s.flash and now - self.s.flash.start < self.EMPTY_FLASH_GRACE_S)
            if not flash_grace and now - self.s.empty_on_since >= self.EMPTY_SIDE_CUTOFF_S:
                target = None
                self.s.empty_off = True
                if self.s.override and self.s.override.manual:
                    self.s.override = None
                if self.s.flash:
                    self.s.flash = None
                self._ev(now, "empty_side_off", state=state, empty_s=round(now - self.s.empty_on_since))
        else:
            self.s.empty_on_since = None

        self.s.target_c = None if target is None else clamp_to_bed(target)    # what the bed itself can do
        # the fan's speed goes with the phase's own temperature: a side that is off, a by-hand session outside the rhythm
        # and a flash (also while it eases out) leave the fan to the bed
        self.s.fan_pct = fan if (target is not None and base is not None and not self.s.flash) else None
        return self.s.target_c

    # ---------- a night given up early starts again ----------
    # Lying down briefly in the evening (testing a sensor, a short rest) starts the night and anchors the rhythm there.
    # Getting up and staying up means that start was false: when they come back the night starts again from the
    # beginning instead of resuming hours along (straight into "Deep", the cool "Fall asleep" skipped). A night that
    # was really under way (a 3 AM hour up after hours asleep) resumes as always.
    REANCHOR_AWAY_S = 60 * 60          # out of bed (as the bed saw it) at least this long without a break
    REANCHOR_IN_BED_S = 45 * 60        # and they'd got up within this long of the night's start
    REANCHOR_EVENING_IN_BED_S = 90 * 60  # or within this long, when they got up before their usual bedtime
    REANCHOR_BEFORE_WAKE_S = 2 * 3600  # never in the last 2 h before wake

    def _given_up_early(self, now: float, n: ResolvedNight, sched, present: bool | None, active: float | None) -> bool:
        s = self.s
        if not (s.started and not s.ended and s.started_by == "presence" and sched.start_on_presence and s.in_bed is not None
                and s.absent_since is not None):
            return False
        if not (present or active is not None) or getattr(self, "away", False):
            return False                              # not back (yet), or away: nothing starts
        if now - s.absent_since < self.REANCHOR_AWAY_S or now >= n.wake - self.REANCHOR_BEFORE_WAKE_S:
            return False
        left = s.out_since if s.out_since is not None else s.absent_since
        stayed = left - s.in_bed                      # from the night's start until they got up, short trips included
        return stayed < self.REANCHOR_IN_BED_S or (left < n.bedtime and stayed < self.REANCHOR_EVENING_IN_BED_S)

    def _short_start(self, now: float, n: ResolvedNight, sched) -> bool:
        """The side is empty and the night had only just started when they got up (the same short stays as
        _given_up_early), still inside the bedtime window and not in the last hours before wake (2026-11-15: a dog
        started the night at 00:01, moved to the other side at 00:22, and the side went off at 00:53 instead of staying
        ready for bed)."""
        s = self.s
        if not (s.started and not s.ended and s.started_by == "presence" and sched.start_on_presence and s.in_bed is not None
                and s.absent_since is not None) or getattr(self, "away", False):
            return False
        if now >= n.window_end or now >= n.wake - self.REANCHOR_BEFORE_WAKE_S:
            return False
        if now < n.bedtime - sched.precool_lead_min * 60:
            return False                                 # not yet the time the side gets ready on a normal evening
        left = s.out_since if s.out_since is not None else s.absent_since
        stayed = left - s.in_bed
        return stayed < self.REANCHOR_IN_BED_S or (left < n.bedtime and stayed < self.REANCHOR_EVENING_IN_BED_S)

    def _start_again(self, now: float) -> None:
        s = self.s
        s.reanchor = {"in_bed": s.in_bed, "up_since": s.out_since if s.out_since is not None else s.absent_since}
        o = s.override
        if o and o.until == "next_phase" and not o.manual and o.phase_id is not None:
            # made for a phase of the night that was given up: that phase is over
            s.override = None
            self._ev(now, "adjust_ended", reason="night started again")
        s.started, s.in_bed, s.started_by = False, None, None
        s.absent_since = s.out_since = s.presence_since = None
        s.sleep_at = s.sleep_why = s.late_wait = None

    def take_back(self, now: float, **why) -> None:
        """The start was a pet's, not theirs (controller): as if nobody had got in. The side goes back to where the evening
        has it (getting ready, or off before that), and getting in starts the night as always. What they set for the
        whole night stays; a change made for a phase of the false start ends with it."""
        s = self.s
        self._end_flash(now, "pet")
        o = s.override
        if o and o.until == "next_phase" and not o.manual and o.phase_id is not None:
            s.override = None
            self._ev(now, "adjust_ended", reason="start taken back")
        self._ev(now, "start_taken_back", in_bed=s.in_bed, **why)       # (summary.py leaves that start out)
        s.started, s.in_bed, s.started_by, s.reanchor = False, None, None, None
        s.absent_since = s.out_since = s.presence_since = None
        s.sleep_at = s.sleep_why = s.late_wait = None

    # ---------- in bed early: wait for a sign of sleep before the night moves on ----------
    # Getting in before the usual bedtime (to read, to watch something) starts the night as always, but the bed holds
    # the getting-in ("Fall asleep") temperature: the in-bed phases after it (e.g. "Deep" at in-bed + 40 min) count
    # from the first sign that they are going to sleep (engine/sleepsign.py, set by the controller as `sleep_sign`),
    # or from the usual bedtime at the latest. With no sign at all the night runs exactly as if they had got in at
    # bedtime. Setting: Schedule.wait_for_sleep (on by default).
    # Getting in at or after bedtime: see _late_tick.

    def _waits(self, rhythm) -> bool:
        s = self.s
        return bool(s.started and s.started_by == "presence" and s.in_bed is not None
                    and getattr(rhythm.schedule, "wait_for_sleep", True) and getattr(rhythm.schedule, "start_on_presence", True))

    def waiting_bedtime(self, rhythm, d) -> float | None:
        """The usual bedtime this night waits for (in bed early, started by getting in, setting on), else None."""
        if not self._waits(rhythm):
            return None
        from .rhythm import local_ts
        bedtime = local_ts(d, rhythm.schedule.bedtime, self.tz)
        return bedtime if self.s.in_bed < bedtime else None

    def _resolve(self, rhythm, d) -> ResolvedNight:
        bt = self.waiting_bedtime(rhythm, d)
        if bt is not None:
            sleep = self.s.sleep_at if self.s.sleep_at is not None else bt
        elif self._waits(rhythm):                         # late: a sign, or held (as long as it may, until something ends it)
            sleep = self.s.sleep_at if self.s.sleep_at is not None else (
                self.s.in_bed + LATE_WAIT_S if self.s.late_wait == "held" else None)
        else:
            sleep = None
        return resolve(rhythm, d, self.tz, in_bed=self.s.in_bed, wake=self.s.wake_override, sleep_at=sleep)

    def waiting_for_sleep(self) -> bool:
        """In bed early and no sign of sleep yet, or a late night held because they're still awake: the later in-bed
        phases start "when you settle"."""
        rhythm = self._sign_rhythm()
        return rhythm is not None and (self.s.late_wait == "held" or self.waiting_bedtime(rhythm, self.night.date) is not None)

    def _sign_rhythm(self):
        """Tonight's rhythm while a sign of sleep could still move the night on, else None."""
        n = self.night
        if n is None or self.s.sleep_at is not None:
            return None
        rhythm = next((r for r in self.person.rhythms if r.id == n.rhythm_id), None)
        return rhythm if rhythm is not None and self._waits(rhythm) else None

    def wants_sign(self) -> bool:
        """Would a sign of sleep still change tonight? (early: until bedtime; late: until "Deep" starts)"""
        rhythm = self._sign_rhythm()
        return rhythm is not None and (self.s.late_wait != "done" or self.waiting_bedtime(rhythm, self.night.date) is not None)

    def wants_awake(self) -> bool:
        """On a late night whose "Deep" hasn't started: is it worth knowing whether they're still awake?"""
        return self.wants_sign() and self.waiting_bedtime(self._sign_rhythm(), self.night.date) is None

    # In bed at or after the usual bedtime: "Deep" is due at in-bed + 40 min as always (rhythm.late_wait_room).
    # - a sign of sleep before it starts: it counts from the sign;
    # - no sign, and movement or a bedroom light shows they're still awake when it is due: it waits until a sign, until
    #   nothing shows that any more, or for as long as it may (40 more minutes, less on a short night);
    # - nothing either way: it starts when it is due. Once started it is never pulled back.
    # With a pet on this side now or in the last 2 hours, movement says nothing (it may be the pet's); a light still does.
    LATE_QUIET_S = 3 * 60              # nothing shows it for this long (a light's state is unknown right after a restart)
    LATE_DUE_S = 10 * 60               # due longer ago than this (the server was off): it has started, don't hold it now

    def _late_tick(self, now: float, rhythm, d, n: ResolvedNight, present: bool | None, active: float | None) -> ResolvedNight:
        s = self.s
        if s.late_wait == "done" or not self._waits(rhythm):
            return n
        late = late_wait_room(rhythm, d, self.tz, s.in_bed, s.wake_override)
        if late is None:
            return n
        due, room = late
        if self.pet_here:
            active = None                      # the movement may be the pet's: it says nothing about them
        held = s.late_wait == "held"
        up = s.absent_since is not None
        self.quiet_since = None if (self.awake or active is not None or up) else (self.quiet_since or now)
        if s.sleep_at is None:
            sign = self.sleep_sign
            at = extra = why = None
            if sign and present and active is None and not up and s.in_bed <= sign[0] <= now and (now < due or held):
                (at, why), extra = sign, max(sign[0] - s.in_bed, now - due)
            elif held and now >= due + room:
                at, why, extra = due + room, "held_long", room
            elif held and self.quiet_since is not None and now - self.quiet_since >= self.LATE_QUIET_S:
                at, why, extra = now, "quiet", now - due
            if why is not None:
                extra = min(max(0.0, extra), room)
                s.sleep_at, s.sleep_why = s.in_bed + extra, why
                self._ev(now, "sleep_anchor", at=at, why=why, in_bed=s.in_bed, late_min=round(extra / 60), held=held)
            elif not held and now >= due:
                still_up = (self.awake or active is not None) and room >= 60 and now - due <= self.LATE_DUE_S
                s.late_wait = "held" if still_up else "done"
        if s.sleep_at is not None:
            extra = min(max(0.0, s.sleep_at - s.in_bed), room)
            if now >= due + extra:                       # "Deep" has started: a wake that moves later doesn't move it
                s.sleep_at, s.late_wait = s.in_bed + extra, "done"
        n = self._resolve(rhythm, d)
        self.night = n
        return n

    def _sleep_tick(self, now: float, rhythm, d, n: ResolvedNight, present: bool | None, active: float | None) -> ResolvedNight:
        bt = self.waiting_bedtime(rhythm, d)
        if bt is None:
            return self._late_tick(now, rhythm, d, n, present, active)
        if self.s.sleep_at is not None:
            return n
        cands = []
        if now >= bt:
            cands.append((bt, "bedtime"))                 # the backstop: as if they had got in at bedtime
        sign = self.sleep_sign
        # a sign only counts with them in bed on their side, settled enough to be still (not up, not active)
        if sign and present and active is None and self.s.absent_since is None and sign[0] <= now:
            cands.append(sign)
        if not cands:
            return n
        at, why = min(cands, key=lambda c: c[0])
        at = max(at, self.s.in_bed or at)
        self.s.sleep_at, self.s.sleep_why = at, why
        self._ev(now, "sleep_anchor", at=at, why=why, in_bed=self.s.in_bed, bedtime=bt)
        n = self._resolve(rhythm, d)
        self.night = n
        return n

    def _began(self, now: float, by: str) -> None:
        """The night has just started (any way): note how, and whether it started again after being given up."""
        self.s.started_by = by
        self.s.empty_off, self.s.empty_on_since = False, None
        r = self.s.reanchor
        if r:
            self.s.reanchor = None
            self._ev(now, "rhythm_restarted", in_bed=self.s.in_bed, was_in_bed=r.get("in_bed"), up_since=r.get("up_since"))

    def _lead(self, n: ResolvedNight, now: float, base: float | None, ph) -> float | None:
        """Start a phase's change earlier in a cool room (warming) or a warm room (cooling), by the time this side's
        pad needs beyond the phase's own ramp (engine/padlag.py). The phase name doesn't change early."""
        self.lead_s = 0.0
        if base is None or self.room_c is None or not self.pad_model or not n.phases:
            return base
        from .padlag import lead_s
        ids = [p.id for p in n.phases]
        i = ids.index(ph.id) if ph is not None and ph.id in ids else -1
        cands = []
        if i + 1 < len(n.phases):
            cands.append(i + 1)                       # the coming phase
        if i >= 1 and now < n.phases[i].start + n.phases[i].ramp_s:
            cands.append(i)                           # still ramping into the current one (started early)
        for k in cands:
            p, prev = n.phases[k], n.phases[k - 1] if k >= 1 else None
            if prev is None:
                continue
            warming = p.temp_c > prev.temp_c
            if warming and self.hold_warm:
                continue
            if self.wants_awake() and (self.awake or self.s.late_wait == "held") and p.id in self._in_bed_later():
                continue                                  # still awake: this phase is about to wait
            lead = lead_s(self.pad_model, self.room_c, prev.temp_c, p.temp_c, p.ramp_s, p.start - now, p.start - prev.start)
            if lead and p.start - lead <= now < p.start + p.ramp_s:
                v, _ = target_at(n, min(now + lead, p.start + p.ramp_s))
                if v is not None:
                    base = max(base, v) if warming else min(base, v)
                    self.lead_s = lead
        return base

    def _precool_lead(self, n: ResolvedNight) -> float:
        if self.room_c is None or not self.pad_model or not n.phases:
            return 0.0
        from .padlag import precool_lead_s
        # from the room (an idle pad sits at room temperature): steady, so the earlier start doesn't flip back and forth
        return precool_lead_s(self.pad_model, self.room_c, self.room_c, n.phases[0].temp_c)

    def _morning_manual(self, o: Override | None, n: ResolvedNight | None) -> bool:
        """A by-hand session started after this night finished (state 'done', before the noon day change), or after it was
        given up because nobody came ('missed': home very late, and warming the bed first)."""
        return bool(o and o.manual and n is not None and self.s.state in ("done", "missed") and o.set_ts >= n.precool)

    def override_end(self, n: ResolvedNight) -> float | None:
        """When tonight's change stops applying: the end of the phase it was made in, or the end of the night."""
        o = self.s.override
        if not o:
            return None
        if o.manual:                              # a by-hand session: its timer, and never past the rhythm's start
            if self._morning_manual(o, n):
                return o.end_ts                   # made after this night finished: its precool is hours in the past
            return min(o.end_ts, n.precool) if o.end_ts else n.precool
        if o.end_ts:
            return o.end_ts
        if o.until == "night" or o.phase_id is None:
            return n.end
        ids = [p.id for p in n.phases]
        if o.phase_id not in ids:
            return n.end
        i = ids.index(o.phase_id)
        return n.phases[i + 1].start if i + 1 < len(n.phases) else n.end

    def adjusted_at(self, n: ResolvedNight, t: float, base: float | None) -> float | None:
        """The plan at time t with tonight's change and any flash applied, the same way tick() applies them."""
        v = base
        o = self.s.override
        if o:
            end = self.override_end(n) or n.end
            if o.set_ts <= t < end:
                if o.manual:
                    v = o.temp_c if base is None else v       # only fills the time the rhythm has the side off
                elif base is not None:
                    v = o.temp_c if o.temp_c is not None else base + (o.delta_c or 0)
        f = self.s.flash
        if f and v is not None and f.start <= t < f.end + f.ease_s:
            v = f.target_c if t < f.end else f.target_c + (v - f.target_c) * ((t - f.end) / max(1.0, f.ease_s))
        return v

    def curve(self, n: ResolvedNight, step_s: float = 600) -> list[list[float]]:
        """Tonight's plan as it will actually run: the rhythm, plus the change you made and any flash."""
        if not n.phases:
            return []
        ts = set()
        t = n.phases[0].start
        while t < n.end:
            ts.add(t)
            t += step_s
        ts.add(n.end - 1)
        for p in n.phases:                          # crisp corners at every phase and ramp end
            ts.update((p.start, p.start + p.ramp_s))
        o, f = self.s.override, self.s.flash
        if o:
            e = self.override_end(n) or n.end
            ts.update((o.set_ts - 1, o.set_ts, e - 1, e))
        if f:
            ts.update((f.start - 1, f.start, f.end, f.end + f.ease_s))
        out = []
        for t in sorted(x for x in ts if n.phases[0].start <= x < n.end):
            base, _ = target_at(n, t)
            v = self.adjusted_at(n, t, base)
            if v is not None:
                out.append([t, round(v, 2)])
        return out

    def projected(self, now: float) -> ResolvedNight | None:
        """The night as it will actually play out. Before the rhythm has started (waiting/away), that means
        starting from *now* (or the usual bedtime if that is still ahead), not from a bedtime that already passed."""
        n = self.night
        if n is None or self.s.started or self.s.state not in ("waiting", "away", "day"):
            return n
        from datetime import datetime
        rhythm = pick_rhythm(self.person.rhythms, night_date(datetime.fromtimestamp(now, self.tz)))
        if rhythm is None:
            return n
        start = max(now, n.bedtime)
        if start >= n.wake - 3600:
            return n
        return resolve(rhythm, n.date, self.tz, in_bed=start, wake=self.s.wake_override)

    def next_info(self, now: float) -> dict | None:
        night = self.projected(now)
        if not night:
            return None
        p = next_phase(night, now)
        if p is None:
            return {"phase": "off", "name": "Side off", "at": night.end, "temp_c": None}
        out = {"phase": p.id, "name": p.name, "at": p.start, "temp_c": p.temp_c}
        if p.id in self.settle_phase_ids():
            out["when_settled"] = True                  # starts once they settle to sleep (bedtime at the latest)
        return out

    def settle_phase_ids(self) -> set[str]:
        """While waiting for a sign of sleep: the phases that start "when you settle" (none otherwise)."""
        return self._in_bed_later() if self.waiting_for_sleep() else set()

    def _in_bed_later(self) -> set[str]:
        from .rhythm import sleep_phase_ids
        rhythm = next((r for r in self.person.rhythms if r.id == self.night.rhythm_id), None)
        return sleep_phase_ids(rhythm) if rhythm else set()

    def _ev(self, ts: float, kind: str, **data) -> None:
        self.s.events.append({"ts": ts, "kind": kind, "person": self.person.id, **data})


def confirm_min(person, sched) -> float:
    """Minutes lying down before the night starts: the person's own tuning, else the rhythm's (recommended 3)."""
    v = getattr(person.settings, "in_bed_after_min", None)
    return sched.confirm_min if v is None else v
