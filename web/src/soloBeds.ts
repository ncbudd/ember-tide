/** The beds the app without a server works with. In a file of its own, without imports: used while other files are still loading. */
export type Kind = "orion" | "sleepme" | "free-sleep" | "ha-climate" | "bedjet" | "ooler";
export const BED_NAMES: Record<Kind, string> = { orion: "Orion", sleepme: "Dock Pro", "free-sleep": "Pod", "ha-climate": "bed", bedjet: "BedJet", ooler: "OOLER" };
