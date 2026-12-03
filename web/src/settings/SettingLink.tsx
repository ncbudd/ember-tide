import type { ReactNode } from "react";
import { Link, useLocation } from "react-router-dom";
import { settingHref } from "./registry";

/** Studio or the phone app, from where we are. */
export const useSurface = () => (useLocation().pathname.startsWith("/studio") ? "studio" : "phone") as "studio" | "phone";

/**
 * A link from any page to one setting (or a section) on the Settings page: it opens Settings, scrolls to the row and
 * lights it up. `id` is a registry id ("alarm", "notify", "autopilot"…).
 */
export default function SettingLink({ id, children, className, style }: { id: string; children?: ReactNode; className?: string; style?: React.CSSProperties }) {
  const surface = useSurface();
  return <Link to={settingHref(id, surface)} state={{ jump: Date.now() }} className={className} style={style}>{children ?? "Change in Settings"}</Link>;
}
