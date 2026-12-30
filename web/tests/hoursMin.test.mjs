// A length of time in hours and minutes: the minutes never read 60.
// Found in the review before 1.0: an average of 479.7 minutes in bed read "7 h 60" in Sleep → History.
import test from "node:test";
import assert from "node:assert/strict";
import { hoursMin } from "../src/hoursMin.ts";

test("minutes that round up to a full hour carry into the hours", () => {
  assert.deepEqual(hoursMin(479.7), [8, 0]);
  assert.deepEqual(hoursMin(59.5), [1, 0]);
  assert.deepEqual(hoursMin(119.6), [2, 0]);
});

test("whole and part minutes are split as before", () => {
  assert.deepEqual(hoursMin(0), [0, 0]);
  assert.deepEqual(hoursMin(45), [0, 45]);
  assert.deepEqual(hoursMin(60), [1, 0]);
  assert.deepEqual(hoursMin(486), [8, 6]);
  assert.deepEqual(hoursMin(479.4), [7, 59]);
});

test("the minutes are below 60 for every length up to a day, in tenths of a minute", () => {
  for (let t = 0; t <= 14400; t++) {
    const [h, m] = hoursMin(t / 10);
    assert.ok(m >= 0 && m < 60 && Number.isInteger(m) && Number.isInteger(h), `${t / 10} min -> ${h} h ${m}`);
    assert.equal(h * 60 + m, Math.round(t / 10));
  }
});

test("a negative length counts as nothing", () => {
  assert.deepEqual(hoursMin(-3), [0, 0]);
});
