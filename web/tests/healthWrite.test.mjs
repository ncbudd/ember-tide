// "Write to Health Connect" on the Settings page: what the switches do and what the page says. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import {
  canSwitch, chosen, disconnectedText, dueToWrite, fillWrite, inHealthConnect, kindLine, mayHaveWritten, mayWrite, NOT_ALLOWED, othersLine, othersLocked, picked, removedText,
  SERVER_OLD, serverTooOld, sourceGone, statusLine, statusUnderNote, switched, troubleText, writeBlocked, writeSummary, writeTrouble,
} from "../src/healthWrite.ts";

// what the server offers a home with an Orion bed and nothing else
const OFFERS = {
  sleep: [{ id: "orion", label: "Orion's sleep stages", name: "Orion" },
    { id: "estimate", label: "Ember & Tide's estimate from your bed's sensors", name: "Ember & Tide" },
    { id: "bed", label: "Your bed: when you slept, without stages", name: "Orion bed" }],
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

test("a kind that is on but not allowed says so once, in words true whether it was declined or taken away later", () => {
  const s = st({ choices: { sleep: "orion" }, needs_permission: ["sleep"] });
  assert.equal(kindLine(s, OFFERS, "sleep"), "Health Connect doesn't allow this right now. Tap Allow below.");
  assert.equal(NOT_ALLOWED(["sleep", "resp_rate"]), "Not allowed right now: sleep, breathing rate");
  assert.equal(statusLine(s, NOW), "Nothing is written until Health Connect allows it.");
  assert.equal(writeTrouble(s, OFFERS), true);
});

test("while the server did not say what can be written, no switch can be moved", () => {
  // the page says "these can't be changed right now": the switches must not move then, on or off
  assert.equal(canSwitch(null, "sleep", true, true), false);
  assert.equal(canSwitch(null, "sleep", false, true), false);
  assert.equal(canSwitch(OFFERS, "sleep", true, true), false);
  // reached: a kind with a source can be turned on, one that is on can always be turned off, one with no source stays off
  assert.equal(canSwitch(OFFERS, "sleep", false, false), true);
  assert.equal(canSwitch(PLAIN, "hr", true, false), true);
  assert.equal(canSwitch(PLAIN, "hr", false, false), false);
  assert.equal(canSwitch(null, "sleep", true, false), true, "still loading: off works");
});

test("what this phone wrote for another account is said plainly and has to be removed first", () => {
  const s = st({ others: ["sleep", "hr"], wrote: ["sleep", "hr"], allowed: ["sleep", "hr", "resp_rate"] });
  assert.equal(othersLine(s), "This phone wrote sleep and heart rate for another account into Health Connect. Remove them first, so two people's nights don't mix.");
  assert.equal(othersLine(st({ others: ["resp_rate"], allowed: ["resp_rate"] })),
    "This phone wrote breathing rate for another account into Health Connect. Remove it first, so two people's nights don't mix.");
  // nobody else's, or an app build from before it kept track: nothing to say
  assert.equal(othersLine(st()), "");
  assert.equal(othersLine(fillWrite({ sdk: "available" })), "");
  assert.deepEqual(fillWrite({ sdk: "available" }).others, []);
  // it asks for the person's eye, and Remove is there
  assert.equal(writeSummary(s, OFFERS), "Needs a look");
  assert.equal(writeTrouble(s, OFFERS), true);
  assert.equal(mayHaveWritten(st({ others: ["hr"] })), true);
  assert.equal(writeTrouble(st(), OFFERS), false);
  // a kind Health Connect no longer lets the app change cannot be removed: the line says which, and what to do
  const locked = st({ others: ["sleep", "hr"], wrote: ["sleep", "hr"], allowed: ["sleep"] });
  assert.deepEqual(othersLocked(locked), ["hr"]);
  assert.deepEqual(othersLocked(s), []);
  assert.equal(othersLine(locked), "This phone wrote sleep and heart rate for another account into Health Connect. Remove them first, so two people's nights don't mix. "
    + "Health Connect doesn't let Ember & Tide change heart rate right now: allow that in Health Connect, then remove.");
  // after Remove: all gone reads as ever; what is left is named once more, without "Writing is off" (it never was on for them)
  assert.equal(removedText(st({ allowed: ["sleep", "hr", "resp_rate"] })), "Removed. Writing is off.");
  assert.equal(removedText(st({ others: ["hr"], wrote: ["hr"], not_removed: ["hr"], allowed: ["sleep"] })), "Ember & Tide could not remove heart rate.");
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
  assert.equal(statusLine(ran({ removed: 1 }), NOW), "Took back 1 night the source you chose has nothing for, 5 min ago.");
  assert.equal(statusLine(ran({ error: "server" }), NOW), "Your server couldn't be reached, so nothing new was written. The next sync tries again.");
  assert.equal(statusLine(ran({ nights: { sleep: 1 }, removed: 2 }), NOW), "Wrote sleep for 1 night and took back 2 nights the source you chose has nothing for, 5 min ago.");
  assert.equal(statusLine(ran({ nights: { sleep: 2 }, failed: 1, error: "health" }), NOW),
    "Wrote sleep for 2 nights, 5 min ago. Health Connect didn't take everything this time. The rest is written on the next sync.");
  assert.equal(statusLine(st({ written: { sleep: { nights: 4, newest: "2026-11-05", source: "orion" }, hr: { nights: 4, newest: "2026-11-05", source: "bed" } } }), NOW),
    "Writing is off. What was written earlier (sleep and heart rate) is still in Health Connect.");
});

test("a run with nothing to write says why, and never that Health Connect had nights it does not have", () => {
  const on = { choices: { sleep: "orion", hr: "bed" }, allowed: ["sleep", "hr"] };
  const ran = (report, more = {}) => st({ ...on, ...more, report: { ts: NOW - 5 * 60_000, nights: {}, removed: 0, failed: 0, gone: [], ...report } });
  // the first morning: no night is finished yet, for any kind that is on
  assert.equal(statusLine(ran({ have: { sleep: 0, hr: 0 } }), NOW, OFFERS), "There was no finished night to write yet, 5 min ago.");
  assert.equal(statusLine(ran({ have: {} }), NOW, OFFERS), "There was no finished night to write yet, 5 min ago.");
  // nights are there and all of them are in Health Connect
  assert.equal(statusLine(ran({ have: { sleep: 6, hr: 7 } }), NOW, OFFERS), "Health Connect already had your nights, 5 min ago.");
  // the maker has not scored last night yet: the bed's heart rate went in, the sleep waits, and the page says which
  assert.equal(statusLine(ran({ nights: { hr: 1 }, have: { sleep: 6, hr: 7 }, late: ["sleep"] }), NOW, OFFERS),
    "Wrote heart rate for 1 night, 5 min ago. Orion has nothing for your last night yet. It is written once it arrives.");
  assert.equal(statusLine(ran({ have: { sleep: 0, hr: 7 }, late: ["sleep"] }), NOW, OFFERS),
    "Health Connect already had your nights, 5 min ago. Orion has nothing for your last night yet. It is written once it arrives.");
  assert.equal(statusLine(ran({ have: { sleep: 0, hr: 0 }, late: ["sleep"] }), NOW, null),
    "There was no finished night to write yet, 5 min ago. Your sleep source has nothing for your last night yet. It is written once it arrives.");
  // a kind that is on but not allowed is not what the line is about
  assert.equal(statusLine(ran({ have: { sleep: 0, hr: 3 }, late: ["sleep"] }, { needs_permission: ["sleep"] }), NOW, OFFERS),
    "Health Connect already had your nights, 5 min ago.");
  assert.equal(statusLine(ran({ have: { sleep: 0, hr: 3 } }, { needs_permission: ["hr"] }), NOW, OFFERS), "There was no finished night to write yet, 5 min ago.");
  // an app build that does not say what the sources had reads as before
  assert.equal(statusLine(ran({}), NOW, OFFERS), "Health Connect already had your nights, 5 min ago.");
});

test("after a run the server cut short, the page says the rest was not written, not that nothing was", () => {
  const on = { choices: { sleep: "orion", hr: "bed" }, allowed: ["sleep", "hr"] };
  const ran = (report) => st({ ...on, report: { ts: NOW - 5 * 60_000, nights: {}, removed: 0, failed: 0, gone: [], ...report } });
  assert.equal(statusLine(ran({ nights: { sleep: 2 }, error: "server" }), NOW),
    "Wrote sleep for 2 nights, 5 min ago. Then your server couldn't be reached, so the rest wasn't written. The next sync tries again.");
  assert.equal(statusLine(ran({ removed: 1, error: "server" }), NOW),
    "Took back 1 night the source you chose has nothing for, 5 min ago. Then your server couldn't be reached, so the rest wasn't written. The next sync tries again.");
  assert.doesNotMatch(statusLine(ran({ nights: { sleep: 2 }, error: "server" }), NOW), /nothing new was written/);
  assert.equal(statusLine(ran({ error: "server" }), NOW), "Your server couldn't be reached, so nothing new was written. The next sync tries again.");
  assert.equal(statusLine(ran({ error: "person" }), NOW), "Your server no longer has this person, so nothing is written.");
});

test("a night Health Connect did not accept is said calmly and is not an alarm", () => {
  const s = st({ choices: { sleep: "orion" }, allowed: ["sleep"], refused: 1,
    report: { ts: NOW - 5 * 60_000, nights: { sleep: 3 }, removed: 0, failed: 0, gone: [], have: { sleep: 4 } } });
  assert.equal(statusLine(s, NOW, OFFERS), "Wrote sleep for 3 nights, 5 min ago. Health Connect did not accept 1 night, so it is left out.");
  assert.equal(writeTrouble(s, OFFERS), false);
});

test("every way a run can fail has its own calm sentence", () => {
  assert.equal(troubleText(undefined), null);
  const all = ["signin", "server_old", "person", "server", "permission", "health"].map(c => troubleText(c));
  assert.equal(new Set(all).size, 6);
  for (const t of all) assert.match(t, /^[A-Z].*\.$/);
  assert.equal(troubleText("something new"), troubleText("health"), "a reason this page doesn't know yet still reads sensibly");
  // only what the person can do something about opens the section by itself
  const s = (error) => st({ choices: { sleep: "orion" }, allowed: ["sleep"], report: { ts: NOW, nights: {}, removed: 0, failed: 0, gone: [], error } });
  assert.deepEqual(["signin", "server_old", "permission", "server", "health"].map(e => writeTrouble(s(e), OFFERS)), [true, true, true, false, false]);
});

test("with an older server the page says so once, not twice in a row", () => {
  const s = (error, nights = {}) => st({ choices: { sleep: "orion" }, allowed: ["sleep"], report: { ts: NOW, nights, removed: 0, failed: 0, gone: [], error } });
  assert.equal(SERVER_OLD, troubleText("server_old"));
  // the page already says it where the switches would be: the status line under it would be the same sentence again
  assert.equal(statusUnderNote(statusLine(s("server_old"), NOW, OFFERS), true), "");
  // a line that says something else stays, and so does everything while the server is not an older one
  assert.equal(statusUnderNote(statusLine(s(undefined, { sleep: 3 }), NOW, OFFERS), true), "Wrote sleep for 3 nights, just now.");
  assert.equal(statusUnderNote(statusLine(s("server_old"), NOW, OFFERS), false), SERVER_OLD);
  assert.equal(statusUnderNote("", true), "");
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

test("removing says what could not be removed, and what it could not even look at", () => {
  assert.equal(removedText(st()), "Removed. Writing is off.");
  assert.equal(removedText(st({ not_removed: ["hr", "resp_rate"] })),
    "Writing is off. Health Connect no longer lets Ember & Tide change heart rate and breathing rate, so that part is still there. "
    + "Allow it again and remove once more, or delete it in Health Connect itself.");
  // sleep was deleted; heart rate and breathing were never allowed here, so nothing is claimed about them
  assert.equal(removedText(st({ not_checked: ["hr", "resp_rate"] })),
    "Removed. Writing is off. Ember & Tide may not write heart rate and breathing rate to Health Connect, so it did not look for those.");
  assert.equal(removedText(st({ not_checked: ["hr"] })), "Removed. Writing is off. Ember & Tide may not write heart rate to Health Connect, so it did not look for that.");
  // after a disconnect nothing is allowed: "Removed" would be untrue
  const none = removedText(st({ not_checked: ["sleep", "hr", "resp_rate"] }));
  assert.doesNotMatch(none, /^Removed/);
  assert.match(none, /could not look for anything to remove/);
  assert.match(removedText(st({ not_removed: ["sleep"], not_checked: ["hr", "resp_rate"] })), /change sleep, so that part is still there/);
  // the list still has that kind: the status line above already says "Writing is off" and what is still there
  const listed = st({ not_removed: ["hr"], written: { hr: { nights: 29, newest: "2026-11-05", source: "bed" } } });
  assert.equal(statusLine(listed, NOW), "Writing is off. What was written earlier (heart rate) is still in Health Connect.");
  assert.equal(removedText(listed), "Health Connect no longer lets Ember & Tide change heart rate. Allow it again and remove once more, or delete it in Health Connect itself.");
});

test("disconnect asks first whenever something of this app's may be in Health Connect", () => {
  assert.equal(mayHaveWritten(null), false, "an app build from before it could write");
  assert.equal(mayHaveWritten(st()), false, "never on, never allowed: nothing to ask about");
  assert.equal(mayHaveWritten(st({ choices: { sleep: "orion" }, needs_permission: ["sleep"] })), true);
  assert.equal(mayHaveWritten(st({ written: { hr: { nights: 2, newest: "2026-11-05", source: "bed" } } })), true);
  assert.equal(mayHaveWritten(st({ wrote: ["sleep"] })), true, "written once, switched off since, list emptied by another account");
  assert.equal(mayHaveWritten(st({ allowed: ["sleep"] })), true, "allowed but no list (a fresh install): it cannot know, so it asks");
});

test("what the page says after a disconnect is true whichever way it went", () => {
  assert.equal(disconnectedText(false, null), null, "nothing was ever written: nothing to add");
  const kept = disconnectedText(true, null);
  assert.match(kept, /^Disconnected\. Writing is off\. What Ember & Tide wrote is still in Health Connect/);
  assert.doesNotMatch(kept, /until you remove it/, "it can't be removed from here any more, so that is not promised");
  assert.equal(disconnectedText(true, st()), "Disconnected. What Ember & Tide wrote into Health Connect is removed.");
  assert.equal(disconnectedText(true, st({ not_removed: ["hr"] })),
    "Disconnected. Ember & Tide could not remove heart rate: Health Connect no longer let it. You can delete that in Health Connect itself.");
});

test("only an account with a side of its own is offered the writing", () => {
  assert.equal(mayWrite(true, "sleeper", "p2"), true);
  assert.equal(mayWrite(true, "owner", "p1"), true);
  assert.equal(mayWrite(true, "viewer", "p2"), false, "someone else's nights don't go into this phone's health data");
  assert.equal(mayWrite(true, "owner", null), false, "an owner without a side has no nights of their own");
  assert.equal(mayWrite(true, undefined, "p1"), false, "not signed in yet");
  // sign-in off: the app has no session, its background work cannot run, so no switch is offered and the page says why
  assert.equal(mayWrite(false, null, "p1"), false);
  assert.equal(mayWrite(false, "owner", "p1"), false);
  assert.equal(mayWrite(false, null, null), false);
  assert.match(writeBlocked(false, "p1"), /once sign-in is turned on for your server/);
  assert.equal(writeBlocked(false, null), null);
  assert.equal(writeBlocked(true, "p1"), null, "sign-in on: the switches speak for themselves");
});

test("only a server that does not know the route is asked to update", () => {
  assert.equal(serverTooOld(404, "Not Found"), true);
  assert.equal(serverTooOld(404, "404"), true, "an answer that isn't JSON");
  assert.equal(serverTooOld(405, "Method Not Allowed"), true);
  assert.equal(serverTooOld(404, "unknown person p9"), false, "it knows the route, not the person");
  assert.equal(serverTooOld(0, "The server didn't answer"), false, "away from home");
  assert.equal(serverTooOld(500, "500"), false);
  assert.equal(serverTooOld(403, "not yours"), false);
});

test("an app build that leaves fields out still reads as off", () => {
  const s = fillWrite({ sdk: "available" });
  assert.deepEqual([s.choices, s.allowed, s.needs_permission, s.written], [{}, [], [], {}]);
  assert.equal(writeSummary(s, OFFERS), "Off");
});
