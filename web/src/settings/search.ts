import { GROUPS, SECTIONS, SETTINGS, type Setting, sectionById, visible } from "./registry";

/**
 * Settings search over the registry: forgiving about typos and word forms, with "did you mean" when nothing matches
 * and related settings next to the best match. Pure functions, no DOM, so the phone and Studio rank the same way.
 */

export const norm = (t: string) => t.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[’']/g, "").replace(/[^a-z0-9°]+/g, " ").trim();

/** Words people use for the same thing. Each query word also matches its partners. */
const SYNONYMS: string[][] = [
  ["notification", "notifications", "notify", "alert", "alerts", "message", "messages", "push"],
  ["cold", "cool", "cooler", "chilly", "freezing"],
  ["hot", "warm", "warmer", "heat", "sweating", "sweats"],
  ["dark", "theme", "appearance"],
  ["colour", "color"],
  ["dog", "cat", "pet", "pets", "animal"],
  ["partner", "wife", "husband", "spouse", "girlfriend", "boyfriend"],
  ["watch", "ring", "wearable", "tracker", "fitbit", "oura", "garmin", "whoop"],
  ["wake", "alarm", "morning"],
  ["bedtime", "asleep"],
  ["away", "vacation", "holiday", "travel", "trip"],
  ["delete", "remove", "export", "backup"],
  ["password", "login", "sign"],
  ["units", "fahrenheit", "celsius", "°f", "°c", "degrees"],
  ["schedule", "rhythm", "plan", "timetable"],
  ["guest", "visitor"],
  ["update", "upgrade", "version"],
  ["reset", "recalibrate", "restart", "again"],
  ["night", "nite", "nighttime", "overnight"],          // common spellings
  ["light", "lite"],
  ["temperature", "temp", "temps"],
];
const SYN = new Map<string, string[]>();
for (const set of SYNONYMS) for (const w of set) SYN.set(w, [...new Set([...(SYN.get(w) ?? []), ...set.filter(x => x !== w)])]);

/** Edit distance with adjacent swaps ("notifcations", "aalrm"), stopping early past `max`. */
export function editDistance(a: string, b: string, max = 2): number {
  if (Math.abs(a.length - b.length) > max) return max + 1;
  const d: number[][] = Array.from({ length: a.length + 1 }, (_, i) => [i, ...Array(b.length).fill(0)]);
  for (let j = 1; j <= b.length; j++) d[0][j] = j;
  for (let i = 1; i <= a.length; i++) {
    let best = Infinity;
    for (let j = 1; j <= b.length; j++) {
      const c = a[i - 1] === b[j - 1] ? 0 : 1;
      d[i][j] = Math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + c);
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) d[i][j] = Math.min(d[i][j], d[i - 2][j - 2] + 1);
      best = Math.min(best, d[i][j]);
    }
    if (best > max) return max + 1;
  }
  return d[a.length][b.length];
}
const allowed = (w: string) => (w.length >= 8 ? 2 : w.length >= 5 ? 1 : 0);

interface Doc { s: Setting; title: string[]; rest: string[]; all: string }
let docs: Doc[] | null = null;
function index(): Doc[] {
  if (docs) return docs;
  const own = new Set(SETTINGS.map(s => s.id));
  // whole sections are results too ("Notifications: What to tell you"), named with their group
  const sections: Setting[] = SECTIONS.filter(x => !own.has(x.id)).map(x => {
    const g = GROUPS.find(g => g.id === x.group)?.title ?? "";
    return { id: x.id, section: x.id, title: x.title, label: g && g !== x.title ? `${g}: ${x.title}` : x.title, keywords: `${g} ${x.keywords ?? ""} ${x.intro ?? ""}`, owner: x.owner, app: x.app, web: x.web, phone: x.phone };
  });
  docs = [...SETTINGS, ...sections].map(s => {
    const sec = sectionById(s.section);
    const grp = GROUPS.find(g => g.id === sec?.group);
    // a section's label names its group for display ("Notifications: What to tell you"); only its own name ranks as a title
    const title = norm(own.has(s.id) ? s.label ?? s.title : s.title).split(" ").filter(Boolean);
    const rest = norm(`${s.keywords ?? ""} ${sec?.title ?? ""} ${grp?.title ?? ""} ${s.help ?? ""}`).split(" ").filter(Boolean);
    return { s, title, rest, all: [...title, ...rest].join(" ") };
  });
  return docs;
}

/** How well one query word matches a list of words: exact 3, start of a word 2, inside one 1, a near miss 0.8.
 *  `loose` off (for synonyms): only whole words and starts of words, so "cat" doesn't find "notifications". */
function wordScore(q: string, words: string[], loose = true): number {
  let best = 0;
  for (const w of words) {
    if (w === q) return 3;
    if (q.length >= 2 && w.startsWith(q) && (loose || q.length >= 4 || w.length - q.length <= 1)) best = Math.max(best, 2);
    else if (loose && q.length >= 4 && w.includes(q)) best = Math.max(best, 1);
    else if (loose && allowed(q) && Math.abs(w.length - q.length) <= allowed(q) && editDistance(q, w, allowed(q)) <= allowed(q)) best = Math.max(best, 0.8);
  }
  return best;
}

function termScore(q: string, d: Doc): number {
  let best = Math.max(wordScore(q, d.title) * 2, wordScore(q, d.rest));
  for (const f of SYN.get(q) ?? []) {                   // a synonym counts a little less than the word itself
    best = Math.max(best, 0.7 * Math.max(wordScore(f, d.title, false) * 2, wordScore(f, d.rest, false)));
  }
  return best;
}

export interface Hit { s: Setting; score: number }

/** Settings matching every word of the query, best first. */
export function searchSettings(query: string, ctx: { owner: boolean; app: boolean; studio?: boolean }, limit = 8): Hit[] {
  const qs = norm(query).split(" ").filter(Boolean);
  if (!qs.length) return [];
  const out: Hit[] = [];
  for (const d of index()) {
    if (!visible(d.s, ctx)) continue;
    let total = 0, ok = true;
    for (const q of qs) { const t = termScore(q, d); if (!t) { ok = false; break; } total += t; }
    if (!ok) continue;
    const t = d.title.join(" "), nq = norm(query);
    const phrase = t === nq ? 8 : t.includes(nq) ? 4 : 0;          // the whole name, or the words together in order
    out.push({ s: d.s, score: total + phrase });
  }
  return out.sort((a, b) => b.score - a.score).slice(0, limit);
}

let vocab: string[] | null = null;
const words = () => (vocab ??= [...new Set([...index().flatMap(d => [...d.title, ...d.rest]), ...SECTIONS.flatMap(s => norm(s.title).split(" ")), ...SYN.keys()])].filter(w => w.length >= 3));

const subseq = (q: string, w: string) => { let i = 0; for (const ch of w) if (ch === q[i]) i++; return i === q.length; };

/** A spelling that finds something when the query as typed finds nothing ("notifcation" → "notification"). */
export function didYouMean(query: string, ctx: { owner: boolean; app: boolean; studio?: boolean }): string | null {
  const qs = norm(query).split(" ").filter(Boolean);
  if (!qs.length) return null;
  // for each word that isn't a known one: the closest known words (up to 2 edits, 3 for long words)
  const options = qs.map(q => {
    if (q.length < 3 || words().includes(q)) return [q];
    const near = words().map(w => ({ w, d: editDistance(q, w, q.length >= 8 ? 3 : 2) }))
      .filter(x => x.d <= (q.length >= 8 ? 3 : 2))
      // closest first; then words the typing is a shortened form of (letters dropped while typing fast: "colr" → "color")
      .sort((a, b) => a.d - b.d || Number(subseq(q, b.w)) - Number(subseq(q, a.w)) || Math.abs(a.w.length - q.length) - Math.abs(b.w.length - q.length))
      .slice(0, 4).map(x => x.w);
    return near.length ? near : [q];
  });
  if (options.every((o, i) => o.length === 1 && o[0] === qs[i])) return null;
  // try the combinations, closest first, and offer the first one that finds something
  let combos: string[][] = [[]];
  for (const o of options) combos = combos.flatMap(c => o.map(w => [...c, w])).slice(0, 32);
  for (const c of combos) {
    const q = c.join(" ");
    if (q !== qs.join(" ") && searchSettings(q, ctx, 1).length) return q;
  }
  return null;
}

/** Settings near the best match: the rest of its section first, then ones that share words with it. */
export function related(best: Setting, exclude: Set<string>, ctx: { owner: boolean; app: boolean; studio?: boolean }, limit = 4): Setting[] {
  const mine = index().find(d => d.s.id === best.id);
  if (!mine) return [];
  const keys = new Set(norm(best.keywords ?? "").split(" ").filter(w => w.length >= 4));
  return index()
    .filter(d => d.s.id !== best.id && !exclude.has(d.s.id) && visible(d.s, ctx))
    .map(d => ({ d, same: d.s.section === best.section, shared: d.rest.filter(w => keys.has(w)).length }))
    // the rest of its section, or settings sharing at least two of its words (one shared word, like "phone", is noise)
    .filter(x => x.same || x.shared >= 2)
    .map(x => ({ d: x.d, score: (x.same ? 2 : 0) + x.shared }))
    .sort((a, b) => b.score - a.score)
    .slice(0, limit)
    .map(x => x.d.s);
}

/** Where a setting lives, for a search result: "Your nights › Sleep data". */
export function crumb(s: Setting): string {
  const sec = sectionById(s.section);
  const grp = GROUPS.find(g => g.id === sec?.group);
  return [grp?.title, sec?.title !== s.title ? sec?.title : null].filter(Boolean).join(" › ");
}
