// What keys, launcher shortcuts and typed commands do to the bed. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { bedCommand, parseCommand, saidAfter } from "../src/bedCommand.ts";

const flash = { extend_min: 5 };
const person = (night = {}, more = {}) => ({
  id: "p1", zone: "left", phases: [{ id: "a", name: "Fall asleep", temp_c: 20 }],
  settings: { units: "F", hot_flash: flash, cold_flash: flash },
  night: { state: "rhythm", target_c: 22, override: null, flash: null, guest: null, ...night }, ...more,
});
const full = (a, p, src = "launcher") => bedCommand(a, p, 1000, src, 5 / 9, c => Math.min(43, Math.max(13, c)));
/** The request and the line, without the wording-after function. */
const cmd = (a, p, src) => { const c = full(a, p, src); if (!c) return c; const { after: _after, ...rest } = c; return rest; };
const running = person();
const skipped = person({ state: "skipped", target_c: null });
const paused = person({ state: "paused", target_c: null });
const day = person({ state: "day", target_c: null });
const byHand = person({ state: "day", target_c: 20, override: { manual: true } });
const guest = on => person({ guest: { on, temp_c: 21 } });

test("an explicit Off never turns a side on, however often it is sent", () => {
  for (const p of [running, skipped, paused, day]) {
    const c = cmd("off", p);
    assert.equal(c.path, "/api/people/p1/tonight");
    assert.deepEqual(c.body, { action: "skip", source: "launcher" });
    assert.equal(c.say, "Off for tonight");
  }
  // the reported case: "off tonight" opened twice from a link, the second time while the side is already off
  const second = cmd(parseCommand("off tonight"), skipped);
  assert.notEqual(second.body.action, "resume");
  assert.notEqual(second.say, "Back on");
});

test("Off on a side that is on by hand turns that off", () => {
  assert.deepEqual(cmd("off", byHand, "keyboard"), { path: "/api/people/p1/adjust/clear?source=keyboard", say: "Turned off" });
});

test("an explicit Off on a guest's side sends off, also when it is off already", () => {
  for (const on of [true, false]) {
    assert.deepEqual(cmd("off", guest(on)), { path: "/api/guest/left/set", body: { on: false }, say: "Guest side off" });
  }
});

test("Turn off ends what is on and never costs the coming night", () => {
  assert.deepEqual(cmd("off_now", byHand), { path: "/api/people/p1/adjust/clear?source=launcher", say: "Turned off" });
  assert.deepEqual(cmd("off_now", running).body, { action: "skip", source: "launcher" });
  // the same command again, once the side is off: nothing is sent
  for (const p of [day, skipped, paused]) assert.deepEqual(cmd("off_now", p), { say: "Your side is already off" });
  assert.deepEqual(cmd("off_now", guest(false)).body, { on: false });
});

test("only the O key toggles", () => {
  assert.deepEqual(cmd("toggle", running, "keyboard").body, { action: "skip", source: "keyboard" });
  assert.deepEqual(cmd("toggle", skipped, "keyboard"), { path: "/api/people/p1/tonight", body: { action: "resume", source: "keyboard" }, say: "Back on" });
  assert.equal(cmd("toggle", byHand, "keyboard").say, "Turned off");
  assert.deepEqual(cmd("toggle", guest(true)).body, { on: false });
  assert.deepEqual(cmd("toggle", guest(false)), { path: "/api/guest/left/set", body: { on: true }, say: "Guest side on" });
});

test("On resumes, or turns an idle side on for an hour, and does nothing to a side that is on", () => {
  assert.deepEqual(cmd("on", skipped).body, { action: "resume", source: "launcher" });
  assert.deepEqual(cmd("on", paused).body, { action: "resume", source: "launcher" });
  assert.deepEqual(cmd("on", day), { path: "/api/people/p1/adjust", body: { temp_c: 20, minutes: 60, until: "next_phase", source: "launcher" }, say: "On for an hour" });
  assert.equal(cmd("on", running), null);
  assert.equal(cmd("on", guest(true)), null);
  assert.deepEqual(cmd("on", guest(false)).body, { on: true });
  assert.equal(cmd("on", person({ state: "day", target_c: null }, { phases: [] })), null);
});

test("the other actions", () => {
  assert.deepEqual(cmd("hot", running), { path: "/api/people/p1/flash", body: { kind: "hot", source: "launcher" }, say: "Hot flash" });
  assert.deepEqual(cmd("cold", day).body, { kind: "cold", source: "launcher" });
  assert.equal(cmd("extend", running), null);
  assert.equal(cmd("stop", running), null);
  const flashing = person({ flash: { kind: "hot", end: 2000 } });
  assert.deepEqual(cmd("extend", flashing, "keyboard"), { path: "/api/people/p1/flash/extend?source=keyboard", say: "5 more minutes" });
  assert.equal(cmd("extend", person({ flash: { kind: "hot", end: 900 } })), null, "easing back: nothing left to extend");
  assert.deepEqual(cmd("stop", flashing, "keyboard"), { path: "/api/people/p1/flash/stop?source=keyboard", say: "Flash stopped" });
  assert.deepEqual(cmd("warmer", running).body, { delta_c: 5 / 9, until: "next_phase", source: "launcher" });
  assert.deepEqual(cmd("cooler", running).body, { delta_c: -5 / 9, until: "next_phase", source: "launcher" });
  assert.deepEqual(cmd("warmer", day), { say: "Your side is off right now. N turns it on." });
  assert.deepEqual(cmd("pause", running).body, { action: "pause", minutes: 60, source: "launcher" });
  assert.deepEqual(cmd("warmer", guest(false)).body, { temp_c: 21 + 5 / 9, on: true });
  assert.deepEqual(cmd("cooler", guest(true)).body, { temp_c: 21 - 5 / 9 });
  assert.equal(cmd("hot", guest(true)).path, undefined);
});

test("typed commands", () => {
  const says = { "off tonight": "off", "turn off tonight": "off", "Turn off": "off_now", "switch off": "off_now", "off": "off", "turn on": "on", "back on": "on", "resume": "on", "on": "on",
    "tonight": "tonight", "open": "tonight", "hot flash": "hot", "I'm hot": "hot", "cold": "cold", "warm me": "cold", "stop": "stop",
    "5 more": "extend", "warmer": "warmer", "cool down": "cooler", "pause": "pause", "night screen": "simple", "": null, "sing": null };
  for (const [text, want] of Object.entries(says)) assert.equal(parseCommand(text), want, text);
  // no typed command is a toggle
  for (const text of Object.keys(says)) assert.notEqual(parseCommand(text), "toggle");
});

test("the line is worded from what the side does after the command", () => {
  const resume = full("on", skipped);
  // the reported case: off for tonight during the day, then On. The plan is back, the side is still off
  assert.equal(saidAfter(resume, day), "Tonight is back on");
  assert.equal(saidAfter(resume, running), "Back on");
  assert.equal(saidAfter(full("toggle", skipped, "keyboard"), day), "Tonight is back on");
  assert.equal(saidAfter(full("on", paused), running), "Back on");
  const off = full("off", byHand);
  assert.equal(saidAfter(off, day), "Turned off");
  assert.equal(saidAfter(off, person({ state: "day", target_c: 30, flash: { kind: "cold", end: 2000 } })), "A flash is still running. X stops it.");
  // commands without a second wording keep their line, and a missing person does too
  assert.equal(saidAfter(full("hot", running), running), "Hot flash");
  assert.equal(saidAfter(resume, undefined), "Back on");
});
