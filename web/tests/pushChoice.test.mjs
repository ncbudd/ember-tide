// Notifications turned off on a phone stay off. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { autoEnablePush, notePushChoice, pushTurnedOff } from "../src/pushChoice.ts";

const box = () => { const m = new Map(); return { getItem: k => m.get(k) ?? null, setItem: (k, v) => void m.set(k, String(v)), removeItem: k => void m.delete(k), m }; };
const never = { method: null, fcm_available: true };

test("a phone that was never set up gets Google push by itself when both ends are ready", () => {
  assert.equal(autoEnablePush(never, true, false), true);
  assert.equal(autoEnablePush(never, false, false), false, "the server has no Google push");
  assert.equal(autoEnablePush({ method: null, fcm_available: false }, true, false), false, "this build or phone has none");
  assert.equal(autoEnablePush({ method: "up", fcm_available: true }, true, false), false, "ntfy was chosen here");
  assert.equal(autoEnablePush({ method: "fcm", fcm_available: true }, true, false), false, "already on");
});

test("turned off on this phone: starting the app or signing in again leaves them off", () => {
  const b = box();
  assert.equal(pushTurnedOff(b), false);
  notePushChoice(false, b);                                   // "Turn off on this phone"
  // the app is closed and opened, the person signs out and in, the push token changes: each ends in the same check
  for (let i = 0; i < 3; i++) assert.equal(autoEnablePush(never, true, pushTurnedOff(b)), false);
});

test("turning them on again is a new choice", () => {
  const b = box();
  notePushChoice(false, b);
  notePushChoice(true, b);
  assert.equal(pushTurnedOff(b), false);
  assert.equal(b.m.size, 0, "nothing left behind");
  assert.equal(autoEnablePush(never, true, pushTurnedOff(b)), true);
});

test("a phone with no storage behaves as before and does not fail", () => {
  const broken = { getItem() { throw new Error("no"); }, setItem() { throw new Error("no"); }, removeItem() { throw new Error("no"); } };
  notePushChoice(false, broken);
  notePushChoice(true, broken);
  assert.equal(pushTurnedOff(broken), false);
  notePushChoice(false, null);
  assert.equal(pushTurnedOff(null), false);
});
