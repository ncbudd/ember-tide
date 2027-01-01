// Small words about a night. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { startText, timesUp } from "../src/nightWords.ts";

const phase = (kind, offset_min = 0, time = null) => ({ start: { kind, offset_min, time } });

test("a phase's start is a sentence, also between the − and + that move it", () => {
  assert.equal(startText(phase("in_bed"), true, x => x), "when you get in bed");          // it said "at in bed" there
  assert.equal(startText(phase("in_bed", 45), true, x => x), "45 min after getting in bed");   // and "45 min after in bed"
  assert.equal(startText(phase("in_bed"), false, x => x), "when your night starts");
  assert.equal(startText(phase("in_bed", 45), false, x => x), "45 min after your night starts");
  assert.equal(startText(phase("bedtime", -45), true, x => x), "45 min before bedtime");
  assert.equal(startText(phase("bedtime"), true, x => x), "at bedtime");
  assert.equal(startText(phase("wake", -30), true, x => x), "30 min before wake");
  assert.equal(startText(phase("clock", 0, "03:00"), true, () => "3:00 AM"), "at 3:00 AM");
});

test("once up is one time", () => {
  assert.equal(timesUp(1), "time up");
  assert.equal(timesUp(0), "times up");
  assert.equal(timesUp(2), "times up");
  assert.equal(timesUp(1, true), "time awake");
});
