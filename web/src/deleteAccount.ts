/** What the server says deleting this account would mean (GET /api/auth/me/delete). */
export interface DeleteInfo {
  only_account: boolean;
  /** why it can't be done right now: the only owner, while there are other accounts */
  blocked: string | null;
  own_side: boolean;
  /** another account is on the same side of the bed: what is stored about it stays */
  shared_side: boolean;
}

/** An app that is newer than its server. */
export const SERVER_OLD = "This server is too old to delete accounts. Update it, then try again.";

/** May this account take its nights with it? */
export const canErase = (i: DeleteInfo): boolean => i.own_side && !i.shared_side;

/**
 * What is about to happen, a sentence or two each, following the switch ("Also delete my nights …"). The iPhone app
 * says the same (EmberKit, AccountWords).
 */
export function deleteWords(i: DeleteInfo, erase: boolean): string[] {
  const gone = erase && canErase(i);
  const out = ["This deletes your sign-in on this server. You are signed out on every phone, watch and browser, and the keys and invites you made stop working."];
  if (gone) out.push("Your nights, what was learned about you, your settings and your connected services are deleted too. This can't be undone. Your side of the bed is switched off until someone sets it up.");
  else if (i.own_side) out.push("Your nights and your plan stay on the server, and the bed keeps following your plan.");
  if (i.own_side && i.shared_side) out.push("Another account uses your side of the bed too, so its nights can't be deleted from here.");
  if (i.only_account) out.push("This is the only account, so the server goes back to its first-time setup. That works only from home, with the setup code from the server's log.");
  return out;
}
