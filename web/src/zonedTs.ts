/** What an instant reads as on a clock in `tz`, as if that reading were UTC (seconds). */
function wallAt(ts: number, tz: string): number {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
    .formatToParts(new Date(ts * 1000)).map(x => [x.type, x.value]));
  return Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute) / 1000;
}

/** Unix seconds for a wall-clock time in the household's time zone (not the phone's: travelling doesn't shift fixes).
 *
 *  The zone's offset is read twice: first at the typed time taken as UTC, then at the instant that gives. Reading it
 *  once is an hour off for times within the zone's offset of a clock change (in New York 3:00 to 5:59 AM on the
 *  morning the clocks go back, in Sydney the whole evening before). A time the clocks skip counts as the time after
 *  the change (2:30 AM is 3:30 AM); a time they show twice is one of its two instants. */
export function zonedTs(y: number, mo: number, d: number, h: number, mi: number, tz: string): number {
  const wall = Date.UTC(y, mo - 1, d, h, mi) / 1000;
  const first = wall - (wallAt(wall, tz) - wall);
  const second = wall - (wallAt(first, tz) - first);
  if (wallAt(second, tz) === wall) return second;
  if (wallAt(first, tz) === wall) return first;
  return Math.max(first, second);
}
