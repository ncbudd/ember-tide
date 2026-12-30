// "Turn off on this phone" is the person's choice for this phone, and it has to outlast the app: signing in (every
// time the app starts) turns Google push on by itself where both ends are ready, which used to undo it.

const KEY = "et-push-off";
type Box = Pick<Storage, "getItem" | "setItem" | "removeItem">;
const own = (): Box | null => { try { return localStorage; } catch { return null; } };

/** Notifications were turned off on this phone by hand, and not turned on again since. */
export function pushTurnedOff(box: Box | null = own()): boolean {
  try { return box?.getItem(KEY) === "1"; } catch { return false; }
}

/** Remember what the person chose on this phone: `on` false = "Turn off on this phone", true = any "Turn on". */
export function notePushChoice(on: boolean, box: Box | null = own()): void {
  try { if (on) box?.removeItem(KEY); else box?.setItem(KEY, "1"); } catch { /* private mode: nothing to keep it in */ }
}

/**
 * At sign-in: turn Google push on without asking? Only on a phone where notifications were never set up, Google push
 * is ready on the phone and on the server, and nobody turned them off here.
 */
export function autoEnablePush(st: { method: string | null; fcm_available: boolean }, serverFcm: boolean, turnedOff: boolean): boolean {
  return !st.method && st.fcm_available && serverFcm && !turnedOff;
}
