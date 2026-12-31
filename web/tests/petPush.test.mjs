// A pet question answered in the app takes its notification off the phone: both kinds. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { clearPetPushes } from "../src/petPush.ts";

/** A service worker showing one notification per tag. */
const worker = tags => {
  const open = new Set(tags);
  return { open, getNotifications: async ({ tag }) => (open.has(tag) ? [{ close: () => void open.delete(tag) }] : []) };
};

test("the live question (\"Is that you in bed?\") is cleared along with the morning one", async () => {
  const cleared = [];
  const w = worker(["et-pet_question-p1", "et-pet_live-p1"]);
  await clearPetPushes("p1", k => cleared.push(k), w);
  assert.deepEqual(cleared.sort(), ["pet_live", "pet_question"], "the Android app clears both kinds");
  assert.deepEqual([...w.open], [], "Web Push: both are closed");
});

test("someone else's question and other notifications stay", async () => {
  const w = worker(["et-pet_live-p1", "et-pet_live-p2", "et-morning-p1"]);
  await clearPetPushes("p1", null, w);
  assert.deepEqual([...w.open].sort(), ["et-morning-p1", "et-pet_live-p2"]);
});

test("where someone else's questions are shown (Studio), there is nothing of this phone's to clear", async () => {
  await clearPetPushes("p2", null, null);                     // not the app's own person, no service worker: no error
});

test("a browser that refuses the lookup is not an error", async () => {
  await clearPetPushes("p1", null, { getNotifications: async () => { throw new Error("no"); } });
});
