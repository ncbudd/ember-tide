// Settings → Your bed in the app without a server: the row "Tonight's plan".
// Seen with the practice bed: "Orion moves the bed even when this phone is off, for about a week ahead."
// The practice bed is a pretend Orion inside the phone (its kind is "orion"): no Orion is involved and nothing real moves.
import test from "node:test";
import assert from "node:assert/strict";
import { planNote, planState } from "../src/soloPlanRow.ts";

const step = (sent) => ({ at: 0, temp_c: 20, sent });
const state = ({ kind = "orion", name = "Orion", practice = false, tonight = [step(true), step(true)], missing = 0, error = null, note } = {}) =>
  ({ practice, bed: { online: true, detail: null, kind, name, keeps_plan: true, feels_you: true, start_by: "in_bed" },
    plan: { on: true, tonight, waiting: 0, missing, nights: [], error, note, other_phone: false, away_in_orion: false, now_c: null } });

test("the practice bed is not Orion: its note says what is true for it", () => {
  const note = planNote(state({ practice: true }));
  assert.equal(note, "The practice bed follows it. Nothing here moves a real one.");
  assert.doesNotMatch(note, /Orion|phone is off|week/);
});

test("a real Orion bed keeps its sentence", () => {
  assert.equal(planNote(state()), "Orion moves the bed even when this phone is off, for about a week ahead.");
});

test("other beds that keep the plan: their own note first, else their name", () => {
  assert.equal(planNote(state({ kind: "ooler", name: "OOLER" })), "Your OOLER follows it even when this phone is off.");
  assert.equal(planNote(state({ kind: "free-sleep", name: "Eight Sleep Pod", note: "Away mode is on at the Pod." })), "Away mode is on at the Pod.");
  assert.equal(planNote(state({ kind: "free-sleep", name: "Eight Sleep Pod", note: null })), "Your Eight Sleep Pod follows it even when this phone is off.");
});

test("how far the plan has got reads as before, for every bed", () => {
  assert.equal(planState(state()), "Up to date");
  assert.equal(planState(state({ error: "Orion asked to slow down." })), "Up to date");              // Orion: only what is missing counts
  assert.equal(planState(state({ tonight: [step(true), step(false), step(false)], missing: 9 })), "1 of 3 sent");
  assert.equal(planState(state({ missing: 5 })), "Tonight is sent, the week is on its way");
  assert.equal(planState(state({ practice: true, missing: 5 })), "Tonight is sent, the week is on its way");
  assert.equal(planState(state({ kind: "ooler", name: "OOLER" })), "Up to date");
  assert.equal(planState(state({ kind: "ooler", name: "OOLER", missing: 2 })), "Not saved yet");
  assert.equal(planState(state({ kind: "free-sleep", name: "Eight Sleep Pod", error: "The Pod didn't answer." })), "Not saved yet");
});
