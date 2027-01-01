import { createContext, useCallback, useContext, useEffect, useId, useState, type FormEvent, type KeyboardEvent, type ReactNode } from "react";
import { api, appServer, declineSecureAddress, forgetAppServer, isApp, learnServerId, secureAddressOffer, setAppSession, switchToSecureAddress } from "./api";
import Sheet from "./components/Sheet";
import { pushBack } from "./components/back";
import { BrandMark, PersonaScene, useKeyboardRoom, usePauseWhenHidden } from "./components/FirstRunArt";
import { rememberServer } from "./homeAddress";
import { nativeBars, nativeSignedOut, pushBeforeSignOut } from "./native";
import { disableWebPush } from "./pwa";

interface Principal { kind: "user" | "token" | "open"; id: string; name: string; role: "owner" | "sleeper" | "viewer"; person: string | null }
interface AuthState { enabled: boolean; setup_needed: boolean; demo?: boolean; solo?: boolean; tz_missing?: boolean; me: Principal | null; people: { id: string; name: string; taken: boolean }[] | null }
interface AuthCtx { state: AuthState; me: Principal | null; isOwner: boolean; signOut: () => Promise<void>; refresh: () => Promise<void>;
  /** after the account was deleted: this device forgets it, and the sign-in (or first-time setup) shows */
  accountGone: () => Promise<void> }

const A = createContext<AuthCtx | null>(null);
/** A signed-in sleeper opens their own side first on the pages that pick a person (null for the owner and with sign-in off). */
export function useOwnPerson(): string | null {
  const c = useContext(A);
  return c && c.state.enabled && !c.isOwner ? c.me?.person ?? null : null;
}
export function useAuth(): AuthCtx {
  const c = useContext(A);
  if (!c) throw new Error("no auth provider");
  return c;
}

export function Shell({ children, hero = false, solo = "EtSolo" in window }: { children: ReactNode; hero?: boolean; solo?: boolean }) {
  useEffect(() => { nativeBars("#100e12", false); }, []);       // the sign-in screens are always dark
  usePauseWhenHidden();
  useKeyboardRoom();
  return (
    <div className={`app authapp${hero ? " au-hero" : ""}`}>
      <PersonaScene persona="neutral" mode="brand" />
      {/* Computers get a web page: this brand panel on the left, the form in a card. Phones and the app hide it. */}
      <aside className="authside" aria-hidden>
        <div className="authside-top">
          <BrandMark size="sm" />
          <span className="authside-name">Ember &amp; Tide</span>
        </div>
        <div className="authside-copy">
          {solo ? <><h2>Your temperature,<br />all night long.</h2>
            <p>For heated and cooled beds. You can move to a server later and keep everything.</p></>
            : <><h2>Two sides of the bed.<br />One calm night.</h2>
              <p>Each of you gets your own temperature through the night, starting when you get into bed.</p></>}
        </div>
        <svg className="authside-waves" viewBox="0 0 600 220" preserveAspectRatio="none">
          <path d="M0 70 C80 70 110 150 190 150 S320 120 380 128 S500 150 540 110 S590 40 600 36" fill="none" stroke="var(--cool)" strokeWidth="3" strokeLinecap="round" pathLength={1} />
          <path d="M0 110 C70 110 120 175 200 172 S330 150 390 160 S500 170 545 135 S590 80 600 74" fill="none" stroke="var(--warm)" strokeWidth="3" strokeLinecap="round" opacity=".85" pathLength={1} />
        </svg>
        <p className="authside-foot">{solo ? "Runs on this device. No server needed." : "Runs on your own server at home."}</p>
      </aside>
      <div className="screen authscreen">
        <div className={`authcard${hero ? " hero" : ""}`}>
          <BrandMark size={hero ? "lg" : "md"} />
          <h1 className="brand">Ember &amp; Tide</h1>
          {children}
        </div>
      </div>
    </div>
  );
}

/** Step dots and a Back button for a short run of sign-in screens. */
export function AuthSteps({ at, count, onBack }: { at: number; count: number; onBack?: () => void }) {
  return <div className="au-steps">
    {onBack ? <button type="button" className="au-back" onClick={onBack}><Chevron />Back</button> : <span />}
    {count > 0 && <span className="wl-dots" aria-label={`Step ${at + 1} of ${count}`}>
      {Array.from({ length: count }, (_, k) => <i key={k} className={k === at ? "on" : k < at ? "past" : ""} />)}
    </span>}
  </div>;
}

export function Chevron() {
  return <svg className="chev" viewBox="0 0 24 24" aria-hidden><path d="M14.5 6 8.5 12l6 6" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" /></svg>;
}

/** One labelled text field. The on-screen keyboard's Enter key says Next or Go (`enter`), and it opens the right
 *  keyboard for the field (an address keyboard for a URL); nothing here ever stops it opening. */
function Field({ label, type = "text", value, set, auto, hint, enter = "go" }: { label: string; type?: string; value: string; set: (v: string) => void; auto: string; hint?: string; enter?: "next" | "go" }) {
  const hintId = useId();
  return (
    <label className="field">
      <span>{label}</span>
      <input type={type} value={value} autoComplete={auto} autoCapitalize="none" autoCorrect="off" spellCheck={false}
        inputMode={type === "url" ? "url" : type === "password" ? undefined : "text"} enterKeyHint={enter}
        aria-describedby={hint ? hintId : undefined} onChange={e => set(e.target.value)} />
      {hint && <small className="mute" id={hintId}>{hint}</small>}
    </label>
  );
}

/** Enter in a form's field moves to the next field; on the last one it submits (the browser's own behaviour). */
function nextField(e: KeyboardEvent<HTMLFormElement>) {
  if (e.key !== "Enter" || e.nativeEvent.isComposing) return;
  const t = e.target as HTMLElement;
  if (t.tagName !== "INPUT") return;
  const fields = Array.from(e.currentTarget.querySelectorAll<HTMLInputElement>("input:not([type=hidden]):not(:disabled)"));
  const k = fields.indexOf(t as HTMLInputElement);
  if (k >= 0 && k < fields.length - 1) { e.preventDefault(); fields[k + 1].focus(); }
}

function useSubmit(fn: () => Promise<void>) {
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true); setErr(null);
    try { await fn(); } catch (x) { setErr((x as Error).message); }
    setBusy(false);
  };
  return { busy, err, submit };
}

function Forgot({ initialUsername, onBack, done }: { initialUsername: string; onBack: () => void; done: () => void }) {
  const [step, setStep] = useState(0);
  const [dir, setDir] = useState<"f" | "b">("f");
  const [u, setU] = useState(initialUsername);
  const [logHint, setLogHint] = useState("");
  const [code, setCode] = useState(""), [p, setP] = useState(""), [p2, setP2] = useState("");
  const [resending, setResending] = useState(false);
  const [resendErr, setResendErr] = useState<string | null>(null);
  const [resent, setResent] = useState(false);
  const go = (to: number) => { setDir(to > step ? "f" : "b"); setStep(to); };
  const back = () => { if (step > 0) go(step - 1); else onBack(); };
  useEffect(() => pushBack(back), [step]);   // eslint-disable-line react-hooks/exhaustive-deps     // Android back: previous step or back to sign-in
  const req = useSubmit(async () => {
    const r = await api.post<{ ok: boolean; log_hint: string }>("/api/auth/forgot", { username: u.trim() });
    setLogHint(r.log_hint ?? "");
    setResendErr(null);
    setResent(false);
    go(1);
  });
  const confirm = useSubmit(async () => {
    setResendErr(null);
    setResent(false);
    if (p !== p2) throw new Error("The two passwords don't match.");
    const r = await api.post<{ token?: string }>("/api/auth/forgot/confirm", { code: code.trim(), password: p });
    if (r.token) setAppSession(null, r.token);
    done();
  });
  const resend = async () => {
    setResending(true); setResendErr(null); setResent(false);
    try {
      const r = await api.post<{ ok: boolean; log_hint: string }>("/api/auth/forgot", { username: u.trim() });
      setLogHint(r.log_hint ?? "");
      setResent(true);
    } catch (x) {
      setResendErr((x as Error).message);
    }
    setResending(false);
  };
  const ownerNote = <p className="faint" style={{ fontSize: 12.5 }}>Not the owner? The owner can also send you a reset link from Studio, Settings, People and access.</p>;
  if (step === 0) return (
    <Shell>
      <AuthSteps at={0} count={2} onBack={back} />
      <div className="au-step" data-dir={dir} key="forgot-request">
        <h2 className="au-title">Reset your password</h2>
        <p className="mute">We'll write a one-time code to your server's log. Do this from home.</p>
        <form className="authform" onSubmit={req.submit} onKeyDown={nextField}>
          <Field label="Username" value={u} set={setU} auto="username" />
          {req.err && <p className="err" role="alert">{req.err}</p>}
          <button className="btn pri big" disabled={req.busy || !u.trim()}>{req.busy ? "Requesting…" : "Get a reset code"}</button>
        </form>
        {ownerNote}
      </div>
    </Shell>
  );
  const step2Err = confirm.err || resendErr;
  return (
    <Shell>
      <AuthSteps at={1} count={2} onBack={back} />
      <div className="au-step" data-dir={dir} key="forgot-confirm">
        <h2 className="au-title">Reset your password</h2>
        <p className="mute">A reset code is in the server log now. It works for 30 minutes.</p>
        {logHint && <p className="mute" style={{ fontSize: 13 }}>{logHint}</p>}
        <form className="authform" onSubmit={confirm.submit} onKeyDown={nextField}>
          <Field label="Reset code" value={code} set={setCode} auto="one-time-code" hint="Looks like ABCD-EFGH-JKLM" enter="next" />
          <Field label="New password" type="password" value={p} set={setP} auto="new-password" hint="At least 8 characters." enter="next" />
          <Field label="New password again" type="password" value={p2} set={setP2} auto="new-password" enter="go" />
          {step2Err && <p className="err" role="alert">{step2Err}</p>}
          <button className="btn pri big" disabled={confirm.busy || !code.trim() || !p || !p2}>{confirm.busy ? "Saving…" : "Set new password"}</button>
        </form>
        <button type="button" className="link" style={{ textAlign: "center" }} disabled={resending} onClick={() => void resend()}>
          {resending ? "Sending…" : "Send a new code"}
        </button>
        {resent && <p className="mute" style={{ fontSize: 13, textAlign: "center" }}>A new code is in the server log now.</p>}
        {ownerNote}
      </div>
    </Shell>
  );
}

function Login({ done }: { done: () => void }) {
  const [u, setU] = useState(""), [p, setP] = useState("");
  const [forgot, setForgot] = useState(false);
  const { busy, err, submit } = useSubmit(async () => { const r = await api.post<{ token?: string }>("/api/auth/login", { username: u.trim(), password: p }); if (r.token) setAppSession(null, r.token); done(); });
  if (forgot) return <Forgot initialUsername={u} onBack={() => setForgot(false)} done={done} />;
  return (
    <Shell>
      <p className="mute">Sign in to your bed.</p>
      <form className="authform" onSubmit={submit} onKeyDown={nextField}>
        <Field label="Username" value={u} set={setU} auto="username" enter="next" />
        <Field label="Password" type="password" value={p} set={setP} auto="current-password" />
        {err && <p className="err" role="alert">{err}</p>}
        <button className="btn pri big" disabled={busy || !u || !p}>{busy ? "Signing in…" : "Sign in"}</button>
      </form>
      {isApp() && <button type="button" className="link" style={{ textAlign: "center" }} onClick={() => { forgetAppServer(); location.reload(); }}>Server: {appServer().replace(/^https?:\/\//, "")} · change</button>}
      <button type="button" className="link" style={{ textAlign: "center" }} onClick={() => setForgot(true)}>Forgot password?</button>
    </Shell>
  );
}

/** This device's time zone, unless it can't say or only says UTC (no better than what a server without one has). */
function deviceZone(): string | null {
  const z = Intl.DateTimeFormat().resolvedOptions().timeZone;
  return !z || /^(etc\/)?(utc|uct|gmt([+-]?0)?|greenwich|universal|zulu|unknown|factory)$/i.test(z) ? null : z;
}

function Setup({ people, tzMissing, done }: { people: { id: string; name: string }[]; tzMissing?: boolean; done: () => void }) {
  // the installer prints a link with the setup code in it (after the #, so it never reaches a server log)
  const [fromLink] = useState(() => { try { return decodeURIComponent(location.hash.match(/^#setup=([^&]{4,40})$/)?.[1] ?? ""); } catch { return ""; } });
  const [code, setCode] = useState(fromLink), [u, setU] = useState(""), [p, setP] = useState(""), [p2, setP2] = useState("");
  // two short screens: hello, then the owner account. The account belongs to the first sleeper; the welcome that
  // follows asks which side is theirs ("This is you") and moves them there, so it isn't asked twice. An owner who
  // doesn't sleep in the bed can unlink their account later in Studio → Settings → People and access.
  const person = people[0]?.id ?? null;
  const zone = tzMissing ? deviceZone() : null;             // the server has no time zone of its own: send ours
  const [step, setStep] = useState(0);
  const [dir, setDir] = useState<"f" | "b">("f");
  const go = (to: number) => { setDir(to > step ? "f" : "b"); setStep(to); };
  useEffect(() => (step > 0 ? pushBack(() => go(step - 1)) : undefined), [step]);   // eslint-disable-line react-hooks/exhaustive-deps     // Android back: one screen at a time
  const { busy, err, submit } = useSubmit(async () => {
    if (p !== p2) throw new Error("The two passwords don't match.");
    const r = await api.post<{ token?: string }>("/api/auth/setup", { username: u.trim(), password: p, person, setup_code: code.trim(), ...(zone ? { tz: zone } : {}) });
    if (r.token) setAppSession(null, r.token);
    if (fromLink) history.replaceState(null, "", location.pathname + location.search);
    done();
  });
  if (step === 0) return (
    <Shell hero>
      <div className="au-step" data-dir={dir} key="hello">
        <p className="au-tag">Two sides of the bed.<br />One calm night.</p>
        <p className="mute au-lead">Each of you gets your own temperature through the night, starting when you get into bed.</p>
        <p className="au-desk">Setting up takes a few minutes: make your account, then answer a few quick questions. You can change any of it later.</p>
        <button type="button" className="btn pri big au-go" onClick={() => go(1)}>Get started</button>
        <p className="faint au-foot">Runs on your own server at home.</p>
      </div>
    </Shell>
  );
  return (
    <Shell>
      <AuthSteps at={step} count={2} onBack={() => go(step - 1)} />
      <div className="au-step" data-dir={dir} key="account">
        <h2 className="au-title">Make your account</h2>
        <p className="mute">You'll be the owner: you can add devices and invite the other sleeper.</p>
        <form className="authform" onSubmit={submit} onKeyDown={nextField}>
          <Field label="Setup code" value={code} set={setCode} auto="one-time-code"
            hint={fromLink ? "Filled in from your link." : "The installer showed it at the end. It is also in the server's log: in Home Assistant, the app's Log tab; with Docker, docker compose logs embertide."} enter="next" />
          <Field label="Username" value={u} set={setU} auto="username" hint="Letters, numbers, dots or dashes." enter="next" />
          <Field label="Password" type="password" value={p} set={setP} auto="new-password" hint="At least 8 characters. A short sentence works well." enter="next" />
          <Field label="Password again" type="password" value={p2} set={setP2} auto="new-password" enter="go" />
          {err && <p className="err" role="alert">{err}</p>}
          {zone && <p className="mute" style={{ fontSize: 13 }}>Times will use {zone.replace(/_/g, " ")}, this device's time zone.</p>}
          <button className="btn pri big" disabled={busy || !code.trim() || !u || !p || !p2}>{busy ? "Setting up…" : "Create account"}</button>
        </form>
      </div>
    </Shell>
  );
}

function Join(_props: { done: () => void }) {
  const code = location.hash.slice(1);
  const [inv, setInv] = useState<{ person: string | null; person_name: string | null; role: string; reset_for: string | null } | null>(null);
  const [bad, setBad] = useState<string | null>(null);
  const [u, setU] = useState(""), [p, setP] = useState(""), [p2, setP2] = useState("");
  useEffect(() => {
    if (!code) { setBad("This link is missing its code. Ask for a new invite link."); return; }
    api.post<typeof inv>("/api/auth/invite", { code }).then(setInv).catch(e => setBad((e as Error).message));
  }, [code]);
  const { busy, err, submit } = useSubmit(async () => {
    if (p !== p2) throw new Error("The two passwords don't match.");
    const r = await api.post<{ token?: string }>("/api/auth/accept", { code, username: u.trim(), password: p });
    if (r.token) setAppSession(null, r.token);
    location.replace("/");         // fresh start on the app, and the code leaves the address bar
  });
  if (bad) return <Shell><p className="err">{bad}</p><a className="btn big" href="/" style={{ textAlign: "center" }}>Go to sign in</a></Shell>;
  if (!inv) return <Shell><p className="mute">Checking your invite…</p></Shell>;
  if (inv.reset_for) return (
    <Shell>
      <p className="mute">Set a new password for <b>{inv.reset_for}</b>. Every device signed in with the old one gets signed out.</p>
      <form className="authform" onSubmit={submit} onKeyDown={nextField}>
        <Field label="New password" type="password" value={p} set={setP} auto="new-password" hint="At least 8 characters." enter="next" />
        <Field label="New password again" type="password" value={p2} set={setP2} auto="new-password" />
        {err && <p className="err" role="alert">{err}</p>}
        <button className="btn pri big" disabled={busy || !p || !p2}>{busy ? "Saving…" : "Set password and sign in"}</button>
      </form>
    </Shell>
  );
  return (
    <Shell>
      <p className="mute">{inv.person_name ? <>You're invited as <b>{inv.person_name}</b>. Your side, your rhythm, your settings.</> : inv.role === "viewer" ? "You're invited to look in (no controls)." : "You're invited."}</p>
      <form className="authform" onSubmit={submit} onKeyDown={nextField}>
        <Field label="Pick a username" value={u} set={setU} auto="username" enter="next" />
        <Field label="Password" type="password" value={p} set={setP} auto="new-password" hint="At least 8 characters." enter="next" />
        <Field label="Password again" type="password" value={p2} set={setP2} auto="new-password" />
        {err && <p className="err" role="alert">{err}</p>}
        <button className="btn pri big" disabled={busy || !u || !p || !p2}>{busy ? "Joining…" : "Join"}</button>
      </form>
      {!isApp() && <p className="faint" style={{ fontSize: 12.5 }}>Tip: after you join, use your browser's "Add to Home Screen" so it opens like an app.</p>}
    </Shell>
  );
}

/** Where a notification button lands when it can't POST by itself (the Home Assistant app opens a link). */
function ActPage() {
  const code = location.hash.slice(1);
  const [info, setInfo] = useState<{ label: string; person_name: string } | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => { api.get<typeof info>(`/api/notify/act/${encodeURIComponent(code)}`).then(setInfo).catch(e => setMsg((e as Error).message)); }, [code]);
  return (
    <Shell>
      {msg ? <p className="mute">{msg}</p>
        : !info ? <p className="mute">Checking…</p>
        : <>
          <p style={{ textAlign: "center", fontSize: 18 }}>{info.label}<br /><span className="mute" style={{ fontSize: 14 }}>for {info.person_name}'s side</span></p>
          <button className="btn pri big" disabled={busy} onClick={async () => {
            setBusy(true);
            try { const r = await api.post<{ done: string }>(`/api/notify/act/${encodeURIComponent(code)}`); setMsg(r.done); } catch (e) { setMsg((e as Error).message); }
          }}>Do it</button>
        </>}
      <a className="faint" href="/" style={{ textAlign: "center", fontSize: 13 }}>Open Ember &amp; Tide</a>
    </Shell>
  );
}

/** The app's first screen: where is your Ember & Tide server? */
function ServerPick({ done }: { done: () => void }) {
  const [v, setV] = useState("");
  const { busy, err, submit } = useSubmit(async () => {
    const raw = v.trim().replace(/\/+$/, "");
    if (!raw) throw new Error("Type your server's address first.");
    const bare = !/^https?:\/\//i.test(raw);
    let parsed: URL;
    try { parsed = new URL(bare ? "http://" + raw : raw); } catch { throw new Error("That doesn't look like an address."); }
    const host = parsed.hostname;
    // a pasted invite link has a path/hash: keep only the server's origin (scheme, host and port)
    const typed = bare ? parsed.host : parsed.origin;
    // plain http only inside the home: anywhere else your password and session would cross the internet unencrypted
    const home = /^(localhost|127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|\[?::1\]?$)/.test(host) || host.endsWith(".local") || host.endsWith(".lan") || host.endsWith(".home.arpa");
    if (/^http:\/\//i.test(typed) && !home) throw new Error("Use https:// for an address outside your home network, so your password is encrypted.");
    // An address typed without http:// or https:// (or a home address typed with https://, which a plain home
    // server doesn't answer) is tried both ways: https first, then plain http for a home address.
    const rest = typed.replace(/^https?:\/\//i, "");
    const tries = bare || (home && /^https:\/\//i.test(typed))
      ? (home ? [`https://${rest}`, `http://${rest}`] : [`https://${rest}`])
      : [typed];
    // a home address without a port: the server's usual port is worth one more try
    if (home && !/:\d+(\/|$)/.test(rest.replace(/^\[[^\]]*\]/, ""))) tries.push(`http://${rest}:8790`);
    for (const url of tries) {
      try {
        const r = await fetch(url + "/healthz", { credentials: "omit", signal: AbortSignal.timeout(8000) });
        const j = r.ok ? await r.json() : null;
        if (j && j.ok === true && typeof j.version === "string") {    // it really is an Ember & Tide server
          forgetAppServer(); rememberServer(url, j);                     // the server the person chose
          setAppSession(url, null);
          done();                                                  // a home http address is offered its https one next
          return;
        }
      } catch { /* try the next way, then say so below */ }
    }
    throw new Error(home
      ? "Couldn't reach Ember & Tide there. Check the address and port (usually 8790), that the server is running, and that your phone is on your home Wi-Fi."
      : "Couldn't reach Ember & Tide there. Check the address, and that it opens in your phone's browser.");
  });
  return (
    <Shell>
      <p className="mute">Connect to your home's Ember &amp; Tide. Ask whoever set it up for the address, or open the invite link they sent you.</p>
      <form className="authform" noValidate onSubmit={submit} onKeyDown={nextField}>
        <Field label="Server address" type="url" value={v} set={setV} auto="url" hint="For example 192.168.1.20:8790 at home, or https://sleep.example.com" />
        {err && <p className="err" role="alert">{err}</p>}
        <button className="btn pri big" disabled={busy || v.trim().length < 4}>{busy ? "Checking…" : "Continue"}</button>
      </form>
    </Shell>
  );
}

/** Decides between first-time setup, an invite, sign-in, and the app. */
export function AuthGate({ children }: { children: ReactNode }) {
  const [state, setState] = useState<AuthState | null>(null);
  const [down, setDown] = useState(false);
  const probe = useCallback(async (): Promise<boolean> => {
    try { setState(await api.get<AuthState>("/api/auth/state")); setDown(false); return true; } catch { setDown(true); return false; }
  }, []);
  const refresh = useCallback(async () => { await probe(); }, [probe]);
  const [needServer, setNeedServer] = useState(() => isApp() && !appServer());
  // the server's encrypted address, offered (never taken silently) when the app reached it over plain http at home
  const [offer, setOffer] = useState<string | null>(null);
  useEffect(() => {
    if (needServer) return;
    void refresh();
    void learnServerId();
    void secureAddressOffer().then(setOffer);
  }, [refresh, needServer]);
  useEffect(() => {
    const on = () => refresh();
    window.addEventListener("et-signed-out", on);
    return () => window.removeEventListener("et-signed-out", on);
  }, [refresh]);
  useEffect(() => {
    if (!down) return;
    let cancelled = false;
    let timer: number | undefined;
    let inFlight = false;
    const delays = [4000, 8000, 15_000, 30_000];
    let idx = 0;
    const hidden = () => document.visibilityState === "hidden";     // a function: the state can change across the await
    const step = async () => {
      timer = undefined;
      if (cancelled || inFlight || hidden()) return;
      inFlight = true;
      const ok = await probe();
      inFlight = false;
      if (cancelled || ok || hidden()) return;
      const ms = delays[Math.min(idx++, delays.length - 1)];
      timer = window.setTimeout(step, ms);
    };
    timer = window.setTimeout(step, 1500);                       // a phone just woken often fails the first try
    const onVis = () => {
      if (document.visibilityState === "hidden") { clearTimeout(timer); timer = undefined; return; }
      if (!cancelled && timer === undefined && !inFlight) { idx = 0; void step(); }
    };
    document.addEventListener("visibilitychange", onVis);
    return () => { cancelled = true; clearTimeout(timer); document.removeEventListener("visibilitychange", onVis); };
  }, [down, probe]);
  // only say we can't reach the server once it has kept failing for a few seconds; until then it's "Connecting…"
  const [downLong, setDownLong] = useState(false);
  const [retrying, setRetrying] = useState(false);
  const retryNow = async () => {
    if (retrying) return;
    setRetrying(true);
    try { await probe(); } finally { setRetrying(false); }
  };
  useEffect(() => {
    if (!down) { setDownLong(false); return; }
    const t = window.setTimeout(() => setDownLong(true), 5000);
    return () => clearTimeout(t);
  }, [down]);

  const page = (() => {
    if (needServer) return <ServerPick done={() => setNeedServer(false)} />;
    if (location.pathname === "/act") return <ActPage />;
    if (!state) return <Shell>
      <p className="mute">{down && downLong ? "Can't reach your server. Retrying…" : "Connecting…"}</p>
      {down && downLong && <button type="button" className="btn big" disabled={retrying} onClick={() => void retryNow()}>{retrying ? "Trying…" : "Try again now"}</button>}
      {down && downLong && isApp() && <button type="button" className="link" onClick={() => { forgetAppServer(); location.reload(); }}>
        Server: {appServer().replace(/^https?:\/\//, "")} · change
      </button>}
    </Shell>;
    if (state.setup_needed) return <Setup people={state.people ?? []} tzMissing={state.tz_missing} done={refresh} />;
    if (!state.me) return location.pathname === "/join" ? <Join done={refresh} /> : <Login done={refresh} />;
    const me = state.me;
    const ended = async () => { if (isApp()) { setAppSession(null, null); await nativeSignedOut(); } await refresh(); };
    const signOut = async () => { await pushBeforeSignOut(); try { await api.post("/api/auth/logout"); } finally { await ended(); } };
    // (the server has already dropped this device's notifications: this ends the phone's and the browser's own side of them)
    const accountGone = async () => { await pushBeforeSignOut(); await disableWebPush(me.person ?? "").catch(() => {}); await ended(); };
    return <A.Provider value={{ state, me, isOwner: me.role === "owner", signOut, refresh, accountGone }}>{children}</A.Provider>;
  })();
  const answer = async (yes: boolean) => {
    const sec = offer;
    setOffer(null);
    if (!sec) return;
    if (!yes) { declineSecureAddress(sec); return; }              // remembered: not asked again for this address
    if (await switchToSecureAddress(sec)) void refresh();
  };
  return <>{page}{offer && <SecureOffer address={offer} onAnswer={answer} />}</>;
}

/** Asked once, calmly: the server says it also has an encrypted address. Only the person can tell it's really
 *  theirs (a plain-http answer on the home Wi-Fi could be faked), so the app never moves there on its own. */
function SecureOffer({ address, onAnswer }: { address: string; onAnswer: (yes: boolean) => void }) {
  const host = address.replace(/^https:\/\//, "");
  return <Sheet onClose={() => onAnswer(false)} role="alertdialog" aria-labelledby="secure-title" aria-describedby="secure-desc">
    <h2 id="secure-title" style={{ fontSize: 20 }}>Use the secure address?</h2>
    <p style={{ fontSize: 17, fontWeight: 600, overflowWrap: "anywhere", margin: "2px 0" }}>{host}</p>
    <p id="secure-desc" className="mute" style={{ fontSize: 14 }}>Your server says it can also be reached here, encrypted, at home and away. Say yes only if you recognise this address. Your home address stays as a backup.</p>
    <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: 10, marginTop: 6 }}>
      <button className="btn" onClick={() => onAnswer(false)}>No thanks</button>
      <button className="btn pri" onClick={() => onAnswer(true)}>Use it</button>
    </div>
  </Sheet>;
}
