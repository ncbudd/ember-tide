import { createContext, useCallback, useContext, useEffect, useState, type FormEvent, type ReactNode } from "react";
import { api, SLOW_MS } from "./api";
import { AuthSteps, Shell, useAuth } from "./auth";
import { pushBack } from "./components/back";
import Sheet from "./components/Sheet";
import { hm12, temp } from "./format";
import "./solo.css";

/**
 * Ember & Tide without a server: the core runs inside this phone's app and Orion's own service moves the bed
 * (core/embertide/solo). This is that app's first setup, and what it says while something needs the person. Every other
 * install has `solo` unset in /api/auth/state and never loads anything from here.
 */

export interface SoloStep { at: number; temp_c: number | null; sent: boolean }
export interface SoloState {
  solo: boolean; set_up: boolean; how: "key" | "sign_in" | null; ended: boolean; practice: boolean; sides: string[]; timezone: string | null; feel: string | null;
  intelligence: boolean; bed: { online: boolean; detail: string | null };
  plan: { on: boolean; tonight: SoloStep[]; waiting: number; missing: number; nights: string[]; error: string | null; other_phone: boolean; away_in_orion: boolean };
}
interface Usual { bed: string; wake: string; fall?: number; deep?: number; late?: number; up?: number }
interface Look { beds: { serial: string; name: string; sides: string[] }[]; timezone: string | null; units: "F" | "C" | null; away: boolean; intelligence: boolean; usual: Usual | null }

/** What the Android app offers this page (web/android-solo MainActivity.kt); absent in a browser. */
interface Phone { batteryOk(): boolean; askBattery(): void; notifyOk(): boolean; askNotify(): void; open(url: string): void }
export const phone = (): Phone | null => (window as unknown as { EtSolo?: Phone }).EtSolo ?? null;

interface Ctx { s: SoloState; load: () => Promise<void>; set: (s: SoloState) => void }
const C = createContext<Ctx | null>(null);
/** null everywhere except in the app that runs without a server. */
export const useSolo = () => useContext(C);

export function SoloGate({ children }: { children: ReactNode }) {
  const auth = useAuth();
  return auth.state.solo ? <SoloApp>{children}</SoloApp> : <>{children}</>;
}

function SoloApp({ children }: { children: ReactNode }) {
  const [s, set] = useState<SoloState | null>(null);
  const [welcome, setWelcome] = useState(false);              // stay in setup for its last screen
  const load = useCallback(async () => { try { set(await api.get<SoloState>("/api/solo")); } catch { /* the next look finds it */ } }, []);
  useEffect(() => {
    void load();
    const on = () => { if (document.visibilityState === "visible") void load(); };
    window.addEventListener("et-solo-back", on);
    document.addEventListener("visibilitychange", on);
    const t = window.setInterval(on, 15_000);
    return () => { window.removeEventListener("et-solo-back", on); document.removeEventListener("visibilitychange", on); window.clearInterval(t); };
  }, [load]);
  if (!s) return <Shell><p className="mute">Starting…</p></Shell>;
  return <C.Provider value={{ s, load, set }}>
    {!s.set_up || welcome ? <Setup onDone={() => setWelcome(false)} onStarted={() => setWelcome(true)} /> : children}
  </C.Provider>;
}

const FEELS = [
  ["hot", "I sleep hot", "Cooler from the start, coolest in deep sleep"],
  ["cold", "I sleep cold", "Warm to fall asleep, warm again before you wake"],
  ["between", "In between", "A gentle dip through the night"],
] as const;

type Step = "hello" | "key" | "side" | "feel" | "ready";

function Setup({ onDone, onStarted }: { onDone: () => void; onStarted: () => void }) {
  const { s, set, load } = useSolo()!;
  const [step, setStep] = useState<Step>("hello");
  const [dir, setDir] = useState<"f" | "b">("f");
  const [key, setKey] = useState("");
  const [seen, setSeen] = useState<Look | null>(null);
  const [serial, setSerial] = useState<string | null>(null);
  const [side, setSide] = useState<string>("");
  const [feel, setFeel] = useState("keep");
  const [follow, setFollow] = useState(true);
  const [busy, setBusy] = useState(false);
  const [waiting, setWaiting] = useState(false);            // the browser is open on Orion's page
  const [err, setErr] = useState<string | null>(null);
  const go = (to: Step, d: "f" | "b" = "f") => { setErr(null); setDir(d); setStep(to); };
  const doing = async (fn: () => Promise<void>) => { setBusy(true); setErr(null); try { await fn(); } catch (e) { setErr((e as Error).message); } setBusy(false); };

  const lookNow = async () => {
    const l = await api.get<Look>("/api/solo/look");
    setSeen(l);
    const b = l.beds.find(x => x.sides.length) ?? l.beds[0];
    setSerial(b.serial);
    setSide(b.sides.length === 2 ? "both" : b.sides[0] ?? "");
    setFeel(l.usual?.fall !== undefined ? "keep" : "hot");
    go("side");
  };
  // back from Orion's page (or opened again half-way): carry on with the bed
  useEffect(() => { if (s.how && !s.ended && !s.set_up && (step === "hello" || step === "key") && !busy) { setWaiting(false); void doing(lookNow); } }, [s.how, s.ended]);   // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => (step === "key" || step === "side" || step === "feel" ? pushBack(back) : undefined), [step]);   // eslint-disable-line react-hooks/exhaustive-deps     // Android back: one screen at a time
  function back() { if (step === "feel") go("side", "b"); else if (step === "side") void startOver(); else go("hello", "b"); }
  async function startOver() { try { set(await api.post<SoloState>("/api/solo/sign-out")); } catch { /* signing in again replaces it */ } setSeen(null); go("hello", "b"); }

  const signIn = () => doing(async () => {
    const { url } = await api.post<{ url: string }>("/api/solo/sign-in", undefined, SLOW_MS);
    setWaiting(true);
    const p = phone();
    if (p) p.open(url); else window.open(url, "_blank", "noopener");
  });
  const useKey = (e: FormEvent) => { e.preventDefault(); void doing(async () => { const v = await api.post<SoloState>("/api/solo/key", { key: key.trim() }, SLOW_MS); setKey(""); set(v); }); };
  const practice = () => doing(async () => set(await api.post<SoloState>("/api/solo/practice")));
  const start = () => doing(async () => {
    const v = await api.post<SoloState>("/api/solo/start", { feel, serial, sides: side === "both" ? ["left", "right"] : [side], start_on_presence: follow }, SLOW_MS);
    onStarted(); set(v); go("ready");
  });

  const u = seen?.units ?? "F";
  const bed = seen?.beds.find(b => b.serial === serial);
  const at = step === "side" ? 0 : step === "feel" ? 1 : 2;

  if (step === "hello") return <Shell hero>
    <div className="au-step" data-dir={dir} key="hello">
      <p className="au-tag">Your temperature,<br />all night long.</p>
      <p className="mute au-lead">For Orion beds. No server and nothing else to install: just this phone.</p>
      {err && <p className="err" role="alert">{err}</p>}
      <button type="button" className="btn pri big au-go" disabled={busy} onClick={() => void signIn()}>{busy ? "One moment…" : waiting ? "Open Orion's page again" : "Sign in with Orion"}</button>
      {waiting && <p className="mute" style={{ textAlign: "center" }}>Finish on Orion's page, then come back here.</p>}
      <button type="button" className="link solo-alt" disabled={busy} onClick={() => go("key")}>Use an Orion key instead</button>
      <button type="button" className="link solo-alt" disabled={busy} onClick={() => void practice()}>Look around with a practice bed</button>
    </div>
  </Shell>;

  if (step === "key") return <Shell>
    <AuthSteps at={0} count={3} onBack={back} />
    <div className="au-step" data-dir={dir} key="key">
      <h2 className="au-title">Paste your Orion key</h2>
      <p className="mute">Make one on Orion's site with the account your bed is on, copy it, and paste it here. It stays on this phone.</p>
      <button type="button" className="btn big" onClick={() => { const p = phone(), url = "https://docs.orionsleep.com/api-keys"; if (p) p.open(url); else window.open(url, "_blank", "noopener"); }}>Get a key from Orion</button>
      <form className="authform" onSubmit={useKey}>
        <label className="field"><span>Orion key</span>
          <input type="password" value={key} onChange={e => setKey(e.target.value)} autoComplete="off" autoCapitalize="none" autoCorrect="off" spellCheck={false} enterKeyHint="go" placeholder="os_…" /></label>
        {err && <p className="err" role="alert">{err}</p>}
        <button className="btn pri big" disabled={busy || key.trim().length < 8}>{busy ? "Checking with Orion…" : "Continue"}</button>
      </form>
    </div>
  </Shell>;

  if (step === "side" && seen) {
    const both = bed?.sides.length === 2, none = !bed?.sides.length;
    const options: [string, string, string][] = both || none
      ? [["left", "Left", "As you lie on your back"], ["right", "Right", "As you lie on your back"], ...(both ? [["both", "The whole bed", "I sleep alone in it"] as [string, string, string]] : [])]
      : [[bed!.sides[0], bed!.sides[0] === "left" ? "Left" : "Right", "As you lie on your back"]];
    return <Shell>
      <AuthSteps at={at} count={3} onBack={back} />
      <div className="au-step" data-dir={dir} key="side">
        <h2 className="au-title">{seen.beds.length > 1 ? "Which bed is it?" : "We found your bed"}</h2>
        {seen.beds.length > 1 && <div className="solo-picks" role="group" aria-label="Bed">
          {seen.beds.map(b => <Pick key={b.serial} on={b.serial === serial} onClick={() => { setSerial(b.serial); setSide(b.sides.length === 2 ? "both" : b.sides[0] ?? ""); }} title={b.name} note={b.sides.length ? "" : "Shared with you"} />)}
        </div>}
        <p className="mute">{options.length === 1 ? "Orion says this is your side." : "Which side is yours?"}</p>
        <div className="solo-picks" role="group" aria-label="Your side">
          {options.map(([id, t, n]) => <Pick key={id} on={side === id} onClick={() => setSide(id)} title={t} note={n} />)}
        </div>
        {seen.away && <p className="err" role="alert">You're set to away in the Orion app. Come back from away there first.</p>}
        {err && <p className="err" role="alert">{err}</p>}
        <button type="button" className="btn pri big solo-go" disabled={!side || seen.away} onClick={() => go("feel")}>Continue</button>
      </div>
    </Shell>;
  }

  if (step === "feel" && seen) {
    const w = seen.usual;
    return <Shell>
      <AuthSteps at={at} count={3} onBack={back} />
      <div className="au-step" data-dir={dir} key="feel">
        <h2 className="au-title">How should it feel?</h2>
        <p className="mute">{w ? `Bedtime ${hm12(w.bed)} and wake ${hm12(w.wake)} come from your Orion schedule. ` : ""}You can change all of it later.</p>
        <div className="solo-picks" role="group" aria-label="Temperatures">
          {w?.fall !== undefined && <Pick on={feel === "keep"} onClick={() => setFeel("keep")} title="Keep my Orion temperatures"
            note={[["fall asleep", w.fall], ["deep", w.deep], ["wake", w.up]].filter(x => x[1] !== undefined).map(([n, c]) => `${temp(c as number, u)} ${n}`).join(", ")} />}
          {FEELS.map(([id, t, n]) => <Pick key={id} on={feel === id} onClick={() => setFeel(id)} title={t} note={n} />)}
        </div>
        <label className="solo-check"><input type="checkbox" role="switch" checked={follow} onChange={e => setFollow(e.target.checked)} />
          <span><b>Start when I get into bed</b><small className="mute">Late or early, your night moves with you.</small></span></label>
        {seen.intelligence && <p className="mute solo-note">Orion Intelligence is on. It may also change your nights, so turn it off in the Orion app if the two disagree.</p>}
        {err && <p className="err" role="alert">{err}</p>}
        <button type="button" className="btn pri big solo-go" disabled={busy} onClick={() => void start()}>{busy ? "Setting up tonight…" : "Start tonight"}</button>
      </div>
    </Shell>;
  }

  if (step === "ready") return <Ready onDone={() => { onDone(); void load(); }} />;
  return <Shell><p className="mute">{err ?? "Looking for your bed…"}</p>
    {err && <><button type="button" className="btn pri big" disabled={busy} onClick={() => void doing(lookNow)}>Try again</button>
      <button type="button" className="link solo-alt" onClick={() => void startOver()}>Sign in differently</button></>}
  </Shell>;
}

/** The last screen: let the phone keep going at night. */
function Ready({ onDone }: { onDone: () => void }) {
  const p = phone();
  const [, again] = useState(0);
  useEffect(() => { const on = () => again(n => n + 1); window.addEventListener("et-solo-back", on); return () => window.removeEventListener("et-solo-back", on); }, []);
  const battery = !p || p.batteryOk(), notes = !p || p.notifyOk();
  return <Shell>
    <AuthSteps at={2} count={3} />
    <div className="au-step" data-dir="f" key="ready">
      <h2 className="au-title">Tonight is planned</h2>
      <p className="mute">Orion has your plan, so the bed follows it even if this phone is off. While the phone is on, it also notices when you get in and out of bed.</p>
      {!battery && <Ask title="Let it work at night" note="Android pauses apps when the screen is off. Allow this one to keep going." button="Allow" onClick={() => p!.askBattery()} />}
      {!notes && <Ask title="Show what it's doing" note="One quiet line in your notifications while it looks after your bed." button="Allow" onClick={() => p!.askNotify()} />}
      <button type="button" className={`btn big${battery ? " pri" : ""}`} onClick={onDone}>{battery ? "Open Ember & Tide" : "Do this later"}</button>
    </div>
  </Shell>;
}

function Ask({ title, note, button, onClick }: { title: string; note: string; button: string; onClick: () => void }) {
  return <div className="box solo-ask"><span><b>{title}</b><small className="mute">{note}</small></span><button type="button" className="btn pri" onClick={onClick}>{button}</button></div>;
}

function Pick({ on, onClick, title, note }: { on: boolean; onClick: () => void; title: string; note: string }) {
  return <button type="button" className="solo-pick" aria-pressed={on} onClick={onClick}><i aria-hidden /><span><b>{title}</b>{note && <small className="mute">{note}</small>}</span></button>;
}

/** Orion won't listen to this phone until the person does something: more useful to say than "the bed isn't answering". */
export const soloNeedsYou = (s: SoloState | undefined): boolean => !!s && (s.ended || !s.how || s.plan.other_phone);

/** Why the bed isn't heard from, when the phone itself looks after it. Undefined in every other install. */
export const soloOffline = (s: SoloState | undefined): string | undefined => !s ? undefined
  : s.bed.detail?.startsWith("connected") ? "Orion can't reach your bed. Check that it has power and Wi-Fi. Your night carries on when it's back."
  : "Can't reach Orion right now. Your bed follows the plan it already has.";

/** On Tonight: only when the person can do something about it. */
export function SoloNote() {
  const solo = useSolo();
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  if (!solo) return null;
  const { s, set } = solo;
  const p = phone();
  const act = async (fn: () => Promise<void>) => { setBusy(true); setErr(null); try { await fn(); } catch (e) { setErr((e as Error).message); } setBusy(false); };
  const signIn = () => act(async () => { const { url } = await api.post<{ url: string }>("/api/solo/sign-in", undefined, SLOW_MS); if (p) p.open(url); else window.open(url, "_blank", "noopener"); });
  const note = s.ended || !s.how
    ? { text: <><b>Sign in with Orion again.</b> {s.how === "key" ? "Your key stopped working." : "Your sign-in ended."} The bed follows the plan it already has.</>, button: "Sign in", go: signIn }
    : s.plan.other_phone ? { text: <><b>Another phone looks after your side.</b> This one only watches.</>, button: "Use this phone", go: () => act(async () => set(await api.post<SoloState>("/api/solo/take-over", undefined, SLOW_MS))) }
    : s.plan.away_in_orion ? { text: <><b>You're away in the Orion app.</b> Your nights start again when you come back from away there.</> }
    : s.practice ? { text: <><b>This is a practice bed.</b> Nothing here moves a real one.</>, button: "Connect your bed", go: () => act(async () => { await api.post("/api/solo/give-back"); set(await api.post<SoloState>("/api/solo/sign-out")); }) }
    : p && !p.batteryOk() ? { text: <><b>Android may pause this app at night.</b> Then it can't notice when you get up.</>, button: "Allow", go: async () => p.askBattery() }
    : null;
  if (!note) return null;
  return <div className="box" role="status" style={{ padding: "10px 16px" }}>
    <div className="row" style={{ flexWrap: "wrap", gap: 10, border: 0 }}>
      <span>{note.text}{err && <span className="err" role="alert"> {err}</span>}</span>
      {note.button && <button type="button" className="btn pri" disabled={busy} onClick={() => void note.go!()}>{busy ? "One moment…" : note.button}</button>}
    </div>
  </div>;
}

/** Settings → Your bed and Orion. */
export function SoloSettings() {
  const { s, set } = useSolo()!;
  const [sure, setSure] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const give = async () => {
    setBusy(true); setErr(null);
    try { await api.post("/api/solo/give-back", undefined, SLOW_MS); set(await api.post<SoloState>("/api/solo/sign-out")); } catch (e) { setErr((e as Error).message); }
    setBusy(false);
  };
  const sent = s.plan.tonight.filter(x => x.sent).length;
  return <>
    <div className="row"><span>Connected with<small className="mute">{s.practice ? "A practice bed inside this phone" : s.how === "key" ? "Your Orion key" : "Your Orion account"}</small></span>
      <span className="mute">{s.bed.online ? "Working" : s.bed.detail ?? "Not reachable"}</span></div>
    <div className="row"><span>Tonight's plan at Orion<small className="mute">Orion moves the bed even when this phone is off.</small></span>
      <span className="mute">{s.plan.missing ? `${sent} of ${s.plan.tonight.length} sent` : "Up to date"}</span></div>
    {s.intelligence && <p className="mute" style={{ fontSize: 14 }}>Orion Intelligence was on when you set this up. If your nights change on their own, turn it off in the Orion app.</p>}
    <button type="button" className="btn big" onClick={() => { setErr(null); setSure(true); }}>{s.practice ? "Stop practicing" : "Give the bed back to Orion"}</button>
    {sure && <Sheet onClose={() => setSure(false)} role="alertdialog" aria-labelledby="give-title" aria-describedby="give-desc">
      <h2 id="give-title" style={{ fontSize: 20 }}>{s.practice ? "Stop practicing?" : "Give the bed back to Orion?"}</h2>
      <p id="give-desc" className="mute" style={{ fontSize: 15 }}>{s.practice ? "This clears the practice nights and starts setup again." : "Your own Orion schedule comes back exactly as it was, and this phone signs out."}</p>
      {err && <p className="err" role="alert">{err}</p>}
      <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: 10, marginTop: 6 }}>
        <button type="button" className="btn big" disabled={busy} onClick={() => setSure(false)}>Keep it</button>
        <button type="button" className="btn pri big" disabled={busy} onClick={() => void give()}>{busy ? "One moment…" : s.practice ? "Stop" : "Give it back"}</button>
      </div>
    </Sheet>}
  </>;
}
