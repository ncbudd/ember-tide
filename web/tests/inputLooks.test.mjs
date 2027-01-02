// A box to type in that theme.css does not name keeps the browser's own grey look (the server address in the phone app did).
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";

const src = new URL("../src/", import.meta.url);
const typed = ["text", "password", "search", "number", "time", "date", "datetime-local", "url", "email", "tel", "month", "week"];

test("every kind of box to type in has the app's own look", () => {
  const code = readdirSync(src, { recursive: true }).filter(f => f.endsWith(".tsx")).map(f => readFileSync(new URL(f.replaceAll("\\", "/"), src), "utf8")).join("\n");
  const rule = readFileSync(new URL("theme.css", src), "utf8").split("\n").find(l => l.startsWith("select,input[type=text]"));
  const used = typed.filter(t => code.includes(`type="${t}"`));
  assert.ok(used.includes("url") && used.includes("password"), "it found the boxes");
  assert.deepEqual(used.filter(t => !rule.includes(`input[type=${t}]`)), []);
});
