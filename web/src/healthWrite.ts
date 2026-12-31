/**
 * "Write to Health Connect" on the Settings page: every decision and every sentence, with no imports, so it can be
 * tested by itself (web/tests/healthWrite.test.mjs). The Android app does the writing (HealthWriter.kt); the server
 * says what can be written and from which source (GET /api/people/{pid}/health-export).
 */

/** One source the server offers for a kind. `name`: the source in a word or two ("Orion"); older servers leave it out. */
export interface WriteOffer { id: string; label: string; name?: string }
/** kind → the sources it can be written from, best first. No entry or an empty list: this bed or home has none. */
export type WriteOffers = Record<string, WriteOffer[]>;

/** What the app answers (EmberHealth.writeStatus). */
export interface WriteReport {
  ts: number; nights: Record<string, number>; removed: number; failed: number; gone: string[]; full?: boolean; error?: string;
  have?: Record<string, number>;              // kind → how many of the finished nights it looked at the chosen source has
  late?: string[];                            // kinds whose chosen source has nothing for the newest finished night yet
}
export interface WriteStatus {
  sdk: "available" | "update" | "unavailable";
  choices: Record<string, string>;            // kind → source, for the kinds that are on
  allowed: string[];                          // kinds Health Connect lets the app write
  needs_permission: string[];                 // on, but not allowed yet
  written: Record<string, { nights: number; newest: string; source: string }>;
  report?: WriteReport;
  wrote?: string[];                           // kinds this phone has ever written (app builds that keep track)
  refused?: number;                           // nights Health Connect did not accept: left out, and not tried again as they are
  others: string[];                           // kinds this phone wrote for another account, still in Health Connect: remove first
  not_removed?: string[];                     // after "Remove": kinds that were written but could not be deleted (no permission)
  not_checked?: string[];                     // after "Remove": other kinds it may not write, so it could not look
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
  others: s.others ?? [],
});

/**
 * Whose nights these are decides who is offered the writing: an account with a side of its own. A view-only account
 * looks at someone else's nights; they don't belong in the health data of the phone it is signed in on. `person`: the
 * account's own person.
 *
 * With sign-in off on the server nothing is offered: the app's background work (reading from Health Connect and
 * writing to it alike) runs on the account's session, and there is none. A switch there could never write anything.
 */
export const mayWrite = (signInOn: boolean, role: string | null | undefined, person: string | null | undefined) =>
  signInOn && !!person && role != null && role !== "viewer";

/** Why the part has no switches, when the reason is the server and not the person. `null`: nothing to say. */
export const writeBlocked = (signInOn: boolean, person: string | null | undefined): string | null =>
  !signInOn && person ? "Nights can be written to Health Connect once sign-in is turned on for your server. With sign-in off, this phone has no account to write them for." : null;

/**
 * The list of what can be written was refused: is this a server from before it could? Only when it does not know the
 * route at all ("Not Found", or the wrong method). A server that knows the route answers 404 too, for a person it
 * does not have, and says so; that, like no answer at all, is not a reason to ask for an update.
 */
export const serverTooOld = (status: number, message: string): boolean =>
  status === 405 || (status === 404 && !/unknown person/i.test(message));

/** Next to the switches when the server did not answer what can be written (away from home): they can't be changed now. */
export const OFFERS_UNREACHED = "Your server couldn't be reached, so these can't be changed right now.";

/**
 * May a kind's switch be moved now? Not while the server did not say what can be written (`unreached`): the page says
 * they can't be changed, so they don't move. Otherwise a kind that is on can be turned off, and one that is off can be
 * turned on when there is a source for it.
 */
export const canSwitch = (offers: WriteOffers | null, kind: string, on: boolean, unreached: boolean): boolean =>
  !unreached && (on || (offers?.[kind] ?? []).length > 0);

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
    // declined just now or taken away later in Health Connect: the app cannot tell which, so the words fit both
    if (st.needs_permission.includes(kind)) return "Health Connect doesn't allow this right now. Tap Allow below.";
  }
  if (!all.length) return k.none;
  return all.length === 1 ? `${k.what} From: ${all[0].label}.` : k.what;
}

/** Next to the Allow button: the kinds that are on and may not be written. */
export const NOT_ALLOWED = (kinds: string[]): string =>
  `Not allowed right now: ${kinds.map(k => WRITE_KINDS.find(x => x.key === k)?.label.toLowerCase() ?? k).join(", ")}`;

/** What the page says, in place of the switches, when the server is from before it could hand out nights. */
export const SERVER_OLD = "Your Ember & Tide server needs an update before nights can be written.";
/** The status line under that note: left out when it would only be the same sentence again. */
export const statusUnderNote = (line: string, old: boolean): string => old && line === SERVER_OLD ? "" : line;

/** What went wrong on the last run, in words. `partial`: something was written or taken back before it. `null`: nothing did. */
export function troubleText(code: string | undefined, partial = false): string | null {
  switch (code) {
    case undefined: case "": return null;
    case "signin": return "Sign in again so your nights can be written.";
    case "server_old": return SERVER_OLD;
    case "person": return "Your server no longer has this person, so nothing is written.";
    case "server": return partial ? "Then your server couldn't be reached, so the rest wasn't written. The next sync tries again."
      : "Your server couldn't be reached, so nothing new was written. The next sync tries again.";
    case "permission": return "Health Connect no longer allows this. Tap Allow below.";
    default: return "Health Connect didn't take everything this time. The rest is written on the next sync.";
  }
}

/** Why a run that had nothing to do had nothing to do. An app build that doesn't say (`have` missing) reads as up to date. */
function idle(st: WriteStatus, on: string[]): string {
  const r = st.report!;
  const allowed = on.filter(k => !st.needs_permission.includes(k));
  if (r.have && allowed.length && allowed.every(k => !(r.have![k] > 0))) return "There was no finished night to write yet";
  return "Health Connect already had your nights";
}

/** The chosen sleep source has nothing for the newest finished night yet (the bed maker scores a night some time after
 *  it ended; a ring's account syncs when its app does). */
function lateText(st: WriteStatus, offers: WriteOffers | null | undefined): string | null {
  if (!(st.report?.late ?? []).includes("sleep") || !st.choices.sleep || st.needs_permission.includes("sleep")) return null;
  const src = offersFor(offers ?? null, "sleep").find(o => o.id === st.choices.sleep);
  return `${src?.name ?? "Your sleep source"} has nothing for your last night yet. It is written once it arrives.`;
}

/** The status line under the switches: what happened last. Empty while nothing is on and nothing was written. */
export function statusLine(st: WriteStatus, now: number, offers?: WriteOffers | null): string {
  const on = Object.keys(st.choices).filter(known);
  const r = st.report;
  if (!on.length) {
    const left = Object.keys(st.written).filter(known);
    return left.length ? `Writing is off. What was written earlier (${list(left.map(k => NAME[k]))}) is still in Health Connect.` : "";
  }
  const waiting = on.filter(k => st.needs_permission.includes(k));
  if (waiting.length === on.length) return "Nothing is written until Health Connect allows it.";
  if (!r) return "Your last nights are written on the next sync.";
  const wrote = Object.entries(r.nights).filter(([k, n]) => known(k) && n > 0).map(([k, n]) => `${NAME[k]} for ${nightsOf(n)}`);
  // taken back: the chosen source has nothing for that night (any more): the night is gone, was an away night after
  // all, or the source was changed to one that has no such night
  const took = r.removed > 0 ? `${wrote.length ? "took" : "Took"} back ${nightsOf(r.removed)} the source you chose has nothing for` : "";
  const partial = wrote.length > 0 || r.removed > 0;
  const trouble = troubleText(r.error, partial);
  const did = wrote.length ? `Wrote ${list(wrote)}${took ? ` and ${took}` : ""}` : took || idle(st, on);
  const when = ago(r.ts, now);
  const out = [trouble && !partial ? trouble : `${did}, ${when}.${trouble ? ` ${trouble}` : ""}`];
  if (!trouble || partial) { const late = lateText(st, offers); if (late) out.push(late); }
  const no = st.refused ?? 0;
  if (no > 0) out.push(`Health Connect did not accept ${nightsOf(no)}, so ${no === 1 ? "it is" : "they are"} left out.`);
  return out.join(" ");
}
const cap = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);

/** What is in Health Connect now, per kind that is on: "Sleep: 7 nights, the newest Thursday". Dates stay with the caller. */
export function inHealthConnect(st: WriteStatus): { kind: string; label: string; nights: number; newest: string }[] {
  return WRITE_KINDS.filter(k => st.written[k.key]?.nights > 0).map(k => ({ kind: k.key, label: k.label, nights: st.written[k.key].nights, newest: st.written[k.key].newest }));
}

/**
 * Health Connect keeps one set of records for this app, whoever they were written for. After the phone was signed in
 * for another account (or on another server) what it wrote before is still there and is not this account's. Nothing
 * is written next to it and nothing is deleted on its own: the part shows this line and Remove in place of the
 * switches. Someone signing back in gets it too (the phone no longer knows the records for theirs). "" when there is
 * nothing of the kind.
 */
export function othersLine(st: WriteStatus): string {
  const kinds = st.others.filter(known);
  if (!kinds.length) return "";
  const names = (ks: string[]) => list(ks.map(k => NAME[k]));
  const locked = othersLocked(st);
  return `This phone wrote ${names(kinds)} for another account into Health Connect. Remove ${kinds.length === 1 ? "it" : "them"} first, so two people's nights don't mix.`
    + (locked.length ? ` Health Connect doesn't let Ember & Tide change ${names(locked)} right now: allow that in Health Connect, then remove.` : "");
}
/** Of those, the kinds Remove cannot delete as things are: Health Connect lets an app delete only what it may write. */
export const othersLocked = (st: WriteStatus): string[] => st.others.filter(k => known(k) && !st.allowed.includes(k));

/** Does this part need the person's eye (the section opens itself and says so)? */
export function writeTrouble(st: WriteStatus, offers: WriteOffers | null): boolean {
  if (st.others.some(known)) return true;
  const on = Object.keys(st.choices).filter(known);
  if (!on.length) return false;
  return on.some(k => st.needs_permission.includes(k) || sourceGone(st, offers, k)) || ["signin", "server_old", "permission"].includes(st.report?.error ?? "");
}

/** The fold's one-line summary. */
export function writeSummary(st: WriteStatus, offers: WriteOffers | null): string {
  if (st.others.some(known)) return "Needs a look";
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

/**
 * After "Remove what Ember & Tide wrote". Health Connect lets an app delete only what it may still write. A kind that
 * was written and may no longer be (`not_removed`) is still there, and is said first. A kind it may not write and has
 * no note of having written (`not_checked`) could not be looked at: said too, so "Removed" never claims more than was done.
 */
export function removedText(st: WriteStatus): string {
  const left = (st.not_removed ?? []).filter(known);
  const blind = (st.not_checked ?? []).filter(k => known(k) && !left.includes(k));
  const names = (ks: string[]) => list(ks.map(k => NAME[k]));
  // another account's records that are still there: the line above stays, names them and says what to do
  const others = st.others.filter(known);
  if (others.length) return `Ember & Tide could not remove ${names(others)}.`;
  if (left.length) {
    const how = "Allow it again and remove once more, or delete it in Health Connect itself.";
    // while the list still has such a kind, the status line next to this says "Writing is off" and what is still there
    return Object.keys(st.written).some(known) ? `Health Connect no longer lets Ember & Tide change ${names(left)}. ${how}`
      : `Writing is off. Health Connect no longer lets Ember & Tide change ${names(left)}, so that part is still there. ${how}`;
  }
  if (blind.length === WRITE_KINDS.length) return `Writing is off. Ember & Tide may not write to Health Connect, so it could not look for anything to remove. If it wrote there before, delete it in Health Connect itself.`;
  if (blind.length) return `Removed. Writing is off. Ember & Tide may not write ${names(blind)} to Health Connect, so it did not look for ${blind.length === 1 ? "that" : "those"}.`;
  return "Removed. Writing is off.";
}

/**
 * Disconnect gives every Health Connect permission back, the ones for writing too, and after that this app can no
 * longer delete what it wrote. So when something of its own may be in there, Disconnect asks first. "May be": a kind
 * is on, the list has nights, the phone remembers having written, or writing is still allowed (an install that lost
 * its list cannot know better).
 */
export const mayHaveWritten = (st: WriteStatus | null): boolean =>
  !!st && (Object.keys(st.choices).some(known) || Object.keys(st.written).some(known) || (st.wrote ?? []).some(known) || st.allowed.some(known)
    || st.others.some(known));

/** What the page says after Disconnect. `asked`: the sheet was shown. `removed`: the status after removing first, else null. */
export function disconnectedText(asked: boolean, removed: WriteStatus | null): string | null {
  if (!asked) return null;
  if (!removed) return "Disconnected. Writing is off. What Ember & Tide wrote is still in Health Connect; to delete it later, allow writing again and use Remove, or delete it in Health Connect itself.";
  const left = (removed.not_removed ?? []).filter(known);
  if (left.length) return `Disconnected. Ember & Tide could not remove ${list(left.map(k => NAME[k]))}: Health Connect no longer let it. You can delete that in Health Connect itself.`;
  return "Disconnected. What Ember & Tide wrote into Health Connect is removed.";
}

export const SWITCHED_OFF = "Ember & Tide has stopped writing it. What it already wrote stays in Health Connect until you remove it below.";
