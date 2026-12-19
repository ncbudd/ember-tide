import { useState } from "react";
import { useNavigate } from "react-router-dom";
import { api } from "../api";
import { useAuth } from "../auth";
import { useApp } from "../ctx";
import { stepC, tempNum } from "../format";
import { settingHref } from "../settings/registry";
import type { BedLayout, Snapshot } from "../types";
import { sideLower } from "./BedSidePicker";
import Tip from "./Tip";
import Icon from "./Icon";
import type { PersonView } from "../types";

/** The bed's layout when one person has the whole bed, else null (a side each: the usual two-person bed). */
export function wholeBed(snap: Snapshot | null | undefined): { layout: BedLayout; sleeperZone: "left" | "right"; otherZone: "left" | "right" } | null {
  const l = snap?.layout;
  if (!l || l.usual !== "whole") return null;
  const sleeper = snap!.people.find(p => p.id === l.sleeper);
  if (!sleeper) return null;
  return { layout: l, sleeperZone: sleeper.zone, otherZone: sleeper.zone === "left" ? "right" : "left" };
}

/** What Split does, in one line: "Right side: no heating or cooling, sleep still recorded. Back to …" */
export function splitText(l: BedLayout, otherZone: string, units: "F" | "C", turnedOn = false): string {
  const side = sideLower(otherZone);
  const what = turnedOn ? "turned on for tonight, at its own temperature"
    : l.other === "off" ? "no heating or cooling, sleep still recorded" : `its own temperature, ${tempNum(l.split_temp_c, units)}°`;
  const back = l.back_to_whole ? ` Back to Whole bed ${l.back_after_min} min after it's empty in the morning.` : "";
  return `${side[0].toUpperCase()}${side.slice(1)}: ${what}.${back}`;
}

/** Split with the other side off: that side's tab on Tonight. It isn't heated or cooled, its sleep is still recorded,
 * and one button turns it on for tonight at its own temperature (Settings → Bed layouts). */
export function SplitOffCard({ person, compact = false }: { person: PersonView; compact?: boolean }) {
  const { act, snap, me } = useApp();
  const u = me?.settings.units ?? "F";
  const l = snap?.layout;
  const side = sideLower(person.zone);
  return (
    <div className="guest-card" aria-label={`${side} controls`}>
      <span className="k">{side[0].toUpperCase()}{side.slice(1)} · split</span>
      <div className="guest-temp">
        {!compact && <span className="big off" style={{ color: "var(--mute)" }}>Off</span>}
        <span className="mute guest-line">No heating or cooling tonight. Sleep on this side is still recorded.</span>
      </div>
      <button className="guest-power" onClick={() => void act("/api/layout/side-on")}>
        <Icon name="power" size={22} /> Turn this side on{l ? ` · ${tempNum(l.split_temp_c, u)}°` : ""}
      </button>
      <p className="faint guest-note">It runs at its own temperature until the bed goes back to Whole bed.</p>
    </div>
  );
}

/** Tonight, in a whole-bed home: Whole bed / Split. Split uses what's saved in Settings → Bed layouts. */
export function LayoutSwitch({ units }: { units: "F" | "C" }) {
  const { snap, act } = useApp();
  const auth = useAuth();
  const nav = useNavigate();
  const owner = !auth.state.enabled || auth.isOwner;
  const wb = wholeBed(snap);
  if (!wb) return null;
  const l = wb.layout;
  const pick = async (live: "whole" | "split") => {
    if (live !== l.live) await act("/api/layout/live", { live });      // the switch itself shows it took (act says if it didn't)
  };
  return <div className="bl-switch">
    <div className="seg" role="group" aria-label="Bed layout">
      <button aria-pressed={l.live === "whole"} onClick={() => void pick("whole")}>Whole bed</button>
      <button aria-pressed={l.live === "split"} onClick={() => void pick("split")}>Split</button>
    </div>
    {l.live === "split" && <p className="bl-note mute">{splitText(l, wb.otherZone, units, l.other === "off" && !!snap?.guest?.[wb.otherZone])}{owner && <>{" "}
      <button type="button" className="link" onClick={() => nav(settingHref("layout", "phone"), { state: { jump: Date.now() } })}>Change</button></>}</p>}
  </div>;
}

/** Settings → Bed layouts (owner): how the bed is usually used, and what Split does. */
export function BedLayoutEditor() {
  const { snap, me, say } = useApp();
  const [busy, setBusy] = useState(false);
  const l = snap?.layout;
  if (!snap || !me || !l) return null;
  const u = me.settings.units;
  const sleeper = snap.people.find(p => p.id === l.sleeper) ?? me;
  const otherZone = sleeper.zone === "left" ? "right" : "left";
  const save = async (b: Partial<BedLayout>, done?: string) => {
    setBusy(true);
    try { await api.put("/api/layout", b); if (done) say(done); }
    catch (e) { say(`Couldn't change it: ${(e as Error).message}`); }
    setBusy(false);
  };
  const whole = l.usual === "whole";
  const step = stepC(u);
  const setTemp = (sign: number) => void save({ split_temp_c: Math.min(35, Math.max(13, Math.round((l.split_temp_c + sign * step) * 100) / 100)) });
  return <div className="card list bl-edit">
    <div className="bl-usual" role="radiogroup" aria-label="How this bed is usually used">
      <button type="button" role="radio" aria-checked={!whole} disabled={busy} className="bl-card" onClick={() => whole && void save({ usual: "sides" }, "A side each")}>
        <span className="bl-art bl-art-sides" aria-hidden><i /><i /></span>
        <span className="bl-txt"><b>A side each</b><small className="mute">Two people, each with their own side. Tonight looks as it always has.</small></span>
      </button>
      <button type="button" role="radio" aria-checked={whole} disabled={busy} className="bl-card" onClick={() => !whole && void save({ usual: "whole", sleeper: me.id }, "Whole bed: both sides follow you")}>
        <span className="bl-art bl-art-whole" aria-hidden><i /></span>
        <span className="bl-txt"><b>Just me, the whole bed</b><small className="mute">Both sides follow you, so you can roll over or switch sides. Tonight gets a Whole bed / Split switch.</small></span>
      </button>
    </div>
    {whole && <>
      {sleeper.id !== me.id && <div className="row"><span>Whole bed belongs to</span><span className="mute">{sleeper.name}</span></div>}
      <p className="bl-head">When someone stays over (Split)
        <Tip label="What Split does" text={`${sleeper.id === me.id ? "You keep" : `${sleeper.name} keeps`} the ${sideLower(sleeper.zone)}. Tap Split on Tonight to use these; tap Whole bed to go back.`} /></p>
      <div className="bl-other"><span id="bl-other-k">Their side ({sideLower(otherZone)})</span>
        <span className="bl-other-opts" role="radiogroup" aria-labelledby="bl-other-k">
          <button type="button" role="radio" className="chip" aria-checked={l.other === "off"} disabled={busy} onClick={() => void save({ other: "off" })}>Off, keep tracking</button>
          <button type="button" role="radio" className="chip" aria-checked={l.other === "own_temp"} disabled={busy} onClick={() => void save({ other: "own_temp" })}>Own temperature</button>
        </span></div>
      {l.other === "off"
        ? <p className="faint bl-help">No heating or cooling on their side. Presence and sleep are still recorded.</p>
        : <div className="row"><span>Their temperature</span>
          <span className="stepper">
            <button type="button" aria-label="Cooler" disabled={busy} onClick={() => setTemp(-1)}>−</button>
            <span className="v num">{tempNum(l.split_temp_c, u)}°</span>
            <button type="button" aria-label="Warmer" disabled={busy} onClick={() => setTemp(1)}>+</button>
          </span></div>}
      <label className="row bl-back"><span>Back to Whole bed in the morning<small className="mute">{l.back_after_min} min after their side is empty</small></span>
        <input type="checkbox" className="toggle" checked={l.back_to_whole} disabled={busy} onChange={e => void save({ back_to_whole: e.target.checked })} /></label>
    </>}
  </div>;
}

export const layoutSummary = (l?: BedLayout) => !l || l.usual === "sides" ? "A side each" : l.live === "split" ? "Whole bed · split tonight" : "Whole bed";
