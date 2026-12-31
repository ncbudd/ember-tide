import { useEffect, useRef, useState } from "react";
import { h12 } from "../format";
import { api, type ApiError } from "../api";
import Fold from "../components/Fold";
import Sheet from "../components/Sheet";
import { useApp } from "../ctx";
import { useAuth } from "../auth";
import {
  canSwitch, chosen, disconnectedText, inHealthConnect, kindLine, mayHaveWritten, mayWrite, NOT_ALLOWED, offersFor, othersLine, othersLocked, OFFERS_UNREACHED, picked, removedText,
  SERVER_OLD, serverTooOld, sourceGone, statusLine, statusUnderNote, switched, SWITCHED_OFF, WRITE_KINDS, writeBlocked, writeSummary, writeTrouble, type WriteOffers, type WriteStatus,
} from "../healthWrite";
import {
  healthConnect, healthDisconnect, healthOpen, healthRemoveWritten, healthSetTypes, healthSetWrites, healthStatus, healthSync, healthWriteNow,
  healthWriteStatus, NATIVE_CONFIGURED, onHealthRunEnded, type HealthReport, type HealthStatus,
} from "../native";

const NAMES: Record<string, string> = {
  hr: "heart rate", skin_temp: "skin temperature", hrv: "HRV", resp_rate: "breathing", spo2: "blood oxygen", sleep_sessions: "sleep nights",
  resting_hr: "resting heart rate", body_temp: "body temperature", exercise_min: "workouts", steps: "hours of steps",
  active_kcal: "hours of active calories", caffeine_mg: "caffeine entries", weight_kg: "weigh-ins",
};

/** What can be shared, grouped, with a one-line reason each. Keys match the app's HealthSync kinds. */
const KINDS: { group: "night" | "day"; key: string; label: string; why: string }[] = [
  { group: "night", key: "skin_temp", label: "Skin temperature", why: "The clearest sign you're running warm or cold." },
  { group: "night", key: "hr", label: "Heart rate", why: "Tells restless-and-warm apart from just restless." },
  { group: "night", key: "sleep", label: "Sleep stages", why: "Lines up deep and REM sleep with your temperature plan." },
  { group: "night", key: "hrv", label: "Heart rate variability", why: "How settled your body is through the night." },
  { group: "night", key: "resp_rate", label: "Breathing rate", why: "Another sign of how deeply you're sleeping." },
  { group: "night", key: "spo2", label: "Blood oxygen", why: "Shown alongside your nights." },
  { group: "night", key: "resting_hr", label: "Resting heart rate", why: "Your normal, so a raised night stands out." },
  { group: "night", key: "body_temp", label: "Body temperature", why: "Spots nights you run warm, like when you're unwell." },
  { group: "day", key: "exercise", label: "Exercise", why: "A late workout can keep you warm at bedtime." },
  { group: "day", key: "caffeine", label: "Caffeine", why: "Late coffee can slow settling. Only if you log it." },
  { group: "day", key: "steps", label: "Steps", why: "How active the day was." },
  { group: "day", key: "active_kcal", label: "Active calories", why: "Like steps, from your watch." },
  { group: "day", key: "weight", label: "Weight", why: "Helps a bed scale tell the two of you apart." },
];

const ago = (ms: number) => {
  const s = (Date.now() - ms) / 1000;
  return s < 120 ? "just now" : s < 3600 ? `${Math.round(s / 60)} min ago` : s < 86400 ? `${Math.round(s / 3600)} h ago` : `${Math.round(s / 86400)} days ago`;
};

function summary(r: HealthReport): string {
  const parts = Object.entries(r.stored).filter(([, n]) => n > 0).map(([k, n]) => k === "sleep_sessions" ? `${n} sleep night${n > 1 ? "s" : ""}` : `${n.toLocaleString()} ${NAMES[k] ?? k}`);
  const had = Object.entries(r.already ?? {}).filter(([k, n]) => n > 0 && k !== "sleep_sessions").reduce((p, [, n]) => p + n, 0);
  const text = parts.length ? `Added ${parts.join(", ")}.` : "Nothing new since the last sync.";
  return had ? `${text} ${had.toLocaleString()} reading${had === 1 ? " was" : "s were"} already here.` : text;
}

const NIGHT_LABEL = (d: string) => new Date(d + "T12:00:00").toLocaleDateString([], { weekday: "short", month: "short", day: "numeric" });

/** Recent nights from the server: what the watch or ring sent for each and what's still missing (and why). */
type WearNight = { date: string; text: string; stages: string[]; hr: Record<string, number>; live: number | null };

/**
 * "Write to Health Connect": the person's nights (sleep, heart rate, breathing rate) written into the phone's Health
 * Connect, each from the source they pick. Off until a switch is turned on. The words and decisions are healthWrite.ts.
 */
function WritePart({ w, offers, old, unreached, blocked, busy, run, setW }: {
  w: WriteStatus; offers: WriteOffers | null; old: boolean; unreached: boolean; blocked: string | null; busy: string | null;
  run: (label: string, f: () => Promise<unknown>) => Promise<void>; setW: (s: WriteStatus) => void;
}) {
  const [note, setNote] = useState<string | null>(null);
  const [asking, setAsking] = useState(false);
  const anyOn = Object.keys(w.choices).length > 0;

  // Saving the choices asks Health Connect for a permission that is missing; what is allowed is then written at once.
  const save = (label: string, choices: Record<string, string>, kind?: string, on?: boolean) => run(label, async () => {
    setNote(null);
    let s = await healthSetWrites(choices);
    setW(s);
    if (kind && on === false) setNote(SWITCHED_OFF);
    if (Object.keys(s.choices).some(k => s.allowed.includes(k))) { s = await healthWriteNow(false); setW(s); }
  });
  const again = () => run("w:again", async () => { setNote(null); setW(await healthWriteNow(true)); });
  const remove = () => run("w:remove", async () => {
    setAsking(false);
    const s = await healthRemoveWritten();
    setW(s);
    setNote(removedText(s));
  });

  const inside = inHealthConnect(w);
  const others = othersLine(w);                       // another account's records are still in Health Connect: remove first
  const line = blocked || others ? "" : statusUnderNote(statusLine(w, Date.now(), offers), old);
  const off = old || !!blocked || !!others;           // no switches: they could not work
  return <Fold id="health.write" title="Write to Health Connect" summary={blocked && !others ? "Needs sign-in" : writeSummary(w, offers)}
    attention={!!others || (!blocked && writeTrouble(w, offers))}>
    <p className="mute" style={{ fontSize: 13, padding: "6px 0 2px" }}>
      Ember & Tide can put your nights into Health Connect, so other health apps on this phone can use them. Nothing is written until you turn a switch on.
    </p>
    {blocked && <p style={{ fontSize: 13, padding: "6px 0" }} role="status">{blocked}</p>}
    {!blocked && old && !others && <p style={{ fontSize: 13, padding: "6px 0" }} role="status">{SERVER_OLD}</p>}
    {others && <p style={{ fontSize: 13, padding: "6px 0" }} role="status">{others}</p>}
    {!off && unreached && <p style={{ fontSize: 13, padding: "6px 0" }} role="status">{OFFERS_UNREACHED}</p>}
    {!off && WRITE_KINDS.map(k => {
      const all = offersFor(offers, k.key);
      const on = !!w.choices[k.key];
      const can = canSwitch(offers, k.key, on, unreached);
      const src = chosen(w, offers, k.key);
      return <div key={k.key}>
        <label className="row" style={{ padding: "10px 0", minHeight: 52, cursor: can ? "pointer" : "default" }}>
          <span style={{ fontSize: 14.5 }}>{k.label}<br />
            <span className="mute" style={{ fontSize: 12.5 }}>{kindLine(w, offers, k.key)}</span>
          </span>
          <input type="checkbox" className="toggle" aria-label={`Write to Health Connect: ${k.label}`} checked={on} disabled={!can || !!busy}
            onChange={e => save("w:" + k.key, switched(w.choices, offers, k.key, e.target.checked), k.key, e.target.checked)} />
        </label>
        {on && all.length > 0 && (all.length > 1 || sourceGone(w, offers, k.key)) && <label className="row" style={{ padding: "0 0 10px", minHeight: 48 }}>
          <span style={{ fontSize: 13.5 }}>From</span>
          {/* takes the room that is left in the row and no more: its longest source name must not make the page wider than the screen */}
          <select aria-label={`${k.label}: from which source`} style={{ minHeight: 48, maxWidth: "70%", width: 0, minWidth: 0, flex: "1 1 0", textOverflow: "ellipsis" }} disabled={!!busy || unreached}
            value={src?.id ?? ""} onChange={e => save("w:" + k.key, picked(w.choices, offers, k.key, e.target.value))}>
            {sourceGone(w, offers, k.key) && <option value="" disabled>Choose a source</option>}
            {all.map(o => <option key={o.id} value={o.id}>{o.label}</option>)}
          </select>
        </label>}
      </div>;
    })}
    {!off && w.needs_permission.length > 0 && <div style={{ padding: "6px 0 2px" }}>
      <span className="mute" style={{ fontSize: 13 }}>{NOT_ALLOWED(w.needs_permission)}</span>
      <div className="pills" style={{ padding: "8px 0 4px", justifyContent: "flex-end" }}>
        <button className="pill" style={{ minHeight: 48 }} onClick={() => healthOpen()}>Open Health Connect</button>
        <button className="btn pri" style={{ minHeight: 48 }} disabled={!!busy} onClick={() => save("w:allow", w.choices)}>Allow</button>
      </div>
    </div>}
    {(line || inside.length > 0) && <div style={{ display: "grid", gap: 4, fontSize: 13, padding: "8px 0" }} role="status">
      {busy?.startsWith("w:") ? <span>{busy === "w:remove" ? "Removing…" : busy === "w:again" ? "Writing the last 30 nights again…" : "One moment…"}</span> : line && <span>{line}</span>}
      {inside.length > 0 && <span className="mute">In Health Connect: {inside.map(x => `${x.label.toLowerCase()} for ${x.nights} night${x.nights === 1 ? "" : "s"} up to ${NIGHT_LABEL(x.newest)}`).join(" · ")}</span>}
    </div>}
    {note && <p style={{ fontSize: 13, paddingBottom: 8 }} role="status">{note}</p>}
    {/* Remove is there whenever something may be in Health Connect: a kind is on, the list has nights, the phone remembers writing, or writing is still allowed */}
    {mayHaveWritten(w) && <div className="pills" style={{ padding: "4px 0 10px", justifyContent: "flex-end" }}>
      {anyOn && !off && <button className="pill" style={{ minHeight: 48 }} disabled={!!busy || !Object.keys(w.choices).some(k => w.allowed.includes(k))} onClick={again}>Write again</button>}
      {others && othersLocked(w).length > 0 && <button className="pill" style={{ minHeight: 48 }} onClick={() => healthOpen()}>Open Health Connect</button>}
      <button className="pill" style={{ minHeight: 48 }} disabled={!!busy} onClick={() => setAsking(true)}>Remove what Ember & Tide wrote</button>
    </div>}
    {asking && <Sheet onClose={() => setAsking(false)} role="alertdialog" aria-labelledby="hw-remove-title" aria-describedby="hw-remove-desc">
      <h2 id="hw-remove-title" style={{ fontSize: 20 }}>Remove it from Health Connect?</h2>
      <p id="hw-remove-desc" className="mute" style={{ fontSize: 14 }}>
        This deletes the sleep, heart rate and breathing rate that Ember & Tide wrote into Health Connect on this phone, and turns writing off.
        What your watch or other apps wrote is not touched, and your nights in Ember & Tide stay as they are.
      </p>
      <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: 10, marginTop: 6 }}>
        <button className="btn" style={{ minHeight: 48 }} onClick={() => setAsking(false)}>Cancel</button>
        <button className="btn pri" style={{ minHeight: 48 }} onClick={remove}>Remove</button>
      </div>
    </Sheet>}
  </Fold>;
}

/** Watch or ring data from the phone's Health Connect, for Autopilot and the tuning guide, and the person's nights
 *  written into it when they turn that on. Only inside the Android app. */
export default function HealthConnect() {
  const { me } = useApp();
  const auth = useAuth();
  const [st, setSt] = useState<HealthStatus | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [showDetails, setShowDetails] = useState(false);
  const [nights, setNights] = useState<WearNight[]>([]);
  // writing: what the app says (null in an app build from before it could), and what the server offers
  const [w, setW] = useState<WriteStatus | null>(null);
  const [offers, setOffers] = useState<WriteOffers | null>(null);
  const [oldServer, setOldServer] = useState(false);
  const [unreached, setUnreached] = useState(false);
  const [leaving, setLeaving] = useState(false);       // the "Disconnect?" sheet
  // whose nights this phone writes: the account's own person (the app hands the same one to its native side)
  const own = auth.state.enabled ? auth.me?.person ?? null : me?.id ?? null;
  const writes = mayWrite(auth.state.enabled, auth.me?.role, own);
  const blocked = writeBlocked(auth.state.enabled, own);

  const load = () => {
    healthStatus().then(setSt).catch(() => setSt(null));
    if (me) api.get<WearNight[]>(`/api/people/${me.id}/wearable/nights?days=7`).then(setNights).catch(() => setNights([]));
    // what the phone itself knows about its writing is asked whoever is signed in: Disconnect and Remove need it
    healthWriteStatus().then(setW).catch(() => setW(null));
    if (!writes || !own) return;
    api.get<{ kinds: WriteOffers }>(`/api/people/${own}/health-export?days=1`)
      .then(r => { setOffers(r.kinds); setOldServer(false); setUnreached(false); })
      .catch(e => {
        const old = serverTooOld((e as ApiError).status, (e as ApiError).message);
        setOffers(null); setOldServer(old); setUnreached(!old);
      });
  };
  useEffect(() => { load(); }, [me?.id, own]);
  // What this part shows is the phone's state for who is signed in now, and of its latest run. Both can change while
  // the page is open and without it: the app is told who it works for a moment after this page first asks (a change
  // of person or server), a run started elsewhere ends (the app-open sync, the 6-hour job), or the person comes back
  // from Health Connect's own screens. Each time, ask again.
  const again = useRef(load);
  again.current = load;
  useEffect(() => {
    const ask = () => again.current();
    const seen = () => { if (document.visibilityState === "visible") ask(); };
    document.addEventListener("visibilitychange", seen);
    window.addEventListener(NATIVE_CONFIGURED, ask);
    const off = onHealthRunEnded(ask);
    return () => { document.removeEventListener("visibilitychange", seen); window.removeEventListener(NATIVE_CONFIGURED, ask); off(); };
  }, []);
  if (!st) return null;

  const run = async (label: string, f: () => Promise<unknown>) => {
    setBusy(label); setMsg(null);
    try { await f(); } catch (e) { setMsg((e as Error).message); } finally { setBusy(null); load(); }
  };
  // The result shows in the summary row. The app writes the chosen nights before it answers, and run() then asks
  // for both statuses again, so what the write part says is from this sync.
  const sync = (full = false) => run("sync", () => healthSync(full));
  const disconnect = (asked: boolean, remove: boolean) => run("off", async () => {
    setLeaving(false);
    const r = await healthDisconnect(remove);
    setMsg(disconnectedText(asked, remove ? r.write : null));       // no word on the removing: nothing is claimed
  });
  const connect = () => run("connect", async () => {
    const s = await healthConnect();
    setSt(s);
    if (s.connected) await healthSync();
  });
  // Turning one on asks Health Connect for just that permission (if it isn't allowed yet) and reads it straight away.
  const toggle = (key: string, on: boolean) => run("t:" + key, async () => {
    const next = on ? [...new Set([...st.types, key])] : st.types.filter(k => k !== key);
    let s = await healthSetTypes(next);
    setSt(s);
    if (on && st.connected && s.needs_permission.includes(key)) {
      s = await healthConnect();
      setSt(s);
    }
    if (on && s.allowed.includes(key)) await healthSync(true);
    if (!on && s.allowed.includes(key)) setMsg("Ember & Tide has stopped reading it. To take the permission back as well, open Health Connect.");
  });
  const r = st.report;
  const avail = new Set(st.available.length ? st.available : KINDS.map(k => k.key));

  const list = (group: "night" | "day") => KINDS.filter(k => k.group === group).map(k => {
    const offered = avail.has(k.key);
    const on = st.types.includes(k.key);
    const waiting = on && st.connected && st.needs_permission.includes(k.key);
    return <label key={k.key} className="row" style={{ padding: "10px 0", minHeight: 52, cursor: offered ? "pointer" : "default" }}>
      <span style={{ fontSize: 14.5 }}>{k.label}<br />
        <span className="mute" style={{ fontSize: 12.5 }}>
          {!offered ? "This phone's Health Connect doesn't offer it yet." : waiting ? "Waiting for permission: tap Allow below." : k.why}
        </span>
      </span>
      <input type="checkbox" className="toggle" aria-label={k.label} checked={on && offered} disabled={!offered || !!busy}
        onChange={e => toggle(k.key, e.target.checked)} />
    </label>;
  });

  const writing = writes && w ? w : null;
  // sign-in off: no switches, but what this phone wrote earlier can still be removed
  const shown = writing ?? (blocked && w && mayHaveWritten(w) ? w : null);
  const trouble = st.sdk === "update" || (st.connected && st.needs_permission.length > 0) || !!(r && r.warnings.length)
    || (st.sdk === "available" && !!writing && writeTrouble(writing, offers));
  const sum = st.sdk === "unavailable" ? "Not on this phone" : st.sdk === "update" ? "Needs installing"
    : !st.connected ? (writing && Object.keys(writing.choices).length ? "Writes your nights to Health Connect" : "Not connected")
    : `Connected · ${st.last ? `synced ${ago(st.last)}` : "not synced yet"}`;
  return <Fold id="settings.health" anchor="watch" title="Watch or ring" summary={trouble ? `${sum} · needs a look` : sum} attention={trouble}>
    <div className="card list">
      {st.sdk === "unavailable" && <p className="mute" style={{ fontSize: 13, padding: "10px 0" }}>Health Connect isn't available on this phone.</p>}
      {st.sdk === "update" && <div className="row" style={{ padding: "6px 0" }}>
        <span>Health Connect needs installing or updating</span>
        <button className="btn" onClick={() => run("connect", healthConnect)}>Get it</button>
      </div>}
      {st.sdk === "available" && !st.connected && <>
        <p style={{ fontSize: 14, padding: "8px 0 0" }}>Connect Health Connect so Autopilot can use your watch or ring: skin temperature most of all, plus heart rate and sleep stages.</p>
        <p className="mute" style={{ fontSize: 13 }}>What it reads goes to your own server and nowhere else. Choose what to share below.</p>
        <div style={{ padding: "4px 0 8px" }}><button className="btn pri" disabled={!!busy || st.types.length === 0} onClick={connect}>{busy === "connect" ? "Connecting…" : "Connect Health Connect"}</button></div>
      </>}
      {st.sdk === "available" && st.connected && <>
        <div className="row">
          <span>Health Connect<br /><span className="mute" style={{ fontSize: 12.5 }}>
            {st.last ? `Synced ${ago(st.last)}` : "Not synced yet"}{st.background ? " · syncs every 6 hours" : " · syncs when you open the app"}
          </span></span>
          <button className="btn" disabled={!!busy} onClick={() => sync()}>{busy === "sync" ? "Syncing…" : "Sync now"}</button>
        </div>
        {st.needs_permission.length > 0 && <div className="row">
          <span className="mute" style={{ fontSize: 13 }}>Not allowed yet: {st.needs_permission.map(k => KINDS.find(x => x.key === k)?.label.toLowerCase() ?? k).join(", ")}</span>
          <button className="btn" disabled={!!busy} onClick={connect}>Allow</button>
        </div>}
        {r && <button className="row" style={{ background: "none", border: 0, padding: "6px 0", textAlign: "left", cursor: "pointer" }} onClick={() => setShowDetails(!showDetails)} aria-expanded={showDetails}>
          <span style={{ fontSize: 13 }}>{summary(r)}{r.warnings.length ? ` ${r.warnings.length} thing${r.warnings.length > 1 ? "s" : ""} to check.` : ""}</span>
          <span className="mute" style={{ fontSize: 12 }}>{showDetails ? "Hide" : "Details"}</span>
        </button>}
        {r && showDetails && <div style={{ display: "grid", gap: 6, fontSize: 12.5, paddingBottom: 6 }}>
          {r.nights_rechecked > 0 && <span>Autopilot re-checked {r.nights_rechecked} night{r.nights_rechecked > 1 ? "s" : ""} with the new data.</span>}
          {r.warnings.map((w, i) => <span key={"w" + i} style={{ color: "var(--warn)" }}>{w}</span>)}
          {r.notes.map((n, i) => <span key={"n" + i} className="mute">{n}</span>)}
          <span className="mute">Read from Health Connect{r.from ? ` (since ${new Date(r.from).toLocaleString([], { ...h12(), weekday: "short", hour: "numeric", minute: "2-digit" })})` : ""}: {Object.entries(r.read).filter(([, n]) => n > 0).map(([k, n]) => `${k.replace(/_/g, " ")} ${n}`).join(" · ") || "nothing"}</span>
          {(r.detail ?? []).length > 0 && <span className="faint">By app: {r.detail!.filter(d => d.samples > 0 || d.records > 0).map(d => `${d.kind.replace(/_/g, " ")} from ${d.from} ${d.samples || d.records}`).join(" · ")}</span>}
        </div>}
        {nights.length > 0 && <Fold id="health.nights" title="Your recent nights" summary={`${nights.filter(n => n.stages.length).length} of ${nights.length} with sleep stages`}>
          <div style={{ display: "grid", gap: 8, fontSize: 13, padding: "4px 0 8px" }}>
            {nights.map(n => <span key={n.date}><b>{NIGHT_LABEL(n.date)}</b> · <span className="mute">{n.text}</span></span>)}
          </div>
        </Fold>}
      </>}
      {st.sdk === "available" && <>
        <Fold id="health.night" title="For the night" summary={`${KINDS.filter(k => k.group === "night" && st.types.includes(k.key)).length} shared`} defaultOpen={!st.connected}>{list("night")}</Fold>
        <Fold id="health.day" title="Your day, for the tuning guide" summary={`${KINDS.filter(k => k.group === "day" && st.types.includes(k.key)).length} shared`}>{list("day")}</Fold>
        {shown && <WritePart w={shown} offers={offers} old={oldServer} unreached={unreached} blocked={writing ? null : blocked} busy={busy} run={run} setW={setW} />}
        {!shown && blocked && w && <Fold id="health.write" title="Write to Health Connect" summary="Needs sign-in">
          <p style={{ fontSize: 13, padding: "6px 0" }}>{blocked}</p>
        </Fold>}
      </>}
      {st.sdk === "available" && st.connected && <div className="pills" style={{ padding: "10px 0 8px" }}>
        <button className="pill" disabled={!!busy} onClick={() => sync(true)}>Re-import last 7 days</button>
        <button className="pill" onClick={() => healthOpen()}>Open Health Connect</button>
        <button className="pill" disabled={!!busy} onClick={() => mayHaveWritten(w) ? setLeaving(true) : disconnect(false, false)}>Disconnect</button>
      </div>}
      {msg && <p style={{ fontSize: 13, paddingBottom: 8 }} role="status">{msg}</p>}
      {leaving && <Sheet onClose={() => setLeaving(false)} role="alertdialog" aria-labelledby="hc-off-title" aria-describedby="hc-off-desc">
        <h2 id="hc-off-title" style={{ fontSize: 20 }}>Disconnect Health Connect?</h2>
        <p id="hc-off-desc" className="mute" style={{ fontSize: 14 }}>
          Ember & Tide stops reading from Health Connect and stops writing your nights to it. Disconnecting also gives up its permission to change
          what it wrote there, so it can't delete that afterwards. Remove what it wrote first, or leave it in Health Connect?
        </p>
        <div style={{ display: "grid", gap: 10, marginTop: 6 }}>
          <button className="btn pri" style={{ minHeight: 48 }} onClick={() => disconnect(true, true)}>Remove it, then disconnect</button>
          <button className="btn" style={{ minHeight: 48 }} onClick={() => disconnect(true, false)}>Disconnect and leave it there</button>
          <button className="btn" style={{ minHeight: 48 }} onClick={() => setLeaving(false)}>Cancel</button>
        </div>
      </Sheet>}
    </div>
  </Fold>;
}
