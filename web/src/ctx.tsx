import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { api, ApiError, appToken, useLive } from "./api";
import { useAuth } from "./auth";
import { useSolo } from "./solo";
import { nativeSignedIn, nativeSnapshot } from "./native";
import { setClockPref } from "./format";
import { createRhythmEdits, type RhythmEdits } from "./rhythmEdits";
import type { PersonView, Rhythm, Snapshot } from "./types";

interface Ctx {
  snap: Snapshot | null;
  connected: boolean;
  meId: string | null;
  setMe: (id: string) => void;
  me: PersonView | undefined;
  partner: PersonView | undefined;
  /** A tap that changes something. Answers with the new snapshot, or null when it failed (and said so). */
  act: (path: string, body?: unknown) => Promise<Snapshot | null>;
  put: (path: string, body: unknown) => Promise<void>;
  toast: string | null;
  say: (msg: string) => void;
  rhythmEdits: RhythmEdits;
}
const C = createContext<Ctx | null>(null);

/** One always-present polite live region, so a screen reader announces each message that is written into it. */
export function Toast() {
  const { toast } = useApp();
  return <div className="toast" role="status" aria-live="polite" aria-atomic="true">{toast}</div>;
}

export function Provider({ children }: { children: ReactNode }) {
  const { snap, connected, apply } = useLive();
  const auth = useAuth();
  const solo = !!useSolo();                                  // one phone, one person: never asked who it is
  // Signed in as someone with a side: that's "me". The owner (or an open install) can still pick, e.g. ?me=p2 to try the partner's view.
  const locked = auth.state.enabled && auth.me?.role !== "owner" && !!auth.me?.person;
  const [meId, setMeId] = useState<string | null>(() => {
    if (solo) return "p1";
    if (locked) return auth.me!.person;
    const q = new URLSearchParams(location.search).get("me");
    try { if (q) localStorage.setItem("et-me", q); return q ?? (auth.state.enabled ? auth.me?.person ?? null : null) ?? localStorage.getItem("et-me"); } catch { return q ?? auth.me?.person ?? null; }
  });
  const [toast, setToast] = useState<string | null>(null);
  const toastTimer = useRef<number | undefined>(undefined);
  useEffect(() => () => window.clearTimeout(toastTimer.current), []);
  const say = (m: string) => { setToast(m); window.clearTimeout(toastTimer.current); toastTimer.current = window.setTimeout(() => setToast(null), 2600); };
  // kept here and not in the Rhythm tab: they outlive the tab, and end with the sign-in
  const [rhythmEdits] = useState(() => createRhythmEdits({
    read: pid => api.get<Rhythm[]>(`/api/people/${pid}/rhythms`),
    save: (pid, r) => api.put(`/api/people/${pid}/rhythms/${r.id}`, r, undefined, document.visibilityState === "hidden"),
    refused: e => e instanceof ApiError && [400, 403, 404, 422].includes(e.status),
    saved: () => say("Saved"),
    failed: e => say(`Couldn't save: ${e.message}`),
    later: (fn, ms) => { const t = window.setTimeout(fn, ms); return () => window.clearTimeout(t); },
  }));
  useEffect(() => {
    const failed = (e: Event) => say(`Couldn't do that: ${(e as CustomEvent<string>).detail}`);
    window.addEventListener("et-failed", failed);
    return () => window.removeEventListener("et-failed", failed);
  }, []);
  const setMe = (id: string) => { if (locked) return; setMeId(id); try { localStorage.setItem("et-me", id); } catch { /* private mode */ } };
  const me = snap?.people.find(p => p.id === meId);
  useEffect(() => {
    const tell = () => { if (appToken()) void nativeSignedIn(auth.me?.person ?? meId); };
    void nativeSignedIn(auth.me?.person ?? meId);
    // the widget, tile and watch keep their own copy of the address: moving to the https one has to reach them too
    window.addEventListener("et-app-session", tell);
    return () => window.removeEventListener("et-app-session", tell);
  }, [auth.me?.person, meId]);
  useEffect(() => { if (snap) nativeSnapshot(snap, auth.me?.person ?? meId); }, [snap, auth.me?.person, meId]);
  setClockPref(me?.settings);                       // times in the app follow this person's clock choice
  const partner = snap?.people.find(p => p.id !== meId);
  const act = async (path: string, body?: unknown) => {
    try { const s = await api.post<Snapshot>(path, body); apply(s); return s; } catch (e) { say(`Couldn't do that: ${(e as Error).message}`); return null; }
  };
  const put = async (path: string, body: unknown) => {
    try { apply(await api.put<Snapshot>(path, body)); say("Saved"); } catch (e) { say(`Couldn't save: ${(e as Error).message}`); }
  };
  return <C.Provider value={{ snap, connected, meId, setMe, me, partner, act, put, toast, say, rhythmEdits }}>{children}</C.Provider>;
}
export function useApp(): Ctx {
  const c = useContext(C);
  if (!c) throw new Error("no provider");
  return c;
}
