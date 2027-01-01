/** A rhythm phase's temperature as shown in the editor: °F in whole degrees; °C to the nearest 0.1 (so 20.5 stays 20.5,
 *  matching the plan reading), with no decimal on a whole degree. */
export function phaseTemp(c: number | null | undefined, units: "F" | "C" = "F"): string {
  if (c == null) return "—";
  if (units === "F") return `${Math.round(c * 9 / 5 + 32)}°`;
  return `${Number(c.toFixed(1))}°`;
}
