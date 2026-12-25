import { useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { useNavigate } from "react-router-dom";
import { api, SLOW_MS } from "./api";
import { AuthSteps, Shell } from "./auth";
import { pushBack } from "./components/back";
import { hm12, temp } from "./format";
import { openPage, phone, Foot, Pick, useSolo, type SoloState } from "./solo";
import { BED_NAMES, type Kind } from "./soloBeds";
import { NewerBox, useNewer } from "./soloUpdate";
import { WorksSheet } from "./soloWorks";

/**
 * First-time setup of the app without a server. One question a screen: which bed, connect it, your side, your night, how
 * it should feel, done. Whatever the app can find out by itself is not asked (one bed, one side, Orion's own schedule).
 */

interface Feel { fall?: number; deep?: number; up?: number }
interface Unit { serial?: string; id?: string; name: string; sides: string[]; likely?: boolean; feels?: Record<string, Feel> }
interface Look {
  beds: Unit[]; trackers?: { id: string; name: string }[]; names?: Record<string, string>; units: "F" | "C" | null; away: boolean; intelligence: boolean;
  usual: (Feel & { bed: string; wake: string; late?: number }) | null;
}

const BEDS: { id: Kind; name: string; note: string }[] = [
  { id: "orion", name: "Orion", note: "The Orion Sleep topper" },
  { id: "sleepme", name: "Sleepme Dock Pro", note: "Also called ChiliPad Dock Pro" },
  { id: "bedjet", name: "BedJet", note: "BedJet 3, over Bluetooth" },
  { id: "ooler", name: "OOLER", note: "By ChiliPad, over Bluetooth" },
  { id: "free-sleep", name: "Eight Sleep Pod", note: "With free-sleep on it" },
  { id: "ha-climate", name: "Another bed", note: "Through your Home Assistant" },
];
const FEELS = [
  ["hot", "I sleep hot", "Cooler from the start, coolest in deep sleep"],
  ["cold", "I get cold", "Warm to fall asleep, warm again before you wake"],
  ["between", "In between", "A gentle dip through the night"],
] as const;

type Step = "hello" | "which" | "connect" | "key" | "side" | "night" | "feel" | "ready";
const uid = (b: Unit) => b.serial ?? b.id ?? "";
const localUnits = (): "F" | "C" => (/^(en-(US|LR|KY|BS|BZ|PW|MM)|es-(US|PR)|my\b)/i.test(navigator.language) ? "F" : "C");

export default function SoloSetup({ onDone, onStarted }: { onDone: () => void; onStarted: () => void }) {
  const nav = useNavigate();
  const { s, set, load } = useSolo()!;
  const newer = useNewer();
  const [step, setStep] = useState<Step>("hello");
  const [dir, setDir] = useState<"f" | "b">("f");
  const [kind, setKind] = useState<Kind>("orion");
  const [text, setText] = useState("");                     // the key, token or address being typed
  const [found, setFound] = useState<string[] | null>(null);
  const [seen, setSeen] = useState<Look | null>(null);
  const [units, setUnits] = useState<string[]>([]);
  const [two, setTwo] = useState(false);                    // two docks or BedJets, one sleeper
  const [tracker, setTracker] = useState<string | null>(null);
  const [all, setAll] = useState(false);
  const [side, setSide] = useState("");
  const [times, setTimes] = useState({ bed: "22:15", wake: "06:30", lateBed: "23:00", lateWake: "08:00" });
  const [late, setLate] = useState(false);
  const [startBy, setStartBy] = useState("in_bed");
  const [feel, setFeel] = useState("keep");
  const [deg, setDeg] = useState<"F" | "C">(localUnits());
  const [busy, setBusy] = useState(false);
  const [waiting, setWaiting] = useState(false);            // the browser is open on a sign-in page
  const [err, setErr] = useState<string | null>(null);
  const [works, setWorks] = useState(false);
  const live = kind !== "orion";
  const go = (to: Step, d: "f" | "b" = "f") => { setErr(null); setDir(d); setStep(to); };
  const doing = async (fn: () => Promise<void>) => { setBusy(true); setErr(null); try { await fn(); } catch (e) { setErr((e as Error).message); } setBusy(false); };

  /** What was found decides which questions are left. */
  const took = (l: Look, k: Kind) => {
    setSeen(l); setKind(k);
    if (k === "orion") {
      const b = l.beds.find(x => x.sides.length) ?? l.beds[0];
      setUnits([uid(b)]); setSide(b.sides.length === 2 ? "both" : b.sides[0] ?? ""); setFeel(l.usual?.fall !== undefined ? "keep" : "hot");
      if (l.units) setDeg(l.units);
      go(asksSide(l, false) ? "side" : "feel"); return;
    }
    const likely = l.beds.filter(b => b.likely !== false);
    setUnits(l.beds.length === 1 || likely.length === 1 ? [uid(likely[0] ?? l.beds[0])] : []);
    setTwo(false); setAll(!likely.length); setFeel("hot"); setSide("");
    setTracker(l.trackers?.length === 1 ? l.trackers[0].id : null);
    setStartBy(l.trackers?.length ? "in_bed" : "bedtime");
    go(asksSide(l, true) ? "side" : "night");
  };
  // Orion knows whose side is whose; only what it can't answer is asked
  const asksSide = (l: Look | null, other = live) => !!l && (!other ? l.away || l.beds.length !== 1 || l.beds[0].sides.length !== 1 : l.beds.length > 1 || (l.beds[0]?.sides.length ?? 0) > 0 || (l.trackers?.length ?? 0) > 1);
  const lookNow = async (k: Kind) => took(await api.get<Look>("/api/solo/look", SLOW_MS), k);

  // back from a sign-in page (or opened again half-way): carry on with the bed
  const ready = !s.set_up && !busy && (s.connecting ? s.connecting.ready : !!s.how && !s.ended);
  useEffect(() => {
    if (!ready || !["hello", "which", "connect", "key"].includes(step) || seen) return;
    setWaiting(false);
    const k = s.connecting?.bed ?? "orion";
    setKind(k);
    void doing(() => lookNow(k));
  }, [s.how, s.ended, s.connecting?.bed, s.connecting?.ready]);   // eslint-disable-line react-hooks/exhaustive-deps

  const order: Step[] = live ? ["connect", ...(asksSide(seen) || !seen ? ["side" as Step] : []), "night", "feel", "ready"] : ["connect", ...(asksSide(seen) || !seen ? ["side" as Step] : []), "feel", "ready"];
  const at = Math.max(0, order.indexOf(step === "key" ? "connect" : step));
  useEffect(() => (step !== "hello" && step !== "ready" ? pushBack(back) : undefined), [step, seen]);   // eslint-disable-line react-hooks/exhaustive-deps     // Android back: one screen at a time
  function back() {
    if (step === "which") go("hello", "b");
    else if (step === "connect") { setWaiting(false); setFound(null); go("which", "b"); }
    else if (step === "key") go("connect", "b");
    else if (at === 1) void startOver();
    else go(order[at - 1], "b");
  }
  async function startOver() { setSeen(null); try { set(await api.post<SoloState>("/api/solo/sign-out")); } catch { /* connecting again replaces it */ } setText(""); setFound(null); go("connect", "b"); }
  const choose = (k: Kind) => { setKind(k); setText(""); setFound(null); setSeen(null); setWaiting(false); go("connect"); };

  const signIn = () => doing(async () => {
    const { url } = await api.post<{ url: string }>("/api/solo/sign-in", undefined, SLOW_MS);
    setWaiting(true); openPage(url);
  });
  const useKey = (e: FormEvent) => { e.preventDefault(); void doing(async () => { set(await api.post<SoloState>("/api/solo/key", { key: text.trim() }, SLOW_MS)); setText(""); }); };
  const connect = (body: { key?: string; url?: string } = {}) => doing(async () => {
    const v = await api.post<SoloState & { look?: Look; url?: string }>("/api/solo/connect", { bed: kind, ...body }, SLOW_MS);
    if (v.look) { took(v.look, kind); setText(""); set(v); } else if (v.url) { set(v); setWaiting(true); openPage(v.url); }
  });
  const search = () => doing(async () => {
    setFound(null);
    const r = (await api.get<{ found: string[] }>(`/api/solo/find?bed=${kind}`, SLOW_MS)).found;
    setFound(r);
    if (r.length === 1) { setText(r[0].replace(/^http:\/\//, "")); await connect({ url: r[0] }); }
  });
  const practice = () => doing(async () => { set(await api.post<SoloState>("/api/solo/practice")); });
  const start = () => doing(async () => {
    onStarted();                                               // the app opens after the last screen, not as soon as the bed is set up
    const whole = side === "both" || (live && units.length === 2);
    const v = await api.post<SoloState>("/api/solo/start", live
      ? { feel, unit: units[0], unit2: units[1], tracker, sides: whole ? ["left", "right"] : [side || "left"], bed: times.bed, wake: times.wake,
          late_bed: late ? times.lateBed : null, late_wake: late ? times.lateWake : null, start_by: startBy, degrees: deg }
      : { feel, serial: units[0], sides: whole ? ["left", "right"] : [side], start_on_presence: startBy === "in_bed", degrees: deg }, SLOW_MS);
    set(v); go("ready");
  });

  // Bluetooth has to be allowed first; the page hears when the person has answered
  const wantsBt = useRef(false);
  const nearby = () => { const p = phone(); if (p?.bluetoothOk && !p.bluetoothOk()) { wantsBt.current = true; p.askBluetooth?.(); return; } wantsBt.current = false; void connect(); };
  useEffect(() => { const on = () => { if (wantsBt.current) { if (phone()?.bluetoothOk?.()) nearby(); else { wantsBt.current = false; setErr("Ember & Tide needs Bluetooth for this bed. Turn it on and allow it, then try again."); } } };
    window.addEventListener("et-solo-back", on); return () => window.removeEventListener("et-solo-back", on); }, [kind]);   // eslint-disable-line react-hooks/exhaustive-deps

  const what = <>
    <button type="button" className="link solo-alt" onClick={() => setWorks(true)}>{kind === "ha-climate" ? "What works this way?" : `What works with ${/^[AEIO]/.test(BED_NAMES[kind]) ? "an" : "a"} ${BED_NAMES[kind]}?`}</button>
    {works && <WorksSheet kind={kind} feels={null} onClose={() => setWorks(false)} />}</>;
  const wrong = err && <p className="err" role="alert">{err}</p>;
  const screen = (key: string, title: string, body: ReactNode) => <Shell solo>
    <AuthSteps at={at} count={seen ? order.length : 0} onBack={back} />{/* how many questions there are depends on the bed */}
    <div className="au-step solo-step" data-dir={dir} key={key}><h2 className="au-title">{title}</h2>{body}</div>
  </Shell>;

  if (step === "hello") return <Shell solo hero>
    <div className="au-step" data-dir={dir} key="hello">
      <p className="au-tag">Your temperature,<br />all night long.</p>
      <p className="mute au-lead">For heated and cooled beds. No server and nothing else to install: just this phone. You can move to a server later and keep everything.</p>
      {wrong}
      <button type="button" className="btn pri big au-go" disabled={busy} onClick={() => go("which")}>Set up my bed</button>
      <button type="button" className="link solo-alt" disabled={busy} onClick={() => void practice()}>{busy ? "One moment…" : "Look around with a practice bed"}</button>
      <p className="mute solo-exp"><b>Experimental.</b> Keep your bed's own app or remote at hand.</p>
      {newer && <NewerBox n={newer} />}
    </div>
  </Shell>;

  if (step === "which") return <Shell solo>
    <div className="au-steps"><button type="button" className="au-back" onClick={back}><Chev />Back</button><span /></div>
    <div className="au-step solo-step" data-dir={dir} key="which">
      <h2 className="au-title">Which bed do you have?</h2>
      <div className="solo-beds">
        {BEDS.map(b => <button key={b.id} type="button" className="solo-bed" data-bed={b.id} onClick={() => choose(b.id)}>
          <span><b>{b.name}</b><small className="mute">{b.note}</small></span><Chev right /></button>)}
      </div>
    </div>
  </Shell>;

  if (step === "connect") {
    const working = busy ? "One moment…" : null;
    if (kind === "orion") return screen("c-orion", "Connect your Orion bed", <>
      <Steps items={["Orion's own sign-in page opens.", "Sign in with the account your bed is on.", "You come back here by yourself."]} />
      {wrong}
      <Foot><button type="button" className="btn pri big" disabled={busy} onClick={() => void signIn()}>{working ?? (waiting ? "Open Orion's page again" : "Sign in with Orion")}</button></Foot>
      {waiting && <p className="mute solo-mid">Finish on Orion's page, then come back here.</p>}
      <button type="button" className="link solo-alt" disabled={busy} onClick={() => go("key")}>Use an Orion key instead</button>
      {what}
    </>);
    if (kind === "sleepme") return screen("c-sleepme", "Connect your Dock Pro", <>
      <Steps items={[<>Open the Sleepme app, or <button type="button" className="link" onClick={() => openPage("https://sleep.me")}>sleep.me</button>, and sign in.</>,
        <>Go to <b>Account details</b>, then <b>Developer API</b>.</>, <>Tap <b>Create new token</b> and copy it.</>, "Paste it here."]} />
      <Paste label="Sleepme token" value={text} onChange={setText} onSubmit={() => void connect({ key: text.trim() })} busy={busy} working="Checking with Sleepme…" secret err={wrong} />
      <p className="mute solo-note">The token stays on this phone.</p>
      {what}
    </>);
    if (kind === "free-sleep" || kind === "ha-climate") {
      const pod = kind === "free-sleep", name = pod ? "Pod" : "Home Assistant";
      return screen(`c-${kind}`, pod ? "Connect your Pod" : "Connect Home Assistant", <>
        <p className="mute">{pod ? "Your Pod needs free-sleep, a free program that replaces Eight Sleep's own. This phone has to be on the same Wi-Fi."
          : "For any bed that Home Assistant can already warm and cool. This phone has to be on your home Wi-Fi."}</p>
        {waiting ? <>
          {wrong}
          <p>Home Assistant's sign-in page is open. Sign in there, then come back here.</p>
          <Foot><button type="button" className="btn pri big" disabled={busy} onClick={() => void connect({ url: text })}>{working ?? "Open the page again"}</button></Foot>
        </> : <>
          <button type="button" className="btn pri big" disabled={busy} onClick={() => void search()}>{busy && !text ? "Looking on your Wi-Fi…" : `Find my ${name}`}</button>
          {found && found.length !== 1 && <p className="mute" role="status">{found.length ? "Which one is it?" : `No ${name} answered on this Wi-Fi. You can type its address instead.`}</p>}
          {!!found && found.length > 1 && <div className="solo-beds">{found.map(u => <button key={u} type="button" className="solo-bed" disabled={busy} onClick={() => { setText(u.replace(/^http:\/\//, "")); void connect({ url: u }); }}><span><b>{u.replace(/^http:\/\//, "")}</b></span><Chev right /></button>)}</div>}
          <Paste label="Or type its address" value={text} onChange={setText} onSubmit={() => void connect({ url: text.trim() })} busy={busy} working="Connecting…" hint={pod ? "192.168.1.60" : "homeassistant.local"} err={wrong} quiet />
        </>}
        {pod && <button type="button" className="link solo-alt" disabled={busy} onClick={() => choose("ha-climate")}>My Pod has Eight Sleep's own software</button>}
        {what}
      </>);
    }
    const jet = kind === "bedjet";
    return screen(`c-${kind}`, jet ? "Stand near your BedJet" : "Stand near your OOLER", <>
      <Steps items={jet ? ["Check that it has power.", "Close the BedJet app on every phone. It talks to one phone at a time.", "Tap the button below."]
        : ["Close the OOLER app on every phone. It talks to one phone at a time.", <>Hold the <b>power button</b> on the OOLER for about 5 seconds, until the Bluetooth sign blinks.</>, "Tap the button below within a minute. If this phone asks to pair, allow it."]} />
      {busy && !jet && <p className="mute" role="status">This phone may ask to pair, also as a message at the top of the screen. Allow it there.</p>}
      {wrong}
      <Foot><button type="button" className="btn pri big" disabled={busy} onClick={nearby}>{busy ? "Looking for it…" : `Find my ${BED_NAMES[kind]}`}</button></Foot>
      {what}
    </>);
  }

  if (step === "key") return screen("key", "Paste your Orion key", <>
    <p className="mute">Make one on Orion's site with the account your bed is on, copy it, and paste it here. It stays on this phone.</p>
    <button type="button" className="btn big" onClick={() => openPage("https://docs.orionsleep.com/api-keys")}>Get a key from Orion</button>
    <form className="authform" onSubmit={useKey}>
      <Field label="Orion key" value={text} onChange={setText} secret hint="os_…" />
      {wrong}
      <button className="btn pri big" disabled={busy || text.trim().length < 8}>{busy ? "Checking with Orion…" : "Continue"}</button>
    </form>
  </>);

  if (step === "side" && seen) {
    const next = () => go(live ? "night" : "feel");
    const sided = seen.beds.some(b => b.sides.length) || !live;
    if (sided) {
      const bed = seen.beds.find(b => uid(b) === units[0]) ?? seen.beds[0];
      const both = bed.sides.length === 2, none = !bed.sides.length;
      const lying = "As you lie on your back", called = (x: string) => (seen.names?.[x] && !/^(left|right)( side)?$/i.test(seen.names[x]) ? `${seen.names[x]} on your Pod` : lying);
      const options: [string, string, string][] = both || none
        ? [["left", "Left", called("left")], ["right", "Right", called("right")], ...(both ? [["both", "The whole bed", "I sleep alone in it"] as [string, string, string]] : [])]
        : [[bed.sides[0], bed.sides[0] === "left" ? "Left" : "Right", lying]];
      return screen("side", seen.beds.length > 1 ? "Which bed is it?" : "Which side is yours?", <>
        {seen.beds.length > 1 && <div className="solo-picks" role="group" aria-label="Bed">
          {seen.beds.map(b => <Pick key={uid(b)} on={uid(b) === units[0]} onClick={() => { setUnits([uid(b)]); setSide(b.sides.length === 2 ? "both" : b.sides[0] ?? ""); }} title={b.name} note={b.sides.length ? "" : "Shared with you"} />)}
        </div>}
        {seen.beds.length > 1 && <p className="mute">And which side is yours?</p>}
        <div className="solo-picks" role="group" aria-label="Your side">
          {options.map(([id, t, n]) => <Pick key={id} on={side === id} onClick={() => setSide(id)} title={t} note={n} />)}
        </div>
        {seen.away && <p className="err" role="alert">You're set to away in the Orion app. Come back from away there first.</p>}
        {wrong}
        <Foot><button type="button" className="btn pri big" disabled={!side || seen.away} onClick={next}>Continue</button></Foot>
      </>);
    }
    const shown = seen.beds.filter(b => all || b.likely !== false || units.includes(uid(b)));
    const tap = (id: string) => setUnits(two ? (units.includes(id) ? units.filter(x => x !== id) : [...units, id].slice(-2)) : [id]);
    return screen("units", seen.beds.length > 1 ? (two ? "Which two are yours?" : "Which one is yours?") : "Which tracker is yours?", <>
      {seen.beds.length > 1 && <div className="solo-picks" role="group" aria-label="Your bed">
        {shown.map(b => <Pick key={uid(b)} on={units.includes(uid(b))} onClick={() => tap(uid(b))} title={b.name} note={kind === "ha-climate" ? uid(b) : ""} />)}
      </div>}
      {shown.length < seen.beds.length && <button type="button" className="link solo-alt" onClick={() => setAll(true)}>Show everything in Home Assistant</button>}
      {seen.beds.length > 1 && <label className="solo-check"><input type="checkbox" role="switch" checked={two} onChange={e => { setTwo(e.target.checked); setUnits(e.target.checked && shown.length === 2 ? shown.map(uid) : units.slice(0, 1)); }} />
        <span><b>I have two for myself</b><small className="mute">Both follow you.</small></span></label>}
      {(seen.trackers?.length ?? 0) > 1 && <>
        <p className="mute">Which Sleep Tracker is under you? It tells when you get into bed.</p>
        <div className="solo-picks" role="group" aria-label="Your tracker">
          {seen.trackers!.map(t => <Pick key={t.id} on={tracker === t.id} onClick={() => setTracker(t.id)} title={t.name} note="" />)}
          <Pick on={tracker === null} onClick={() => { setTracker(null); if (startBy === "in_bed") setStartBy("bedtime"); }} title="None of them" note="" />
        </div></>}
      {wrong}
      <Foot><button type="button" className="btn pri big" disabled={units.length !== (two ? 2 : 1)} onClick={next}>Continue</button></Foot>
    </>);
  }

  if (step === "night") {
    const T = ({ k, label }: { k: keyof typeof times; label: string }) => <label><span>{label}</span><input type="time" value={times[k]} onChange={e => e.target.value && setTimes({ ...times, [k]: e.target.value })} /></label>;
    const start3: [string, string, string][] = [
      ...(tracker ? [["in_bed", "When I get into bed", "Your Sleep Tracker notices. Late or early, your night moves with you."] as [string, string, string]] : []),
      ["bedtime", "At my bedtime", "Every night at the same time."],
      ["charger", "When I plug in my phone", "Around bedtime. If you forget, it starts at your bedtime."]];
    return screen("night", "When do you sleep?", <>
      <div className="card wl-time" role="group" aria-label={late ? "Sunday to Thursday" : "Every night"}>
        {late && <b>Sunday to Thursday</b>}
        {T({ k: "bed", label: "In bed" })}{T({ k: "wake", label: "Wake up" })}
      </div>
      <label className="solo-check"><input type="checkbox" role="switch" checked={late} onChange={e => setLate(e.target.checked)} /><span><b>Later at the weekend</b></span></label>
      {late && <div className="card wl-time" role="group" aria-label="Friday and Saturday">
        <b>Friday and Saturday</b>{T({ k: "lateBed", label: "In bed" })}{T({ k: "lateWake", label: "Wake up" })}
      </div>}
      <p className="mute">When should your night start?</p>
      <div className="solo-picks" role="group" aria-label="When your night starts">
        {start3.map(([id, t, n]) => <Pick key={id} on={startBy === id} onClick={() => setStartBy(id)} title={t} note={n} />)}
      </div>
      {wrong}
      <Foot><button type="button" className="btn pri big" onClick={() => go("feel")}>Continue</button></Foot>
    </>);
  }

  if (step === "feel" && seen) {
    const w = seen.usual, unit = seen.beds.find(b => uid(b) === units[0]) ?? seen.beds[0];
    const line = (f?: Feel) => f && [["to fall asleep", f.fall], ["deep", f.deep], ["to wake", f.up]].filter(x => x[1] !== undefined).map(([n, c]) => `${temp(c as number, deg)} ${n}`).join(", ");
    return screen("feel", "How do you like it?", <>
      <p className="mute">{s.practice ? `This is a practice bed: nothing here moves a real one. ${w ? `It starts with bedtime ${hm12(w.bed)} and wake ${hm12(w.wake)}. ` : ""}`
        : <>{!live && order.indexOf("side") < 0 ? `Found your bed. The ${side} side is yours. ` : ""}{!live && w ? `Bedtime ${hm12(w.bed)} and wake ${hm12(w.wake)} come from your Orion schedule. ` : ""}</>}This is only the start. You can change everything later.</p>
      <div className="solo-picks" role="group" aria-label="Temperatures">
        {w?.fall !== undefined && <Pick on={feel === "keep"} onClick={() => setFeel("keep")} title={s.practice ? "Keep the practice bed's temperatures" : "Keep my Orion temperatures"} note={line(w) ?? ""} />}
        {FEELS.map(([id, t, n]) => <Pick key={id} on={feel === id} onClick={() => setFeel(id)} title={t} note={line(unit?.feels?.[id]) ?? n} />)}
      </div>
      {live && <div className="wl-units"><span id="solo-deg">Temperatures in</span>
        <div className="seg" role="group" aria-labelledby="solo-deg">{(["F", "C"] as const).map(k => <button key={k} type="button" aria-pressed={deg === k} onClick={() => setDeg(k)}>°{k}</button>)}</div></div>}
      {!live && <label className="solo-check"><input type="checkbox" role="switch" checked={startBy === "in_bed"} onChange={e => setStartBy(e.target.checked ? "in_bed" : "bedtime")} />
        <span><b>Start when I get into bed</b><small className="mute">Late or early, your night moves with you.</small></span></label>}
      {seen.intelligence && <p className="mute solo-note">Orion Intelligence is on. It may also change your nights, so turn it off in the Orion app if the two disagree.</p>}
      {wrong}
      <Foot><button type="button" className="btn pri big" disabled={busy} onClick={() => void start()}>{busy ? "Setting up tonight…" : "Start tonight"}</button></Foot>
    </>);
  }

  if (step === "ready") return <Ready at={at} count={order.length} onDone={() => { nav("/", { replace: true }); onDone(); void load(); }} />;
  return <Shell solo><p className="mute">{err ?? "Looking for your bed…"}</p>
    {err && <><button type="button" className="btn pri big" disabled={busy} onClick={() => void doing(() => lookNow(kind))}>Try again</button>
      <button type="button" className="link solo-alt" onClick={() => void startOver()}>Connect differently</button></>}
  </Shell>;
}

const Chev = ({ right }: { right?: boolean }) => <svg className="chev" viewBox="0 0 24 24" aria-hidden style={right ? { transform: "scaleX(-1)" } : undefined}><path d="M14.5 6 8.5 12l6 6" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" /></svg>;

const Steps = ({ items }: { items: ReactNode[] }) => <ol className="solo-steps">{items.map((x, i) => <li key={i}><span>{x}</span></li>)}</ol>;

function Field({ label, value, onChange, secret, hint }: { label: string; value: string; onChange: (v: string) => void; secret?: boolean; hint?: string }) {
  return <label className="field"><span>{label}</span>
    <input type={secret ? "password" : "text"} inputMode={secret ? undefined : "url"} value={value} onChange={e => onChange(e.target.value)} autoComplete="off" autoCapitalize="none" autoCorrect="off"
      spellCheck={false} enterKeyHint="go" placeholder={hint} /></label>;
}

export function Paste({ label, value, onChange, onSubmit, busy, working, secret, hint, err, quiet, button = "Continue" }: { label: string; value: string; onChange: (v: string) => void; onSubmit: () => void;
  busy: boolean; working: string; secret?: boolean; hint?: string; err?: ReactNode; quiet?: boolean; button?: string }) {
  return <form className="authform" onSubmit={e => { e.preventDefault(); onSubmit(); }}>
    <Field label={label} value={value} onChange={onChange} secret={secret} hint={hint} />
    {err}
    <button className={`btn big${quiet ? "" : " pri"}`} disabled={busy || value.trim().length < (secret ? 8 : 3)}>{busy && value ? working : button}</button>
  </form>;
}

/** The last screen: what happens tonight, and what the phone needs for it. */
function Ready({ at, count, onDone }: { at: number; count: number; onDone: () => void }) {
  const { s } = useSolo()!;
  const p = phone();
  const [, again] = useState(0);
  useEffect(() => { const on = () => again(n => n + 1); window.addEventListener("et-solo-back", on); return () => window.removeEventListener("et-solo-back", on); }, []);
  const battery = !p || p.batteryOk(), notes = !p || p.notifyOk();
  const b = s.bed, near = b.kind === "bedjet" ? "near your bed" : "on your home Wi-Fi";
  return <Shell solo>
    <AuthSteps at={at} count={count} />
    <div className="au-step solo-step" data-dir="f" key="ready">
      <h2 className="au-title">Tonight is planned</h2>
      <PlanLine s={s} />
      <p className="mute">{s.practice ? "The practice bed lives inside this phone and moves nothing real. It has someone getting in and out of bed, so you can see a whole night."
        : b.kind === "orion" ? "Orion holds about a week of your plan, so the bed follows it even if this phone is off. While the phone is on, it also notices when you get in and out of bed."
        : b.keeps_plan ? `Your ${b.name} has the plan, so it follows it even if this phone is off. While the phone is ${b.kind === "ooler" ? "near your bed" : near}, your changes reach it right away.`
        : <><b className="solo-need">Put this phone on its charger {b.kind === "sleepme" ? "" : `${near} `}at night.</b> It moves your bed in the background: lock it, or use other apps. If it's switched off or empty, your bed stays at its last temperature.</>}</p>
      {!notes && <Ask title="Show what it's doing" note="One quiet line in your notifications while it looks after your bed." button="Allow" onClick={() => p!.askNotify()} />}
      <Foot>{battery ? <button type="button" className="btn big pri" onClick={onDone}>Open Ember & Tide</button> : <>
        <small className="solo-why">Android pauses apps when the screen is off. Allow this one to keep going.</small>
        <button type="button" className="btn big pri" onClick={() => p!.askBattery()}>Let it work at night</button>
        <button type="button" className="solo-later" onClick={onDone}>Do this later</button></>}</Foot>
    </div>
  </Shell>;
}

/** Tonight's temperatures as one line, with the times that matter. */
function PlanLine({ s }: { s: SoloState }) {
  const on = s.plan.tonight.filter(x => x.temp_c !== null), off = [...s.plan.tonight].reverse().find(x => x.temp_c === null);
  if (on.length < 2) return null;
  const begun = s.plan.now_c !== null, a = begun ? Date.now() / 1000 : on[0].at, z = Math.max(off?.at ?? 0, on[on.length - 1].at + 900);
  if (begun) on.unshift({ at: a, temp_c: s.plan.now_c, sent: true });
  const lo = Math.min(...on.map(x => x.temp_c!)), hi = Math.max(...on.map(x => x.temp_c!));
  const x = (t: number) => 4 + ((t - a) / (z - a)) * 312, y = (c: number) => 12 + (1 - (c - lo) / Math.max(1, hi - lo)) * 56;
  const pts = [...on.map((v, i) => [x((v.at + (on[i + 1]?.at ?? z)) / 2), y(v.temp_c!)])];
  const d = `M4 ${y(on[0].temp_c!)} ` + pts.map(([px, py]) => `L${px.toFixed(1)} ${py.toFixed(1)}`).join(" ") + ` L316 ${y(on[on.length - 1].temp_c!)}`;
  const time = (t: number) => new Date(t * 1000).toLocaleTimeString([], { hour: "numeric", minute: "2-digit", timeZone: s.timezone ?? undefined });
  return <figure className="solo-line" aria-label={`Your side ${begun ? "is on now" : `turns on at ${time(a)}`} and turns off at ${time(z)}`}>
    <svg viewBox="0 0 320 80" aria-hidden><path d={d} fill="none" stroke="var(--acc)" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" /></svg>
    <figcaption><span><b>{begun ? "Now" : time(a)}</b><small className="mute">{begun ? "it's on" : "gets ready"}</small></span><span><b>{time(z)}</b><small className="mute">turns off</small></span></figcaption>
  </figure>;
}

function Ask({ title, note, button, onClick }: { title: string; note: string; button: string; onClick: () => void }) {
  return <div className="box solo-ask"><span><b>{title}</b><small className="mute">{note}</small></span><button type="button" className="btn" onClick={onClick}>{button}</button></div>;
}
