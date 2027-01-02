// The few words for what a side is doing, next to its temperature. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { stateText, vitals } from "../src/stateText.ts";

const night = (o = {}) => ({ state: "day", target_c: null, override: null, ...o });
const byHand = (o = {}) => ({ until: "next_phase", temp_c: 20, delta_c: null, phase_id: null, manual: true, ...o });

test("a side that is on by hand never reads as off", () => {
  for (const state of ["day", "done", "missed", "out_of_bed"]) assert.equal(stateText(night({ state, target_c: 20, override: byHand() })), "On by hand");
  assert.equal(stateText(night({ state: "done", target_c: 20, override: byHand({ back: true }) })), "Back in bed");
});

test("everything else reads as its state", () => {
  assert.equal(stateText(night()), "Off until wind-down");
  assert.equal(stateText(night({ state: "rhythm", target_c: 21, override: byHand({ manual: false, delta_c: 1 }) })), "Following the rhythm");
  assert.equal(stateText(night({ override: byHand() })), "Off until wind-down");
});

test("a state this app doesn't know yet is shown as it is", () => assert.equal(stateText(night({ state: "new_one" })), "new_one"));

test("an odd reading from an empty side is not shown", () => {
  assert.deepEqual(vitals({ present: false, hr: 60, br: 14 }), { hr: null, br: null });
  assert.deepEqual(vitals({ present: true, hr: 60, br: 14 }), { hr: 60, br: 14 });
  assert.deepEqual(vitals({ present: null, hr: 60, br: null }), { hr: 60, br: null });
  assert.deepEqual(vitals({ present: true, hr: 0, br: 0 }), { hr: null, br: null });
});
