// Counts of nights in Autopilot's words. One night is never "1 nights".

/** A count of nights: "1 night", "7 nights". */
export const nightsOf = (n: number): string => `${n} night${n === 1 ? "" : "s"}`;

/** How far the learning is: "3 of 7 nights", "0 of 1 night". */
export const ofNights = (have: number, need: number): string => `${have} of ${nightsOf(need)}`;

/** "the first night", "the first 7 nights". */
export const firstNights = (n: number): string => n === 1 ? "the first night" : `the first ${n} nights`;

// "Nights to learn first" as set; a setting from before that choice existed has none and means the usual 7.
const need = (n: number | undefined): number => n ?? 7;

/** In the list of what "Start over" forgets (Studio): what happens to the learning nights. Set to none, it does not learn again. */
export const learnsAgain = (n: number | undefined): string =>
  need(n) > 0 ? `it learns for ${nightsOf(need(n))} again before suggesting anything`
    : "it does not wait before suggesting again (nights to learn first is set to none)";

/** The same, as the end of the sentence in Settings ("It forgets …, then watches for 7 nights before suggesting anything"). */
export const watchesAgain = (n: number | undefined): string =>
  need(n) > 0 ? `then watches for ${nightsOf(need(n))} before suggesting anything`
    : "and does not wait before suggesting again, because nights to learn first is set to none";
