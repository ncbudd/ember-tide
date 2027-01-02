/** What the Simple app's "How did you sleep?" needs of a night (`GET /api/people/{id}/nights`). */
export interface AskNight {
  date: string; in_progress?: boolean; has_data?: boolean; idle?: boolean; slept_away?: boolean; in_bed_min?: number | null;
  feedback?: { temp?: string } | null;
}

const BARELY_MIN = 30;                                      // as on the server (engine/morning.py)

/** The night the Simple app asks about in the morning: only the newest, once it is over, never the one before it by
 *  mistake. Not a night slept somewhere else, one in which the bed never ran, or one with only a few minutes in bed.
 *  0 minutes still counts: a bed that can't tell who is in it has no time in bed. */
export function askNight<T extends AskNight>(nights: T[]): T | null {
  const n = nights[0];
  if (!n || n.in_progress || !n.has_data || n.idle || n.slept_away) return null;
  const min = n.in_bed_min ?? 0;
  return min > 0 && min < BARELY_MIN ? null : n;
}
