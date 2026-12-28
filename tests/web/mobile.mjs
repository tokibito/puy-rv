// The page on a phone: the layout, the keys below the terminal, and the size the guest knows:
// node tests/web/mobile.mjs

import { browser, close, playwright, url } from "./browser.mjs";

const check = (ok, what) => {
  if (!ok) throw new Error(what);
};
const context = await browser.newContext(playwright.devices["Pixel 7"]);
const page = await context.newPage();
const problems = [];
page.on("pageerror", (e) => problems.push(String(e)));

const text = () => page.evaluate(() => window.puyrv.text);
const until = async (pattern) => {
  try {
    await page.waitForFunction((p) => new RegExp(p).test(window.puyrv?.text ?? ""), pattern, { timeout: 10000, polling: 20 });
  } catch {
    throw new Error(`no ${pattern} in the end of ${JSON.stringify((await text()).slice(-200))}`);
  }
};
const tap = (key) => page.tap(`[data-key="${key}"]`);
const shot = (name) => process.env.SHOTS && page.screenshot({ path: `${process.env.SHOTS}/${name}.png` });
const size = () => page.evaluate(() => [window.puyrv.terminal.rows, window.puyrv.terminal.cols].join(" "));
const layout = async (what) => {
  const { width, height, wide, bottom, keys } = await page.evaluate(() => ({
    width: innerWidth,
    height: innerHeight,
    wide: document.documentElement.scrollWidth,
    bottom: document.getElementById("keys").getBoundingClientRect().bottom,
    keys: [...document.querySelectorAll("#keys button")].map((b) => b.getBoundingClientRect().height),
  }));
  check(wide <= width, `${what}: ${wide} px wide on a screen of ${width}`);
  check(bottom <= height, `${what}: the keys end at ${bottom} of ${height}`);
  check(Math.min(...keys) >= 36, `${what}: the keys are ${keys} high`);
};
// The guest and the terminal agree on the size, once the page has told it
const agree = async (what) => {
  await page.waitForTimeout(1500);
  await page.keyboard.type("stty size\n");
  const now = await size();
  await until(`stty size\\r\\n${now}\\r\\n[^\\n]*# $`).catch(async () => {
    throw new Error(`${what}: the terminal is ${now}, but ${JSON.stringify((await text()).slice(-200))}`);
  });
  console.log(`${what}: ${now}`);
};

try {
  await page.goto(url);
  await until("# $");
  await layout("upright");
  await page.tap("#terminal");
  await agree("upright");
  check(!(await text()).includes("stty cols"), "the page shows the command that tells the size");
  await shot("upright");

  await page.keyboard.type("echo /etc/initt");
  await tap("tab");
  await until("/etc/inittab");
  await page.keyboard.type("\n");
  await until("/etc/inittab\\r\\n[^\\n]*# $");
  await tap("up");
  await until("# echo /etc/inittab[^\\r\\n]*$");
  await tap("ctrl");
  await page.keyboard.type("c");
  await until("\\^C\\r\\n[^\\n]*# $");
  check((await page.getAttribute('[data-key="ctrl"]', "aria-pressed")) === "false", "Ctrl stays held");

  // As when the keyboard comes up
  const { width, height } = page.viewportSize();
  await page.setViewportSize({ width, height: Math.round(height * 0.58) });
  await page.waitForTimeout(300);
  await layout("keyboard");
  await agree("keyboard");
  await page.keyboard.type("vi /tmp/note\n");
  await until("/tmp/note 1/1");
  await page.keyboard.type("iwritten on a phone");
  await tap("esc");
  await until("- /tmp/note \\[Modified\\]");
  await shot("keyboard-vi");
  // vi fills the terminal: its status line is the last one
  const shown = await page.evaluate(() => {
    const { rows, buffer: { active: buffer } } = window.puyrv.terminal;
    return buffer.getLine(buffer.viewportY + rows - 1)?.translateToString() ?? "";
  });
  check(shown.includes("/tmp/note"), `the status line of vi is not on the last line: ${shown}`);
  await page.keyboard.type(":wq\n");
  await until("# $");
  await page.keyboard.type("cat /tmp/note\n");
  await until("note\\r\\nwritten on a phone\\r\\n");

  await page.setViewportSize({ width: height, height: width });
  await page.waitForTimeout(300);
  await layout("sideways");
  await agree("sideways");
  await shot("sideways");
  check(problems.length === 0, problems.join("; "));
  console.log("ok");
} catch (e) {
  console.error(e.message);
  process.exitCode = 1;
} finally {
  await close();
}
