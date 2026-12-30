// A pet question that was answered (here, by the partner for the same visit, or by "Fix this night") should not stay
// on the phone as a notification. There are two kinds: the morning's "Was <pet> on the bed around ...?" and the
// live "Is that you in bed, or <pet>?".

/** The notification kinds a pet question arrives as. */
export const PET_PUSH_KINDS = ["pet_question", "pet_live"] as const;

type Shown = { close(): void };
export interface Worker { getNotifications(filter: { tag: string }): Promise<Shown[]> }

/**
 * Take this person's pet-question notifications off this phone.
 * `clearNative` clears one kind in the Android app (which shows its own notifications); `worker` is the page's
 * service-worker registration, where Web Push shows each kind under the tag et-<kind>-<person>.
 */
export async function clearPetPushes(person: string, clearNative: ((kind: string) => unknown) | null, worker: Worker | null | undefined): Promise<void> {
  for (const kind of PET_PUSH_KINDS) {
    if (clearNative) void clearNative(kind);
    try { (await worker?.getNotifications({ tag: `et-${kind}-${person}` }))?.forEach(n => n.close()); } catch { /* nothing to clear */ }
  }
}
