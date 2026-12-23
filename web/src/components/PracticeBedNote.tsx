import { useState } from "react";
import { NavLink } from "react-router-dom";
import { useAuth } from "../auth";
import type { Snapshot } from "../types";
import { MoveInSheet } from "./MoveIn";

/** Tonight and Studio's overview, for the owner: this is still the practice bed (or the saved one can't be used). */
export function PracticeBedNote({ snap }: { snap: Snapshot }) {
  const auth = useAuth();
  const [moveIn, setMoveIn] = useState(false);
  const sim = snap.system.driver === "sim";
  if (auth.state.demo || !(auth.isOwner || !auth.state.enabled) || !(sim || snap.system.driver === "none")) return null;
  return (
    <div className="box" role="status" style={{ padding: "10px 16px" }}>
      <div className="row" style={{ flexWrap: "wrap", gap: 10, border: 0 }}>
        <span>{sim ? <><b style={{ fontWeight: 500 }}>This is a practice bed.</b> Nothing here moves your real one yet.</> : <b style={{ fontWeight: 500 }}>Your bed needs connecting again.</b>}</span>
        <span style={{ display: "flex", flexWrap: "wrap", gap: 10 }}>
          {sim && <button type="button" className="btn" onClick={() => setMoveIn(true)}>I'm moving from my phone</button>}
          <NavLink to="/studio/hub#bed" className="btn pri">Connect your bed</NavLink>
        </span>
      </div>
      {moveIn && <MoveInSheet onClose={() => setMoveIn(false)} />}
    </div>
  );
}
