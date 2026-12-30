// A view-only account can still sign out. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { needsWelcome, sectionHidden, sectionLocked, settingsReadable } from "../src/settings/lock.ts";

test("a view-only account keeps the use of its own account: sign out, password, signed-in devices", () => {
  assert.equal(sectionLocked("account", true), false);
});

test("everything else in Settings stays switched off for a view-only account", () => {
  for (const s of ["you", "nights", "notify", "devices", "home", "people", "care", "sleep", "connections", "app"])
    assert.equal(sectionLocked(s, true), true, s);
});

test("nothing is switched off for an account that may change things", () => {
  for (const s of ["account", "you", "nights", "notify", "devices"]) assert.equal(sectionLocked(s, false), false, s);
});

test("settings the server kept back (a view-only account without a side) are not read as full settings", () => {
  // what GET /api/household sends such an account for each person
  const keptBack = { color: null, units: "F", hot_flash: { minutes: 8 }, cold_flash: { minutes: 20 }, partner_can_adjust: true, partner_can_flash: true };
  assert.equal(settingsReadable(keptBack), false);
  assert.equal(settingsReadable(undefined), false);
  assert.equal(settingsReadable({ ...keptBack, autopilot: { mode: "suggest" }, notify: {} }), true);
});

test("first-time setup is never shown to an account that can only look (it could not save an answer)", () => {
  const fresh = { id: "p2", settings: { welcomed: false } };
  assert.equal(needsWelcome(fresh, true, "p2", "viewer"), false);
  assert.equal(needsWelcome(fresh, true, "p2", "sleeper"), true, "the person themselves still gets it");
  assert.equal(needsWelcome(fresh, true, "p1", "owner"), false, "the owner looking at the partner's view does not");
  assert.equal(needsWelcome(fresh, false, null, null), true, "sign-in off: whoever opens the app");
  assert.equal(needsWelcome({ id: "p2", settings: { welcomed: true } }, true, "p2", "sleeper"), false);
});

test("a view-only account is not offered setup again or moving in from a phone: the server would refuse both", () => {
  assert.equal(sectionHidden("setup", true), true);
  assert.equal(sectionHidden("setup", false), false);
  assert.equal(sectionHidden("account", true), false);
});
