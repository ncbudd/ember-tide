import type { SoloState } from "./solo";

type Bed = Pick<SoloState, "practice" | "bed" | "plan">;

/** Settings → Your bed, the row "Tonight's plan" (a bed that keeps the plan by itself): the note under the label.
 *  The practice bed is a pretend Orion inside this phone, so its kind is "orion" too: it is asked about first, or it
 *  read "Orion moves the bed even when this phone is off", with no Orion and no bed anywhere. */
export function planNote(s: Bed): string {
  if (s.practice) return "The practice bed follows it. Nothing here moves a real one.";
  if (s.bed.kind === "orion") return "Orion moves the bed even when this phone is off, for about a week ahead.";
  return s.plan.note ?? `Your ${s.bed.name} follows it even when this phone is off.`;
}

/** The same row: how far the plan has got to the bed. */
export function planState(s: Bed): string {
  const orion = s.bed.kind === "orion", sent = s.plan.tonight.filter(x => x.sent).length;
  if (!s.plan.missing && (orion || !s.plan.error)) return "Up to date";
  if (!orion) return "Not saved yet";
  return sent < s.plan.tonight.length ? `${sent} of ${s.plan.tonight.length} sent` : "Tonight is sent, the week is on its way";
}
