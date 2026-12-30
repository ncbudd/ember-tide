// Writes ios/EmberKit/Tests/EmberKitTests/Fixtures/sleep-vectors.json: inputs and the web app's own answers for the
// wording and time functions inside the Sleep screen and its cards, so the Swift port (EmberKit SleepWords and
// SleepTimes) is checked against the real thing. They are private to their files there: this exports them on the way.
//
// Run from web/ after a change to one of those files:
//   TZ=UTC LANG=en_US.UTF-8 node ../ios/scripts/sleep-vectors.cjs
const fs = require("node:fs");
const path = require("node:path");
const { createRequire } = require("node:module");
const esbuild = createRequire(path.join(process.cwd(), "package.json"))("esbuild");
require("./wording-vectors-shim.js");

const src = path.resolve(__dirname, "../../web/src");
const opened = {
  "SleepScreen.tsx": ["story", "momentText", "hm", "hShort"], "SleepHistory.tsx": ["hm"], "SleepReview.tsx": ["change"],
  "NightFix.tsx": ["toTs", "toHm"], "NapsCard.tsx": ["fmt"],
};

async function load() {
  const r = await esbuild.build({
    stdin: {
      contents: `export * as screen from "./screens/SleepScreen"; export * as history from "./components/SleepHistory";
        export * as review from "./components/SleepReview"; export * as bar from "./components/SleepStageBar";
        export * as fix from "./components/NightFix"; export * as naps from "./components/NapsCard"; export * as format from "./format";`,
      resolveDir: src,
    },
    bundle: true, platform: "node", format: "cjs", write: false, jsx: "automatic", logLevel: "warning",
    loader: { ".css": "empty", ".svg": "empty", ".png": "empty", ".webp": "empty" },
    nodePaths: (process.env.NODE_PATH || "").split(path.delimiter).filter(Boolean),
    plugins: [{ name: "open", setup(b) {
      b.onLoad({ filter: /(SleepScreen|SleepHistory|SleepReview|NightFix|NapsCard)\.tsx$/ }, a => ({
        contents: `${fs.readFileSync(a.path, "utf8")}\nexport { ${opened[path.basename(a.path)].map(n => `${n} as $${n}`).join(", ")} };`, loader: "tsx",
      }));
    } }],
  });
  const m = { exports: {} };
  new Function("module", "exports", "require", r.outputFiles[0].text)(m, m.exports, require);
  return m.exports;
}

load().then(web => {
  const out = [];
  const tidy = x => (typeof x === "string" ? x.replace(/\u202f/g, " ") : x);
  const add = (f, a, o) => out.push({ f, a, o: o === undefined ? null : Array.isArray(o) ? o.map(x => tidy(x) ?? null) : tidy(o) });
  const NY = "America/New_York";

  for (const m of [null, 0, 1, 14, 15, 29, 30, 44, 45, 59, 60, 61, 74, 75, 89, 90, 119, 120, 285, 465, 486, 495, 600, 1439]) {
    add("hours", [m], web.screen.$hm(m));
    add("hoursShort", [m], web.screen.$hShort(m));
    add("hoursHistory", [m], web.history.$hm(m));
    if (m != null) add("nap", [m], web.naps.$fmt(m));
  }
  for (const m of [38.4, 59.4, 65.5, 441.2]) add("nap", [m], web.naps.$fmt(m));
  for (const m of [480.4, 487.5, 431.2]) { add("hoursHistory", [m], web.history.$hm(m)); add("hoursShort", [m], web.screen.$hShort(m)); }

  // nights, told
  const bed = { in_bed_at: 1798514670, out_at: 1798544400, in_bed_min: 486 };
  const nights = [
    { ...bed, settled_min: 465, time_to_settle_min: 10, times_up: 1, up_minutes: 10, hot_flashes: 1, cold_flashes: 0 },
    { ...bed, settled_min: 465, time_to_settle_min: 11, times_up: 0, hot_flashes: 1, cold_flashes: 2 },
    { ...bed, settled_min: 59, time_to_settle_min: 75, times_up: 3 },
    { ...bed, settled_min: 0, time_to_settle_min: null, times_up: 0 },
    { ...bed },
    { ...bed, settled_min: 400, times_up: 2, outage_min: 35 },
    { ...bed, settled_min: 400, times_up: 2, outage_min: 95, slept_away: true },
    { ...bed, slept_away: true, settled_min: 431, times_up: 1 },
    { ...bed, slept_away: true, times_up: 0, time_to_settle_min: 4 },
    { slept_away: true }, { slept_away: true, times_up: 0 },
    { ...bed, out_at: null },
    { in_progress: true }, { in_progress: true, in_bed_at: null, times_up: 0 },
    { ...bed, in_progress: true, out_at: null, in_bed_min: 45 },
    { ...bed, in_progress: true, in_bed_min: 125, settled_min: 90, time_to_settle_min: 20, times_up: 1 },
    { ...bed, in_progress: true, in_bed_min: 125, settled_min: 90, outage_min: 5, cold_flashes: 1 },
  ].map(n => ({ date: "2026-12-28", label: "Mon, Dec 28", in_progress: false, has_data: true, feedback: null, moments: [], ...n }));

  // moments, in both units
  const t = { ts: 1798524300 };
  const kinds = ["rhythm_started", "room_cold", "sleep", "active", "out_of_bed", "corrected_stretch", "hot_flash", "cold_flash", "adjust",
    "adjust_cleared", "tonight_skip", "tonight_end", "tonight_resume", "tonight_pause", "tonight_start_now", "rhythm_changed", "rhythm_restarted",
    "home_changed", "pet", "something_new"];
  const moments = [
    ...kinds.map(kind => ({ kind, minutes: 12, ...t })),
    ...kinds.map(kind => ({ kind, minutes: 80, text: "The server's own words", source: "watch", why: "phone", count: 3, ...t })),
    ...["widget", "app", "ha", "system", "pets", "schedule", ""].map(source => ({ kind: "adjust", source, delta_c: -0.56, minutes: 1, ...t })),
    { kind: "rhythm_started", fitted: true, ...t }, { kind: "active", ...t }, { kind: "active", minutes: 60, ...t }, { kind: "out_of_bed", minutes: 7, corrected: true, ...t },
    { kind: "corrected_stretch", who: "pet", ...t }, { kind: "corrected_stretch", who: "me", ...t },
    { kind: "hot_flash", ...t }, { kind: "hot_flash", minutes: 14.6, extended: 2, stopped_at: 1798524900, source: "app", ...t },
    { kind: "cold_flash", minutes: 20, extended: 1, stopped_at: 1798524900, source: "hand", ...t },
    { kind: "adjust", delta_c: 0.56, count: 1, ...t }, { kind: "adjust", delta_c: -1.12, count: 2, phase_name: "Late night", ...t },
    { kind: "adjust", delta_c: 1.5, temp_c: 24.4, count: 4, phase_name: "Deep", source: "dial", ...t }, { kind: "adjust", temp_c: 18, ...t },
    { kind: "rhythm_changed", count: 1, ...t }, { kind: "home_changed", home: false, ...t }, { kind: "home_changed", home: false, why: "phone left", ...t },
    { kind: "home_changed", home: true, ...t }, { kind: "home_changed", home: true, why: "phone came home", ...t }, { kind: "home_changed", home: null, ...t },
    { kind: "pet", ...t }, { kind: "pet", minutes: 21, with_person: true, text: "Looked like a cat joined you", ...t }, { kind: "pet", minutes: 120, ...t },
  ];
  for (const units of ["F", "C"]) for (const m of moments) add("moment", [m, units], web.screen.$momentText(m, units).slice(1, 3).concat([null]).slice(0, 2));

  const totals = [{ deep: 71, light: 231, rem: 102, awake: 19 }, { deep: 70.6, light: 0, rem: 12.4 }, { awake: 5 }, {}, { deep: -3, light: 10 }, null];
  for (const x of totals) {
    add("stageTotal", [x], web.bar.stageTotal(x));
    if (x) for (const from of ["WHOOP", "", null]) add("stageLabel", [x, from], web.bar.stageLabel(x, from));
  }

  const suggestions = [
    null, { schedule: "bedtime", from: "23:15", to: "22:30" }, { schedule: "wake", to: "06:45" }, { schedule: "wake", from: "", to: "07:00" },
    { phase_id: "late", from: 22.22, to: 21.1 }, { phase_id: "late", to: 21.1 }, { phase_id: "late", field: "note", from: "a", to: "b" },
  ];

  for (const clock of ["12", "24"]) {
    web.format.setClockPref({ clock });
    for (const n of nights) add("story", [n, NY, clock], web.screen.$story(n, NY, false));
    for (const proposal of suggestions) for (const units of ["F", "C"]) add("change", [proposal, units, clock], web.review.$change({ proposal }, units));
  }

  // wall-clock times, around both clock changes, a month's and a year's end, and in zones on either side
  for (const tz of [NY, "Europe/Berlin", "Asia/Kolkata", "Pacific/Auckland", "UTC"])
    for (const date of ["2026-12-28", "2026-12-31", "2026-10-31", "2026-11-30", "2027-02-28", "2027-03-13", "2027-03-27", "2026-06-30"])
      for (const hm of ["22:05", "23:59", "00:00", "00:30", "05:15", "11:59", "12:00", "12:30", "17:59", "18:00"]) for (const morning of [false, true]) {
        const ts = web.fix.$toTs(date, hm, tz, morning);
        add("seconds", [date, hm, tz, morning], ts);
        if (!morning) add("hm", [ts, tz], web.fix.$toHm(ts, tz));
      }
  for (const [d, hm] of [["bad", "10:00"], ["2026-12-28", ""], ["2026-12-28", "10"]]) add("seconds", [d, hm, NY, false], web.fix.$toTs(d, hm, NY, false));
  add("hm", [null, NY], web.fix.$toHm(null, NY));

  const file = path.resolve(__dirname, "../EmberKit/Tests/EmberKitTests/Fixtures/sleep-vectors.json");
  fs.writeFileSync(file, "[\n" + out.map(v => JSON.stringify(v)).join(",\n") + "\n]\n");
  console.log(`${out.length} vectors`);
}).catch(e => { console.error(e); process.exit(1); });
