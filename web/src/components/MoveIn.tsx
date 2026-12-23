import { useEffect, useRef, useState } from "react";
import { api } from "../api";
import Sheet from "./Sheet";
import "./movein.css";

/**
 * "I'm moving from my phone": the code that lets the app without a server hand its bed, plan and nights to this server
 * (core/embertide/move_api.py). On the first screen of the welcome, and in Settings.
 */
interface State { code: string | null; left_s: number; done: { at: number; nights: number } | null }

const atHome = (h: string) => /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(h);

export function MoveInSheet({ onClose }: { onClose: () => void }) {
  const [s, setS] = useState<State | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [here, setHere] = useState(false);
  const before = useRef<number | null | undefined>(undefined);        // the last move this server knew when the sheet opened
  const ask = async () => {
    setErr(null);
    try { const x = await api.post<State>("/api/move/code"); if (before.current === undefined) before.current = x.done?.at ?? null; setS(x); }
    catch (e) { setErr((e as Error).message); }
  };
  useEffect(() => { void ask(); }, []);
  useEffect(() => {
    if (here) return;
    const t = window.setInterval(async () => {
      try {
        const x = await api.get<State>("/api/move");
        if (x.done && before.current !== undefined && x.done.at !== before.current) setHere(true);
        else setS(x);
      } catch { /* the server starts again once everything is there; the next look finds it */ }
    }, 2500);
    return () => window.clearInterval(t);
  }, [here]);
  useEffect(() => {
    if (!here) return;
    let gone = false;
    void (async () => {                                               // it starts again with the bed: open it when it answers
      await new Promise(r => window.setTimeout(r, 3500));
      for (let i = 0; i < 40 && !gone; i++) {
        try { if ((await fetch("/healthz", { cache: "no-store" })).ok) { location.assign("/"); return; } } catch { /* still starting */ }
        await new Promise(r => window.setTimeout(r, 1500));
      }
      if (!gone) setErr("Everything arrived, but the server isn't back yet. Reload this page in a minute.");
    })();
    return () => { gone = true; };
  }, [here]);
  const host = location.hostname, port = location.port;
  return <Sheet onClose={onClose} aria-labelledby="movein-title">
    <h2 id="movein-title" style={{ fontSize: 22 }}>{here ? "Everything arrived" : "Moving from your phone"}</h2>
    {here ? <p className="mute" role="status">Your plan and nights are here. Opening with your bed…</p> : <>
      <ol className="movein-steps">
        <li>On your phone, open the Ember &amp; Tide app that you use without a server.</li>
        <li>Go to <b>Settings</b>, <b>Your bed</b>, <b>Move to a server</b>.</li>
        <li>Type this code there:</li>
      </ol>
      {s && (s.code ? <output className="movein-code" aria-label={`Code ${s.code.split("").join(" ")}`}>{s.code}</output>
        : <button type="button" className="btn pri big" onClick={() => void ask()}>Show a new code</button>)}
      {s?.code && <p className="mute movein-note">Good for {Math.max(1, Math.round(s.left_s / 60))} minutes, once. {atHome(host) ? <>This server's address is <b>{host}{port && port !== "8790" ? `:${port}` : ""}</b>.</> : "Your phone looks for this server by itself. Both have to be on your home network."}</p>}
    </>}
    {err && <p className="err" role="alert">{err}</p>}
    <button type="button" className="btn big" onClick={onClose}>{here ? "Close" : "Not now"}</button>
  </Sheet>;
}
