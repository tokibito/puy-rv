// Measures the emulator in a headless Chromium: node tests/web/bench.mjs [runs]
//
// Boots the kernel to the prompt with the clock that follows the instructions, so each run does the
// same work, then opens the page as a visitor does.

import { close, page, traffic, url } from "./browser.mjs";

const runs = Number(process.argv[2] ?? 3);
try {
  // A page with nothing on it, of the same origin
  await page.goto(`${url}site.json`);
  for (let i = 0; i < runs; i++) {
    const report = await page.evaluate(async (base) => {
      const { start } = await import(`${base}emulator/puy.js`);
      let text = "";
      await start({
        wasm: `${base}emulator/puyrv.wasm`,
        payload: `${base}emulator/puyrv.puyc`,
        args: [`${base}linux.zst`, "--instruction-clock", "20", "--until", "# ", "--stats"],
        stdin: { pipe: true },
        onStdout: () => {},
        onStderr: (line) => (text += line),
      });
      return text.trim();
    }, url);
    console.log(report);
  }
  traffic.bytes = 0;
  for (let i = 0; i < runs; i++) {
    traffic.bytes = 0;
    const from = Date.now();
    await page.goto(url);
    await page.waitForFunction(() => window.puyrv?.text.includes("# "), undefined, { polling: 10 });
    console.log(`page: prompt after ${Date.now() - from} ms, ${traffic.bytes} bytes`);
  }
} finally {
  await close();
}
