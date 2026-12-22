import { type ReactNode, useEffect, useState } from "react";
import { NavLink } from "react-router-dom";
import { api, SLOW_MS } from "../api";
import type { Snapshot } from "../types";

/**
 * Studio → Bed hub: which bed this server talks to, and connecting another one. The server tries the new bed before it
 * keeps it, then starts itself again (core/embertide/bed_setup.py). A bed set in the server's own settings (ET_BED) can
 * only be changed there. Saved keys are never shown.
 */

type Bed = { id: string; name: string; what: ReactNode; note?: string };
interface Setup {
  bed: string; from: "server" | "app" | "none"; problem: string | null; why?: string | null; ha_connected: boolean; can_restart: boolean;
  saved: { bed: string | null; key_set: boolean; url: string; left: string; right: string };
}
interface Saved extends Setup { saved_now: boolean; restarting?: boolean; test: { ok: boolean; name?: string; sides?: string[]; error?: string } }

const out = (href: string, text: string) => <a href={href} target="_blank" rel="noreferrer">{text}</a>;
const BEDS: Bed[] = [
  { id: "orion-cloud", name: "Orion topper", what: <>Make a personal key at {out("https://docs.orionsleep.com/api-keys", "docs.orionsleep.com/api-keys")} with the account your bed is set up in, then paste it here.</> },
  { id: "ha-climate", name: "BedJet, OOLER, Eight Sleep or another bed in Home Assistant", what: "Any bed that Home Assistant shows as a thermostat. Pick the one for each side.", note: "New: not yet tried on a real unit." },
  { id: "sleepme", name: "Sleepme Dock Pro", what: "In your Sleepme account, open Developer API, make a token and paste it here. One dock per side.", note: "New: not yet tried on a real unit." },
  { id: "free-sleep", name: "Eight Sleep Pod with free-sleep", what: "For a Pod that already runs the community free-sleep software. Enter the Pod's address on your home network.", note: "New: not yet tried on a real unit. Installing free-sleep means opening the Pod." },
  { id: "orion-mqtt", name: "Orion topper, fully local (advanced)", what: "The topper talks to your own MQTT broker, with no cloud. It needs the local broker and a network change first: follow docs/bed-cutover.md.", },
  { id: "sim", name: "No bed: practice with the simulator", what: "The whole app with a pretend bed, to look around before yours arrives." },
];

export default function BedConnection({ snap }: { snap: Snapshot }) {
  const sys = snap.system;
  const [s, setS] = useState<Setup | null>(null);
  const [failed, setFailed] = useState(false);
  const [pick, setPick] = useState("");
  const [key, setKey] = useState("");
  const [url, setUrl] = useState("");
  const [left, setLeft] = useState("");
  const [right, setRight] = useState("");
  const [stats, setStats] = useState<{ entity_id: string; name: string }[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string; anyway?: boolean } | null>(null);
  const [open, setOpen] = useState(false);

  const load = () => { setFailed(false); return api.get<Setup>("/api/bed-setup").then(x => {
    setS(x); setPick(p => p || x.saved.bed || "orion-cloud"); setUrl(u => u || x.saved.url); setLeft(l => l || x.saved.left); setRight(r => r || x.saved.right);
    if (x.problem || x.bed === "sim") setOpen(true);
  }).catch(() => setFailed(true)); };
  useEffect(() => { void load(); }, []);
  // "Connect your bed" links here (#bed): show this card, not the top of the page
  useEffect(() => { if (s && location.hash === "#bed") document.getElementById("bed")?.scrollIntoView({ block: "start" }); }, [s !== null]);
  useEffect(() => {
    if (pick === "ha-climate" && s?.ha_connected && stats === null)
      api.get<{ entity_id: string; name: string }[]>("/api/bed-setup/thermostats").then(setStats).catch(e => { setStats([]); setMsg({ ok: false, text: (e as Error).message }); });
  }, [pick, s?.ha_connected, stats]);

  const chosen = BEDS.find(b => b.id === pick) ?? BEDS[0];
  const usesKey = pick === "orion-cloud" || pick === "sleepme", usesUrl = pick === "free-sleep" || pick === "orion-mqtt";
  const keyKept = !!s?.saved.key_set && s.saved.bed === pick;
  const ready = usesKey ? !!key.trim() || keyKept : usesUrl ? !!url.trim() : pick === "ha-climate" ? !!(left || right) : true;
  const choose = (id: string) => { setPick(id); setMsg(null); setKey(""); setUrl(id === "orion-mqtt" ? "mqtt://mosquitto:1884" : s?.saved.bed === id ? s.saved.url : ""); };

  /** After a restart: wait until the server is back with the new bed. */
  const back = async (before: string) => {
    for (let i = 0; i < 40; i++) {
      await new Promise(r => window.setTimeout(r, 1500));
      try { const x = await api.get<Setup>("/api/bed-setup"); if (i > 1 || x.bed !== before) { setS(x); return x; } } catch { /* still starting */ }
    }
    return null;
  };
  const connect = async (anyway = false) => {
    if (!s) return;
    setBusy(true); setMsg({ ok: true, text: pick === "sim" ? "Switching…" : "Looking for the bed. This can take half a minute." });
    try {
      const r = await api.put<Saved>("/api/bed-setup", { bed: pick, key: key.trim(), url: url.trim(), left, right, anyway }, SLOW_MS);
      if (!r.saved_now) { setMsg({ ok: false, text: r.test.error ?? "The bed didn't answer.", anyway: true }); setBusy(false); return; }
      setKey("");
      if (!r.restarting) { setMsg({ ok: true, text: "Saved. Restart Ember & Tide once to use it." }); setBusy(false); return; }
      const sides = r.test.sides ?? [];
      setMsg({ ok: true, text: `${r.test.ok && pick !== "sim" ? `Found it${sides.length === 1 ? ` (one side: ${sides[0]})` : ""}. ` : ""}Ember & Tide is starting again with it…` });
      const x = await back(s.bed);
      if (x && pick !== "sim") setOpen(false);
      setMsg(x ? { ok: true, text: pick === "sim" ? "You're on the practice bed." : r.test.ok ? "Connected. Your people and rhythms stayed as they were."
        : "Saved. It connects by itself once the bed answers." }
        : { ok: false, text: "The server isn't back yet. Reload this page in a minute." });
    } catch (e) { setMsg({ ok: false, text: (e as Error).message }); }
    setBusy(false);
  };

  const said = <div aria-live="polite">{msg && <p style={{ fontSize: 13.5, margin: 0, color: msg.ok ? "var(--text)" : "var(--bad)" }}>{msg.text}</p>}</div>;
  const now = sys.driver === "sim" ? "Practice bed (simulator)" : BEDS.find(b => b.id === sys.driver)?.name ?? sys.name;
  return (
    <div className="box bed-connection" id="bed" style={{ scrollMarginTop: 76 }}><span className="k">Bed connection</span>
      <div className="row"><strong style={{ fontSize: 17 }}>{now}</strong>
        <span className="dot" aria-hidden="true" style={{ background: sys.online ? "var(--good)" : "var(--warn)" }} /></div>
      <span className="mute" style={{ fontSize: 13 }}>{s?.problem ?? (sys.driver === "sim" ? "Nothing here moves a real bed yet." : sys.online ? "Connected." : s?.why ?? "Not connected right now.")}</span>
      {failed && <div className="row"><span className="mute" role="alert">Couldn't load the bed's settings.</span><button className="btn" onClick={() => void load()}>Try again</button></div>}
      {s?.from === "server" && <p className="mute" style={{ fontSize: 13, margin: 0 }}>The bed is set in the server's own settings (<code>ET_BED</code>). To choose it here instead, remove that line there and restart the server.</p>}
      {s && s.from !== "server" && (open ? <form className="bedform" onSubmit={e => { e.preventDefault(); if (ready && !busy) void connect(); }}>
        <label className="field"><span>Which bed do you have?</span>
          <select value={pick} disabled={busy} onChange={e => choose(e.target.value)}>
            {BEDS.map(b => <option key={b.id} value={b.id}>{b.name}{b.id === s.bed ? " (in use)" : ""}</option>)}</select></label>
        <p style={{ fontSize: 13.5, margin: 0 }}>{chosen.what}</p>
        {usesKey && <label className="field"><span>{pick === "sleepme" ? "Token" : "Key"}</span>
          <input type="password" autoComplete="off" spellCheck={false} value={key} disabled={busy} placeholder={keyKept ? "Saved. Paste a new one to change it" : "Paste it here"} onChange={e => setKey(e.target.value)} /></label>}
        {usesUrl && <label className="field"><span>{pick === "free-sleep" ? "The Pod's address" : "The broker's address"}</span>
          <input inputMode="url" autoComplete="off" spellCheck={false} value={url} disabled={busy} placeholder={pick === "free-sleep" ? "http://192.168.1.60:3000" : "mqtt://mosquitto:1884"} onChange={e => setUrl(e.target.value)} /></label>}
        {pick === "ha-climate" && (s.ha_connected ? (["left", "right"] as const).map(z => <label className="field" key={z}><span>{z === "left" ? "Left side" : "Right side"}</span>
          <select value={z === "left" ? left : right} disabled={busy || stats === null} onChange={e => (z === "left" ? setLeft : setRight)(e.target.value)}>
            <option value="">{stats === null ? "Loading…" : stats.length ? "None" : "No thermostats found"}</option>
            {(stats ?? []).map(t => <option key={t.entity_id} value={t.entity_id}>{t.name}</option>)}</select></label>)
          : <div className="row"><span className="mute">Connect Home Assistant first, then come back here.</span><NavLink className="btn" to="/studio/integrations">Connect Home Assistant</NavLink></div>)}
        {chosen.note && <p className="faint" style={{ fontSize: 12.5, margin: 0 }}>{chosen.note}</p>}
        {said}
        <div className="row" style={{ justifyContent: "flex-end", gap: 10, border: 0 }}>
          {msg?.anyway && <button type="button" className="btn" disabled={busy} onClick={() => void connect(true)}>Save it anyway</button>}
          <button className="btn pri" disabled={busy || !ready || (pick === "sim" && s.bed === "sim")}>{busy ? "Connecting…" : pick === "sim" ? "Use the practice bed" : "Connect"}</button>
        </div>
      </form> : <>{said}<div className="row" style={{ justifyContent: "flex-end", border: 0 }}><button className="btn" onClick={() => { setMsg(null); setOpen(true); }}>Change bed…</button></div></>)}
    </div>
  );
}
