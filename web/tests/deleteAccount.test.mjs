// What "Delete account" says before it does anything. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { canErase, deleteWords } from "../src/deleteAccount.ts";

const info = { only_account: false, blocked: null, own_side: true, shared_side: false };
const said = (i, erase) => deleteWords({ ...info, ...i }, erase).join(" ");

test("with the switch off it says that the nights and the plan stay", () => {
  assert.match(said({}, false), /nights and your plan stay on the server/);
  assert.match(said({}, false), /bed keeps following your plan/);
  assert.doesNotMatch(said({}, false), /can't be undone|switched off/);
});

test("with the switch on it says what goes, and what happens to the bed", () => {
  assert.match(said({}, true), /nights, what was learned about you, your settings and your connected services are deleted too/);
  assert.match(said({}, true), /can't be undone/);
  assert.match(said({}, true), /switched off until someone sets it up/);
  assert.doesNotMatch(said({}, true), /stay on the server/);
});

test("the only account hears what becomes of the server", () => {
  for (const erase of [false, true]) assert.match(said({ only_account: true }, erase), /first-time setup.*setup code/);
  assert.doesNotMatch(said({}, false), /first-time setup/);
});

test("nights are only offered for deletion where they are this account's alone", () => {
  assert.equal(canErase(info), true);
  assert.equal(canErase({ ...info, shared_side: true }), false);
  assert.equal(canErase({ ...info, own_side: false }), false);
  assert.match(said({ shared_side: true }, true), /stay on the server.*Another account uses your side/);
  assert.doesNotMatch(said({ own_side: false }, true), /nights|plan/);
});
