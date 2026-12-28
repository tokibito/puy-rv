// Opens the page (site/, from scripts/build-site.sh) in a headless Chromium, served as plain files
// under /puy-rv/, and uses the shell: node tests/web/shell.mjs

import { close, page, problems, traffic, url } from "./browser.mjs";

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
  console.log(`snapshot: prompt after ${prompt} ms, ${traffic.bytes} bytes transferred`);

  // The time goes on: 2 seconds of the guest are 2 seconds of the page
  const before = Date.now();
  const slept = await command("cat /proc/uptime; sleep 2; cat /proc/uptime");
  const elapsed = Date.now() - before;
  const times = [...slept.matchAll(/^(\d+\.\d+) /gm)].map((m) => Number(m[1]));
  check(times.length === 2 && Math.abs(times[1] - times[0] - 2) < 0.7, `the time of the guest: ${slept}`);
  check(elapsed >= 1900 && elapsed < 4000, `sleep 2 took ${elapsed} ms`);

  // The page answers while the guest is busy
  await type("i=0; while [ $i -lt 3000 ]; do i=$((i+1)); done; echo $i\n");
  await expect("echo $i\r\n");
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
  await expect("3000\r\n");
  await expect("# ");
  console.log(`busy guest: the page was late by ${lag.toFixed(0)} ms at most`);

  // Ctrl+C, completion with Tab, and vi
  await type("while true; do :; done\n");
  await expect("done\r\n");
  await page.keyboard.press("Control+c");
  await expect("^C");
  await expect("# ");
  await type("echo /etc/initt");
  await page.keyboard.press("Tab");
  await expect("/etc/inittab");
  await page.keyboard.press("Enter");
  await expect("/etc/inittab\r\n");
  await expect("# ");
  await type("vi /tmp/note\n");
  await expect("/tmp/note 1/1");
  await type("iwritten in vi");
  await page.keyboard.press("Escape");
  await expect("- /tmp/note [Modified]");
  if (process.env.SCREENSHOT) await page.screenshot({ path: process.env.SCREENSHOT.replace(".png", "-vi.png") });
  await type(":wq\n");
  await expect("# ");
  check((await command("cat /tmp/note")).includes("written in vi"), "vi did not write the file");
  // Without a file name too, which made the kernel panic
  await type("vi\n");
  await expect("- No file 1/1");
  await type(":q\n");
  await expect("# ");
  check((await command("echo $((6 * 7))")).includes("42"), "the shell does not go on after vi");
  console.log("Ctrl+C, Tab and vi work");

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
  await close();
}
