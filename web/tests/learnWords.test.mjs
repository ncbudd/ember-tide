// Counts of nights in Autopilot's words: one night is never "1 nights".
// Seen with "Nights to learn first" set to 1: "Only watching for the first 1 nights", "it learns for 1 nights again",
// "Your normal · 1 nights". Set to none, "Start over" still promised to watch for 7 nights.
import test from "node:test";
import assert from "node:assert/strict";
import { firstNights, learnsAgain, nightsOf, ofNights, watchesAgain } from "../src/learnWords.ts";

test("a count of nights has no plural for one", () => {
  assert.equal(nightsOf(1), "1 night");
  assert.equal(nightsOf(0), "0 nights");
  assert.equal(nightsOf(7), "7 nights");
});

test("how far the learning is", () => {
  assert.equal(ofNights(0, 1), "0 of 1 night");
  assert.equal(ofNights(1, 1), "1 of 1 night");
  assert.equal(ofNights(3, 7), "3 of 7 nights");
});

test("the first nights", () => {
  assert.equal(firstNights(1), "the first night");
  assert.equal(firstNights(7), "the first 7 nights");
});

test("starting over says how long it learns again, and says so when it does not wait at all", () => {
  assert.equal(learnsAgain(7), "it learns for 7 nights again before suggesting anything");
  assert.equal(learnsAgain(1), "it learns for 1 night again before suggesting anything");
  assert.equal(learnsAgain(0), "it does not wait before suggesting again (nights to learn first is set to none)");
  assert.equal(learnsAgain(undefined), "it learns for 7 nights again before suggesting anything");   // a setting from before the choice
  assert.equal(watchesAgain(7), "then watches for 7 nights before suggesting anything");
  assert.equal(watchesAgain(1), "then watches for 1 night before suggesting anything");
  assert.equal(watchesAgain(0), "and does not wait before suggesting again, because nights to learn first is set to none");
  assert.equal(watchesAgain(undefined), "then watches for 7 nights before suggesting anything");
});
