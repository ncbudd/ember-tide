// The Rhythm tab's edits on their way to the server. They live outside the screen, so leaving it and coming back can
// neither lose an edit nor start from a copy that is missing one (the whole rhythm is saved each time, so the next
// save would undo it). No runtime imports, so tests/rhythmEdits.test.mjs runs this file as it is.
import type { Rhythm } from "./types";

export interface RhythmLink {
  read: (pid: string) => Promise<Rhythm[]>;
  save: (pid: string, r: Rhythm) => Promise<unknown>;      // replaces the whole rhythm
  refused: (e: unknown) => boolean;                        // the server's own no: the same rhythm would be refused again
  saved: () => void;
  failed: (e: Error) => void;
  later: (fn: () => void, ms: number) => () => void;       // a timer; returns how to cancel it
}

/** One rhythm of one sleeper. */
interface Entry {
  pid: string;
  stored: Rhythm;                  // what the server has, as far as we know
  latest: Rhythm;                  // what the person sees; the same object as `stored` when there is nothing to save
  sending: Rhythm | null;          // the save on its way
  done: Promise<void>;             // when that one has ended
  again: boolean;                  // newer edits are due as soon as it has
  wait: (() => void) | null;       // cancels the short pause after the last edit
  sent: Rhythm[];                  // what was in saves that failed on the way: any of them may have arrived
  refused: boolean;
}

const same = (a: unknown, b: unknown): boolean => JSON.stringify(a) === JSON.stringify(b);

/** What the person changed (`from` → `mine`), put on a newer copy. What was changed there since stays as it is there.
 *  (The tab changes only the schedule and the phases.)
 *  `sent`: older copies of `mine` whose saves got no answer. Each may have arrived all the same, so a value from one of them
 *  is no change made elsewhere: the newest edit goes on top of it, also when that is how it was in the beginning. */
function onto(from: Rhythm, mine: Rhythm, newer: Rhythm, sent: Rhythm[]): Rhythm {
  const known = [from, ...sent];
  const pick = <T extends object>(ours: T[], b: T, c: T): T => {
    const out = { ...c };
    for (const k of Object.keys(b) as (keyof T)[]) if (!same(b[k], c[k]) && ours.some(a => same(a[k], c[k]))) out[k] = b[k];
    return out;
  };
  return {
    ...newer,
    schedule: pick(known.map(r => r.schedule), mine.schedule, newer.schedule),
    phases: newer.phases.map(p => {
      const b = mine.phases.find(x => x.id === p.id);
      return b ? pick(known.flatMap(r => r.phases.filter(x => x.id === p.id)), b, p) : p;
    }),
  };
}

export function createRhythmEdits(link: RhythmLink, pauseMs = 700) {
  const entries = new Map<string, Entry>();
  let turn = 0;                                            // moves on with every save sent and every read taken
  const key = (pid: string, rid: string) => `${pid}/${rid}`;
  const of = (pid: string) => [...entries.values()].filter(e => e.pid === pid);
  const open = (e: Entry) => e.latest !== e.stored && !e.refused;

  // one save at a time for each rhythm: what changes meanwhile goes out right after it
  const send = (e: Entry): void => {
    e.wait?.();
    e.wait = null;
    if (e.sending) { e.again = e.latest !== e.sending; return; }
    if (!e.sent.length && same(e.latest, e.stored)) { e.latest = e.stored; link.saved(); return; }      // changed and changed back
    const r = e.sending = e.latest;
    turn++;
    e.done = (async () => {
      try {
        await link.save(e.pid, r);
        e.stored = r;
        e.sent = [];
        if (e.latest === r) link.saved();                  // with newer edits waiting, their save says it
      } catch (x) {
        const no = link.refused(x);
        if (!no && !e.sent.includes(r)) e.sent.push(r);
        e.refused = no && e.latest === r;
        link.failed(x as Error);                           // the edit stays in `latest`: the next save has it too
      }
      e.sending = null;
      if (e.again) { e.again = false; send(e); }
    })();
  };

  const take = (pid: string, list: Rhythm[]): Rhythm[] => {
    turn++;
    for (const [k, e] of entries) if (e.pid === pid && !list.some(r => key(pid, r.id) === k)) { e.wait?.(); entries.delete(k); }     // deleted: saving it would bring it back
    return list.map(r => {
      const e = entries.get(key(pid, r.id));
      if (!e || !open(e)) {
        entries.set(key(pid, r.id), { pid, stored: r, latest: r, sending: null, done: Promise.resolve(), again: false, wait: null, sent: [], refused: false });
        return r;
      }
      const mine = onto(e.stored, e.latest, r, e.sent);
      e.stored = r;
      e.latest = same(mine, r) ? r : mine;
      e.sent = [];
      if (!e.wait && open(e)) send(e);                     // couldn't be saved before: try again
      return e.latest;
    });
  };

  /** Resolves when no save for this sleeper is on its way. Read a rhythm only after this, or the answer may be older than an edit. */
  const settled = async (pid: string): Promise<void> => {
    for (let busy = of(pid).filter(e => e.sending); busy.length; busy = of(pid).filter(e => e.sending)) await Promise.all(busy.map(e => e.done));
  };

  return {
    settled,
    /** This sleeper's rhythms from the server, with any edit that isn't saved yet on top. */
    load: async (pid: string): Promise<Rhythm[]> => {
      for (;;) {
        await settled(pid);
        const t = turn, list = await link.read(pid);
        if (t === turn) return take(pid, list);            // otherwise something was saved meanwhile, and this may be from before it
      }
    },
    /** A changed rhythm (one that `load` gave): saved after a short pause, so rapid taps are one save. */
    edit: (pid: string, next: Rhythm): void => {
      const e = entries.get(key(pid, next.id));
      if (!e) return;                                      // deleted meanwhile, see `take`
      e.latest = next;
      e.refused = false;
      e.wait?.();
      e.wait = link.later(() => send(e), pauseMs);
    },
    /** Save what isn't saved yet now, without the pause: the screen or the app is being left. */
    flush: (pid: string): void => { for (const e of of(pid)) if (open(e) && e.latest !== e.sending) send(e); },
    unsaved: (pid: string): boolean => of(pid).some(open),
  };
}
export type RhythmEdits = ReturnType<typeof createRhythmEdits>;
