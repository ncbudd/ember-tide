import { createContext, lazy, Suspense, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { api, SLOW_MS } from "./api";
import { Shell, useAuth } from "./auth";
import Sheet from "./components/Sheet";
import { NEEDS_FEELING, NOT_SOLO } from "./settings/registry";
import { BED_NAMES, type Kind } from "./soloBeds";
import { NewerBox, useNewer, VersionRow } from "./soloUpdate";
import { WorksSheet } from "./soloWorks";
import "./solo.css";

const Setup = lazy(() => import("./soloSetup"));
const Move = lazy(() => import("./soloMove"));
const Moved = lazy(() => import("./soloMove").then(m => ({ default: m.SoloMoved })));

/**
 * Ember & Tide without a server: the core runs inside this phone's app (core/embertide/solo). This is what that app says
 * while something needs the person, and its settings; the first setup is soloSetup.tsx. Every other install has `solo`
 * unset in /api/auth/state and shows nothing from here.
 */


export interface SoloStep { at: number; temp_c: number | null; sent: boolean }
export interface SoloState {
  solo: boolean; asleep: boolean; moved: { url: string; at: number; left: boolean; person: string | null; nights: number } | null; set_up: boolean; how: "key" | "sign_in" | "direct" | null; ended: boolean; practice: boolean; sides: string[]; timezone: string | null; feel: string | null;
  intelligence: boolean; connecting: { bed: Kind; ready: boolean } | null;
  bed: { online: boolean; detail: string | null; kind: Kind; name: string; keeps_plan: boolean; feels_you: boolean; start_by: "in_bed" | "charger" | "bedtime" };
  plan: { on: boolean; tonight: SoloStep[]; waiting: number; missing: number; nights: string[]; error: string | null; note?: string | null; other_phone: boolean; away_in_orion: boolean; now_c: number | null };
  app: { version: string; newer: { version: string; url: string; file: { sha256: string; size: number } | null } | null };
}

/** What the Android app offers this page (web/android-solo MainActivity.kt); absent in a browser. */
interface Phone { batteryOk(): boolean; askBattery(): void; notifyOk(): boolean; askNotify(): void; open(url: string): void; bluetoothOk?(): boolean; askBluetooth?(): void; update?(version: string, sha256: string, size: number): void; updateState?(): string }
export const phone = (): Phone | null => (window as unknown as { EtSolo?: Phone }).EtSolo ?? null;
export const openPage = (url: string) => { const p = phone(); if (p) p.open(url); else window.open(url, "_blank", "noopener"); };

interface Ctx { s: SoloState; load: () => Promise<void>; set: (s: SoloState) => void; move: () => void }
const C = createContext<Ctx | null>(null);
/** null everywhere except in the app that runs without a server. */
export const useSolo = () => useContext(C);
/** Which settings to leave out: in this app what needs a server, and with a bed that can't feel someone what that is for. */
export function useLeftOut(): (id: string) => boolean {
  const solo = useSolo();
  return id => !!solo && (NOT_SOLO.has(id) || (!solo.s.bed.feels_you && NEEDS_FEELING.has(id)));
}
let setUpAt = 0;
/** Setup ended a moment ago: show the whole app first, not the night screen, however late it is. */
export const justSetUp = () => Date.now() - setUpAt < 600_000;

export function SoloGate({ children }: { children: ReactNode }) {
  const auth = useAuth();
  return auth.state.solo ? <SoloApp>{children}</SoloApp> : <>{children}</>;
}

function SoloApp({ children }: { children: ReactNode }) {
  const [s, set] = useState<SoloState | null>(null);
  const [welcome, setWelcome] = useState(false);              // stay in setup for its last screen
  const [moving, setMoving] = useState(false);                // on the way to a server (soloMove.tsx)
  const load = useCallback(async () => { try { set(await api.get<SoloState>("/api/solo")); } catch { /* the next look finds it */ } }, []);
  useEffect(() => {
    void load();
    const on = () => { if (document.visibilityState === "visible") void load(); };
    window.addEventListener("et-solo-back", on);
    document.addEventListener("visibilitychange", on);
    const t = window.setInterval(on, 15_000);
    return () => { window.removeEventListener("et-solo-back", on); document.removeEventListener("visibilitychange", on); window.clearInterval(t); };
  }, [load]);
  // the move is over once the bed is on the server, and after a way back with a new setup: never open on its first page again
  const away = !!s && (!!s.moved || !s.set_up);
  useEffect(() => { if (away) setMoving(false); }, [away]);
  if (!s) return <Shell solo><p className="mute">Starting…</p></Shell>;
  const wait = <Shell solo><p className="mute">Starting…</p></Shell>;
  return <C.Provider value={{ s, load, set, move: () => setMoving(true) }}>
    {s.moved ? <Suspense fallback={wait}><Moved /></Suspense>
      : !s.set_up || welcome ? <Suspense fallback={wait}><Setup onDone={() => { setUpAt = Date.now(); setWelcome(false); }} onStarted={() => setWelcome(true)} /></Suspense>
      : moving ? <Suspense fallback={wait}><Move onClose={() => setMoving(false)} /></Suspense> : children}
  </C.Provider>;
}

/** The way on, always in view. While choices are still hidden behind it, it gets a ground of its own. */
export function Foot({ children }: { children: ReactNode }) {
  const end = useRef<HTMLElement>(null);
  const [over, setOver] = useState(false);
  useEffect(() => {
    if (!end.current || !("IntersectionObserver" in window)) return;
    const o = new IntersectionObserver(([x]) => setOver(!x.isIntersecting && x.boundingClientRect.top > 0));
    o.observe(end.current);
    return () => o.disconnect();
  }, []);
  return <><div className="solo-foot" data-over={over || undefined}>{children}</div><i ref={end} className="solo-end" aria-hidden /></>;
}

export function Pick({ on, onClick, title, note }: { on: boolean; onClick: () => void; title: string; note: string }) {
  return <button type="button" className="solo-pick" aria-pressed={on} onClick={onClick}><i aria-hidden /><span><b>{title}</b>{note && <small className="mute">{note}</small>}</span></button>;
}

/** Nothing moves the bed until the person does something: more useful to say than "the bed isn't answering". */
export const soloNeedsYou = (s: SoloState | undefined): boolean => !!s && (s.ended || !s.how || s.plan.other_phone);

/** Why the bed isn't heard from, when the phone itself looks after it. Undefined in every other install. */
export const soloOffline = (s: SoloState | undefined): string | undefined => {
  if (!s) return undefined;
  const talks = s.bed.detail?.startsWith("connected");         // its service answers, the bed doesn't
  switch (s.bed.kind) {
    case "orion": return talks ? "Orion can't reach your bed. Check that it has power and Wi-Fi. Your night carries on when it's back." : "Can't reach Orion right now. Your bed follows the plan it already has.";
    case "sleepme": return talks ? "Sleepme can't reach your Dock Pro. Check that it has power and Wi-Fi." : "Can't reach Sleepme right now. Check this phone's internet.";
    case "free-sleep": return "Can't reach your Pod. Check that this phone is on your home Wi-Fi. The Pod follows the plan it already has.";
    case "ha-climate": return talks ? "Home Assistant can't reach your bed. Check that it has power." : "Can't reach Home Assistant. Check that this phone is on your home Wi-Fi.";
    case "bedjet": return "Can't reach your BedJet. Keep this phone near your bed with Bluetooth on, and close the BedJet app.";
    case "ooler": return "Can't reach your OOLER. It follows the plan it already has. To change something, bring this phone near your bed.";
  }
};

/** A new token or address for the same bed. */
function Reconnect({ onDone }: { onDone: (s: SoloState) => void }) {
  const { s } = useSolo()!;
  const key = s.bed.kind === "sleepme";
  const [text, setText] = useState("");
  const [busy, setBusy] = useState<"" | "find" | "try">("");
  const [err, setErr] = useState<string | null>(null);
  const send = async (v: string) => { setBusy("try"); setErr(null); try { onDone(await api.post<SoloState>("/api/solo/reconnect", key ? { key: v } : { url: v }, SLOW_MS)); } catch (e) { setErr((e as Error).message); } setBusy(""); };
  const find = async () => {
    setBusy("find"); setErr(null);
    try { const { found } = await api.get<{ found: string[] }>(`/api/solo/find?bed=${s.bed.kind}`, SLOW_MS); if (found.length === 1) return void send(found[0]); setErr(found.length ? `Found ${found.length}: ${found.map(x => x.replace("http://", "")).join(", ")}. Type the right one.` : "Nothing answered on this Wi-Fi."); }
    catch (e) { setErr((e as Error).message); }
    setBusy("");
  };
  return <form className="authform" onSubmit={e => { e.preventDefault(); void send(text.trim()); }}>
    {key ? <p className="mute" style={{ fontSize: 15 }}>In your Sleepme account open Account details, then Developer API, make a new token and paste it here.</p>
      : <button type="button" className="btn pri big" disabled={!!busy} onClick={() => void find()}>{busy === "find" ? "Looking on your Wi-Fi…" : "Find it on my Wi-Fi"}</button>}
    <label className="field"><span>{key ? "New Sleepme token" : "Or type its address"}</span>
      <input type={key ? "password" : "text"} inputMode={key ? undefined : "url"} value={text} onChange={e => setText(e.target.value)} autoComplete="off" autoCapitalize="none" autoCorrect="off" spellCheck={false} enterKeyHint="go" /></label>
    {err && <p className="err" role="alert">{err}</p>}
    <button className={`btn big${key ? " pri" : ""}`} disabled={!!busy || text.trim().length < 3}>{busy === "try" ? "Checking…" : "Use this one"}</button>
  </form>;
}

function ReconnectSheet({ onClose }: { onClose: () => void }) {
  const { s, set } = useSolo()!;
  return <Sheet onClose={onClose} aria-labelledby="re-title">
    <h2 id="re-title" style={{ fontSize: 20 }}>{s.bed.kind === "sleepme" ? "A new Sleepme token" : `Where is your ${s.bed.kind === "ha-climate" ? "Home Assistant" : "Pod"}?`}</h2>
    <Reconnect onDone={v => { set(v); onClose(); }} />
  </Sheet>;
}

interface Note { text: ReactNode; button?: string; go?: () => Promise<void> | void; top?: boolean }

/** On Tonight: only when the person can do something about it. `top`: the ones that mean this phone isn't moving the
 * bed, shown above everything else there; without it, the rest, in the line of calm notes. */
export function SoloNote({ top = false }: { top?: boolean }) {
  const solo = useSolo();
  const newer = useNewer();
  const [busy, setBusy] = useState(false);
  const [again, setAgain] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  if (!solo) return null;
  const { s, set } = solo;
  const p = phone(), kind = s.bed.kind;
  const act = async (fn: () => Promise<void>) => { setBusy(true); setErr(null); try { await fn(); } catch (e) { setErr((e as Error).message); } setBusy(false); };
  const signIn = () => act(async () => { const { url } = await api.post<{ url: string }>("/api/solo/sign-in", undefined, SLOW_MS); openPage(url); });
  const note: Note | "newer" | null = kind === "sleepme" && s.ended ? { top: true, text: <><b>Sleepme needs a new token.</b> It no longer accepts the one you gave.</>, button: "Paste a new one", go: async () => setAgain(true) }
    : kind === "ha-climate" && s.ended ? { top: true, text: <><b>Sign in with Home Assistant again.</b> It signed this phone out, so your bed isn't moved.</>, button: "Sign in", go: signIn }
    : s.ended || !s.how ? { top: true, text: <><b>Sign in with Orion again.</b> {s.how === "key" ? "Your key stopped working." : "Your sign-in ended."} The bed follows the plan it already has.</>, button: "Sign in", go: signIn }
    : s.plan.other_phone ? { top: true, text: <><b>Another phone looks after your side.</b> This one only watches.</>, button: "Use this phone", go: () => act(async () => set(await api.post<SoloState>("/api/solo/take-over", undefined, SLOW_MS))) }
    : s.plan.away_in_orion ? { text: <><b>You're away in the Orion app.</b> Your nights start again when you come back from away there.</> }
    : s.practice ? { text: <><b>This is a practice bed.</b> Nothing here moves a real one.</>, button: "Connect your bed", go: () => act(async () => { await api.post("/api/solo/give-back"); set(await api.post<SoloState>("/api/solo/sign-out")); }) }
    : (kind === "bedjet" || kind === "ooler") && p?.bluetoothOk && !p.bluetoothOk() ? { top: true, text: <><b>Bluetooth is off.</b> This phone needs it to reach your {BED_NAMES[kind]}.</>, button: "Turn on", go: async () => p.askBluetooth?.() }
    : !s.bed.online && (kind === "free-sleep" || kind === "ha-climate") ? { text: <>Did your {kind === "free-sleep" ? "Pod" : "Home Assistant"} get a new address?</>, button: "Find it", go: async () => setAgain(true) }
    : newer && !s.asleep ? "newer"                              // (before the battery: that one stays for whoever says no to it)
    : p && !p.batteryOk() ? { text: <><b>Android may pause this app at night.</b> {kind === "orion" ? "Then it can't notice when you get up." : s.bed.keeps_plan ? "Your bed keeps to the plan by itself, but this app can't check on it." : "Then nothing moves your bed."}</>, button: "Allow", go: async () => p.askBattery() }
    : kind === "free-sleep" && s.plan.note ? { text: <>{s.plan.note}</> }      // (away mode, or a night longer than the Pod stays on)
    : null;
  if (!note || (note !== "newer" && !!note.top) !== top) return null;
  if (note === "newer") return <NewerBox n={newer!} />;
  return <><div className="box" role="status" style={{ padding: "10px 16px" }}>
    <div className="row" style={{ flexWrap: "wrap", gap: 10, border: 0 }}>
      <span>{note.text}{err && <span className="err" role="alert"> {err}</span>}</span>
      {note.button && <button type="button" className="btn pri" disabled={busy} onClick={() => void note.go!()}>{busy ? "One moment…" : note.button}</button>}
    </div>
  </div>{again && <ReconnectSheet onClose={() => setAgain(false)} />}</>;
}

const PROBLEMS = "https://github.com/ncbudd/ember-tide/issues/new/choose";
const HOW: Record<Kind, string> = { orion: "Your Orion account", sleepme: "Your Sleepme token", "free-sleep": "Your home Wi-Fi", "ha-climate": "Your Home Assistant", bedjet: "Bluetooth", ooler: "Bluetooth" };

/** Settings → Your bed. */
export function SoloSettings() {
  const { s, set, move } = useSolo()!;
  const [sure, setSure] = useState(false);
  const [again, setAgain] = useState(false);
  const [works, setWorks] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const b = s.bed, orion = b.kind === "orion";
  const give = async (anyway: boolean) => {
    setBusy(true); setErr(null);
    try { const v = await api.post<SoloState>("/api/solo/give-back", { anyway }, SLOW_MS); set(orion || s.practice ? await api.post<SoloState>("/api/solo/sign-out") : v); } catch (e) { setErr((e as Error).message); }
    setBusy(false);
  };
  const startBy = async (v: string) => { setErr(null); try { set(await api.post<SoloState>("/api/solo/start-by", { start_by: v })); } catch (e) { setErr((e as Error).message); } };
  const sent = s.plan.tonight.filter(x => x.sent).length, away = !b.online && !s.practice;
  return <>
    <div className="row"><span>{s.practice ? "Practice bed" : b.name}<small className="mute">{s.practice ? "A pretend bed inside this phone" : `${b.online ? "Connected with" : "Uses"} ${orion && s.how === "key" ? "your Orion key" : HOW[b.kind].replace("Your", "your")}`}</small></span>
      <span className="mute">{b.online ? "Working" : "Not reachable"}</span></div>
    {b.keeps_plan ? <div className="row"><span>Tonight's plan<small className="mute">{orion ? "Orion moves the bed even when this phone is off, for about a week ahead." : s.plan.note ?? `Your ${b.name} follows it even when this phone is off.`}</small></span>
      <span className="mute">{!s.plan.missing && (orion || !s.plan.error) ? "Up to date" : orion ? sent < s.plan.tonight.length ? `${sent} of ${s.plan.tonight.length} sent` : "Tonight is sent, the week is on its way" : "Not saved yet"}</span></div>
      : <div className="row"><span>At night<small className="mute">This phone moves your bed in the background, also with its screen off. Keep it on its charger{b.kind === "bedjet" ? " near your bed" : b.kind === "ha-climate" ? " on your home Wi-Fi" : ""}.</small></span></div>}
    <button type="button" className="row rowbtn" onClick={() => setWorks(true)}><span>What works with your bed<small className="mute">And what doesn't, without a server</small></span><span className="mute" aria-hidden>›</span></button>
    {!orion && <div className="solo-by"><span id="solo-by">Your night starts</span>
      <div className="solo-picks" role="group" aria-labelledby="solo-by">
        {b.feels_you && <Pick on={b.start_by === "in_bed"} onClick={() => void startBy("in_bed")} title="When I get into bed" note="" />}
        <Pick on={b.start_by === "bedtime"} onClick={() => void startBy("bedtime")} title="At my bedtime" note="" />
        <Pick on={b.start_by === "charger"} onClick={() => void startBy("charger")} title="When I plug in my phone" note="Around bedtime" />
      </div></div>}
    {err && !sure && <p className="err" role="alert">{err}</p>}
    {s.intelligence && <p className="mute" style={{ fontSize: 14 }}>Orion Intelligence was on when you set this up. If your nights change on their own, turn it off in the Orion app.</p>}
    {["sleepme", "free-sleep", "ha-climate"].includes(b.kind) && <button type="button" className="btn big" onClick={() => setAgain(true)}>{b.kind === "sleepme" ? "Use a new token" : "Change the address"}</button>}
    {!s.practice && <button type="button" className="row rowbtn" onClick={move}><span>Move to a server<small className="mute">A computer at home moves the bed instead of this phone. Your plan and nights come along.</small></span><span className="mute" aria-hidden>›</span></button>}
    <button type="button" className="btn big" onClick={() => { setErr(null); setSure(true); }}>{s.practice ? "Stop practicing" : orion ? "Give the bed back to Orion" : "Stop using this bed"}</button>
    <VersionRow />
    <button type="button" className="row rowbtn" onClick={() => openPage(PROBLEMS)}><span>Report a problem<small className="mute">Opens GitHub, where this app is made</small></span><span className="mute" aria-hidden>›</span></button>
    {again && <ReconnectSheet onClose={() => setAgain(false)} />}
    {works && <WorksSheet kind={b.kind} feels={b.feels_you} onClose={() => setWorks(false)} />}
    {sure && <Sheet onClose={() => setSure(false)} role="alertdialog" aria-labelledby="give-title" aria-describedby="give-desc">
      <h2 id="give-title" style={{ fontSize: 20 }}>{s.practice ? "Stop practicing?" : orion ? "Give the bed back to Orion?" : `Stop using your ${b.name}?`}</h2>
      <p id="give-desc" className="mute" style={{ fontSize: 15 }}>{s.practice ? "This clears the practice nights and starts setup again."
        : orion ? "Your own Orion schedule comes back exactly as it was, and this phone signs out."
        : b.keeps_plan ? `Your side turns off, the ${b.name} gets its own schedule back as it was, and setup starts again.` : "Your side turns off and setup starts again. Your bed works as before with its own app or remote."}</p>
      {err ? <p className="err" role="alert">{err}</p> : away && <p className="mute" style={{ fontSize: 15 }}>{orion ? "Orion" : `Your ${b.name}`} doesn't answer right now, so this can take a minute.</p>}
      {(err || away) && b.keeps_plan && <p className="mute" style={{ fontSize: 15 }}>If you stop anyway, the bed keeps running your last plan until you change it in its own app.</p>}
      <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: 10, marginTop: 6 }}>
        <button type="button" className="btn big" disabled={busy} onClick={() => setSure(false)}>Keep it</button>
        <button type="button" className="btn pri big" disabled={busy} onClick={() => void give(false)}>{busy ? "One moment…" : s.practice || !orion ? "Stop" : "Give it back"}</button>
      </div>
      {(err || away) && <button type="button" className="link solo-alt" disabled={busy} onClick={() => void give(true)}>I don't have this bed any more: stop anyway</button>}
    </Sheet>}
  </>;
}
