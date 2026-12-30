// "Write to Health Connect" on the Settings page: what the switches do and what the page says. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import {
  afterSwitchOn, chosen, dueToWrite, fillWrite, inHealthConnect, kindLine, mayWrite, picked, removedText, sourceGone, statusLine, switched,
  troubleText, writeSummary, writeTrouble,
} from "../src/healthWrite.ts";

// what the server offers a home with an Orion bed and nothing else
const OFFERS = {
  sleep: [{ id: "orion", label: "Orion's sleep stages" }, { id: "estimate", label: "Ember & Tide's estimate from your bed's sensors" },
    { id: "bed", label: "Your bed: when you slept, without stages" }],
  hr: [{ id: "bed", label: "Your Orion bed's sensors" }],
  resp_rate: [{ id: "bed", label: "Your Orion bed's sensors" }],
};
// a bed that reports no heart rate or breathing
const PLAIN = { sleep: [{ id: "bed", label: "Your bed: when you slept, without stages" }], hr: [], resp_rate: [] };
const NOW = Date.UTC(2026, 10, 6, 15, 0);
const st = (o = {}) => fillWrite({ sdk: "available", choices: {}, allowed: [], needs_permission: [], written: {}, ...o });

test("nothing is on until a switch is turned on, and on takes the best source the server offers", () => {
  assert.deepEqual(st().choices, {});
  assert.deepEqual(switched({}, OFFERS, "sleep", true), { sleep: "orion" });
  assert.deepEqual(switched({ sleep: "orion" }, OFFERS, "hr", true), { sleep: "orion", hr: "bed" });
  assert.deepEqual(switched({ sleep: "orion", hr: "bed" }, OFFERS, "sleep", false), { hr: "bed" });
  assert.deepEqual(switched({ sleep: "bed" }, OFFERS, "sleep", true), { sleep: "bed" }, "a source already picked is kept");
  assert.deepEqual(switched({ sleep: "oura" }, OFFERS, "sleep", true), { sleep: "orion" }, "one that is gone is replaced");
});

test("a kind the bed doesn't report can't be turned on, and says why", () => {
  assert.deepEqual(switched({}, PLAIN, "hr", true), {});
  assert.deepEqual(switched({}, null, "sleep", true), {}, "the server wasn't reached: nothing is guessed");
  assert.deepEqual(switched({}, OFFERS, "steps", true), {}, "not something this app writes");
  assert.equal(kindLine(st(), PLAIN, "hr"), "Your bed doesn't report heart rate.");
  assert.equal(kindLine(st(), PLAIN, "resp_rate"), "Your bed doesn't report breathing rate.");
  assert.match(kindLine(st(), PLAIN, "sleep"), /From: Your bed: when you slept, without stages\.$/);
});

test("the source is the person's choice, among what is offered", () => {
  assert.deepEqual(picked({ sleep: "orion" }, OFFERS, "sleep", "bed"), { sleep: "bed" });
  assert.deepEqual(picked({ sleep: "orion" }, OFFERS, "sleep", "health-connect"), { sleep: "orion" }, "never a source the server doesn't offer");
  assert.deepEqual(picked({}, OFFERS, "sleep", "bed"), {}, "picking a source doesn't turn a kind on");
  assert.equal(chosen(st({ choices: { sleep: "estimate" } }), OFFERS, "sleep").label, "Ember & Tide's estimate from your bed's sensors");
  assert.equal(chosen(st(), OFFERS, "sleep"), null);
  assert.equal(kindLine(st(), OFFERS, "hr"), "One reading a minute while you're in bed. From: Your Orion bed's sensors.");
  assert.equal(kindLine(st(), OFFERS, "sleep"), "When you slept, with sleep stages where the source has them.");
});

test("a source that is no longer offered is said, not silently written from something else", () => {
  const gone = st({ choices: { sleep: "oura", hr: "bed" }, allowed: ["sleep", "hr"] });
  assert.equal(sourceGone(gone, OFFERS, "sleep"), true);
  assert.equal(sourceGone(gone, OFFERS, "hr"), false);
  assert.equal(sourceGone(gone, null, "sleep"), false, "the server wasn't reached: not known");
  assert.equal(chosen(gone, OFFERS, "sleep"), null);
  assert.equal(kindLine(gone, OFFERS, "sleep"), "Its source is no longer available. Choose another one.");
  assert.equal(writeTrouble(gone, OFFERS), true);
  assert.equal(writeSummary(gone, OFFERS), "Needs a look");
  const bedGone = st({ choices: { hr: "bed" }, allowed: ["hr"] });
  assert.equal(kindLine(bedGone, PLAIN, "hr"), "Your bed doesn't report heart rate. Nothing more is written.");
});

test("a kind that is on but not allowed yet says so and asks for a look", () => {
  const s = st({ choices: { sleep: "orion" }, needs_permission: ["sleep"] });
  assert.equal(kindLine(s, OFFERS, "sleep"), "Health Connect hasn't allowed this yet. Tap Allow below.");
  assert.equal(statusLine(s, NOW), "Nothing is written until Health Connect allows it.");
  assert.equal(writeTrouble(s, OFFERS), true);
  assert.equal(afterSwitchOn(s, "sleep"), "Health Connect didn't allow it, so nothing is written. You can allow it in Health Connect.");
  assert.equal(afterSwitchOn(st({ choices: { sleep: "orion" }, allowed: ["sleep"] }), "sleep"), null);
});

test("the summary names what is written", () => {
  assert.equal(writeSummary(st(), OFFERS), "Off");
  assert.equal(writeSummary(st({ choices: { sleep: "orion" }, allowed: ["sleep"] }), OFFERS), "Sleep");
  assert.equal(writeSummary(st({ choices: { sleep: "orion", hr: "bed", resp_rate: "bed" }, allowed: ["sleep", "hr", "resp_rate"] }), OFFERS),
    "Sleep, heart rate and breathing rate");
  assert.equal(writeTrouble(st(), OFFERS), false, "off is never trouble");
});

test("the status line says what the last run did, in plain words", () => {
  const on = { choices: { sleep: "orion", hr: "bed" }, allowed: ["sleep", "hr"] };
  assert.equal(statusLine(st(), NOW), "");
  assert.equal(statusLine(st(on), NOW), "Your last nights are written on the next sync.");
  const ran = (report) => st({ ...on, report: { ts: NOW - 5 * 60_000, nights: {}, removed: 0, failed: 0, gone: [], ...report } });
  assert.equal(statusLine(ran({ nights: { sleep: 3, hr: 1 } }), NOW), "Wrote sleep for 3 nights and heart rate for 1 night, 5 min ago.");
  assert.equal(statusLine(ran({}), NOW), "Health Connect already had your nights, 5 min ago.");
  assert.equal(statusLine(ran({ removed: 1 }), NOW), "Took back 1 night that is no longer in Ember & Tide, 5 min ago.");
  assert.equal(statusLine(ran({ error: "server" }), NOW), "Your server couldn't be reached, so nothing new was written. The next sync tries again.");
  assert.equal(statusLine(ran({ nights: { sleep: 2 }, failed: 1, error: "health" }), NOW),
    "Wrote sleep for 2 nights, 5 min ago. Health Connect didn't take everything this time. The rest is written on the next sync.");
  assert.equal(statusLine(st({ written: { sleep: { nights: 4, newest: "2026-11-05", source: "orion" }, hr: { nights: 4, newest: "2026-11-05", source: "bed" } } }), NOW),
    "Writing is off. What was written earlier (sleep and heart rate) is still in Health Connect.");
});

test("every way a run can fail has its own calm sentence", () => {
  assert.equal(troubleText(undefined), null);
  const all = ["signin", "server_old", "server", "permission", "health"].map(troubleText);
  assert.equal(new Set(all).size, 5);
  for (const t of all) assert.match(t, /^[A-Z].*\.$/);
  assert.equal(troubleText("something new"), troubleText("health"), "a reason this page doesn't know yet still reads sensibly");
  // only what the person can do something about opens the section by itself
  const s = (error) => st({ choices: { sleep: "orion" }, allowed: ["sleep"], report: { ts: NOW, nights: {}, removed: 0, failed: 0, gone: [], error } });
  assert.deepEqual(["signin", "server_old", "permission", "server", "health"].map(e => writeTrouble(s(e), OFFERS)), [true, true, true, false, false]);
});

test("what is in Health Connect is listed per kind", () => {
  const s = st({ written: { hr: { nights: 1, newest: "2026-11-05", source: "bed" }, sleep: { nights: 7, newest: "2026-11-05", source: "orion" }, steps: { nights: 3, newest: "x", source: "y" } } });
  assert.deepEqual(inHealthConnect(s), [{ kind: "sleep", label: "Sleep", nights: 7, newest: "2026-11-05" }, { kind: "hr", label: "Heart rate", nights: 1, newest: "2026-11-05" }]);
  assert.deepEqual(inHealthConnect(st()), []);
});

test("opening the app writes quietly only when something is on, allowed, and the last run is old", () => {
  const on = { choices: { sleep: "orion" }, allowed: ["sleep"] };
  assert.equal(dueToWrite(st(on), NOW), true, "never run yet");
  assert.equal(dueToWrite(st({ ...on, report: { ts: NOW - 3 * 3600_000, nights: {}, removed: 0, failed: 0, gone: [] } }), NOW), true);
  assert.equal(dueToWrite(st({ ...on, report: { ts: NOW - 3600_000, nights: {}, removed: 0, failed: 0, gone: [] } }), NOW), false);
  assert.equal(dueToWrite(st(), NOW), false, "nothing chosen");
  assert.equal(dueToWrite(st({ choices: { sleep: "orion" }, needs_permission: ["sleep"] }), NOW), false, "not allowed");
  assert.equal(dueToWrite(st({ ...on, sdk: "unavailable" }), NOW), false);
  assert.equal(dueToWrite({ sdk: "available" }, NOW), false, "an answer without the fields is not a reason to write");
});

test("removing says what could not be removed", () => {
  assert.equal(removedText(st()), "Removed. Writing is off.");
  assert.equal(removedText(st({ not_removed: ["hr", "resp_rate"] })),
    "Writing is off. Health Connect no longer lets Ember & Tide change heart rate and breathing rate, so that part is still there. You can delete it in Health Connect.");
});

test("only an account with a side of its own is offered the writing", () => {
  assert.equal(mayWrite(true, "sleeper", "p2"), true);
  assert.equal(mayWrite(true, "owner", "p1"), true);
  assert.equal(mayWrite(true, "viewer", "p2"), false, "someone else's nights don't go into this phone's health data");
  assert.equal(mayWrite(true, "owner", null), false, "an owner without a side has no nights of their own");
  assert.equal(mayWrite(true, undefined, "p1"), false, "not signed in yet");
  assert.equal(mayWrite(false, null, "p1"), true, "sign-in off: whoever uses the app");
  assert.equal(mayWrite(false, null, null), false);
});

test("an app build that leaves fields out still reads as off", () => {
  const s = fillWrite({ sdk: "available" });
  assert.deepEqual([s.choices, s.allowed, s.needs_permission, s.written], [{}, [], [], {}]);
  assert.equal(writeSummary(s, OFFERS), "Off");
});
