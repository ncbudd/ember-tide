import { useEffect, useState } from "react";
import { useNavigate } from "react-router-dom";
import { api } from "../api";
import type { PersonSettings } from "../types";
import type { WearableStatus } from "../wearables";
import { type Surface, settingHref } from "./registry";

interface Tip { id: string; text: string; why: string; label: string; patch?: Partial<PersonSettings>; to?: string }

const KEY = (pid: string) => `et.suggested.${pid}`;
const readDismissed = (pid: string): string[] => { try { return JSON.parse(localStorage.getItem(KEY(pid)) || "[]"); } catch { return []; } };

/** The recommended settings someone hasn't got yet, most useful first. Each one is a single tap to fix or to hide. */
function tips(s: PersonSettings, ctx: { app: boolean; surface: Surface; hasWatch: boolean }): Tip[] {
  const n = s.notify ?? {};
  const out: Tip[] = [];
  const problems = (["problems", "left_on", "target"] as const).filter(k => n[k] === false);
  if (problems.length) out.push({ id: "alerts", text: "Turn on alerts for problems", why: "So you hear if the bed can't be reached, a side is left on empty, or it isn't reaching its temperature.",
    label: "Turn on", patch: { notify: { ...n, problems: true, left_on: true, target: true } } });
  if (n.quiet_hours === false) out.push({ id: "quiet", text: "Keep notifications quiet while you sleep", why: "Nothing between bedtime and wake; it all waits for the morning summary.",
    label: "Turn on", patch: { notify: { ...n, quiet_hours: true } } });
  if (s.autopilot.mode === "off") out.push({ id: "autopilot", text: "Let Autopilot suggest small changes", why: "It only suggests: nothing changes overnight until you say so.",
    label: "Turn on suggestions", patch: { autopilot: { ...s.autopilot, mode: "suggest" } } });
  if (!ctx.app && !s.wearable && !ctx.hasWatch) out.push({ id: "watch", text: "Tell Ember & Tide about your watch or ring", why: "Sleep stages and heart rate make your nights and Autopilot more accurate.",
    label: "Pick one", to: settingHref("health-connect", ctx.surface) });
  if ((s.wake_with_alarm ?? true) === false && ctx.app) out.push({ id: "alarm", text: "Wake with your phone's alarm", why: "The warm wake moves to match your next alarm, earlier or later.",
    label: "Turn on", patch: { wake_with_alarm: true } });
  return out;
}

/**
 * "Suggested for you" at the top of Settings: up to two recommended settings this person hasn't set yet. "Not now"
 * hides one on this device.
 */
export default function Suggested({ pid, s, save, app, surface }: { pid: string; s: PersonSettings; save: (p: Partial<PersonSettings>) => void; app: boolean; surface: Surface }) {
  const nav = useNavigate();
  const [hidden, setHidden] = useState<string[]>(() => readDismissed(pid));
  // A watch added in Studio, Devices (or Health Connect) sends data without the "which watch" answer being set
  const [hasWatch, setHasWatch] = useState<boolean | null>(null);
  useEffect(() => {
    let live = true;
    api.get<WearableStatus[]>(`/api/people/${pid}/wearables`).then(r => live && setHasWatch(!!r?.length)).catch(() => live && setHasWatch(false));
    return () => { live = false; };
  }, [pid]);
  const list = tips(s, { app, surface, hasWatch: hasWatch !== false }).filter(t => !hidden.includes(t.id)).slice(0, 2);
  if (!list.length) return null;
  const hide = (id: string) => {
    const next = [...hidden, id];
    setHidden(next);
    try { localStorage.setItem(KEY(pid), JSON.stringify(next)); } catch { /* private window: shows again next time */ }
  };
  return (
    <section className="card suggested" aria-label="Suggested for you">
      <div className="k">Suggested for you</div>
      {list.map(t => (
        <div key={t.id} className="sugg">
          <span><b style={{ fontWeight: 500 }}>{t.text}</b><br /><span className="mute" style={{ fontSize: 12.5 }}>{t.why}</span></span>
          <span className="sugg-btns">
            <button type="button" className="btn pri" onClick={() => { if (t.patch) save(t.patch); else if (t.to) nav(t.to, { state: { jump: Date.now() } }); }}>{t.label}</button>
            <button type="button" className="link" onClick={() => hide(t.id)}>Not now</button>
          </span>
        </div>
      ))}
    </section>
  );
}
