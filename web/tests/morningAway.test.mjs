// Morning cards put away on Tonight: kept by the server at home, kept on the visitor's own device in the public demo.
import assert from "node:assert/strict";
import { test } from "node:test";
import { morningAway, morningVisible, suggKey } from "../src/components/morningAway.ts";

/** One device's storage: opening the app again (a reload) keeps it, another visitor has their own. */
const device = () => { const m = new Map(); return { getItem: k => m.get(k) ?? null, setItem: (k, v) => { m.set(k, String(v)); }, size: () => [...m.values()].join("").length }; };
const night = (d, more = {}) => ({ id: `night-${d}`, kind: "night", ...more });
const sugg = (d, ...items) => ({ id: `sugg-${d}`, kind: "sugg", items });
/** What the server answers each time it is asked: in the demo with the id of its current run. */
const feed = (cards, demo_run) => ({ night: "2026-11-05", cards, ...(demo_run ? { demo_run } : {}) });
const ids = cards => cards.map(c => c.id);
const D = "2026-11-05", N = "2026-11-06";
/** The demo refuses the dismissal request; it must not be needed (nor sent). */
const server = () => { const s = { calls: 0, send: async () => { s.calls++; throw new Error("Not available in the demo."); } }; return s; };

test("demo: a card put away stays gone after a reload and each time the cards are fetched again", async () => {
  const mine = device(), f = feed([night(D)], "run1"), s = server();
  const open = morningAway(mine);
  assert.deepEqual(ids(open.left(f, "p1")), [`night-${D}`]);
  assert.equal(await open.putAway("p1", [`night-${D}`], "run1", s.send), null);
  assert.deepEqual(ids(open.left(f, "p1")), []);
  assert.deepEqual(ids(open.left(feed([night(D, { feel: "right" })], "run1"), "p1")), []);      // the next poll, answered
  assert.deepEqual(ids(morningAway(mine).left(f, "p1")), []);                                  // the reported reload
  assert.equal(s.calls, 0);                                                                    // nothing sent to the shared server
});

test("demo: only that visitor, that person and that card", async () => {
  const mine = device(), f = feed([night(D), { id: `review-${D}`, kind: "review" }], "run1");
  await morningAway(mine).putAway("p1", [`night-${D}`], "run1", server().send);
  assert.deepEqual(ids(morningAway(mine).left(f, "p1")), [`review-${D}`]);
  assert.deepEqual(ids(morningAway(mine).left(f, "p2")), [`night-${D}`, `review-${D}`]);
  assert.deepEqual(ids(morningAway(device()).left(f, "p1")), [`night-${D}`, `review-${D}`]);
});

test("demo: the next night's card shows", async () => {
  const mine = device(), open = morningAway(mine);
  await open.putAway("p1", [`night-${D}`], "run1", server().send);
  for (const app of [open, morningAway(mine)]) assert.deepEqual(ids(app.left(feed([night(N)], "run1"), "p1")), [`night-${N}`]);
});

test("demo: a reset brings the cards back, on an open page too, and the old ones are forgotten", async () => {
  const mine = device(), open = morningAway(mine);
  for (const c of [`night-${D}`, `review-${D}`]) await open.putAway("p1", [c], "run1", server().send);
  const after = feed([night(D)], "run2"), was = mine.size();
  for (const app of [open, morningAway(mine)]) assert.deepEqual(ids(app.left(after, "p1")), [`night-${D}`]);
  await open.putAway("p1", [`night-${D}`], "run2", server().send);
  assert.deepEqual(ids(morningAway(mine).left(after, "p1")), []);
  assert.ok(mine.size() < was);                                                                // it doesn't grow with every reset
});

test("demo: with storage blocked or unreadable the card is still gone for this visit", async () => {
  const blocked = { getItem: () => { throw new Error("SecurityError"); }, setItem: () => { throw new Error("SecurityError"); } };
  const f = feed([night(D)], "run1");
  for (const box of [blocked, { getItem: () => "not json", setItem: () => {} }, { getItem: () => '{"run":"run1"}', setItem: () => {} }]) {
    const open = morningAway(box);
    assert.deepEqual(ids(open.left(f, "p1")), [`night-${D}`]);
    assert.equal(await open.putAway("p1", [`night-${D}`], "run1", server().send), null);
    assert.deepEqual(ids(open.left(f, "p1")), []);
  }
});

test("at home the card goes at once and the server is told; nothing is kept on the device", async () => {
  const mine = device(), open = morningAway(mine), f = feed([night(D)]);
  let done; const sent = open.putAway("p1", [`night-${D}`], undefined, () => new Promise(r => { done = r; }));
  assert.deepEqual(ids(open.left(f, "p1")), []);                    // before the answer, also if the cards are fetched meanwhile
  done({ ok: true });
  assert.equal(await sent, null);
  assert.deepEqual(ids(open.left(f, "p1")), []);
  assert.equal(mine.size(), 0);
  assert.deepEqual(ids(morningAway(mine).left(f, "p1")), [`night-${D}`]);      // after a reload the server's word counts
});

test("at home a card the server didn't take comes back, with the reason to tell the person", async () => {
  const open = morningAway(device()), f = feed([night(D), { id: `review-${D}`, kind: "review" }]);
  const why = await open.putAway("p1", [`night-${D}`], undefined, async () => { throw new Error("can't reach your server right now"); });
  assert.equal(why, "can't reach your server right now");
  assert.deepEqual(ids(open.left(f, "p1")), [`night-${D}`, `review-${D}`]);                    // in its old place
  assert.equal(await open.putAway("p1", [`night-${D}`], undefined, async () => ({ ok: true })), null);      // and can be tried again
  assert.deepEqual(ids(open.left(f, "p1")), [`review-${D}`]);
});

test("\"Not now\" on a suggestion: the others stay, the card goes with its last one, and a failure brings it back", async () => {
  const a = { id: "guide-bedtime", proposal: { to: "23:15" } }, b = { id: "ap-deep-warmer", proposal: { to: 22 } };
  const f = feed([sugg(D, a, b)]), open = morningAway(device()), ok = async () => ({ ok: true });
  await open.putAway("p1", [suggKey(`sugg-${D}`, a)], undefined, ok);
  assert.deepEqual(open.left(f, "p1")[0].items, [b]);
  assert.equal(f.cards[0].items.length, 2);                                                    // the server's answer itself isn't changed
  assert.equal(await open.putAway("p1", [suggKey(`sugg-${D}`, b)], undefined, async () => { throw new Error("no"); }), "no");
  assert.deepEqual(open.left(f, "p1")[0].items, [b]);
  await open.putAway("p1", [suggKey(`sugg-${D}`, b)], undefined, ok);
  assert.deepEqual(open.left(f, "p1"), []);
  // the same suggestion with another time is a new one, as on the server
  assert.equal(open.left(feed([sugg(D, { ...a, proposal: { to: "23:30" } })]), "p1").length, 1);
});

test("last night's cards make room for tonight's buttons", () => {
  for (const state of ["waiting", "idle", "ended", "out_of_bed"]) {
    assert.equal(morningVisible(state, false, false), true, `${state}, up`);
    assert.equal(morningVisible(state, false, true), false, `${state}, with a flash running`);
  }
  assert.equal(morningVisible("waiting", true, false), false, "in bed, the night about to begin");
  assert.equal(morningVisible("ended", true, false), true, "the night is over, still lying in");
  for (const state of ["rhythm", "out_of_bed_hold"]) assert.equal(morningVisible(state, false, false), false, state);
});
