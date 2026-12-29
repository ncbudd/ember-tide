import Fold from "../components/Fold";
import { useLeftOut } from "../solo";
import type { PersonSettings, TrustMore } from "../types";
import { useApp } from "../ctx";

const TRUST: { key: TrustMore; label: string; why: string }[] = [
  { key: "wearable", label: "Watch or ring", why: "Recommended. Most watches and rings measure sleep better than a strip in the bed." },
  { key: "balanced", label: "Balanced", why: "Both count the same." },
  { key: "bed", label: "The bed", why: "If your watch is often loose or off at night." },
];

/** "Which to trust more" as three big buttons (Settings and first-time setup). */
export function TrustPicker({ value, onChange }: { value: TrustMore; onChange: (v: TrustMore) => void }) {
  return (
    <div style={{ display: "grid", gap: 8 }}>
      <div className="seg" role="group" aria-label="Which to trust more">
        {TRUST.map(t => <button key={t.key} aria-pressed={value === t.key} onClick={() => onChange(t.key)}>{t.label}</button>)}
      </div>
      <span className="mute" style={{ fontSize: 12.5 }}>{TRUST.find(t => t.key === value)?.why}</span>
    </div>
  );
}

const IN_BED = [0, 1, 3, 5, 10, 15];
const UP = [1, 3, 5, 10, 15];
const LIE_UP = [1, 3, 5, 10, 15, 20, 30];

export const sleepDataSummary = (s: PersonSettings) =>
  `${TRUST.find(t => t.key === (s.autopilot.trust_more ?? "wearable"))?.key === "balanced" ? "Bed and watch count the same" : `${TRUST.find(t => t.key === (s.autopilot.trust_more ?? "wearable"))?.label} counts more`}${s.in_bed_after_min != null || s.up_after_min != null || s.lie_in_up_min != null ? " · own timings" : ""}`;

/** The rows themselves (Settings → Sleep data). */
export function SleepDataRows({ s, upd }: { s: PersonSettings; upd: (p: Partial<PersonSettings>) => void }) {
  const out = useLeftOut();
  const orionCloud = useApp().snap?.system.driver === "orion-cloud";
  const trust = s.autopilot.trust_more ?? "wearable";
  const tuned = s.in_bed_after_min != null || s.up_after_min != null || s.lie_in_up_min != null;
  const lieUp = s.lie_in_up_min ?? 3;
  const inBed = s.in_bed_after_min ?? 3;
  const up = s.up_after_min ?? 3;
  return (
      <>
        {!out("trust") && <div className="item" style={{ display: "grid", gap: 8, padding: "11px 0" }}>
          <span>When the bed and your watch or ring disagree, trust</span>
          <TrustPicker value={trust} onChange={v => upd({ autopilot: { ...s.autopilot, trust_more: v } })} />
          <span className="faint" style={{ fontSize: 12 }}>Used for your in-bed and asleep times, sleep stages, heart rate, your normal range and whether it's you in bed.</span>
        </div>}
        {!out("alarm") && <div className="row"><span>Wake with my phone's alarm<br /><span className="mute" style={{ fontSize: 12 }}>The warm wake moves to match your next alarm, earlier or later. Once it rings, snoozes and backup alarms don't move it later. Needs your phone to share its next alarm.</span></span>
          <input type="checkbox" className="toggle" aria-label="Wake with my phone's alarm" checked={s.wake_with_alarm ?? true} onChange={e => upd({ wake_with_alarm: e.target.checked })} /></div>}
        {!out("calendar-wake") && <div className="row"><span>Wake earlier for early events<br /><span className="mute" style={{ fontSize: 12 }}>When your calendar has an event early tomorrow morning, the warm wake moves to 45 minutes before it. Only ever earlier; an earlier alarm wins. Needs your phone (or Home Assistant) to share your calendar.</span></span>
          <input type="checkbox" className="toggle" aria-label="Wake earlier for early events" checked={s.wake_with_calendar ?? true} onChange={e => upd({ wake_with_calendar: e.target.checked })} /></div>}
        <div className="row"><span>Show the bed's own sleep stage estimate<br /><span className="mute" style={{ fontSize: 12 }}>A rough guide worked out from the bed's heart rate, breathing and movement. It only shows on nights with nothing better: stages from your watch, your ring or the bed's maker come first, unless you trust the bed more.</span></span>
          <input type="checkbox" className="toggle" aria-label="Show the bed's own sleep stage estimate" checked={s.bed_stage_estimate ?? true} onChange={e => upd({ bed_stage_estimate: e.target.checked })} /></div>
        {orionCloud && !out("end-maker-session") && <div className="row"><span>End Orion's sleep tracking with my night<br /><span className="mute" style={{ fontSize: 12 }}>When your night ends here and your side is empty, Orion's recording of it ends too, so its sleep stages arrive within minutes. For the Orion account this bed is connected with. It uses the call the Orion app makes itself, which Orion doesn't publish and may change.</span></span>
          <input type="checkbox" className="toggle" aria-label="End Orion's sleep tracking with my night" checked={s.end_maker_session ?? false} onChange={e => upd({ end_maker_session: e.target.checked })} /></div>}
        <div className="row"><span>Ask me about the pet<br /><span className="mute" style={{ fontSize: 12 }}>If something on your side for half an hour or more didn't seem like you, you're asked "Was it the dog?". One question a night at most.</span></span>
          <input type="checkbox" className="toggle" aria-label="Ask me about the pet" checked={s.pet_questions ?? true} onChange={e => upd({ pet_questions: e.target.checked })} /></div>
        {(s.pet_questions ?? true) && !out("notify") && <div className="row"><span>Also as a notification<br /><span className="mute" style={{ fontSize: 12 }}>Only between 8 AM and 9 PM. You can answer right from it.</span></span>
          <input type="checkbox" className="toggle" aria-label="Pet questions as a notification" checked={s.notify?.pet_question ?? true} onChange={e => upd({ notify: { ...s.notify, pet_question: e.target.checked } })} /></div>}
        <Fold id="settings.sleepdata.timings" className="fold-sub" title="Timings"
          summary={tuned ? "Your own times" : "Recommended: 3 min each"}>
        <div className="list">
        <div className="row"><span>Lying down before the night starts<br /><span className="mute" style={{ fontSize: 12 }}>Recommended: 3 min. Applies to all your rhythms.</span></span>
          <select aria-label="Minutes lying down before the night starts" value={inBed} onChange={e => upd({ in_bed_after_min: Number(e.target.value) })}>
            {IN_BED.map(m => <option key={m} value={m}>{m === 0 ? "At once" : `${m} min`}</option>)}
          </select></div>
        <div className="row"><span>Out of bed before it counts as up<br /><span className="mute" style={{ fontSize: 12 }}>Recommended: 3 min. Shorter trips, like to the bathroom, aren't counted.</span></span>
          <select aria-label="Minutes out of bed before it counts as getting up" value={up} onChange={e => upd({ up_after_min: Number(e.target.value) })}>
            {UP.map(m => <option key={m} value={m}>{m} min</option>)}
          </select></div>
        <div className="row"><span>Lying in: out of bed before your side turns off<br /><span className="mute" style={{ fontSize: 12 }}>Recommended: 3 min. Back in bed within 15 minutes after that and it carries on. Longer, and your night ends; in bed again within the hour, your side still comes back on.</span></span>
          <select aria-label="Minutes out of bed before your side turns off while lying in" value={lieUp} onChange={e => upd({ lie_in_up_min: Number(e.target.value) })}>
            {LIE_UP.map(m => <option key={m} value={m}>{m} min</option>)}
          </select></div>
        {tuned && <div className="row"><span className="mute" style={{ fontSize: 13 }}>You changed these from the recommended times</span>
          <button className="btn" onClick={() => upd({ in_bed_after_min: null, up_after_min: null, lie_in_up_min: null })}>Back to recommended</button></div>}
        </div>
        </Fold>
      </>
  );
}
