// The Rhythm tab: no edit is lost or undone by leaving the tab, a slow connection or a failed save.
// Run in web/ with: node --experimental-strip-types --test "tests/*.test.mjs"
import assert from "node:assert/strict";
import { test } from "node:test";
import { createRhythmEdits } from "../src/rhythmEdits.ts";

const rhythm = (id, name) => ({
  id, name, days: [0, 1], nights: "",
  schedule: { bedtime: "22:30", wake: "06:00", precool_lead_min: 30 },
  phases: [{ id: "deep", name: "Deep", temp_c: 20, ramp_min: 10, start: { kind: "bedtime", offset_min: 60 } },
    { id: "wake", name: "Wake", temp_c: 26, ramp_min: 20, start: { kind: "wake", offset_min: -30 } }],
});
const rest = async () => { for (let i = 0; i < 5; i++) await new Promise(r => setImmediate(r)); };

/** A server that keeps whole rhythms, a clock moved by hand, and the messages the person sees. */
function world() {
  const w = {
    db: { p1: [rhythm("weeknights", "Weeknights"), rhythm("weekends", "Weekends")], p2: [rhythm("weeknights", "Weeknights")] },
    puts: [], said: [], most: 0, answer: null, answerLost: false, readGate: null, now: 0, timers: new Set(),
    stored: (pid = "p1", rid = "weeknights") => w.db[pid].find(r => r.id === rid),
    async pass(ms) {
      w.now += ms;
      for (const t of [...w.timers].filter(t => t.at <= w.now)) { w.timers.delete(t); t.fn(); }
      await rest();
    },
  };
  let busy = 0;
  w.edits = createRhythmEdits({
    read: async pid => { const seen = structuredClone(w.db[pid]); await w.readGate; return seen; },
    save: async (pid, r) => {
      const sent = structuredClone(r);
      w.puts.push(sent);
      w.most = Math.max(w.most, ++busy);
      try { await w.answer?.(sent); } finally { busy--; }
      w.db[pid] = w.db[pid].some(x => x.id === r.id) ? w.db[pid].map(x => (x.id === r.id ? sent : x)) : [...w.db[pid], sent];
      if (w.answerLost) offline();                         // it arrived, and nobody hears of it
    },
    refused: e => e.refused === true,
    saved: () => w.said.push("Saved"),
    failed: e => w.said.push(`Couldn't save: ${e.message}`),
    later: (fn, ms) => { const t = { fn, at: w.now + ms }; w.timers.add(t); return () => w.timers.delete(t); },
  });
  return w;
}

/** The Rhythm tab, as far as saving goes: it shows what `load` gave it and changes what it shows. */
async function openTab(w, pid = "p1") {
  const tab = {
    list: await w.edits.load(pid),
    shows: (rid = "weeknights") => tab.list.find(r => r.id === rid),
    change(fn, rid = "weeknights") {
      const next = structuredClone(tab.shows(rid));
      fn(next);
      tab.list = tab.list.map(r => (r.id === rid ? next : r));
      w.edits.edit(pid, next);
    },
    leave: () => w.edits.flush(pid),
  };
  return tab;
}
const warmer = r => { r.phases[0].temp_c += 1; };
const wakeAt = t => r => { r.schedule.wake = t; };
const gate = () => { let open, fail; const wait = new Promise((a, b) => { open = a; fail = b; }); return { wait, open, fail }; };
const offline = () => { throw new Error("can't reach your server right now"); };

test("an edit, a quick look at another tab, and a second edit: both are saved", async () => {
  const w = world();
  let tab = await openTab(w);
  tab.change(warmer);
  await w.pass(120);
  tab.leave();
  tab = await openTab(w);
  assert.equal(tab.shows().phases[0].temp_c, 21);
  await w.pass(1000);
  tab.change(wakeAt("06:15"));
  await w.pass(1000);
  assert.equal(w.stored().schedule.wake, "06:15");
  assert.equal(w.stored().phases[0].temp_c, 21);
});

test("coming back while the save is still on its way waits for it", async () => {
  const w = world(), slow = gate();
  let tab = await openTab(w);
  w.answer = () => slow.wait;
  tab.change(warmer);
  tab.leave();
  const back = openTab(w);
  await w.pass(1000);
  slow.open();
  tab = await back;
  assert.equal(tab.shows().phases[0].temp_c, 21);
});

test("rapid presses are one save with the last value, also when the tab was left in between", async () => {
  const w = world();
  let tab = await openTab(w);
  for (let i = 0; i < 5; i++) { tab.change(warmer); await w.pass(100); }
  await w.pass(1000);
  assert.deepEqual(w.puts.map(r => r.phases[0].temp_c), [25]);
  for (let i = 0; i < 2; i++) tab.change(warmer);
  tab.leave();
  tab = await openTab(w);
  for (let i = 0; i < 3; i++) tab.change(warmer);
  await w.pass(1000);
  assert.equal(w.stored().phases[0].temp_c, 30);
  assert.equal(w.puts.length, 3);
});

test("two rhythms edited in turn, and another sleeper's with the same id, keep their own edits", async () => {
  const w = world();
  let tab = await openTab(w);
  tab.change(warmer);
  tab.change(wakeAt("08:00"), "weekends");
  tab.leave();                                             // on to the other sleeper
  const other = await openTab(w, "p2");
  other.change(wakeAt("05:00"));
  other.leave();
  tab = await openTab(w);
  tab.change(wakeAt("06:15"));
  tab.change(warmer, "weekends");
  await w.pass(1000);
  assert.deepEqual([w.stored().phases[0].temp_c, w.stored().schedule.wake], [21, "06:15"]);
  assert.deepEqual([w.stored("p1", "weekends").phases[0].temp_c, w.stored("p1", "weekends").schedule.wake], [21, "08:00"]);
  assert.deepEqual([w.stored("p2").phases[0].temp_c, w.stored("p2").schedule.wake], [20, "05:00"]);
});

test("an edit made while a save is on its way goes out after it, and has both", async () => {
  const w = world(), slow = gate(), tab = await openTab(w);
  w.answer = () => slow.wait;
  tab.change(warmer);
  await w.pass(700);
  tab.change(wakeAt("06:15"));
  await w.pass(700);
  assert.equal(w.puts.length, 1);                          // the first has no answer yet
  slow.open();
  await rest();
  assert.equal(w.most, 1);
  assert.equal(w.puts.length, 2);
  assert.deepEqual([w.stored().phases[0].temp_c, w.stored().schedule.wake], [21, "06:15"]);
  assert.deepEqual(w.said, ["Saved"]);                     // once, when all of it is
});

/** An edit whose save arrives without an answer, then `next` while the server is out of reach. */
async function unheard(next, elsewhere) {
  const w = world(), tab = await openTab(w);
  w.answerLost = true;
  tab.change(wakeAt("06:15"));
  tab.change(warmer);
  await w.pass(1000);
  assert.equal(w.stored().schedule.wake, "06:15");         // there, only nobody knows
  assert.equal(w.edits.unsaved("p1"), true);
  elsewhere?.(w.stored());
  w.answerLost = false;
  w.answer = offline;
  for (const fn of next) { tab.change(fn); await w.pass(1000); }
  w.answer = null;
  const back = await openTab(w);                           // in touch again
  await w.pass(1000);
  assert.deepEqual(w.stored(), back.shows());
  return w;
}

test("a newer edit outlives a save that arrived without an answer", async () => {
  const w = await unheard([r => { wakeAt("06:30")(r); warmer(r); }, wakeAt("06:45")]);
  assert.equal(w.stored().schedule.wake, "06:45");
  assert.deepEqual(w.stored().phases.map(p => p.temp_c), [22, 26]);
  assert.equal(w.said.at(-1), "Saved");
  assert.equal(w.edits.unsaved("p1"), false);
});

test("going back to how it was outlives it too", async () => {
  const w = await unheard([r => { wakeAt("06:00")(r); r.phases[0].temp_c -= 1; }]);
  assert.equal(w.stored().schedule.wake, "06:00");
  assert.equal(w.stored().phases[0].temp_c, 20);
  assert.equal(w.edits.unsaved("p1"), false);
});

test("what was changed elsewhere after it arrived still stays", async () => {
  const w = await unheard([r => { wakeAt("06:30")(r); warmer(r); }], r => { r.schedule.wake = "07:00"; r.phases[1].temp_c = 24; });
  assert.equal(w.stored().schedule.wake, "07:00");
  assert.deepEqual(w.stored().phases.map(p => p.temp_c), [22, 24]);
});

test("once a save has worked, what was sent before it counts no longer", async () => {
  const w = world(), tab = await openTab(w);
  w.answerLost = true;
  tab.change(wakeAt("06:15"));
  await w.pass(1000);
  w.answerLost = false;
  tab.change(wakeAt("06:30"));
  await w.pass(1000);
  assert.equal(w.edits.unsaved("p1"), false);
  w.answer = offline;
  tab.change(wakeAt("06:45"));
  await w.pass(1000);
  w.stored().schedule.wake = "06:15";                      // somebody else likes that one
  w.answer = null;
  const back = await openTab(w);
  await w.pass(1000);
  assert.equal(back.shows().schedule.wake, "06:15");
  assert.equal(w.stored().schedule.wake, "06:15");
});

test("a failed save is said, and the edit is in the next save", async () => {
  const w = world(), tab = await openTab(w);
  w.answer = offline;
  tab.change(warmer);
  await w.pass(1000);
  assert.deepEqual(w.said, ["Couldn't save: can't reach your server right now"]);
  assert.equal(w.edits.unsaved("p1"), true);
  w.answer = null;
  tab.change(wakeAt("06:15"));
  await w.pass(1000);
  assert.deepEqual([w.stored().phases[0].temp_c, w.stored().schedule.wake], [21, "06:15"]);
  assert.equal(w.edits.unsaved("p1"), false);
});

test("a failed save survives leaving the tab: it is shown and tried again on the way back", async () => {
  const w = world();
  let tab = await openTab(w);
  w.answer = offline;
  tab.change(warmer);
  await w.pass(1000);
  tab.leave();
  await rest();
  w.answer = null;
  tab = await openTab(w);
  assert.equal(tab.shows().phases[0].temp_c, 21);
  await rest();
  assert.equal(w.stored().phases[0].temp_c, 21);
  assert.equal(w.said.at(-1), "Saved");
});

test("an edit that failed earlier doesn't undo what was changed elsewhere since", async () => {
  const w = world();
  let tab = await openTab(w);
  w.answer = offline;
  tab.change(warmer);
  tab.change(r => { r.phases[1].temp_c = 28; });
  await w.pass(1000);
  w.db.p1[0].schedule.wake = "07:00";                      // in Studio, on a computer
  w.db.p1[0].phases[1].temp_c = 24;
  w.db.p1[0].days = [2, 3];
  w.answer = null;
  tab = await openTab(w);
  await rest();
  for (const r of [tab.shows(), w.stored()]) assert.deepEqual([r.phases[0].temp_c, r.phases[1].temp_c, r.schedule.wake, r.days], [21, 24, "07:00", [2, 3]]);
});

test("a rhythm the server refuses stays on the screen to be put right, and is gone when the tab is opened again", async () => {
  const w = world();
  let tab = await openTab(w);
  w.answer = r => { if (r.schedule.wake > "12:00") throw Object.assign(new Error("the wake time has to be in the morning"), { refused: true }); };
  tab.change(warmer);
  tab.change(wakeAt("12:15"));
  await w.pass(1000);
  assert.deepEqual(w.said, ["Couldn't save: the wake time has to be in the morning"]);
  tab.change(wakeAt("11:45"));
  await w.pass(1000);
  assert.deepEqual([w.stored().phases[0].temp_c, w.stored().schedule.wake], [21, "11:45"]);
  tab.change(wakeAt("12:15"));
  await w.pass(1000);
  tab.leave();
  assert.equal(w.puts.length, 3);                          // the same no isn't asked for again
  tab = await openTab(w);
  assert.equal(tab.shows().schedule.wake, "11:45");
});

test("leaving with an edit still in its pause saves it at once", async () => {
  const w = world(), tab = await openTab(w);
  tab.change(warmer);
  tab.leave();
  await rest();                                            // no time passes: a closing app may not have any
  assert.equal(w.stored().phases[0].temp_c, 21);
  await w.pass(5000);
  assert.equal(w.puts.length, 1);
});

test("nothing is sent when nothing changed", async () => {
  const w = world();
  let tab = await openTab(w);
  tab.leave();
  tab = await openTab(w);
  await w.pass(5000);
  tab.change(warmer);
  tab.change(r => { r.phases[0].temp_c -= 1; });
  await w.pass(5000);
  tab.leave();
  await w.pass(5000);
  assert.equal(w.puts.length, 0);
  assert.equal(w.edits.unsaved("p1"), false);
});

test("a read from before a save is read again", async () => {
  const w = world(), tab = await openTab(w), slow = gate();
  w.readGate = slow.wait;
  const reading = w.edits.load("p1");
  await rest();
  tab.change(warmer);
  await w.pass(1000);                                      // saved, while that answer without it is still on its way
  slow.open();
  assert.equal((await reading)[0].phases[0].temp_c, 21);
});

test("an edit to a rhythm that was deleted meanwhile doesn't bring it back", async () => {
  const w = world(), tab = await openTab(w);
  w.answer = offline;
  tab.change(warmer, "weekends");
  await w.pass(1000);
  w.answer = null;
  w.db.p1.pop();
  await openTab(w);
  await w.pass(1000);
  assert.deepEqual(w.db.p1.map(r => r.id), ["weeknights"]);
});

test("another editor of the same rhythm can wait for the saves on their way", async () => {
  const w = world(), slow = gate(), tab = await openTab(w);
  w.answer = () => slow.wait;
  tab.change(warmer);
  await w.pass(700);
  tab.change(wakeAt("06:15"));
  tab.leave();                                             // the second save waits behind the first
  let ready = false;
  const wait = w.edits.settled("p1").then(() => { ready = true; });
  await rest();
  assert.equal(ready, false);
  slow.open();
  await wait;
  assert.deepEqual([w.stored().phases[0].temp_c, w.stored().schedule.wake], [21, "06:15"]);
});
