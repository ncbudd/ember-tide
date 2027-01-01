import { useEffect, useState, type FormEvent } from "react";
import { ApiError, SLOW_MS, api } from "../api";
import { useAuth } from "../auth";
import { SERVER_OLD, canErase, deleteWords, type DeleteInfo } from "../deleteAccount";

/** Settings → Account → Delete account: what it means, the choice about the nights, and the password. */
export default function DeleteAccount() {
  const auth = useAuth();
  const [info, setInfo] = useState<DeleteInfo | null>(null);
  const [erase, setErase] = useState(false);
  const [pw, setPw] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const load = () => {
    setErr(null);
    api.get<DeleteInfo>("/api/auth/me/delete").then(setInfo)
      .catch(e => setErr(e instanceof ApiError && e.status === 404 ? SERVER_OLD : (e as Error).message));
  };
  useEffect(load, []);
  const go = async (e: FormEvent) => {
    e.preventDefault();
    if (busy || !pw) return;
    setBusy(true); setErr(null);
    try {
      // (a sync that is storing something right now is waited for, so this may take longer than most things)
      await api.post("/api/auth/me/delete", { password: pw, erase: erase && !!info && canErase(info) }, SLOW_MS);
    } catch (x) {
      // 401: nobody is signed in any more, so the account went with an earlier try whose answer never arrived
      if (!(x instanceof ApiError && x.status === 401)) {
        setErr((x as Error).message);
        setBusy(false);
        return;
      }
    }
    await auth.accountGone();
  };
  if (!info) return <div className="delacc">{err
    ? <><p className="err" role="alert">{err}</p><button type="button" className="btn" onClick={load}>Try again</button></>
    : <p className="mute">One moment…</p>}</div>;
  if (info.blocked) return <div className="delacc"><p className="mute">{info.blocked}</p></div>;
  return <form className="authform delacc" onSubmit={go}>
    <div className="delacc-words" aria-live="polite">{deleteWords(info, erase).map(w => <p key={w}>{w}</p>)}</div>
    {canErase(info) && <label className="row"><span>Also delete my nights and what was learned about me</span>
      <input type="checkbox" className="toggle" checked={erase} disabled={busy} onChange={e => setErase(e.target.checked)} /></label>}
    <input type="text" autoComplete="username" value={auth.me?.name ?? ""} readOnly hidden />
    <label className="field"><span>Your password</span>
      <input type="password" autoComplete="current-password" value={pw} disabled={busy} onChange={e => setPw(e.target.value)} /></label>
    {err && <p className="err" role="alert">{err}</p>}
    <button className="btn big del" disabled={busy || !pw}>{busy ? "Deleting…" : "Delete my account"}</button>
  </form>;
}
