import { useEffect, useRef, useState } from "react";
import { api, useVisibleInterval } from "../api";
import { useAuth } from "../auth";
import { useApp } from "../ctx";
import { agoText } from "../format";
import type { PhonesInfo, ReportedPhone } from "../types";

/**
 * Tonight note shown when two or more phones have reported for the signed-in person in the last 24 h
 * and no priority phone has been picked yet. Lets them sign an old phone out or choose one to listen to.
 */
export default function TwoPhonesNote({ person }: { person: string }) {
  const { snap, say } = useApp();
  const auth = useAuth();
  const isMine = !auth.state.enabled || auth.me?.person === person;
  const [info, setInfo] = useState<PhonesInfo | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const loadRef = useRef<() => Promise<void>>(async () => {});

  useEffect(() => {
    if (!isMine) { setInfo(null); return; }
    let live = true;
    const f = async () => {
      try {
        const r = await api.get<PhonesInfo>(`/api/people/${person}/phones`);
        if (live) setInfo(r);
      } catch { /* offline: try again on the next tick */ }
    };
    loadRef.current = f;
    void f();
    return () => { live = false; };
  }, [person, isMine]);

  useVisibleInterval(() => { void loadRef.current(); }, isMine ? 60_000 : null, [person, isMine]);

  if (!isMine || !info || !info.multiple || info.priority !== null) return null;

  const now = snap?.now ?? Date.now() / 1000;
  const count = info.phones.length;
  const heading = count === 2 ? "Two phones are sending for you" : `${count} phones are sending for you`;

  const pickOne = async (ph: ReportedPhone) => {
    setBusy(`pri:${ph.id}`);
    try {
      await api.put(`/api/people/${person}/phone-priority`, { id: ph.id });
      say(`Listening to ${ph.device || "that phone"}.`);
      await loadRef.current();
    } catch (e) {
      say((e as Error).message || "That didn't work.");
    } finally {
      setBusy(null);
    }
  };

  const signOutPhone = async (ph: ReportedPhone) => {
    setBusy(`out:${ph.id}`);
    try {
      await api.del(`/api/auth/me/sessions/${ph.id}`);
      say(`Signed out ${ph.device || "that phone"}.`);
      await loadRef.current();
    } catch (e) {
      say((e as Error).message || "That didn't work.");
    } finally {
      setBusy(null);
    }
  };

  return (
    <div className="planrow note two-phones-note" role="note">
      <strong>{heading}</strong>
      <p className="mute tp-copy">They can disagree about whether you're home. Sign one out, or pick the one to listen to.</p>
      <div className="tp-list">
        {info.phones.map(ph => {
          const isThis = ph.id === info.this;
          return (
            <div className="tp-row" key={ph.id}>
              <span className="tp-dev">
                {ph.device || "Phone"}
                <small className="mute"> · {isThis ? "this phone · " : ""}last seen {agoText(Math.max(0, now - ph.seen))}</small>
              </span>
              <span className="chips">
                <button type="button" className="chip" disabled={busy !== null} onClick={() => void pickOne(ph)}>Use this one</button>
                {!isThis && !ph.id.startsWith("dev:") && (
                  <button type="button" className="chip" disabled={busy !== null} onClick={() => void signOutPhone(ph)}>Sign out</button>
                )}
              </span>
            </div>
          );
        })}
      </div>
    </div>
  );
}
