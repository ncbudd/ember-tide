import { registerPlugin } from "@capacitor/core";
import { App as CapApp } from "@capacitor/app";
import { handleBack } from "./components/back";
import { api, appServer, appToken, isApp, serverIdNow } from "./api";
import type { Snapshot, UpdateArtifact } from "./types";
import { autoEnablePush, notePushChoice, pushTurnedOff } from "./pushChoice";
import { dueToWrite, fillWrite, type WriteStatus } from "./healthWrite";

interface EmberNative {
  configure(o: { server: string; token: string; person: string; serverId?: string }): Promise<void>;
  signOut(): Promise<void>;
  showFlash(o: { kind: string; end: number; name: string; now?: number; extend?: number }): Promise<void>;
  clearFlash(): Promise<void>;
  refreshWidgets(): Promise<void>;
  requestNotifications(): Promise<{ granted: boolean }>;
  setBars(o: { color: string; light: boolean }): Promise<void>;
  share(o: { title: string; text: string }): Promise<void>;
}

const Native = registerPlugin<EmberNative>("EmberNative");

/** Hardware keyboard + launcher actions (Minimal Phone 2), from MainActivity. Older app builds reject. */
export const nativeKeyboard = () => (Native as unknown as { keyboard(): Promise<{ hardware: boolean }> }).keyboard();
export const nativeTakeAction = () => (Native as unknown as { takeAction(): Promise<{ action: string | null }> }).takeAction();
/** The page a tapped notification wants opened (once). Older app builds reject. */
export const nativeTakeLink = () => (Native as unknown as { takeLink(): Promise<{ link: string | null }> }).takeLink();
let lastFlashEnd = -1;
let lastWidget = 0;
let configuredFor = "";
/** Sent on `window` once the Android app has been told who it works for now (after sign-in, and after a change of person or server). */
export const NATIVE_CONFIGURED = "et-native-configured";

/** Hand the tile, widget and flash notification what they need (only inside the Android app). */
export async function nativeSignedIn(person: string | null) {
  if (!isApp() || !person) return;
  const key = `${appServer()}|${person}|${appToken().slice(0, 8)}`;
  if (key === configuredFor) return;
  configuredFor = key;
  const server = appServer(), token = appToken();
  try {
    // with the server's own id: what the phone keeps for this person on this server survives a change of address
    await Native.configure({ server, token, person, serverId: await serverIdNow() });
    // what the phone keeps per person (its Health Connect choices and list) is this person's from here on: a page
    // that asked it earlier asks again
    window.dispatchEvent(new Event(NATIVE_CONFIGURED));
    void healthAutoSync();
    void (async () => {
      try {
        const st = await Push.sync();          // set up earlier: make sure the server has this phone for this account
        // never set up here and not turned off here by hand (that choice stays): ask the server
        if (autoEnablePush(st, true, pushTurnedOff())) {
          const mine = await api.get<{ fcm: boolean }>("/api/notify/me/push");
          if (autoEnablePush(st, mine.fcm, pushTurnedOff())) await Push.enable({ method: "fcm" });   // Google push ready on both ends: just turn it on
        }
      } catch { /* no push on this server or build */ }
    })();
  } catch { /* running in a browser build of the app shell */ }
  askNotificationsOnce();
}

let asking = false;
/** Ask for notification permission once per install, whichever app (full or Simple) the person lands in. Waits until
 *  the screen is showing (a request made while the app is still starting can be dropped), and only counts as asked
 *  once Android has actually answered. */
function askNotificationsOnce() {
  if (!isApp() || asking) return;
  try { if (localStorage.getItem("et-asked-notify")) return; } catch { return; }
  asking = true;
  const go = () => {
    if (document.visibilityState !== "visible") { document.addEventListener("visibilitychange", go, { once: true }); return; }
    // the first-time welcome is on screen: it asks at its last step instead
    if ((window as unknown as { __etWelcome?: boolean }).__etWelcome) { asking = false; return; }
    Native.requestNotifications()
      .then(() => { try { localStorage.setItem("et-asked-notify", "1"); } catch { /* private mode */ } })
      .catch(() => { /* not answered: try again next time */ })
      .finally(() => { asking = false; });
  };
  window.setTimeout(go, 1200);
}

export async function nativeSignedOut() {
  if (!isApp()) return;
  configuredFor = "";
  try { await Native.signOut(); } catch { /* ignore */ }
}

/** Keep the ongoing flash notification and the widget in step with the live state. */
export function nativeSnapshot(snap: Snapshot, person: string | null) {
  if (!isApp() || !person) return;
  const me = snap.people.find(p => p.id === person);
  if (!me) return;
  const f = me.night.flash;
  const end = f && snap.now < f.end ? f.end : 0;
  if (end !== lastFlashEnd) {
    lastFlashEnd = end;
    (end ? Native.showFlash({ kind: f!.kind, end: Math.round(end * 1000), name: me.name, now: Math.round(snap.now * 1000), extend: me.settings[f!.kind === "hot" ? "hot_flash" : "cold_flash"]?.extend_min }) : Native.clearFlash()).catch(() => {});
  }
  if (Date.now() - lastWidget > 60_000) { lastWidget = Date.now(); Native.refreshWidgets().catch(() => {}); }
}

let lastBars = "";
let barsArgs: { color: string; light: boolean } | null = null;
if (typeof window !== "undefined") {
  // Android can repaint the bars its own way after rotating, folding or coming back to the app: put ours back
  const again = () => { if (!barsArgs || !isApp()) return; lastBars = ""; window.setTimeout(() => barsArgs && nativeBars(barsArgs.color, barsArgs.light), 250); };
  window.addEventListener("orientationchange", again);
  window.addEventListener("et-fold", again);
  document.addEventListener("visibilitychange", () => { if (document.visibilityState === "visible") again(); });
  let rt = 0;
  window.addEventListener("resize", () => { window.clearTimeout(rt); rt = window.setTimeout(again, 400); });
}
/** System bars follow the screen: cream with dark icons in light mode, the page colour with light icons otherwise. */
export function nativeBars(color: string, light: boolean) {
  barsArgs = { color, light };
  (window as unknown as { EtSolo?: { bars(c: string, l: boolean): void } }).EtSolo?.bars(color, light);     // the app without a server
  if (!isApp()) return;
  const key = color + light;
  if (key === lastBars) return;
  lastBars = key;
  Native.setBars({ color, light }).catch(() => {});
}

/* ---------- Health Connect (Android app only) ---------- */
export interface HealthReport {
  ts: number; from: number; read: Record<string, number>; stored: Record<string, number>;
  warnings: string[]; notes: string[]; nights_rechecked: number;
  // newer app versions: what was already on the server, copies skipped, and what was read per kind and app
  query_from?: number; already?: Record<string, number>; copies_skipped?: number;
  detail?: { kind: string; from: string; records: number; samples: number; first?: number; last?: number }[];
}
export interface HealthStatus {
  sdk: "available" | "update" | "unavailable"; last: number; report?: HealthReport;
  connected?: boolean; granted: string[]; missing: string[]; skin_supported?: boolean; background?: boolean;
  types: string[];             // kinds of data the person chose to share
  available: string[];         // kinds this phone's Health Connect offers
  allowed: string[];           // kinds Health Connect has given permission for
  needs_permission: string[];  // chosen but not yet allowed
}
interface EmberHealth {
  status(): Promise<HealthStatus>;
  connect(): Promise<HealthStatus>;
  sync(o: { full: boolean }): Promise<HealthReport>;
  setTypes(o: { types: string[] }): Promise<HealthStatus>;
  openSettings(): Promise<void>;
  disconnect(o?: { remove?: boolean }): Promise<HealthStatus & { write?: WriteStatus }>;
  // writing the person's nights into Health Connect (HealthWriter.kt); app builds from before it reject these
  writeStatus(): Promise<WriteStatus>;
  setWrites(o: { choices: Record<string, string> }): Promise<WriteStatus>;
  writeNow(o: { full: boolean }): Promise<WriteStatus>;
  removeWritten(): Promise<WriteStatus>;
  // "runEnded": a read-and-write run is over, whoever started it (app builds from before it never send it)
  addListener(eventName: "runEnded", cb: () => void): Promise<{ remove: () => Promise<void> }>;
}
const Health = registerPlugin<EmberHealth>("EmberHealth");
const fill = (s: HealthStatus): HealthStatus => ({
  ...s, granted: s.granted ?? [], missing: s.missing ?? [], types: s.types ?? [], available: s.available ?? [],
  allowed: s.allowed ?? [], needs_permission: s.needs_permission ?? [],
});
export const healthStatus = async () => { if (!isApp()) throw new Error("app only"); return fill(await Health.status()); };
export const healthConnect = async () => fill(await Health.connect());
export const healthSync = (full = false) => Health.sync({ full });
export const healthOpen = () => Health.openSettings();
/** Give every Health Connect permission back. `remove`: first delete what the app wrote there (it can't afterwards);
 *  `write` then says how that went (`not_removed`). */
export const healthDisconnect = async (remove = false): Promise<{ status: HealthStatus; write: WriteStatus | null }> => {
  const r = await Health.disconnect({ remove });
  return { status: fill(r), write: r.write ? fillWrite(r.write) : null };
};
export const healthSetTypes = async (types: string[]) => fill(await Health.setTypes({ types }));
/** Writing nights into Health Connect. `healthWriteStatus` rejects in an app build from before it could. */
export const healthWriteStatus = async () => { if (!isApp()) throw new Error("app only"); return fillWrite(await Health.writeStatus()); };
/** What to write, kind → source (a kind left out is off). Asks Health Connect for a permission that is still missing. */
export const healthSetWrites = async (choices: Record<string, string>) => fillWrite(await Health.setWrites({ choices }));
/** Write now; `full`: the last 30 nights again, whatever was written before. */
export const healthWriteNow = async (full = false) => fillWrite(await Health.writeNow({ full }));
/** Turn writing off and delete everything the app wrote into Health Connect. */
export const healthRemoveWritten = async () => fillWrite(await Health.removeWritten());

/** Call `cb` whenever a Health Connect run ends (Sync now, the app-open sync, the 6-hour job). Returns how to stop. */
export function onHealthRunEnded(cb: () => void): () => void {
  if (!isApp()) return () => {};
  let off = false;
  let handle: { remove: () => Promise<void> } | null = null;
  Health.addListener("runEnded", () => { if (!off) cb(); })
    .then(h => { if (off) void h.remove(); else handle = h; })
    .catch(() => { /* an app build from before it could */ });
  return () => { off = true; void handle?.remove(); };
}

/**
 * When the app opens: if Health Connect is connected and the last sync is over 2 hours old, sync quietly (the app
 * writes the chosen nights after it has read). Otherwise, when nights are chosen to be written and that was last done
 * over 2 hours ago, write quietly.
 */
async function healthAutoSync() {
  if (!isApp()) return;
  try {
    const s = await Health.status();
    if (s.sdk !== "available") return;
    if (s.connected && Date.now() - (s.last || 0) > 2 * 3600_000) { await Health.sync({ full: false }); return; }
    const w = await Health.writeStatus();
    if (dueToWrite(w, Date.now())) await Health.writeNow({ full: false });
  } catch { /* not connected, offline, no permission yet, or an app build from before it could write */ }
}

if (isApp()) {
  CapApp.addListener("resume", () => { void healthAutoSync(); }).catch(() => {});
  CapApp.addListener("backButton", () => { if (!handleBack()) void CapApp.minimizeApp(); }).catch(() => {});
}

/** Links people open elsewhere (invites, reset links) must point at the server, not the app's own internal address. */
export const publicOrigin = (): string => (isApp() ? appServer() : location.origin);

/** The phone's share sheet: native inside the app (the WebView has no Web Share), the browser's elsewhere. */
export const canShare = (): boolean => isApp() || "share" in navigator;
export async function shareText(title: string, text: string): Promise<void> {
  if (isApp()) { await Native.share({ title, text }); return; }
  if ("share" in navigator) { try { await navigator.share({ title, text }); } catch { /* cancelled */ } }
}

/* ---------- app notifications (UnifiedPush through ntfy) ---------- */
export interface PushStatus {
  fcm_available: boolean; google_push?: boolean; allowed: boolean; method: "fcm" | "up" | null;
  distributors: string[]; distributor: string | null; endpoint: boolean; registered: boolean; error: string | null;
}
interface EmberPushApi {
  status(): Promise<PushStatus>; enable(o?: { method: "auto" | "fcm" | "up" }): Promise<PushStatus>; sync(): Promise<PushStatus>; disable(): Promise<PushStatus>; test(): Promise<PushStatus>;
  clear(o: { kind: string }): Promise<void>;
}
const Push = registerPlugin<EmberPushApi>("EmberPush");
export const pushStatus = () => Push.status();
export const pushEnable = (method: "auto" | "fcm" | "up" = "auto") => { notePushChoice(true); return Push.enable({ method }); };
export const askNotifications = () => Native.requestNotifications();
/** "Turn off on this phone": remembered, so starting the app or signing in again doesn't turn them back on. */
export const pushDisable = () => { notePushChoice(false); return Push.disable(); };
export const pushTest = () => Push.test();
/** Take one kind of notification (e.g. "pet_question") off this phone: it was answered here or elsewhere. */
export async function pushClear(kind: string) { if (isApp()) { try { await Push.clear({ kind }); } catch { /* older app */ } } }
/** Before signing out: take this phone off the server while the session still works. Not the person's choice about
 *  notifications: whatever they chose on this phone still holds when they sign in again. */
export async function pushBeforeSignOut() { if (isApp()) { try { await Push.disable(); } catch { /* ignore */ } } }

/* ---------- From this phone (Android app only) ---------- */
export type PhoneSource = "location" | "wifi" | "calendar" | "alarm" | "charging" | "watch" | "dial" | "watch_hr" | "steps";
export interface PhoneStatus {
  sources: Record<PhoneSource, { on: boolean; state: "ok" | "needs_permission" | "needs_background" | "unavailable" | "needs_watch_permission" }>;
  device: string; home_set: boolean; radius_m: number; home_ssid: string | null;
  last_sent: number; last_error: string | null; signed_in: boolean;
  /** live watch heart rate: the watch's permission ("granted" / "needed" / "needs_background" / "unknown"), last relay */
  watch_hr?: { perm: string; last_sent: number; last_count: number; wanted: boolean };
  last: { home?: boolean; distance_km?: number; heading_home?: boolean; eta_min?: number; wifi_home?: boolean; charging?: boolean;
          bedtime_mode?: boolean; next_alarm?: number; watch_connected?: boolean; dials?: { minor: number; rssi: number }[];
          steps_total?: number; steps_at?: number };
  denied?: string; saved?: boolean;
}
interface EmberPhone {
  status(): Promise<PhoneStatus>;
  setEnabled(o: { source: PhoneSource; on: boolean }): Promise<PhoneStatus>;
  setHomeHere(): Promise<PhoneStatus>;
  setRadius(o: { meters: number }): Promise<PhoneStatus>;
  setHomeWifi(): Promise<PhoneStatus>;
  sendNow(): Promise<PhoneStatus>;
  openSettings(): Promise<void>;
}
const Phone = registerPlugin<EmberPhone>("EmberPhone");
/** Older app builds don't have the plugin: they reject, and the section stays hidden. */
export const phoneStatus = () => { if (!isApp()) return Promise.reject(new Error("app only")); return Phone.status(); };
export const phoneSetEnabled = (source: PhoneSource, on: boolean) => Phone.setEnabled({ source, on });
export const phoneSetHomeHere = () => Phone.setHomeHere();
export const phoneSetRadius = (meters: number) => Phone.setRadius({ meters });
export const phoneSetHomeWifi = () => Phone.setHomeWifi();
export const phoneSendNow = () => Phone.sendNow();
export const phoneOpenSettings = () => Phone.openSettings();

/* ---------- App update (Android app only) ---------- */
export interface AppUpdateInfo {
  versionCode: number;
  versionName: string;
  flavor: "full" | "minimal";
}
interface EmberUpdate {
  info(): Promise<AppUpdateInfo>;
  install(o: UpdateArtifact): Promise<{ started: boolean }>;
  addListener(eventName: "progress", cb: (ev: { percent: number }) => void): Promise<{ remove: () => Promise<void> }>;
}
const Update = registerPlugin<EmberUpdate>("EmberUpdate");
export const appUpdateInfo = (): Promise<AppUpdateInfo | null> =>
  isApp() ? Update.info().catch(() => null) : Promise.resolve(null);
export async function appUpdateInstall(
  a: UpdateArtifact,
  onProgress?: (percent: number) => void,
): Promise<{ started: boolean }> {
  if (!isApp()) return { started: false };
  const handle = onProgress
    ? await Update.addListener("progress", ev => onProgress(ev.percent)).catch(() => null)
    : null;
  try {
    return await Update.install(a);
  } finally {
    void handle?.remove();
  }
}
