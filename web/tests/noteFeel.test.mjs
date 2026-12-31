// "How did the temperature feel?" on the morning card and in Sleep → Review: an answer that could not be saved must not
// stay up as "Noted: too warm", as if Autopilot had it.
// Found while porting the morning cards to the iPhone app, before 1.0.
import test from "node:test";
import assert from "node:assert/strict";
import { noteFeel } from "../src/noteFeel.ts";

const fails = () => Promise.reject(new Error("offline"));
const saves = () => Promise.resolve({ ok: true });

test("an answer that was saved stays", async () => {
  const shown = [];
  assert.equal(await noteFeel("warm", null, f => shown.push(f), saves), true);
  assert.deepEqual(shown, ["warm"]);
});

test("an answer that could not be saved goes back to the question", async () => {
  const shown = [];
  assert.equal(await noteFeel("warm", null, f => shown.push(f), fails), false);
  assert.deepEqual(shown, ["warm", null]);
});

test("a changed answer that could not be saved goes back to the one the server has", async () => {
  const shown = [];
  assert.equal(await noteFeel("cold", "right", f => shown.push(f), fails), false);
  assert.deepEqual(shown, ["cold", "right"]);
  const never = [];
  await noteFeel("cold", undefined, f => never.push(f), fails);
  assert.deepEqual(never, ["cold", null]);
});
