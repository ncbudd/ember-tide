// First-time setup run again from Settings ("Run first-time setup again") starts on the person's own answers. Most
// answers are simply what is saved; the temperature unit is the exception: a new person starts on their region's unit,
// because the saved one is only the server's default until they have chosen. So a second run has to be told apart
// from a first one, on every device the person uses.

/** Left in `settings.setup_steps` by "Run first-time setup again". No step has this key, so every step is asked again. */
export const SETUP_AGAIN = "again";

type Settings = { welcomed?: boolean; units: "F" | "C"; setup_steps?: string[] };

/** What "Run first-time setup again" saves. */
export function againSettings(): { welcomed: false; setup_steps: string[] } {
  return { welcomed: false, setup_steps: [SETUP_AGAIN] };
}

/** The unit setup starts on: the person's own once they have been through setup, else their region's. */
export function startUnits(s: Settings, region: "F" | "C"): "F" | "C" {
  return s.welcomed || (s.setup_steps ?? []).includes(SETUP_AGAIN) ? s.units : region;
}

/** The steps already done, without the mark of a second run. */
export function stepsDone(steps: string[] | undefined): string[] {
  return (steps ?? []).filter(k => k !== SETUP_AGAIN);
}
