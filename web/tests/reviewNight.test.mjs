// Which night Sleep → Review shows.
// Found in the review before 1.0: a night opened from History that is older than the week the Sleep tab has loaded
// showed the newest night's review instead of its own.
import test from "node:test";
import assert from "node:assert/strict";
import { reviewNight } from "../src/components/reviewNight.ts";

const week = [
  { date: "2026-12-29", in_progress: true },
  { date: "2026-12-28" }, { date: "2026-12-27" }, { date: "2026-12-26" }, { date: "2026-12-25" },
  { date: "2026-12-24" }, { date: "2026-12-23" },
];

test("a night from History that is older than the loaded week is shown itself", () => {
  assert.deepEqual(reviewNight(week, "2026-12-10"), { date: "2026-12-10", older: null, newer: "2026-12-23" });
});

test("a night of the loaded week steps to its neighbours", () => {
  assert.deepEqual(reviewNight(week, "2026-12-26"), { date: "2026-12-26", older: "2026-12-25", newer: "2026-12-27" });
  assert.deepEqual(reviewNight(week, "2026-12-28"), { date: "2026-12-28", older: "2026-12-27", newer: null });
  assert.deepEqual(reviewNight(week, "2026-12-23"), { date: "2026-12-23", older: null, newer: "2026-12-24" });
});

test("the night still going on has no review yet: the last finished night is shown", () => {
  assert.deepEqual(reviewNight(week, "2026-12-29"), { date: "2026-12-28", older: "2026-12-27", newer: null });
});

test("no night chosen: the last finished night", () => {
  assert.deepEqual(reviewNight(week, null), { date: "2026-12-28", older: "2026-12-27", newer: null });
  assert.deepEqual(reviewNight([], null), { date: null, older: null, newer: null });
});

test("a chosen night is kept while the week is still loading", () => {
  assert.deepEqual(reviewNight([], "2026-12-10"), { date: "2026-12-10", older: null, newer: null });
});
