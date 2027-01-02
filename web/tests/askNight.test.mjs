// Which night the Simple app asks "How did you sleep?" about.
// The main app says nothing about a night with only a few minutes in bed, or one slept somewhere else; the Simple app
// still asked how the temperature felt.
import test from "node:test";
import assert from "node:assert/strict";
import { askNight } from "../src/components/askNight.ts";

const night = (in_bed_min, more = {}) => ({ date: "2026-12-30", has_data: true, in_progress: false, idle: false, slept_away: false, in_bed_min, feedback: null, ...more });
const before = night(480, { date: "2026-12-29" });

test("the newest night, once it is over", () => {
  assert.equal(askNight([night(460), before])?.date, "2026-12-30");
  assert.equal(askNight([night(30), before])?.date, "2026-12-30");
});

test("never the night before by mistake", () => {
  assert.equal(askNight([night(460, { in_progress: true }), before]), null);
  assert.equal(askNight([night(0, { has_data: false }), before]), null);
  assert.equal(askNight([]), null);
});

test("a few minutes in bed are not a night to ask about", () => {
  assert.equal(askNight([night(20), before]), null);
  assert.equal(askNight([night(29), before]), null);
});

test("nor is a night slept somewhere else, or one in which the bed never ran", () => {
  assert.equal(askNight([night(450, { slept_away: true }), before]), null);
  assert.equal(askNight([night(0, { idle: true }), before]), null);
});

test("a bed that can't tell who is in it has no time in bed: that night counts", () => {
  assert.equal(askNight([night(0), before])?.date, "2026-12-30");
  assert.equal(askNight([night(null), before])?.date, "2026-12-30");
});
