// Runs the emulator (built with `puy build --target web`) for app.js.

import { start } from "./emulator/puy.js";

const at = (path) => new URL(path, import.meta.url).href;
let run = null;
// What was typed before the emulator started
let early = [];

self.onmessage = async ({ data }) => {
  if (data.input !== undefined) {
    if (run === null) early.push(data.input);
    else run.stdin.write(data.input);
    return;
  }
  const args = [at("linux.zst"), "--stats"];
  if (data.resume) args.push("--resume", at("snapshot.zst"));
  try {
    run = start({
      wasm: at("emulator/puyrv.wasm"),
      payload: at("emulator/puyrv.puyc"),
      args,
      stdin: { pipe: true },
      onStdout: (output) => postMessage({ output }),
      onStderr: (error) => postMessage({ error }),
    });
    for (const input of early) run.stdin.write(input);
    early = [];
    const { exitCode } = await run;
    postMessage({ end: true, failure: exitCode === 0 ? undefined : `エミュレーターが止まりました(${exitCode})` });
  } catch (e) {
    postMessage({ end: true, failure: `動かせませんでした: ${e.message}` });
  }
};
