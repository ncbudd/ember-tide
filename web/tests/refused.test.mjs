// A read the server refuses is told apart from one that failed. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { refusal } from "../src/refused.ts";

// what api.ts throws: the server's `detail` as the message, and the HTTP status
const err = (message, status) => Object.assign(new Error(message), { status });

test("nights the server keeps to their person give its own sentence, not a failure to try again", () => {
  assert.equal(refusal(err("That's their own sleep and phone data.", 403)), "That's their own sleep and phone data.");
});

test("a server that did not answer, or answered with an error, is still a failure", () => {
  assert.equal(refusal(err("Failed to fetch", 0)), null);
  assert.equal(refusal(err("500", 500)), null);
  assert.equal(refusal(err("Not signed in", 401)), null);
  assert.equal(refusal(new Error("timeout")), null);
  assert.equal(refusal(undefined), null);
});

test("a 403 without a sentence (a proxy in between, not the server) is a failure too", () => {
  assert.equal(refusal(err("403", 403)), null);
  assert.equal(refusal(err("", 403)), null);
});
