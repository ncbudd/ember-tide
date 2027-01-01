import type { Phase } from "./types";

/** When a phase starts, under its name and between the two buttons that move it: "45 min before bedtime", "when you get in
 *  bed". `feels`: this bed can tell when someone gets in (without that, the night starts by itself). `clock`: "03:00" as
 *  this person reads it. */
export function startText(p: Pick<Phase, "start">, feels: boolean, clock: (hm: string) => string): string {
  const a = p.start, off = Math.abs(a.offset_min);
  const rel = (what: string) => (a.offset_min === 0 ? `at ${what}` : `${off} min ${a.offset_min < 0 ? "before" : "after"} ${what}`);
  if (a.kind === "clock") return `at ${clock(a.time ?? "03:00")}`;
  if (a.kind === "bedtime") return rel("bedtime");
  if (a.kind === "in_bed") return a.offset_min === 0 ? (feels ? "when you get in bed" : "when your night starts") : rel(feels ? "getting in bed" : "your night starts");
  return rel("wake");
}

/** Under the number of times someone got up in a night (away from the bed a watch can only tell that they woke). */
export const timesUp = (n: number, away = false): string => `${n === 1 ? "time" : "times"} ${away ? "awake" : "up"}`;
