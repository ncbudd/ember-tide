// The line over the list in Sleep → History.
// Seen after a first night: "Last 1 nights: 8 h 14 in bed on average."
import test from "node:test";
import assert from "node:assert/strict";
import { inBedLine } from "../src/components/historyLine.ts";
import { hoursMin } from "../src/hoursMin.ts";

const hm = min => { const [h, m] = hoursMin(min); return `${h} h ${String(m).padStart(2, "0")}`; };
const night = (day, in_bed_min, more = {}) => ({ date: `2026-11-${String(day).padStart(2, "0")}`, label: `Nov ${day}`, has_data: true, in_bed_min, ...more });

test("one night is named with its own time: no plural, and no average of one", () => {
  assert.equal(inBedLine([night(5, 494)], hm), "Nov 5: 8 h 14 in bed.");
});

test("one night that counts among others that don't is still one night", () => {
  const nights = [night(8, 0, { in_progress: true }), night(7, 0, { away: true, has_data: false }), night(6, 380, { slept_away: true }),
    night(5, 494), { date: "2026-11-04", label: "Nov 4", has_data: false }];
  assert.equal(inBedLine(nights, hm), "Nov 5: 8 h 14 in bed.");
});

test("two or more nights keep the sentence they had", () => {
  assert.equal(inBedLine([night(6, 480), night(5, 494)], hm), "Last 2 nights: 8 h 07 in bed on average.");
  assert.equal(inBedLine([night(7, 479.7), night(6, 479.7), night(5, 479.7)], hm), "Last 3 nights: 8 h 00 in bed on average.");
});

test("the newest seven finished nights are looked at, and tonight is not one of them", () => {
  const nights = [night(13, 30, { in_progress: true }), ...[12, 11, 10, 9, 8, 7, 6].map(d => night(d, 420)), night(5, 900)];
  assert.equal(inBedLine(nights, hm), "Last 7 nights: 7 h 00 in bed on average.");
});

test("nights away, slept elsewhere or without a time in bed are not counted", () => {
  const nights = [night(9, 480), night(8, 0, { away: true }), night(7, 300, { slept_away: true }), night(6, 0), night(5, 420)];
  assert.equal(inBedLine(nights, hm), "Last 2 nights: 7 h 30 in bed on average.");
});

test("nothing to count: no line", () => {
  assert.equal(inBedLine([], hm), null);
  assert.equal(inBedLine([night(8, 200, { in_progress: true }), night(7, 0, { away: true })], hm), null);
});
