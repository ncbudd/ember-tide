/**
 * "Write to Health Connect" on the Settings page: every decision and every sentence, with no imports, so it can be
 * tested by itself (web/tests/healthWrite.test.mjs). The Android app does the writing (HealthWriter.kt); the server
 * says what can be written and from which source (GET /api/people/{pid}/health-export).
 */

/** One source the server offers for a kind. */
export interface WriteOffer { id: string; label: string }
/** kind → the sources it can be written from, best first. No entry or an empty list: this bed or home has none. */
export type WriteOffers = Record<string, WriteOffer[]>;

/** What the app answers (EmberHealth.writeStatus). */
export interface WriteReport { ts: number; nights: Record<string, number>; removed: number; failed: number; gone: string[]; full?: boolean; error?: string }
export interface WriteStatus {
  sdk: "available" | "update" | "unavailable";
  choices: Record<string, string>;            // kind → source, for the kinds that are on
  allowed: string[];                          // kinds Health Connect lets the app write
  needs_permission: string[];                 // on, but not allowed yet
  written: Record<string, { nights: number; newest: string; source: string }>;
  report?: WriteReport;
  not_removed?: string[];                     // after "Remove": kinds that could not be deleted
}

export const WRITE_KINDS: { key: string; label: string; what: string; none: string }[] = [
  { key: "sleep", label: "Sleep", what: "When you slept, with sleep stages where the source has them.", none: "There is no night to write yet." },
  { key: "hr", label: "Heart rate", what: "One reading a minute while you're in bed.", none: "Your bed doesn't report heart rate." },
  { key: "resp_rate", label: "Breathing rate", what: "One reading a minute while you're in bed.", none: "Your bed doesn't report breathing rate." },
];
const NAME: Record<string, string> = { sleep: "sleep", hr: "heart rate", resp_rate: "breathing rate" };
const known = (kind: string) => kind in NAME;

/** An app build that doesn't know a field yet answers without it. */
export const fillWrite = (s: WriteStatus): WriteStatus => ({
  ...s, choices: s.choices ?? {}, allowed: s.allowed ?? [], needs_permission: s.needs_permission ?? [], written: s.written ?? {},
});

/**
 * Whose nights these are decides who is offered the writing: an account with a side of its own (and whoever uses the
 * app with sign-in off). A view-only account looks at someone else's nights; they don't belong in the health data of
 * the phone it is signed in on. `person`: the account's own person.
 */
export const mayWrite = (signInOn: boolean, role: string | null | undefined, person: string | null | undefined) =>
  !!person && (!signInOn || (role != null && role !== "viewer"));

export const offersFor = (offers: WriteOffers | null, kind: string): WriteOffer[] => offers?.[kind] ?? [];

/** The source a kind is written from, when it is on and the server still offers that source. */
export function chosen(st: WriteStatus, offers: WriteOffers | null, kind: string): WriteOffer | null {
  const id = st.choices[kind];
  return id ? offersFor(offers, kind).find(o => o.id === id) ?? null : null;
}

/** On, but its source is no longer offered (a ring taken off for good, the estimate switched off): pick another. */
export const sourceGone = (st: WriteStatus, offers: WriteOffers | null, kind: string) =>
  !!st.choices[kind] && offers != null && !offersFor(offers, kind).some(o => o.id === st.choices[kind]);

/** The choices after a switch was moved. On takes the best source offered; a kind with no source can't be turned on. */
export function switched(choices: Record<string, string>, offers: WriteOffers | null, kind: string, on: boolean): Record<string, string> {
  const next = { ...choices };
  if (!on) { delete next[kind]; return next; }
  const first = offersFor(offers, kind)[0];
  if (known(kind) && first) next[kind] = next[kind] && offersFor(offers, kind).some(o => o.id === next[kind]) ? next[kind] : first.id;
  return next;
}

/** The choices after another source was picked for a kind that is on. Only a source the server offers is taken. */
export function picked(choices: Record<string, string>, offers: WriteOffers | null, kind: string, source: string): Record<string, string> {
  if (!choices[kind] || !offersFor(offers, kind).some(o => o.id === source)) return choices;
  return { ...choices, [kind]: source };
}

const list = (parts: string[]) => parts.length <= 1 ? parts.join("") : `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}`;
const nightsOf = (n: number) => `${n} night${n === 1 ? "" : "s"}`;

export const ago = (ms: number, now: number) => {
  const s = Math.max(0, (now - ms) / 1000);
  return s < 120 ? "just now" : s < 3600 ? `${Math.round(s / 60)} min ago` : s < 86400 ? `${Math.round(s / 3600)} h ago` : `${Math.round(s / 86400)} days ago`;
};

/** The line under each switch. */
export function kindLine(st: WriteStatus, offers: WriteOffers | null, kind: string): string {
  const k = WRITE_KINDS.find(x => x.key === kind);
  if (!k) return "";
  if (offers == null) return k.what;
  const all = offersFor(offers, kind);
  if (st.choices[kind]) {
    if (sourceGone(st, offers, kind)) return all.length ? "Its source is no longer available. Choose another one." : `${k.none} Nothing more is written.`;
    if (st.needs_permission.includes(kind)) return "Health Connect hasn't allowed this yet. Tap Allow below.";
  }
  if (!all.length) return k.none;
  return all.length === 1 ? `${k.what} From: ${all[0].label}.` : k.what;
}

/** What went wrong on the last run, in words. `null`: nothing did. */
export function troubleText(code: string | undefined): string | null {
  switch (code) {
    case undefined: case "": return null;
    case "signin": return "Sign in again so your nights can be written.";
    case "server_old": return "Your Ember & Tide server needs an update before nights can be written.";
    case "server": return "Your server couldn't be reached, so nothing new was written. The next sync tries again.";
    case "permission": return "Health Connect no longer allows this. Tap Allow below.";
    default: return "Health Connect didn't take everything this time. The rest is written on the next sync.";
  }
}

/** The status line under the switches: what happened last. Empty while nothing is on and nothing was written. */
export function statusLine(st: WriteStatus, now: number): string {
  const on = Object.keys(st.choices).filter(known);
  const r = st.report;
  if (!on.length) {
    const left = Object.keys(st.written).filter(known);
    return left.length ? `Writing is off. What was written earlier (${list(left.map(k => NAME[k]))}) is still in Health Connect.` : "";
  }
  const waiting = on.filter(k => st.needs_permission.includes(k));
  if (waiting.length === on.length) return "Nothing is written until Health Connect allows it.";
  if (!r) return "Your last nights are written on the next sync.";
  const trouble = troubleText(r.error);
  const wrote = Object.entries(r.nights).filter(([k, n]) => known(k) && n > 0).map(([k, n]) => `${NAME[k]} for ${nightsOf(n)}`);
  const did = wrote.length ? `Wrote ${list(wrote)}` : r.removed > 0 ? `Took back ${nightsOf(r.removed)} that ${r.removed === 1 ? "is" : "are"} no longer in Ember & Tide`
    : "Health Connect already had your nights";
  const when = ago(r.ts, now);
  return trouble ? (wrote.length ? `${did}, ${when}. ${trouble}` : trouble) : `${did}, ${when}.`;
}
const cap = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);

/** What is in Health Connect now, per kind that is on: "Sleep: 7 nights, the newest Thursday". Dates stay with the caller. */
export function inHealthConnect(st: WriteStatus): { kind: string; label: string; nights: number; newest: string }[] {
  return WRITE_KINDS.filter(k => st.written[k.key]?.nights > 0).map(k => ({ kind: k.key, label: k.label, nights: st.written[k.key].nights, newest: st.written[k.key].newest }));
}

/** Does this part need the person's eye (the section opens itself and says so)? */
export function writeTrouble(st: WriteStatus, offers: WriteOffers | null): boolean {
  const on = Object.keys(st.choices).filter(known);
  if (!on.length) return false;
  return on.some(k => st.needs_permission.includes(k) || sourceGone(st, offers, k)) || ["signin", "server_old", "permission"].includes(st.report?.error ?? "");
}

/** The fold's one-line summary. */
export function writeSummary(st: WriteStatus, offers: WriteOffers | null): string {
  const on = WRITE_KINDS.filter(k => st.choices[k.key]);
  if (!on.length) return "Off";
  if (writeTrouble(st, offers)) return "Needs a look";
  return cap(list(on.map(k => NAME[k.key])));
}

/** When the app opens: write quietly when something is on and allowed, and the last run is over two hours old. */
export function dueToWrite(st: WriteStatus, now: number): boolean {
  if (st.sdk !== "available") return false;
  const ready = Object.keys(st.choices ?? {}).some(k => known(k) && (st.allowed ?? []).includes(k));
  return ready && now - (st.report?.ts ?? 0) > 2 * 3600_000;
}

/** After "Remove what Ember & Tide wrote". */
export function removedText(st: WriteStatus): string {
  const left = (st.not_removed ?? []).filter(known);
  if (!left.length) return "Removed. Writing is off.";
  return `Writing is off. Health Connect no longer lets Ember & Tide change ${list(left.map(k => NAME[k]))}, so that part is still there. You can delete it in Health Connect.`;
}

/** After a switch was turned on and Health Connect was asked. */
export function afterSwitchOn(st: WriteStatus, kind: string): string | null {
  return st.choices[kind] && !st.allowed.includes(kind) ? "Health Connect didn't allow it, so nothing is written. You can allow it in Health Connect." : null;
}

export const SWITCHED_OFF = "Ember & Tide has stopped writing it. What it already wrote stays in Health Connect until you remove it below.";
