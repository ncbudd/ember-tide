/**
 * Which morning cards ("night-<date>", "review-<date>", "sugg-<date>", or one suggestion on the last) are put away.
 *
 * At home the server keeps this, for every device. The card hides here at once and stays hidden only if the server took
 * it: one it still has must not look put away.
 *
 * The public demo is one server that many people look at, so nothing is sent there. What a visitor put away is kept on
 * their own device, until the demo starts over: `demo_run` comes with the demo's cards (and only there) and is a new id
 * after each reset.
 */
interface Item { id: string; proposal?: { to: number | string } | null }
interface AnyCard { id: string; items?: Item[] }
interface Box { getItem(k: string): string | null; setItem(k: string, v: string): void }

const KEY = "et-demo-away";

/** One suggestion on a card. With another time or temperature it is a new suggestion, as on the server. */
export function suggKey(card: string, s: Item): string { return `${card} ${s.id} ${s.proposal?.to ?? ""}`; }

export function morningAway(box: Box) {
  const here = new Set<string>();                        // this visit (all there is at home, or where storage is blocked)
  const name = (person: string, what: string, run = "") => `${run} ${person} ${what}`;
  const kept = (run: string): string[] => {              // on this device, from this run of the demo
    try { return (JSON.parse(box.getItem(KEY) ?? "[]") as string[]).filter(n => n.startsWith(`${run} `)); } catch { return []; }
  };
  return {
    /** The cards still to show; suggestions put away are left out, and their card goes with the last one. */
    left<C extends AnyCard>(feed: { cards: C[]; demo_run?: string }, person: string): C[] {
      const run = feed.demo_run, stored = run ? kept(run) : [];
      const gone = (what: string) => here.has(name(person, what, run)) || stored.includes(name(person, what, run));
      return feed.cards.filter(c => !gone(c.id))
        .map(c => (c.items ? { ...c, items: c.items.filter(s => !gone(suggKey(c.id, s))) } : c))
        .filter(c => !c.items || c.items.length > 0);
    },
    /** Put away at once; `send` tells the server (never called in the demo). The answer is null, or why it didn't work:
     *  then it is back among the cards and the person should hear about it. */
    async putAway(person: string, what: string[], run: string | undefined, send: () => Promise<unknown>): Promise<string | null> {
      const names = what.map(w => name(person, w, run));
      names.forEach(n => here.add(n));
      if (run) {
        try { box.setItem(KEY, JSON.stringify([...kept(run), ...names])); } catch { /* private window: gone for this visit */ }
        return null;
      }
      try { await send(); return null; }
      catch (e) { names.forEach(n => here.delete(n)); return (e as Error).message; }
    },
  };
}

/** The morning cards show between getting up and going to bed again. In bed for the night (it is about to begin) or with a
 *  hot or cold flash running, tonight's buttons belong on the screen: last night would push them off it. */
export function morningVisible(state: string, inBed: boolean, flash: boolean): boolean {
  return state !== "rhythm" && state !== "out_of_bed_hold" && !(state === "waiting" && inBed) && !flash;
}
