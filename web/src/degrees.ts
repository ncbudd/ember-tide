/** Temperatures as people read and set them. They are kept in °C everywhere; each person picks °F or °C. */
export type Units = "F" | "C";

export const cToF = (c: number) => c * 9 / 5 + 32;
export const fToC = (f: number) => (f - 32) * 5 / 9;

/** °F in whole degrees. °C with the tenth that is there ("20.5"), and no ".0" on a whole degree: the controls move °C by
 *  half a degree, so in whole degrees every second tap seemed to do nothing. `digits` asks for a fixed number of them. */
export function tempNum(c: number | null | undefined, units: Units = "F", digits?: number): string {
  if (c == null) return "—";
  if (units === "F") return cToF(c).toFixed(digits ?? 0);
  return digits == null ? String(Number(c.toFixed(1))) : c.toFixed(digits);
}
export function temp(c: number | null | undefined, units: Units = "F", digits?: number): string {
  return c == null ? "—" : `${tempNum(c, units, digits)}°`;
}

/** A temperature as a number, the way it is shown: for comparing what two settings say. */
export const shownTemp = (c: number, units: Units): number => Number(tempNum(c, units));

/** A difference between two temperatures, without its sign: whole °F, °C with the tenth that is there ("1.5", "2"). */
export const degDiff = (c: number, units: Units): string => String(units === "F" ? Math.round(c * 9 / 5) : Number(c.toFixed(1)));

/** One step on the controls: 1 °F or 0.5 °C, returned in °C. */
export const stepC = (units: Units) => (units === "F" ? 5 / 9 : 0.5);

/** A saved temperature one step warmer (1) or cooler (-1): the next whole °F or half °C after the one shown, so 21.1 °C
 *  goes to 21.5 and then 22, and what was once set in °F doesn't keep its odd tenths for good. */
export function stepTemp(c: number, dir: 1 | -1, units: Units): number {
  if (units === "F") return fToC(Math.round(cToF(c)) + dir);
  const halves = Math.round(c * 10) / 5;              // as shown, counted in half degrees
  return (dir > 0 ? Math.floor(halves + 1e-6) + 1 : Math.ceil(halves - 1e-6) - 1) / 2;
}
