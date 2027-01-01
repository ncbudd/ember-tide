import type { Snapshot } from "./types";

/** Would restarting the hub or adding water interrupt someone now? The server's own rule (`running_sides`): a night that
 *  runs, or a side lent to a guest. It refuses unless told to go ahead, so the page has to see what it sees. */
export function sideRunning(snap: { people: { night: Pick<Snapshot["people"][number]["night"], "state"> }[]; guest?: object }): boolean {
  return snap.people.some(p => ["rhythm", "out_of_bed_hold"].includes(p.night.state)) || Object.keys(snap.guest ?? {}).length > 0;
}
