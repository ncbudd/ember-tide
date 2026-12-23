import { useEffect, useState } from "react";
import { api, SLOW_MS } from "./api";
import { openPage, phone, useSolo, type SoloState } from "./solo";

/**
 * A newer version of the app that runs without a server. The core knows which one there is and what its file has to be
 * (core/embertide/solo/newer.py); the Android part downloads and checks it and opens Android's own installer (Update.kt).
 */
interface Progress { phase: "idle" | "loading" | "ready" | "failed"; version: string; percent: number; error: string }
const IDLE: Progress = { phase: "idle", version: "", percent: 0, error: "" };
const look = (): Progress => { try { return { ...IDLE, ...JSON.parse(phone()?.updateState?.() ?? "{}") }; } catch { return IDLE; } };

export interface Newer { version: string; text: string; button: string; go: () => void; busy: boolean; percent: number | null; err: string | null; page: (() => void) | null }

/** null while this is the newest version. */
export function useNewer(): Newer | null {
  const solo = useSolo(), n = solo?.s.app.newer ?? null;
  const [p, setP] = useState(look);
  const loading = p.phase === "loading";
  useEffect(() => {
    const on = () => setP(look());
    window.addEventListener("et-solo-back", on);
    const t = loading ? window.setInterval(on, 400) : 0;
    return () => { window.removeEventListener("et-solo-back", on); window.clearInterval(t); };
  }, [loading]);
  if (!n) return null;
  const app = phone(), page = () => openPage(n.url);
  if (!app?.update || !n.file) return { version: n.version, text: "Get it from the download page and open the file.", button: "Get it", go: page, busy: false, percent: null, err: null, page: null };
  const { sha256, size } = n.file, own = p.version === n.version || loading, failed = own && p.phase === "failed", ready = own && p.phase === "ready";
  return {
    version: n.version, busy: loading, percent: loading ? p.percent : null, err: failed ? p.error : null, page: failed ? page : null,
    text: loading ? "Next, Android asks you to confirm. The first time, tap Settings there and allow this app." : ready ? "It's downloaded. Android asks you to confirm. The first time, tap Settings there and allow this app."
      : `${Math.max(1, Math.round(size / 1e6))} MB.${solo?.s.set_up ? " Your plan and nights stay." : ""}`,
    button: loading ? "Downloading…" : ready ? "Install" : failed ? "Try again" : "Update",
    go: () => { app.update!(n.version, sha256, size); setP(look()); },
  };
}

export function NewerBar({ n }: { n: Newer }) {
  return n.percent === null ? null
    : <div className="solo-load" role="progressbar" aria-label={`Downloading version ${n.version}`} aria-valuemin={0} aria-valuemax={100} aria-valuenow={n.percent}><i style={{ width: `${n.percent}%` }} /></div>;
}

/** On Tonight and on the first page of setup. */
export function NewerBox({ n }: { n: Newer }) {
  return <div className="box solo-newer">
    <div className="row" style={{ flexWrap: "wrap", gap: 10, border: 0 }}>
      <span><b>Version {n.version} is out.</b> {n.text}</span>
      <button type="button" className="btn pri" disabled={n.busy} onClick={n.go}>{n.button}</button>
    </div>
    <NewerBar n={n} />
    <NewerErr n={n} />
  </div>;
}

function NewerErr({ n }: { n: Newer }) {
  return n.err ? <><p className="err" role="alert">{n.err}</p>{n.page && <button type="button" className="link" onClick={n.page}>Open the download page</button>}</> : null;
}

/** Settings → Your bed: which version this is, and the way to a newer one. */
export function VersionRow() {
  const { s, set } = useSolo()!;
  const n = useNewer();
  const [busy, setBusy] = useState(false);
  const [say, setSay] = useState<{ text: string; bad: boolean } | null>(null);
  const check = async () => {
    setBusy(true); setSay(null);
    try { const v = await api.post<SoloState>("/api/solo/check-version", undefined, SLOW_MS); set(v); if (!v.app.newer) setSay({ text: "This is the newest version.", bad: false }); }
    catch (e) { setSay({ text: (e as Error).message, bad: true }); }
    setBusy(false);
  };
  const night = s.asleep && !!n && !n.busy;                    // installing starts the app again: not during someone's night or flash
  return <div className="solo-version">
    <div className="row"><span>{n ? <>Version {n.version} is out<small className="mute">{night ? "Your bed is in use. Update afterwards." : n.text} You have {s.app.version}.</small></> : <>This app<small className="mute">Version {s.app.version} · experimental</small></>}</span>
      {n ? <button type="button" className="btn pri" disabled={n.busy || night} onClick={n.go}>{n.button}</button>
        : s.app.version !== "dev" && <button type="button" className="link" disabled={busy} onClick={() => void check()}>{busy ? "Checking…" : "Check for update"}</button>}</div>
    {n && <><NewerBar n={n} /><NewerErr n={n} /></>}
    {say && !n && <p className={say.bad ? "err" : "mute"} role="status" style={{ fontSize: 14 }}>{say.text}</p>}
  </div>;
}
