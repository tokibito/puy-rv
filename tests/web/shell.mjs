// Opens the page (site/, from scripts/build-site.sh) in a headless Chromium, served as plain files
// under /puy-rv/, and uses the shell: node tests/web/shell.mjs
//
// Needs Playwright (`npm install playwright`, or a global one with NODE_PATH).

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

const site = fileURLToPath(new URL("../../site/", import.meta.url));
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json", ".wasm": "application/wasm" };
let transferred = 0;
// No headers but the type, as any static server sends
const server = createServer(async (request, response) => {
  const path = decodeURIComponent(new URL(request.url, "http://localhost").pathname);
  try {
    if (!path.startsWith("/puy-rv/")) throw new Error("outside");
    const name = normalize(path.slice("/puy-rv/".length) || "index.html");
    const bytes = await readFile(join(site, name));
    transferred += bytes.length;
    response.writeHead(200, { "Content-Type": types[extname(name)] ?? "application/octet-stream" });
    response.end(bytes);
  } catch {
    response.writeHead(404).end();
  }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const url = `http://127.0.0.1:${server.address().port}/puy-rv/`;

const browser = await playwright.chromium.launch();
const page = await browser.newPage();
const problems = [];
page.on("pageerror", (e) => problems.push(String(e)));
page.on("console", (m) => m.type() === "error" && problems.push(m.text()));
page.on("response", (r) => r.status() >= 400 && problems.push(`${r.status()} ${r.url()}`));

let seen = 0;
const expect = async (text, timeout = 60000) => {
  try {
    await page.waitForFunction(([t, from]) => window.puyrv?.text.indexOf(t, from) >= 0, [text, seen], { timeout, polling: 20 });
  } catch {
    const all = await page.evaluate(() => window.puyrv?.text);
    throw new Error(`no "${text}" after: ${JSON.stringify(all?.slice(seen))} ${problems.join("; ")}`);
  }
  const all = await page.evaluate(() => window.puyrv.text);
  const from = seen;
  seen = all.indexOf(text, from) + text.length;
  return all.slice(from, seen);
};
const type = (text) => page.keyboard.type(text);
const command = async (line) => {
  await type(line);
  await page.keyboard.press("Enter");
  await expect(`${line}\r\n`);
  return expect("# ");
};
const check = (ok, what) => {
  if (!ok) throw new Error(what);
};
const useShell = async () => {
  const name = await command("uname -a");
  check(name.includes("riscv32"), name);
  const cpu = await command("cat /proc/cpuinfo");
  check(cpu.includes("rv32ima"), cpu);
};

try {
  // The snapshot, which the page goes on from by itself
  const opened = Date.now();
  await page.goto(url);
  // The console of the snapshot is written at once, so the prompt is live when a command answers
  await expect("# ");
  const prompt = Date.now() - opened;
  await useShell();
  console.log(`snapshot: prompt after ${prompt} ms, ${transferred} bytes transferred`);

  // The time goes on: 2 seconds of the guest are 2 seconds of the page
  const before = Date.now();
  const slept = await command("cat /proc/uptime; sleep 2; cat /proc/uptime");
  const elapsed = Date.now() - before;
  const times = [...slept.matchAll(/^(\d+\.\d+) /gm)].map((m) => Number(m[1]));
  check(times.length === 2 && Math.abs(times[1] - times[0] - 2) < 0.7, `the time of the guest: ${slept}`);
  check(elapsed >= 1900 && elapsed < 4000, `sleep 2 took ${elapsed} ms`);

  // The page answers while the guest is busy
  await type("while true; do :; done\n");
  await expect("done\r\n");
  const lag = await page.evaluate(async () => {
    let worst = 0;
    let last = performance.now();
    for (let i = 0; i < 60; i++) {
      await new Promise((resolve) => setTimeout(resolve, 10));
      const now = performance.now();
      worst = Math.max(worst, now - last - 10);
      last = now;
    }
    return worst;
  });
  check(lag < 200, `the page stood still for ${lag} ms`);
  await page.keyboard.press("Control+c");
  await expect("# ");
  console.log(`busy guest: the page was late by ${lag.toFixed(0)} ms at most; Ctrl+C stopped the loop`);

  // From the start
  seen = 0;
  const pressed = Date.now();
  await page.click("#boot");
  await page.waitForFunction(() => window.puyrv.text === "" || window.puyrv.text.includes("Linux version"));
  await expect("Linux version");
  await expect("Run /init");
  await expect("# ", 120000);
  console.log(`boot: prompt after ${Date.now() - pressed} ms`);
  await useShell();
  await type("poweroff\n");
  await expect("Power down");
  await page.waitForFunction(() => document.getElementById("status").textContent === "電源が切れました");
  console.log(`boot: ${(await page.evaluate(() => window.puyrv.report)).trim()}`);
  const versions = await page.innerText("#versions");
  for (const name of ["puy-rv", "Linux", "BusyBox", "xterm.js"]) check(versions.includes(name), versions);
  check(problems.length === 0, problems.join("; "));
  if (process.env.SCREENSHOT) await page.screenshot({ path: process.env.SCREENSHOT, fullPage: true });
  console.log("ok");
} catch (e) {
  console.error(e.message);
  process.exitCode = 1;
} finally {
  await browser.close();
  server.close();
}
