import { useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { api, SLOW_MS } from "./api";
import { AuthSteps, Shell } from "./auth";
import { pushBack } from "./components/back";
import { Foot, openPage, useSolo, type SoloState } from "./solo";
import { BED_NAMES } from "./soloBeds";

/**
 * From this phone to a server: what a server is for, where it is and its code, what it found, done. The phone keeps moving
 * the bed until the server can (core/embertide/solo/leave.py), and says so whenever something is still missing.
 */

const DOCS = "https://github.com/ncbudd/ember-tide/blob/main/docs/";
interface Answer {
  person: string; nights: number; tz: string | null; asleep: boolean;
  bed: { state: "ready" | "has" | "needs_key" | "needs_ha" | "silent" | "owner"; name: string; bluetooth?: boolean; error?: string };
}
type Step = "what" | "where" | "found";
const ORDER: Step[] = ["what", "where", "found"];
const short = (u: string) => u.replace(/^http:\/\//, "");
const tidy = (v: string) => { const x = v.toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 8); return x.length > 4 ? `${x.slice(0, 4)}-${x.slice(4)}` : x; };

export default function SoloMove({ onClose }: { onClose: () => void }) {
  const { s, set } = useSolo()!;
  const [step, setStep] = useState<Step>("what");
  const [dir, setDir] = useState<"f" | "b">("f");
  const [url, setUrl] = useState("");
  const [code, setCode] = useState("");
  const [key, setKey] = useState("");
  const [found, setFound] = useState<string[] | null>(null);
  const [looking, setLooking] = useState(false);
  const [a, setA] = useState<Answer | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const at = ORDER.indexOf(step), bed = BED_NAMES[s.bed.kind];
  const go = (to: Step) => { setErr(null); setDir(ORDER.indexOf(to) < at ? "b" : "f"); setStep(to); };
  const back = () => (at === 0 ? onClose() : go(ORDER[at - 1]));
  useEffect(() => pushBack(back), [step]);   // eslint-disable-line react-hooks/exhaustive-deps

  const look = async () => {
    setLooking(true);
    try {
      const r = (await api.get<{ found: string[] }>("/api/solo/find?bed=server", SLOW_MS)).found;
      setFound(r);
      if (r.length === 1) setUrl(u => u || short(r[0]));
    } catch { setFound([]); }
    setLooking(false);
  };
  useEffect(() => { if (step === "where" && found === null) void look(); }, [step]);   // eslint-disable-line react-hooks/exhaustive-deps

  /** Codes run out (connecting a bed over there can take a while): back to where a new one goes in. */
  const failed = (e: unknown) => {
    const m = (e as Error).message;
    if (step === "found" && /\bcode\b/i.test(m)) { go("where"); setCode(""); }
    setErr(m);
  };
  const body = { url: url.trim(), code, key: key.trim() };
  const check = async () => {
    setBusy(true); setErr(null);
    try { setA(await api.post<Answer>("/api/solo/move/check", body, SLOW_MS)); if (step !== "found") go("found"); } catch (e) { failed(e); }
    setBusy(false);
  };
  const move = async () => {
    setBusy(true); setErr(null);
    try { set(await api.post<SoloState>("/api/solo/move", body, 240_000)); return; } catch (e) { failed(e); }
    setBusy(false);
  };

  const wrong = err && <p className="err" role="alert">{err}</p>;
  const screen = (title: string, inner: ReactNode) => <Shell solo>
    <AuthSteps at={at} count={ORDER.length} onBack={busy ? undefined : back} />
    <div className="au-step solo-step" data-dir={dir} key={step + (a?.bed.state ?? "")}><h2 className="au-title">{title}</h2>{inner}</div>
  </Shell>;

  if (step === "what") return screen("Move to a server", <>
    <p className="mute">A server is a small computer at home that is always on: a NAS, a Raspberry Pi, an old laptop, or the one that runs your Home Assistant. It moves your bed instead of this phone, for both sides, and works with watches, bedside dials and Home Assistant.</p>
    <p className="mute">Your plan, settings and nights come along.</p>
    {s.asleep && <p className="solo-need">Your night is running. Get everything ready now, and move in the morning.</p>}
    <ol className="solo-steps">
      <li><span><b>Install Ember &amp; Tide</b> on it. <button type="button" className="link" onClick={() => openPage(DOCS + "install.md")}>Show me how</button></span></li>
      <li><span>Open it in a browser at home and make your account.</span></li>
      <li><span>There, tap <b>I'm moving from my phone</b>. It's on its first screen, and in its Settings. It shows a code.</span></li>
    </ol>
    <Foot><button type="button" className="btn pri big" onClick={() => go("where")}>I have the code</button></Foot>
    <button type="button" className="link solo-alt" onClick={onClose}>Not now</button>
  </>);

  if (step === "where") return screen("Connect to your server", <form className="authform" onSubmit={(e: FormEvent) => { e.preventDefault(); void check(); }}>
    <p className="mute" role="status">{looking ? "Looking for your server on this Wi-Fi…" : found?.length === 1 ? "Found your server on this Wi-Fi." : found?.length ? "More than one answered. Which one is it?"
      : "No server answered on this Wi-Fi. Type the address that its own page shows."}</p>
    {!!found && found.length > 1 && <div className="solo-picks" role="group" aria-label="Server">{found.map(u => <button key={u} type="button" className="solo-pick" aria-pressed={url === short(u)} onClick={() => setUrl(short(u))}><i aria-hidden /><span><b>{short(u)}</b></span></button>)}</div>}
    <label className="field"><span>Its address</span>
      <input type="text" inputMode="url" value={url} onChange={e => setUrl(e.target.value)} autoComplete="off" autoCapitalize="none" autoCorrect="off" spellCheck={false} placeholder="192.168.1.20" /></label>
    <label className="field"><span>The code from its page</span>
      <input className="solo-code" type="text" value={code} onChange={e => setCode(tidy(e.target.value))} autoComplete="off" autoCapitalize="characters" autoCorrect="off" spellCheck={false} enterKeyHint="go" placeholder="ABCD-EFGH" /></label>
    {wrong}
    <button className="btn pri big" disabled={busy || url.trim().length < 3 || code.length !== 9}>{busy ? "Asking your server…" : "Continue"}</button>
    {found !== null && !found.length && !looking && <button type="button" className="link solo-alt" onClick={() => void look()}>Look again</button>}
  </form>);

  const st = a!.bed.state;
  const still = <p className="mute">Until then this phone keeps moving your bed, so no night is missed.</p>;
  const again = <><Foot><button type="button" className="btn pri big" disabled={busy} onClick={() => void check()}>{busy ? "Asking your server…" : "Check again"}</button></Foot>
    <button type="button" className="link solo-alt" disabled={busy} onClick={onClose}>Finish this later</button></>;
  if (st === "needs_key") return screen("Your server needs an Orion key", <form className="authform" onSubmit={(e: FormEvent) => { e.preventDefault(); void check(); }}>
    <p className="mute">You signed in with Orion on this phone. A server uses a key instead: make one on Orion's site with the same account, copy it, and paste it here.</p>
    <button type="button" className="btn big" onClick={() => openPage("https://docs.orionsleep.com/api-keys")}>Get a key from Orion</button>
    <label className="field"><span>Orion key</span><input type="password" value={key} onChange={e => setKey(e.target.value)} autoComplete="off" autoCapitalize="none" spellCheck={false} enterKeyHint="go" placeholder="os_…" /></label>
    {wrong || (a!.bed.error && !busy && <p className="err" role="alert">{a!.bed.error}</p>)}
    <button className="btn pri big" disabled={busy || key.trim().length < 8}>{busy ? "Your server is trying it…" : "Continue"}</button>
  </form>);
  if (st === "needs_ha") return screen(`Connect your ${bed} there first`, <>
    <p className="mute">{a!.bed.bluetooth ? `A server can't use this phone's Bluetooth. It reaches your ${bed} through Home Assistant.` : "Your server doesn't know your Home Assistant yet."}</p>
    {!a!.bed.bluetooth ? <p>On your server's page open <b>Studio</b>, then <b>Integrations</b>, and connect Home Assistant.</p> : <ol className="solo-steps">
      <li><span>Add your {bed} to Home Assistant. <button type="button" className="link" onClick={() => openPage(DOCS + "drivers.md")}>What works with it</button></span></li>
      <li><span>On your server's page open <b>Studio</b>, then <b>Integrations</b>, and connect Home Assistant.</span></li>
      <li><span>Open <b>Bed hub</b> there and pick your bed.</span></li>
    </ol>}
    {still}{wrong}{again}
  </>);
  if (st === "owner") return screen("Your bed isn't on that server yet", <>
    <p className="mute">The owner of the server connects the bed: in Studio, under Bed hub, or by moving in from their own phone first.</p>
    {still}{wrong}{again}
  </>);
  if (st === "silent") return screen("Your server can't reach the bed", <>
    <p>{a!.bed.error}</p>
    {still}{wrong}{again}
  </>);
  return screen(a!.tz ? "Set your server's clock first" : a!.asleep ? "Ready for the morning" : "Ready to move", <>
    <div className="card list solo-set">
      <div className="row"><span>Your plan and settings<small className="mute">They replace {a!.person.match(/^(left|right)$/i) ? "the ones" : `${a!.person}'s`} on your server</small></span></div>
      <div className="row"><span>{a!.nights === 0 ? "No nights yet" : a!.nights === 1 ? "1 night" : `${a!.nights} nights`}<small className="mute">{a!.nights ? "With everything it has learned about you" : "Your server starts with tonight"}</small></span></div>
      <div className="row"><span>Your {bed}<small className="mute">{st === "has" ? `Your server already has a bed: ${a!.bed.name}` : "Your server can reach it"}</small></span></div>
    </div>
    {a!.tz && <p className="err" role="alert">Your server's clock is set to {a!.tz.replace(/_/g, " ")}, so your nights would start at the wrong time. Set its time zone first (ET_TZ), restart it, and check again.</p>}
    {!a!.tz && <p className="mute">{a!.asleep ? "Everything fits. Your night is running, so this phone keeps your bed until the morning. Come back here then, with a new code from your server's page."
      : "As soon as your server has everything, this phone lets go of your bed."}</p>}
    {wrong}
    {a!.tz ? again : a!.asleep ? <Foot><button type="button" className="btn pri big" onClick={onClose}>OK</button></Foot> : <Foot><button type="button" className="btn pri big" disabled={busy} onClick={() => void move()}>{busy ? "Moving…" : "Move now"}</button></Foot>}
  </>);
}

/** This phone's bed is a server's now. */
export function SoloMoved() {
  const { s, set } = useSolo()!;
  const m = s.moved!;
  const [sure, setSure] = useState(false);
  const ask = useRef<HTMLDivElement>(null);
  useEffect(() => { if (sure) ask.current?.scrollIntoView?.({ block: "end", behavior: "smooth" }); }, [sure]);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const stay = async () => { setBusy(true); setErr(null); try { set(await api.post<SoloState>("/api/solo/move/stay")); } catch (e) { setErr((e as Error).message); setBusy(false); } };
  return <Shell solo>
    <div className="au-step solo-step" data-dir="f">
      <h2 className="au-title">{m.left ? "Your bed is on your server now" : "Almost there"}</h2>
      <p className="mute">{m.left ? `Your plan${m.nights ? ` and ${m.nights === 1 ? "1 night" : `${m.nights} nights`}` : ""} came along. This phone no longer moves your bed.`
        : "Your server has everything. This phone still has to take its old plan off your bed, and tries again every minute. Keep it on and online."}</p>
      {m.left && <>
        <ol className="solo-steps">
          <li><span>Get the Ember &amp; Tide app that works with a server. It has widgets, messages and your watch. <button type="button" className="link" onClick={() => openPage(DOCS + "android.md")}>Get it</button></span></li>
          <li><span>Open it, type <b>{short(m.url)}</b> and sign in with the account you made there.</span></li>
          <li><span>Then you can uninstall this one.</span></li>
        </ol>
        <Foot><button type="button" className="btn pri big" onClick={() => openPage(m.url)}>Open my server</button></Foot>
        {err && <p className="err" role="alert">{err}</p>}
        {sure ? <div className="box solo-ask" ref={ask}><span><b>Set up a bed on this phone again?</b><small className="mute">Take the bed off your server first, or both will move it.</small></span>
          <button type="button" className="btn" disabled={busy} onClick={() => void stay()}>{busy ? "One moment…" : "Set up"}</button></div>
          : <button type="button" className="link solo-alt" onClick={() => setSure(true)}>Use this phone without a server again</button>}
      </>}
    </div>
  </Shell>;
}
