// "Run first-time setup again" starts on the person's own unit. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { SETUP_AGAIN, againSettings, startUnits, stepsDone } from "../src/welcomeUnits.ts";

test("a new person starts on their region's unit", () => {
  assert.equal(startUnits({ welcomed: false, units: "F", setup_steps: [] }, "C"), "C");
  assert.equal(startUnits({ units: "F" }, "C"), "C");
});

test("setup run again starts on the unit the person uses, whatever the phone's region", () => {
  // someone who chose °C on a phone set to a °F region taps "Run first-time setup again"
  const s = { units: "C", ...againSettings() };
  assert.equal(s.welcomed, false);
  assert.equal(startUnits(s, "F"), "C");
  assert.equal(startUnits({ units: "F", ...againSettings() }, "C"), "F");
});

test("someone who has been through setup keeps their unit", () => {
  assert.equal(startUnits({ welcomed: true, units: "C", setup_steps: ["you"] }, "F"), "C");
});

test("the mark of a second run is not a step: every step is asked again, and it is not saved as done", () => {
  assert.deepEqual(stepsDone(againSettings().setup_steps), []);
  assert.deepEqual(stepsDone(["you", SETUP_AGAIN, "nights"]), ["you", "nights"]);
  assert.deepEqual(stepsDone(undefined), []);
});
