// Restarting the hub or adding water while someone is in bed: the page must offer "anyway" whenever the server asks for it.
// Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { sideRunning } from "../src/hubBusy.ts";

const bed = (states, guest) => ({ people: states.map(state => ({ night: { state } })), ...(guest === undefined ? {} : { guest }) });

test("a night that runs, or is held for someone who got up", () => {
  assert.equal(sideRunning(bed(["day", "rhythm"])), true);
  assert.equal(sideRunning(bed(["out_of_bed_hold", "day"])), true);
  assert.equal(sideRunning(bed(["day", "done"])), false);
  assert.equal(sideRunning(bed(["waiting"], {})), false);
});

test("only a guest's side is in use: the server counts it, so the page does too", () => {
  assert.equal(sideRunning(bed(["day", "guest"], { right: { on: true, temp_c: 22 } })), true);
  assert.equal(sideRunning(bed(["day"], { right: { on: true, temp_c: 22 } })), true);      // one sleeper, a guest on the other side
});
