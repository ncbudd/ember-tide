import type { NightView, PersonView } from "./types";

/** What each state means, in a few words. */
export const STATE_TEXT: Record<string, string> = {
  day: "Off until wind-down", waiting: "Pre-conditioning · ready for bed", rhythm: "Following the rhythm",
  out_of_bed_hold: "Out of bed · side kept ready", out_of_bed: "Out of bed · side off", away: "Not home yet · pre-condition waits",
  missed: "Pre-condition stopped · starts when you get in", guest: "Lent to a guest", whole_bed: "Whole bed in use", split_off: "Off for tonight", not_set_up: "Not set up yet", done: "Done for the night", skipped: "Off tonight", paused: "Paused", no_rhythm: "No rhythm set",
};

/** The state in words, for next to a side's temperature. On by hand comes first: the rhythm behind it may well be off
 *  ("Off until wind-down", next to a number, for a side that is running). */
export function stateText(n: Pick<NightView, "state" | "target_c" | "override">): string {
  if (n.override?.manual && n.target_c != null) return n.override.back ? "Back in bed" : "On by hand";
  return STATE_TEXT[n.state] ?? n.state;
}

/** Heart rate and breathing to show for a side. Beds now and then report a single odd reading from an empty side: it must
 *  not stand next to "Not in bed". */
export const vitals = (p: Pick<PersonView["presence"], "present" | "hr" | "br">): { hr: number | null; br: number | null } =>
  p.present === false ? { hr: null, br: null } : { hr: p.hr || null, br: p.br || null };
