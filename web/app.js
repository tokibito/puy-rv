// The page of puy-rv: a terminal (xterm.js) for the emulator, which runs in a Worker (worker.js)
// so that the page answers at once whatever the guest does.

const $ = (id) => document.getElementById(id);
const { Terminal } = window;
const { FitAddon } = window.FitAddon;

const site = await (await fetch("site.json")).json();
for (const { name, version, license, url, text } of site.versions) {
  const item = document.createElement("li");
  const link = document.createElement("a");
  link.href = url;
  link.textContent = `${name} ${version}`.trim();
  item.append(link, " (");
  if (text) {
    const terms = document.createElement("a");
    terms.href = text;
    terms.textContent = license;
    item.append(terms, ")");
  } else {
    item.append(`${license})`);
  }
  $("versions").append(item);
}

if (site.sources) {
  $("source").href = site.sources;
} else {
  $("sources").textContent =
    "開発用のイメージで作ったサイトです。対応するソースコードを用意していないので、公開しないでください。";
}

const terminal = new Terminal({ cursorBlink: true, fontSize: 14, scrollback: 5000 });
const fit = new FitAddon();
terminal.loadAddon(fit);
terminal.open($("terminal"));
// 80 columns or fewer: the guest does not learn the size of the terminal
const resize = () => {
  fit.fit();
  if (terminal.cols > 80) terminal.resize(80, terminal.rows);
};
resize();
addEventListener("resize", resize);

const encoder = new TextEncoder();
let worker = null;
let running = false;

// What the tests and the measurements read
const page = (window.puyrv = { terminal, text: "", startedAt: 0, firstOutputAt: 0, report: "" });

function start(resume) {
  worker?.terminate();
  terminal.reset();
  page.text = "";
  page.report = "";
  page.firstOutputAt = 0;
  page.startedAt = performance.now();
  running = true;
  $("status").textContent = "読み込んでいます…";
  worker = new Worker("worker.js", { type: "module" });
  worker.onmessage = ({ data }) => {
    if (data.output !== undefined) {
      if (page.firstOutputAt === 0) {
        page.firstOutputAt = performance.now();
        $("status").textContent = "動いています";
      }
      page.text += data.output;
      terminal.write(data.output);
    } else if (data.error !== undefined) {
      page.report += data.error;
    } else {
      running = false;
      $("status").textContent = data.failure ?? "電源が切れました";
    }
  };
  worker.onerror = (e) => {
    running = false;
    $("status").textContent = `動かせませんでした: ${e.message}`;
  };
  worker.postMessage({ resume });
  terminal.focus();
}

const send = (bytes) => {
  if (running) worker.postMessage({ input: bytes });
};
terminal.onData((text) => send(encoder.encode(text)));
terminal.onBinary((text) => send(Uint8Array.from(text, (c) => c.charCodeAt(0))));

$("boot").addEventListener("click", () => start(false));
$("resume").addEventListener("click", () => start(true));
start(!new URLSearchParams(location.search).has("boot"));
