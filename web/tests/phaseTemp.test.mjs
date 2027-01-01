// Rhythm phase temperatures must show the same value the plan shows. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { phaseTemp } from "../src/phaseTemp.ts";

test("°C phases keep their half degrees, so they match the plan's one-decimal reading", () => {
  assert.equal(phaseTemp(34.7, "C"), "34.7°");
  assert.equal(phaseTemp(20.5, "C"), "20.5°");
  assert.equal(phaseTemp(21.1, "C"), "21.1°");
});

test("°C phases on a whole degree show no decimal; °F stays whole degrees", () => {
  assert.equal(phaseTemp(21, "C"), "21°");
  assert.equal(phaseTemp(24.98, "C"), "25°");
  assert.equal(phaseTemp(21.11, "F"), "70°");
});
