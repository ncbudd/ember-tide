// Does the built app start? Opens dist/ in a headless Chrome and looks for anything on the page. Neither the type check
// nor the build notices files that use each other before they are loaded: that shows only as an empty page.
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { extname, join, normalize, sep } from "node:path";
import { fileURLToPath } from "node:url";

const dist = fileURLToPath(new URL("../dist", import.meta.url));
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".json": "application/json", ".webmanifest": "application/manifest+json" };
const chrome = [process.env.CHROME_PATH, "/usr/bin/google-chrome", "/usr/bin/chromium", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "C:/Program Files/Google/Chrome/Application/chrome.exe"].find(p => p && existsSync(p));
if (!chrome) { console.error("No Chrome found: set CHROME_PATH."); process.exit(1); }

const server = createServer((q, r) => {
  const path = new URL(q.url, "http://x").pathname, file = normalize(join(dist, path === "/" ? "index.html" : path));
  if (!file.startsWith(dist + sep) || !existsSync(file)) { r.writeHead(503, { "content-type": "application/json" }).end("{}"); return; }      // no server behind it: the page says so
  r.writeHead(200, { "content-type": types[extname(file)] ?? "application/octet-stream" }).end(readFileSync(file));
}).listen(0, "127.0.0.1", () => {
  const profile = mkdtempSync(join(tmpdir(), "starts-"));
  const p = spawn(chrome, ["--headless=new", "--disable-gpu", "--no-first-run", `--user-data-dir=${profile}`, "--virtual-time-budget=8000", "--enable-logging=stderr", "--dump-dom", `http://127.0.0.1:${server.address().port}/`]);
  let html = "", log = "";
  p.stdout.on("data", d => html += d); p.stderr.on("data", d => log += d);
  const late = setTimeout(() => p.kill(), 60_000);
  p.on("close", () => {
    clearTimeout(late); server.close(); try { rmSync(profile, { recursive: true, force: true, maxRetries: 5 }); } catch { /* Chrome still holds a file */ }
    const words = (html.split('id="root"')[1] ?? "").replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>|<[^>]*>/g, " ").replace(/^[^>]*>/, "").replace(/\s+/g, " ").trim();
    if (words) { console.log(`The app starts: "${words.slice(0, 120)}"`); process.exit(0); }
    console.error("The page stays empty.\n" + log.split("\n").filter(l => l.includes("CONSOLE")).slice(0, 5).join("\n")); process.exit(1);
  });
});
