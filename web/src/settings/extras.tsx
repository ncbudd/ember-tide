import { useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { api, isApp, useVisibleInterval } from "../api";
import { useAuth } from "../auth";
import { useApp } from "../ctx";
import { agoText } from "../format";
import { compactPref, type CompactPref, setCompactPref } from "../keyboard";
import { appUpdateInfo, appUpdateInstall, type AppUpdateInfo, type PhoneSource } from "../native";
import type { PersonSettings, PersonView, PhonesInfo, ReportedPhone, UpdateInfo } from "../types";
import { BRANDS, type WearableStatus, wearableSummary } from "../wearables";

/** Pieces of the Settings page that are only on one kind of device: the Android app, or Studio. */

const PHONE_LABEL: Record<PhoneSource, string> = {
  location: "home or away", wifi: "home Wi-Fi", calendar: "calendar times", alarm: "next alarm", charging: "charging and bedtime mode",
  watch: "watch connected", dial: "bedside dial nearby", watch_hr: "watch heart rate at night", steps: "steps",
};

/** This phone only: the compact keyboard layout (Minimal Phone 2 and other phones with a hardware keyboard). */
export function KeyboardLayout() {
  const [v, setV] = useState<CompactPref>(compactPref);
  const pick = (x: CompactPref) => { setV(x); setCompactPref(x); };
  return (
    <div className="item" style={{ display: "grid", gap: 8 }}>
      <span>Keyboard layout<br /><span className="mute" style={{ fontSize: 12 }}>For phones with a keyboard: everything on one screen, with key hints instead of tabs. Press ? to see the keys. This phone only.</span></span>
      <div className="seg">{(["auto", "on", "off"] as const).map(x => <button key={x} aria-pressed={v === x} onClick={() => pick(x)}>{x === "auto" ? "Automatic" : x === "on" ? "On" : "Off"}</button>)}</div>
    </div>
  );
}

/** Android app only: installed version and in-app update from GitHub releases. */
export function AppVersion() {
  const [appInfo, setAppInfo] = useState<AppUpdateInfo | null>(null);
  const [update, setUpdate] = useState<UpdateInfo | null>(null);
  const [busy, setBusy] = useState(false);
  const [pct, setPct] = useState<number | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [checking, setChecking] = useState(false);

  useEffect(() => {
    if (!isApp()) return;
    void appUpdateInfo().then(setAppInfo);
    api.get<UpdateInfo>("/api/update?fresh=1").then(setUpdate).catch(() => {});   // fresh: the newest release, not the last scheduled check
  }, []);

  if (!appInfo) return null;
  const artifact = update?.android?.[appInfo.flavor];
  const newer = !!(update?.latest && update.version_code != null && update.version_code > appInfo.versionCode && artifact);
  const upToDate = !!(update?.version_code != null && update.version_code <= appInfo.versionCode);

  // the server checks GitHub every few hours (and when this screen opens); this asks it to look now (at most once a minute)
  const checkNow = async () => {
    if (checking) return;
    setChecking(true);
    setErr(null);
    try {
      setUpdate(await api.post<UpdateInfo>("/api/update/check"));
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setChecking(false);
    }
  };

  const install = async () => {
    if (!artifact || busy) return;
    setBusy(true);
    setPct(0);
    setErr(null);
    try {
      // ask again right before downloading, so a release that came out since the screen opened is the one installed
      // (one update straight to the newest, never a stop at the one before)
      const fresh = await api.get<UpdateInfo>("/api/update?fresh=1").catch(() => update);
      if (fresh) setUpdate(fresh);
      const target = fresh?.android?.[appInfo.flavor] ?? artifact;
      if (fresh?.version_code != null && fresh.version_code <= appInfo.versionCode) return;   // nothing newer after all
      await appUpdateInstall(target, p => setPct(p));
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setBusy(false);
      setPct(null);
    }
  };

  return (
    <div className="card list">
      <div className="row">
        <span>App version<br /><span className="mute" style={{ fontSize: 12 }}>{appInfo.versionName}</span></span>
        {newer ? (
          <button type="button" className="btn pri" disabled={busy} onClick={install}>
            {busy ? `Downloading… ${pct ?? 0}%` : `Update to ${update!.latest}`}
          </button>
        ) : (
          <span style={{ textAlign: "right" }}>
            {upToDate && <span className="mute" style={{ fontSize: 13, display: "block" }}>Up to date</span>}
            <button type="button" className="link" disabled={checking} onClick={checkNow}>{checking ? "Checking…" : "Check now"}</button>
          </span>
        )}
      </div>
      {err && <p className="err" role="status" style={{ paddingBottom: 4 }}>{err}</p>}
    </div>
  );
}

/** What this person's phone and watch send. Read-only: those switches live in the phone app. */
export function PhoneShares({ p, s }: { p: PersonView; s: PersonSettings }) {
  const { snap, me: viewer, say } = useApp();
  const auth = useAuth();
  const isMine = auth.state.enabled ? auth.me?.person === p.id : viewer?.id === p.id;
  const [phone, setPhone] = useState<{ device?: string | null; sharing?: string[]; seen?: number | null } | null>(null);
  const [phonesInfo, setPhonesInfo] = useState<PhonesInfo | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [watch, setWatch] = useState<{ seen: number | null; wanted: boolean } | null>(null);
  const [wearables, setWearables] = useState<WearableStatus[] | null>(null);
  const loadRef = useRef<() => void>(() => {});
  useEffect(() => {
    let live = true;
    if (!isMine) setPhonesInfo(null);
    const f = () => {
      api.get<typeof phone>(`/api/people/${p.id}/phone-context`).then(r => live && setPhone(r ?? {})).catch(() => live && setPhone({}));
      api.get<{ seen: number | null; wanted: boolean }>(`/api/people/${p.id}/watch-hr`).then(r => live && setWatch(r)).catch(() => live && setWatch(null));
      api.get<WearableStatus[]>(`/api/people/${p.id}/wearables`).then(r => live && setWearables(r ?? [])).catch(() => live && setWearables([]));
      if (isMine) api.get<PhonesInfo>(`/api/people/${p.id}/phones`).then(r => live && setPhonesInfo(r)).catch(() => live && setPhonesInfo(null));
    };
    loadRef.current = f;
    f();
    return () => { live = false; };
  }, [p.id, isMine]);
  useVisibleInterval(() => loadRef.current(), 30_000, [p.id, isMine]);
  const now = snap?.now ?? Date.now() / 1000;
  const sharing = (phone?.sharing ?? []).filter(x => x !== "watch_hr");
  const hrOn = (phone?.sharing ?? []).includes("watch_hr");
  const brand = BRANDS.find(b => b.id === s.wearable)?.name;
  const setPriority = async (id: string | null) => {
    setBusy(id ?? "all");
    try {
      await api.put(`/api/people/${p.id}/phone-priority`, { id });
      loadRef.current();
    } catch (e) {
      say((e as Error).message || "Couldn't save that.");
    } finally {
      setBusy(null);
    }
  };
  const signOutPhone = async (ph: ReportedPhone) => {
    setBusy(`out:${ph.id}`);
    try {
      await api.del(`/api/auth/me/sessions/${ph.id}`);
      loadRef.current();
    } catch (e) {
      say((e as Error).message || "Couldn't sign that phone out.");
    } finally {
      setBusy(null);
    }
  };
  const multiPhones = phonesInfo && phonesInfo.phones.length >= 2 ? phonesInfo : null;
  return (
    <>
      <div className="card list">
        {multiPhones ? (
          <>
            <div className="row">
              <span>Phones<br /><span className="mute" style={{ fontSize: 12 }}>{multiPhones.phones.length} phones are sending for you</span></span>
              {multiPhones.priority && <button type="button" className="pill" disabled={busy !== null} onClick={() => void setPriority(null)}>Listen to all</button>}
            </div>
            {multiPhones.phones.map(ph => {
              const isThis = ph.id === multiPhones.this;
              return (
                <div className="row" key={ph.id} style={{ flexWrap: "wrap", gap: 8 }}>
                  <span>
                    {ph.device || "Phone"}
                    {ph.priority && <span className="phone-prio">Priority</span>}
                    <br />
                    <span className="mute" style={{ fontSize: 12 }}>
                      {isThis ? "this phone · " : ""}last seen {agoText(Math.max(0, now - ph.seen))}
                    </span>
                  </span>
                  <span className="pills">
                    {!ph.priority && <button type="button" className="pill" disabled={busy !== null} onClick={() => void setPriority(ph.id)}>Use this one</button>}
                    {!isThis && !ph.id.startsWith("dev:") && <button type="button" className="pill" disabled={busy !== null} onClick={() => void signOutPhone(ph)}>Sign out</button>}
                  </span>
                </div>
              );
            })}
          </>
        ) : (
          <div className="row"><span>Phone</span><span className="mute" style={{ textAlign: "right" }}>{!phone ? "Checking…" : phone.seen ? `${phone.device || "Phone"} · last seen ${agoText(Math.max(0, now - phone.seen))}` : "Hasn't reported yet"}</span></div>
        )}
        <div className="row"><span>Shares</span><span className="mute" style={{ textAlign: "right" }}>{sharing.length ? sharing.map(x => (PHONE_LABEL as Record<string, string>)[x] ?? x).join(", ") : "nothing"}</span></div>
        <div className="row"><span>Watch heart rate at night</span><span className="mute" style={{ textAlign: "right" }}>{!hrOn ? "Off" : watch?.seen ? `On · last batch ${agoText(Math.max(0, now - watch.seen))}` : "On · nothing yet"}</span></div>
        <div className="row"><span>Watch or ring</span><span className="mute" style={{ textAlign: "right" }}>{wearables === null ? (brand ?? "Checking…") : wearableSummary(wearables, s.wearable, snap?.tz, now)}</span></div>
      </div>
      <span className="faint" style={{ fontSize: 12.5 }}>Change these in the phone app: Settings → From this phone, and Watch or ring. Devices that report through Home Assistant are in <Link to="/studio/devices">Devices</Link>.</span>
    </>
  );
}
