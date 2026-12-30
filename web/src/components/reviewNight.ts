export interface ReviewNight { date: string | null; older: string | null; newer: string | null }

/** The night Sleep → Review shows, and the nights its arrows lead to. `nights` are the loaded ones, newest first.
 *  The night still going on has no review, so the last finished night stands in for it. A night that is not among
 *  the loaded ones was opened from History (which reaches further back): it is shown itself, and its arrow to a
 *  newer night leads back into the loaded ones. */
export function reviewNight(nights: { date: string; in_progress?: boolean }[], date: string | null): ReviewNight {
  const list = nights.filter(x => !x.in_progress);
  const loaded = nights.some(x => x.date === date);
  const d = date && (!loaded || list.some(x => x.date === date)) ? date : list[0]?.date ?? null;
  const i = list.findIndex(x => x.date === d);
  if (i >= 0) return { date: d, older: i < list.length - 1 ? list[i + 1].date : null, newer: i > 0 ? list[i - 1].date : null };
  return { date: d, older: null, newer: d ? [...list].reverse().find(x => x.date > d)?.date ?? null : null };
}
