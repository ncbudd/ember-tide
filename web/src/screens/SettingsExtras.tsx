import { useEffect, useState } from "react";
import { api, isApp } from "../api";
import { useApp } from "../ctx";
import Fold from "../components/Fold";
import WorkDays, { workDaysText } from "../components/WorkDays";
import { isIOS, webPushSupport } from "../pwa";
import { BRANDS, type WearableStatus, wearableSummary } from "../wearables";
import { MoveInSheet } from "../components/MoveIn";
import OuraConnect, { CloudConnect } from "./Oura";
import WearablePicker from "./WearablePicker";
import WebNotifications, { IphoneLimits } from "./WebNotifications";

/** Settings sections added with first-time setup, kept here so Settings.tsx only gains a line each. */

export function SettingsWorkDays({ value, onChange }: { value: number[]; onChange: (v: number[]) => void }) {
  return (
    <Fold id="settings.workdays" title="Work days" summary={workDaysText(value)}>
      <div className="card">
        <WorkDays value={value} onChange={onChange} />
        <p className="faint" style={{ fontSize: 12.5, marginTop: 8 }}>Your work-night and day-off rhythms follow these days. Set their times on the Rhythm tab.</p>
      </div>
    </Fold>
  );
}

/** Browser / iPhone Home Screen app: Web Push. (The Android app has its own native section.) */
export function SettingsWebPush({ person }: { person: string }) {
  const sup = webPushSupport();
  const [on, setOn] = useState(false);
  return (
    <Fold id="settings.webpush" title={isIOS() ? "Notifications on this iPhone" : "Notifications in this browser"}
      summary={sup === "install" ? "Add to Home Screen first" : sup === "ok" ? (on ? "On" : "Off") : "Not available"} attention={false}>
      <div className="card"><WebNotifications person={person} onState={setOn} /></div>
    </Fold>
  );
}

export function SettingsWearable({ person, value, onChange }: { person: string; value: string; onChange: (v: string) => void }) {
  const { snap } = useApp();
  const [wearables, setWearables] = useState<WearableStatus[] | null>(null);
  useEffect(() => {
    if (isApp()) return;
    let live = true;
    setWearables(null);
    api.get<WearableStatus[]>(`/api/people/${person}/wearables`).then(r => live && setWearables(r ?? [])).catch(() => live && setWearables([]));
    return () => { live = false; };
  }, [person]);
  const name = BRANDS.find(b => b.id === value)?.name;
  if (isApp()) {
    // the Android app has Health Connect above; Oura's and Garmin's direct connections are the fallbacks. Garmin's
    // (by the person's own key) is always offered here: the app has no watch picker, so gating it on the chosen
    // watch left no way to connect Garmin from the phone
    return (<>
      <Fold id="settings.oura" title="Oura ring, direct" summary="Through Oura's cloud">
        <div className="card">
          <p className="mute" style={{ fontSize: 13 }}>Only needed if Health Connect doesn't bring your ring's temperature or HRV. Readings that arrive both ways are counted once.</p>
          <OuraConnect person={person} />
        </div>
      </Fold>
      <Fold id="settings.garmin" title="Garmin, direct" summary="With your own Garmin key">
        <div className="card">
          <p className="mute" style={{ fontSize: 13 }}>Brings HRV, which Health Connect doesn't carry from Garmin. Readings that arrive both ways are counted once.</p>
          <CloudConnect provider="garmin" name="Garmin" person={person} />
        </div>
      </Fold>
    </>);
  }
  const summary = wearables === null ? (name ?? "…") : wearableSummary(wearables, value, snap?.tz, snap?.now);
  return (
    <Fold id="settings.wearable" anchor="watch" title="Watch or ring" summary={summary}>
      <div className="card" style={{ display: "grid", gap: 12 }}>
        <WearablePicker person={person} value={value} onChange={onChange} />
        {isIOS() && <IphoneLimits />}
      </div>
    </Fold>
  );
}

export function SetupAgain({ person }: { person: string }) {
  const { say } = useApp();
  const [busy, setBusy] = useState(false);
  const [move, setMove] = useState(false);
  return (
    <div className="card list">
      <button type="button" className="row rowbtn" onClick={() => setMove(true)}>
        <span>I'm moving from my phone<br /><span className="mute" style={{ fontSize: 12 }}>You used Ember &amp; Tide without a server until now. Brings your bed, plan and nights here.</span></span>
        <span className="mute">›</span>
      </button>
      {move && <MoveInSheet onClose={() => setMove(false)} />}
      <button type="button" className="row rowbtn" disabled={busy} onClick={async () => {
        setBusy(true);
        try { await api.patch(`/api/people/${person}/settings`, { welcomed: false, setup_steps: [] }); }
        catch (e) { say(`Couldn't start setup again: ${(e as Error).message}`); }
        finally { setBusy(false); }
      }}>
        <span>Run first-time setup again<br /><span className="mute" style={{ fontSize: 12 }}>The same short questions. Your answers so far are kept as the starting point.</span></span>
        <span className="mute">›</span>
      </button>
    </div>
  );
}
