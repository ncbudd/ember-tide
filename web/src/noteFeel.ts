/**
 * "How did the temperature feel?": the answer shows at once, and goes back to what it was when it could not be saved
 * (it must not read "Noted: too warm" while Autopilot never got it). True when it was saved.
 */
export async function noteFeel(answer: string, before: string | null | undefined,
                               show: (feel: string | null) => void, save: () => Promise<unknown>): Promise<boolean> {
  show(answer);
  try { await save(); return true; } catch { show(before ?? null); return false; }
}
