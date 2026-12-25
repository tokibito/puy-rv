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

const touch = matchMedia("(pointer: coarse)").matches;
const terminal = new Terminal({ cursorBlink: true, fontSize: touch ? 13 : 14, scrollback: 5000 });
const fit = new FitAddon();
terminal.loadAddon(fit);
terminal.open($("terminal"));
fit.fit();
let fitting = 0;
new ResizeObserver(() => {
  clearTimeout(fitting);
  // The keyboard of a phone comes up in steps
  fitting = setTimeout(() => {
    fit.fit();
    tellSize();
  }, 100);
}).observe($("terminal"));

const encoder = new TextEncoder();
let worker = null;
let running = false;

// The serial line cannot tell the guest the size of the terminal, so the page types `stty` at a
// prompt where nothing has been typed yet, and does not show it. What the user types meanwhile
// waits.
const prompt = /(^|\n)\S* # $/;
let told = "";
let telling = null; // what the guest has answered so far
let waiting = []; // what the user typed meanwhile
let typed = false; // since the last prompt
let tellingTimer = 0;

function tellSize() {
  const size = `cols ${terminal.cols} rows ${terminal.rows}`;
  if (!running || telling !== null || typed || size === told || !prompt.test(page.text.slice(-200))) return;
  told = size;
  telling = "";
  worker.postMessage({ input: encoder.encode(`stty ${size}\n`) });
  tellingTimer = setTimeout(endTelling, 5000);
}

function endTelling() {
  clearTimeout(tellingTimer);
  telling = null;
  for (const bytes of waiting.splice(0)) send(bytes);
  tellSize(); // it may have changed again
}

function show(output) {
  if (telling !== null) {
    telling += output;
    if (/\n\S* # $/.test(telling)) endTelling();
    return;
  }
  page.text += output;
  terminal.write(output);
  if (prompt.test(page.text.slice(-200))) {
    typed = false;
    tellSize();
  }
}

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
  told = "";
  telling = null;
  waiting = [];
  typed = false;
  clearTimeout(tellingTimer);
  $("status").textContent = "読み込んでいます…";
  worker = new Worker("worker.js", { type: "module" });
  worker.onmessage = ({ data }) => {
    if (data.output !== undefined) {
      if (page.firstOutputAt === 0) {
        page.firstOutputAt = performance.now();
        $("status").textContent = "動いています";
      }
      show(data.output);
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
  // On a phone this would bring the keyboard up over the page
  if (!touch) terminal.focus();
}

function send(bytes) {
  if (!running) return;
  if (telling !== null) {
    waiting.push(bytes);
    return;
  }
  typed = true;
  worker.postMessage({ input: bytes });
}

// The keys below the terminal. Ctrl holds for the next key
const control = document.querySelector('[data-key="ctrl"]');
const holdControl = (on) => control.setAttribute("aria-pressed", String(on));
const arrows = { up: "A", down: "B", right: "C", left: "D" };
$("keys").addEventListener("pointerdown", (e) => e.preventDefault()); // the terminal keeps the focus
$("keys").addEventListener("click", ({ target }) => {
  const { key } = target.dataset;
  if (key === undefined) return;
  if (key === "ctrl") {
    holdControl(control.getAttribute("aria-pressed") !== "true");
    terminal.focus();
    return;
  }
  const arrow = `\x1b${terminal.modes.applicationCursorKeysMode ? "O" : "["}${arrows[key]}`;
  send(encoder.encode({ esc: "\x1b", tab: "\t" }[key] ?? arrow));
  holdControl(false);
});
terminal.onData((text) => {
  if (control.getAttribute("aria-pressed") === "true") {
    holdControl(false);
    if (/^[@-_a-z]$/.test(text)) text = String.fromCharCode(text.charCodeAt(0) & 31);
  }
  send(encoder.encode(text));
});
terminal.onBinary((text) => send(Uint8Array.from(text, (c) => c.charCodeAt(0))));

$("boot").addEventListener("click", () => start(false));
$("resume").addEventListener("click", () => start(true));
start(!new URLSearchParams(location.search).has("boot"));
