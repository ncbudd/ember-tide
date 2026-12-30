/** What Sleep → History needs of a night for its line over the list. */
export interface HistoryNight {
  label: string; in_progress?: boolean; has_data?: boolean; away?: boolean; slept_away?: boolean; in_bed_min?: number;
}

/** The line over the list in Sleep → History: the time in bed over the newest seven finished nights, counting those
 *  spent in this bed (not away, not slept elsewhere, and with a time in bed). `hm` writes minutes as "8 h 14".
 *  One night has no average: it is named with its own time (it read "Last 1 nights: 8 h 14 in bed on average.", and
 *  it need not be last night: nights with nothing recorded aren't listed). Nothing to count: no line. */
export function inBedLine(nights: HistoryNight[], hm: (min: number) => string): string | null {
  const week = nights.filter(n => !n.in_progress).slice(0, 7).filter(n => n.has_data && n.in_bed_min && !n.away && !n.slept_away);
  if (!week.length) return null;
  if (week.length === 1) return `${week[0].label}: ${hm(week[0].in_bed_min ?? 0)} in bed.`;
  const avg = week.reduce((a, n) => a + (n.in_bed_min ?? 0), 0) / week.length;
  return `Last ${week.length} nights: ${hm(avg)} in bed on average.`;
}
