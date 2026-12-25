// Serves site/ as plain files under /puy-rv/ and opens a headless Chromium.
//
// Needs Playwright (`npm install playwright` with NODE_PATH, or a global one).

import { createRequire } from "node:module";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { extname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";
import { execSync } from "node:child_process";

const require = createRequire(import.meta.url);
let playwright;
try {
  playwright = require("playwright");
} catch {
  playwright = require(join(execSync("npm root -g").toString().trim(), "playwright"));
}

export const site = fileURLToPath(new URL("../../site/", import.meta.url));
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json", ".wasm": "application/wasm" };
export const traffic = { bytes: 0 };
// No headers but the type, as any static server sends
const server = createServer(async (request, response) => {
  const path = decodeURIComponent(new URL(request.url, "http://localhost").pathname);
  try {
    if (!path.startsWith("/puy-rv/")) throw new Error("outside");
    const name = normalize(path.slice("/puy-rv/".length) || "index.html");
    const bytes = await readFile(join(site, name));
    traffic.bytes += bytes.length;
    response.writeHead(200, { "Content-Type": types[extname(name)] ?? "application/octet-stream" });
    response.end(bytes);
  } catch {
    response.writeHead(404).end();
  }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
export const url = `http://127.0.0.1:${server.address().port}/puy-rv/`;

export const browser = await playwright.chromium.launch();
export { playwright };
export const page = await browser.newPage();
export const problems = [];
page.on("pageerror", (e) => problems.push(String(e)));
page.on("console", (m) => m.type() === "error" && problems.push(m.text()));
page.on("response", (r) => r.status() >= 400 && problems.push(`${r.status()} ${r.url()}`));

export const close = async () => {
  await browser.close();
  server.close();
};
