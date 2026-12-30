// An account that may only look gets Settings with every control switched off. Its own account is the exception:
// signing out, its password and its signed-in devices belong to the person, whatever their role (the server allows
// /api/auth/me/* and signing out to every signed-in account).

/** The parts of Settings that are about the signed-in account itself. */
const OWN: ReadonlySet<string> = new Set(["account"]);

/** Are the controls of this part of Settings switched off for this account? */
export function sectionLocked(section: string, readOnly: boolean): boolean {
  return readOnly && !OWN.has(section);
}

/** The parts that only start something the server refuses to an account that can only look: setup again, moving in. */
const STARTS: ReadonlySet<string> = new Set(["setup"]);

/** Is this part of Settings left out for this account? */
export function sectionHidden(section: string, readOnly: boolean): boolean {
  return readOnly && STARTS.has(section);
}

/**
 * Can this account read this person's settings? To an account that may not (one that can only look and has no side of
 * its own), the server sends just the few fields the bed's screens need: colour, units, flash lengths and what a
 * partner may do. The Settings page has nothing to show for those, apart from the account itself.
 */
export function settingsReadable(settings: object | null | undefined): boolean {
  return !!settings && "autopilot" in settings && "notify" in settings;
}

/**
 * Does this person still get first-time setup on this account? Not once it is done, and with sign-in on only on
 * their own account (the owner peeking at the partner's view must not use it up). Never on an account that can only
 * look: it cannot save a single answer, so setup would come back at every start.
 */
export function needsWelcome(me: { id: string; settings: { welcomed?: boolean } } | undefined, enabled: boolean,
  myPerson: string | null | undefined, role?: string | null): boolean {
  if (!me || me.settings.welcomed) return false;
  if (enabled && role === "viewer") return false;
  return !enabled || myPerson === me.id;
}
