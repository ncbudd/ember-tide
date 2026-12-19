// The connected bed's own temperature range (°C), from the server's snapshot. Every place a temperature is set holds
// it here, so Warmer stops at what the bed can do and nothing shows a number the bed won't run.
import type { Snapshot } from "./types";

let range: [number, number] = [10, 45];          // until the first snapshot (the server's default)

export function noteBedRange(s: Snapshot | null | undefined): void {
  const h = s?.household;
  const lo = h?.min_c ?? h?.user_min_c, hi = h?.max_c ?? h?.user_max_c;
  if (typeof lo === "number" && typeof hi === "number" && isFinite(lo) && isFinite(hi) && hi > lo) range = [lo, hi];
}

export const bedRange = (): [number, number] => range;
export const bedMinF = (): number => Math.ceil(range[0] * 9 / 5 + 32 - 1e-6);
export const bedMaxF = (): number => Math.floor(range[1] * 9 / 5 + 32 + 1e-6);

/** Hold a temperature to the bed's range (rounded to 0.01 °C, as the controls send it). */
export const clampBed = (c: number): number => Math.min(range[1], Math.max(range[0], Math.round(c * 100) / 100));
/** At (or past) an edge: Warmer / Cooler does nothing more. */
export const atBedMax = (c: number | null | undefined): boolean => c != null && c >= range[1] - 0.05;
export const atBedMin = (c: number | null | undefined): boolean => c != null && c <= range[0] + 0.05;
