import type { PersonView } from "./types";

/** What a key, a launcher shortcut or a typed command asks of the bed. "off" (off tonight), "off_now" (turn off) and
 *  "on" mean exactly that, however often they are sent; only "toggle" (the O key, which says "Off tonight, or back
 *  on") may turn a side back on. */
export type BedAction = "hot" | "cold" | "extend" | "stop" | "warmer" | "cooler" | "off" | "off_now" | "on" | "toggle" | "pause";
export type ActionId = BedAction | "simple" | "tonight";

/** One request to the server and the short line shown for it; `path` missing = only the line. The line is shown
 *  once the server has answered, and `after` words it from what the side is really doing then: "Back on" is only
 *  said of a side that is on. */
export type BedCommand = { path?: string; body?: unknown; say: string; after?: (p: PersonView) => string };

/** The line for a command that has been carried out, given this person's side as the server now reports it. */
export const saidAfter = (c: BedCommand, p: PersonView | undefined): string => (p && c.after ? c.after(p) : c.say);

/** Plain-language commands from a launcher or the share sheet → an action id. A command never toggles. */
export function parseCommand(text: string): ActionId | null {
  const t = text.toLowerCase().replace(/['’]/g, "").replace(/[^a-z0-9+\- ]/g, " ").replace(/\s+/g, " ").trim();
  if (!t) return null;
  // whole words/phrases only ("tonight" must not count as "on")
  const words = ` ${t} `;
  const has = (...w: string[]) => w.some(x => words.includes(` ${x} `));
  if (has("stop flash", "stop", "thats enough", "enough")) return "stop";
  if (has("5 more", "five more", "extend", "+5")) return "extend";
  if (has("cold flash", "im cold", "i am cold", "warm me")) return "cold";
  if (t === "hot" || t === "cold") return t as ActionId;
  if (has("hot flash", "im hot", "i am hot", "cool me")) return "hot";
  if (has("warmer", "warm up", "hotter", "+")) return "warmer";
  if (has("cooler", "cool down", "colder", "-")) return "cooler";
  if (has("off tonight")) return "off";
  if (has("turn off", "switch off")) return "off_now";      // about the bed right now, not about the coming night
  if (has("off")) return "off";
  if (has("back on", "turn on", "resume", "on")) return "on";
  if (has("pause")) return "pause";
  if (has("simple", "night screen")) return "simple";
  if (has("tonight", "open")) return "tonight";
  return null;
}

/**
 * What one action does to this person's side right now: the request to send and the line to show, or null when the
 * action does not apply (the key is then left alone). The same whether it came from a key, a launcher shortcut or a
 * typed command. `step` is one step on the controls in °C and `clamp` keeps a temperature inside the bed's range.
 */
export function bedCommand(a: BedAction, p: PersonView, now: number, src: string, step: number, clamp: (c: number) => number): BedCommand | null {
  const base = `/api/people/${p.id}`;
  const n = p.night;
  const g = n.guest;
  if (g) {
    // a side lent to a guest: only its temperature and on/off; flashes, pause and the rest don't apply
    const path = `/api/guest/${p.zone}/set`;
    switch (a) {
      case "warmer": case "cooler":
        return { path, body: { temp_c: clamp(g.temp_c + (a === "warmer" ? step : -step)), ...(g.on ? {} : { on: true }) },
          say: a === "warmer" ? "Guest side a little warmer" : "Guest side a little cooler" };
      // "off" is off: sent again (a second tap on a link, an automation repeating itself) it must not turn the side on
      case "off": case "off_now": return { path, body: { on: false }, say: "Guest side off" };
      case "toggle": return { path, body: { on: !g.on }, say: g.on ? "Guest side off" : "Guest side on" };
      case "on": return g.on ? null : { path, body: { on: true }, say: "Guest side on" };
      default: return { say: "This side is lent to a guest: just ↑ ↓ for temperature and O for on/off." };
    }
  }
  const skip: BedCommand = { path: `${base}/tonight`, body: { action: "skip", source: src }, say: "Off for tonight" };
  // a side that was on by hand; a server from before 0.1.56 left a flash running here, so say what is true
  const handOff: BedCommand = { path: `${base}/adjust/clear?source=${src}`, say: "Turned off",
    after: q => (q.night.target_c == null ? "Turned off" : "A flash is still running. X stops it.") };
  switch (a) {
    case "hot": case "cold":
      return { path: `${base}/flash`, body: { kind: a, source: src }, say: a === "hot" ? "Hot flash" : "Cold flash" };
    case "extend": {
      if (!(n.flash && now < n.flash.end)) return null;
      const m = p.settings[n.flash.kind === "hot" ? "hot_flash" : "cold_flash"].extend_min;
      return { path: `${base}/flash/extend?source=${src}`, say: m === 1 ? "1 more minute" : `${m} more minutes` };
    }
    case "stop":
      return n.flash ? { path: `${base}/flash/stop?source=${src}`, say: "Flash stopped" } : null;
    case "warmer": case "cooler":
      if (n.target_c == null) return { say: "Your side is off right now. N turns it on." };
      return { path: `${base}/adjust`, body: { delta_c: (a === "warmer" ? 1 : -1) * step, until: "next_phase", source: src },
        say: a === "warmer" ? "A little warmer" : "A little cooler" };
    case "off":
      // already off for tonight: the same request again (the server takes a repeated Off as nothing new, and it still
      // stops a flash started since). It never turns the side back on.
      return n.override?.manual ? handOff : skip;
    case "off_now":
      // "turn off" ends what is on: a side on by hand, or the night that is running. Sent again, or to a side that is
      // off anyway, it changes nothing: it must not cost the coming night
      if (n.override?.manual) return handOff;
      return n.target_c == null ? { say: "Your side is already off" } : skip;
    case "toggle":
      if (n.override?.manual) return handOff;
      return n.state === "skipped" ? bedCommand("on", p, now, src, step, clamp) : skip;
    case "on": {
      // resuming puts tonight's plan back; during the day that leaves the side off until wind-down, and saying
      // "Back on" then would be wrong
      if (n.state === "skipped" || n.state === "paused") return { path: `${base}/tonight`, body: { action: "resume", source: src }, say: "Back on",
        after: q => (q.night.target_c != null ? "Back on" : "Tonight is back on") };
      if (n.target_c != null) return null;
      const t = p.phases[0]?.temp_c;
      return t == null ? null : { path: `${base}/adjust`, body: { temp_c: t, minutes: 60, until: "next_phase", source: src }, say: "On for an hour" };
    }
    case "pause":
      return { path: `${base}/tonight`, body: { action: "pause", minutes: 60, source: src }, say: "Paused for an hour" };
  }
}
