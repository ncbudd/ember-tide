// Writes ios/EmberKit/Tests/EmberKitTests/Fixtures/wording-vectors.json: inputs and the web app's own answers for
// the wording functions in web/src/format.ts, so the Swift port (EmberKit Fmt) is checked against the real thing.
//
// Run from web/ after a change to format.ts:
//   npx esbuild ../ios/scripts/wording-vectors.ts --bundle --platform=node --format=cjs --outfile=../ios/build/wv.cjs
//   TZ=UTC LANG=en_US.UTF-8 node -r ../ios/scripts/wording-vectors-shim.js ../ios/build/wv.cjs
import * as fs from "node:fs";
import * as path from "node:path";
import { shownTemp } from "../../web/src/degrees";
import * as F from "../../web/src/format";        // (and what it takes from degrees.ts)

type V = { f: string; a: unknown[]; o: unknown };
const out: V[] = [];
const add = (f: string, a: unknown[], o: unknown) => out.push({ f, a, o: o === undefined ? null : o });
const tidy = (s: string) => s.replace(/\u202f/g, " ");

const temps: number[] = [];
for (let c = -3; c <= 46; c += 0.37) temps.push(Math.round(c * 100) / 100);
temps.push(0, 0.5, 1.5, 2.5, 12.8, 18.33, 18.89, 20, 23.89, 26.67, 37.5, 43.3, 5 / 9, 100 / 9, 21.25, 21.75, -0.5, -1.5);
for (const c of temps) for (const u of ["F", "C"] as const) for (const d of [0, 1]) {
  add("temp", [c, u, d], F.temp(c, u, d));
  add("tempNum", [c, u, d], F.tempNum(c, u, d));
}
for (const c of temps) for (const u of ["F", "C"] as const) {
  add("temp", [c, u], F.temp(c, u));
  add("tempNum", [c, u], F.tempNum(c, u));
  if (c > 5) {
    add("shownTemp", [c, u], shownTemp(c, u));
    for (const d of [1, -1] as const) add("stepTemp", [c, d, u], F.stepTemp(c, d, u).toFixed(6));
  }
}
add("temp", [null, "F", 0], F.temp(null, "F", 0));

const deltas = [0, 0.05, -0.05, 0.25, -0.25, 0.5, -0.5, 5 / 9, -5 / 9, 10 / 9, -10 / 9, 1, -1, 1.5, -1.5, 2.2, -2.2, 0.28, -0.28, 0.03, -0.03, 3.33, -3.33, 10, -10, 0.75, -0.75];
for (const dc of deltas) for (const u of ["F", "C"] as const) add("deltaText", [dc, u], F.deltaText(dc, u));
for (const dc of deltas) if (dc >= 0) for (const u of ["F", "C"] as const) add("degDiff", [dc, u], F.degDiff(dc, u));

for (const s of [-5, 0, 1, 29, 30, 31, 59, 60, 89, 90, 91, 119, 150, 599, 600, 3569, 3570, 3600, 3629, 3630, 5399, 5400, 7200, 7230, 9000, 86400, 172799, 172800, 400000, 0.4, 0.5, 59.5]) {
  add("mins", [s], F.mins(s));
  add("mmss", [s], F.mmss(s));
  add("agoText", [s], F.agoText(s));
}

for (const kg of [0, 0.4, 0.45, 4.5, 4.99, 30, 61.2, 74.84, 75, 99.79, null]) for (const u of ["lb", "kg"] as const) for (const d of [0, 1])
  add("weight", [kg, u, d], F.weight(kg, u, d));
for (const s of [null, {}, { units: "F" }, { units: "C" }, { units: "F", weight_units: "kg" }, { units: "C", weight_units: "lb" }, { units: "C", weight_units: "auto" }])
  add("weightUnit", [s], F.weightUnit(s as never));

for (const t of [
  "Room ran warm: 24.1 °C (+2.5) around 3 am", "Shifted Deep by +0.4 °C", "Shifted Deep by -0.6 °C", "Skin 33.1–34.0 °C most of the night",
  "Stayed within ±1.5 °C", "Bed at 18.9 °C, room 21 °C", "No change", "Cooler by -1 °C after 2 nights at 20 °C (+0.5)", "+0.0 °C", "-0.0 °C",
  "Held 27 °C–28 °C", "Between 17.5–19 °C and ±0.25 °C", "It was 100 °C",
]) for (const u of ["F", "C"] as const) add("inUnits", [t, u], F.inUnits(t, u));

for (const s of ["alarm", "calendar", "hand", "other", null]) add("wakeSourceText", [s], F.wakeSourceText(s as never));
for (const s of ["widget", "tile", "watch", "notification", "dial", "ha", "voice", "keyboard", "launcher", "autopilot", "studio", "suggestion", "guide", "schedule", "app", "", null])
  add("sourceText", [s], F.sourceText(s));

for (const pref of ["12", "24"] as const) {
  F.setClockPref({ clock: pref });
  for (const hm of ["00:00", "00:05", "01:30", "09:59", "11:59", "12:00", "12:01", "13:00", "22:15", "23:59", "7:05", "bad", "25:00", "12"])
    add("hm12", [hm, pref], F.hm12(hm));
  for (const tz of ["America/New_York", "Europe/Berlin", "Asia/Kolkata", "UTC"])
    for (const ts of [1798600500, 1798632000, 1798675200, 1782921600, 1782964740, 1798606799])
      add("clock", [ts, tz, pref], tidy(F.clock(ts, tz)));
  add("clock", [null, "UTC", pref], F.clock(null, "UTC"));
  const now = 1798600000;
  const nights: Record<string, unknown>[] = [
    { state: "day", started: false, context: { heading_home: true, eta_min: 12.4 } },
    { state: "day", started: false, context: { heading_home: true, eta_min: 0.2 } },
    { state: "day", started: false, context: { heading_home: true, eta_min: null } },
    { state: "day", started: true, context: { heading_home: true, eta_min: 12 } },
    { state: "away", started: false, context: {}, away: null },
    { state: "away", started: false, context: {}, away: { until: now + 86400 } },
    { state: "day", started: false, context: { event_end: now + 5400 } },
    { state: "day", started: false, context: { busy_until: now + 1800 } },
    { state: "day", started: false, context: { event_end: now - 60, busy_until: now + 1800 } },
    { state: "day", started: false, context: { early_start: now + 30000 } },
    { state: "day", started: false, context: { early_start: now - 5 } },
    { state: "day", started: false, context: {} },
    { state: "day", started: false },
  ];
  for (const n of nights) add("contextText", [n, now, "America/New_York", pref], (() => { const t = F.contextText(n as never, now, "America/New_York"); return t == null ? null : tidy(t); })());
}
F.setClockPref(null);

const dayLists = [[0, 1, 2, 3, 4, 5, 6], [6, 0, 1, 2, 3], [4, 5], [0], [], [5, 6], [6, 0], [0, 2, 4], [1, 2, 3, 5], [3, 2, 1], [6, 0, 1, 3, 4, 5], [0, 1, 2, 3, 4], [6], [5, 6, 0]];
for (const d of dayLists) add("nightsText", [d], F.nightsText(d));

const kinds = ["hot_flash", "cold_flash", "flash_extended", "flash_stopped", "adjust", "adjust_cleared", "adjust_ended", "rhythm_started", "rhythm_restarted",
  "rhythm_changed", "tonight_skip", "tonight_end", "maker_session_ended", "lie_in_paused", "lie_in_resumed", "back_in_bed", "back_in_bed_ended", "tonight_resume",
  "tonight_pause", "tonight_start_now", "tonight_delay", "wake_from_alarm", "tonight_timer", "timer", "home_changed", "feel", "feedback", "autopilot", "notification",
  "notification_action", "pet_suspected", "pet_cleared", "guest_started", "guest_stopped", "guest_side_off", "sides_swapped", "device_health", "leak_detected",
  "leak_cleared", "account_created", "console", "care", "hub_action", "something_brand_new", "x", ""];
const extras: Record<string, unknown>[] = [
  {}, { minutes: 15 }, { minutes: 7.5 }, { minutes: 0 }, { zone: "left" }, { zone: "right" }, { zone: "both" }, { delta_c: -5 / 9 }, { delta_c: 1.5 }, { delta_c: 0 },
  { reason: "schedule" }, { reason: "" }, { ok: false }, { ok: true }, { home: true }, { home: false }, { feel: "too_hot" }, { feel: "too_cold" }, { feel: "just_right" },
  { status: "applied" }, { status: "suggested" }, { status: "ok" }, { status: "bad", name: "Left sensor" }, { title: "Time for bed" }, { label: "Cooler" },
  { pet: "Biscuit", zone: "left", with_person: true }, { pet: "", zone: "right", with_person: false }, { sensor: "Under-bed sensor" }, { sensor: "" },
  { action: "done" }, { action: "snooze" }, { action: "edit" }, { action: "add" }, { action: "delete" }, { action: "light" }, { action: "quiet_fan" },
  { action: "restart" }, { action: "water_fill" }, { action: "other" }, { minutes: "12" }, { feel: 3 },
];
for (const kind of kinds) for (const x of extras) for (const u of ["F", "C"] as const) {
  if (u === "C" && !("delta_c" in x)) continue;
  const e = { kind, ...x };
  add("eventText", [e, u], F.eventText(e as never, u));
}

const phaseSets = [
  null, [], [{ name: "Fall asleep", temp_c: 18.9 }, { name: "Deep", temp_c: 17.2 }, { name: "Wake", temp_c: 26.7 }],
  [{ name: "A", temp_c: 20 }, { name: "B", temp_c: 20.2 }], [{ name: "Warm", temp_c: 30 }, { name: "Warmer", temp_c: 32 }, { name: "Cool", temp_c: 15 }, { name: "Cooler", temp_c: 13 }],
];
for (const ph of phaseSets) for (const b of [16, 18, 20, 20.3, 26, 31]) for (const dir of ["below", "above"] as const) for (const u of ["F", "C"] as const)
  add("limitPhaseNote", [ph, b, dir, u], F.limitPhaseNote(ph, b, dir, u));

const people = [
  { zone: "left", settings: {} }, { zone: "right", settings: {} }, { zone: "left", settings: { color: "rose" } }, { zone: "right", settings: { color: "" } }, { zone: "whole", settings: {} },
];
for (const p of people) add("colorKey", [p], F.colorKey(p as never));

for (const st of ["rhythm", "out_of_bed_hold", "day", "waiting", "done", "skipped"]) for (const dt of [-3600, -901, -900, -899, 0, 600])
  add("isNight", [st, 1798600000 + dt, 1798600000], F.isNight({ night: { state: st }, schedule: { wake: 1798600000 } } as never, { now: 1798600000 + dt } as never));
add("isNight", ["rhythm", 5, null], F.isNight({ night: { state: "rhythm" } } as never, { now: 5 } as never));

add("STATE_TEXT", [], F.STATE_TEXT);
add("COLORS", [], F.COLORS);
for (const u of ["F", "C"] as const) add("stepC", [u], F.stepC(u));

const file = path.resolve(process.cwd(), "../ios/EmberKit/Tests/EmberKitTests/Fixtures/wording-vectors.json");
fs.writeFileSync(file, "[\n" + out.map(v => JSON.stringify(v)).join(",\n") + "\n]\n");
console.log(`${out.length} vectors -> ${file}`);
