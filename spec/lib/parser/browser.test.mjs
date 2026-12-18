// Gate G9 of PP.md: the CDN bundle (dist/opal-parser.esm.js), not the source
// tree, is what a browser loads. This spec serves the STAGED bundle over an
// http URL to a headless chromium and proves it parses as a module and from a
// module worker - the same probe the packaging plan was built on (a blob-URL
// worker cannot resolve module imports, a served one can). Skipped when no
// chromium is in PATH, like the rubocop lint without Ruby.

import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync, spawn } from "node:child_process";
import { createRequire } from "node:module";
import { createServer } from "node:http";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { OPAL_VERSION } from "../../../opal/corelib/version.mjs";
import { stage } from "../../../tasks/parser/package.mjs";

const ROOT = resolve(fileURLToPath(new URL("../../..", import.meta.url)));

// stage into a private directory: the parser spec files run concurrently, and
// the shared pkg/ must not be pulled out from under package.test.mjs.
const STAGED = join(ROOT, "tmp", "parser-package", "browser-stage");
stage(STAGED);
const BUNDLE = readFileSync(join(STAGED, "dist", "opal-parser.esm.js"), "utf-8");

// The system browser, found like drill's runner does it (AGENTS.md).
function findChromium() {
  if (process.env.GOOGLE_CHROME_BINARY) {
    const probe = spawnSync(process.env.GOOGLE_CHROME_BINARY, ["--version"], { encoding: "utf-8" });
    if (!probe.error) return process.env.GOOGLE_CHROME_BINARY;
  }
  for (const name of ["google-chrome-stable", "chromium", "chromium-freeworld", "chromium-browser"]) {
    const which = spawnSync("which", [name], { encoding: "utf-8" });
    if (which.status === 0) return which.stdout.trim();
  }
  return null;
}

const chromium = findChromium();
const loadCDP = () => createRequire(join(ROOT, "lib", "opal", "dependencies", "index.mjs"))("chrome-remote-interface");

const WORKER = `
import { parse, version } from "./opal-parser.esm.js";
postMessage({ type: parse("x = 1 + 2\\n").value.type, version: version() });
`;

const PAGE = `<!doctype html><meta charset="utf-8"><title>opal-parser bundle probe</title>
<script type="module">
window.__probe = { done: false };
try {
  const mod = await import("./opal-parser.esm.js");
  const result = mod.parse("def greet(name)\\n  \\"hi\\" + name\\nend\\n");
  const envelope = mod.parseWithMetadata("x = 1 + 2\\n", { line: 3 }, true);
  const lex = mod.lexWithMetadata("1 + 2");
  const broken = mod.parse("def x(");
  const fromWorker = await new Promise((resolve, reject) => {
    const worker = new Worker("./worker.js", { type: "module" });
    worker.onmessage = (event) => { resolve(event.data); worker.terminate(); };
    worker.onerror = (event) => reject(new Error("worker: " + (event.message || "error")));
  });
  window.__probe = {
    done: true,
    version: mod.version(),
    def: result.value.statements.body[0].type,
    errors: result.errors.length,
    tokens: envelope.tokens.length,
    startLine: envelope.start_line,
    lexStates: lex.tokens.map((t) => typeof t.lex_state),
    recovery: broken.errors[0].type,
    fromWorker,
  };
} catch (error) {
  window.__probe = { done: true, error: String(error && error.stack || error) };
}
</script>`;

test("chromium boots the CDN bundle as a module and a worker import",
  { skip: chromium ? false : "no chromium in PATH (set GOOGLE_CHROME_BINARY)", timeout: 120_000 }, async () => {
    assert.ok(!/from\s+["']\.?\.?\//.test(BUNDLE), "the bundle must be self-contained (no imports left)");

    const server = createServer((req, res) => {
      const routes = {
        "/opal-parser.esm.js": [BUNDLE, "text/javascript"],
        "/worker.js": [WORKER, "text/javascript"],
        "/": [PAGE, "text/html"],
      };
      const hit = routes[req.url];
      if (!hit) {
        res.writeHead(404).end("no route");
        return;
      }
      res.writeHead(200, { "content-type": hit[1] }).end(hit[0]);
    });
    await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
    const port = server.address().port;

    const profile = mkdtempSync(join(tmpdir(), "opal-parser-chrome-"));
    const args = ["--headless=new", "--disable-gpu", `--user-data-dir=${profile}`,
      "--remote-debugging-port=0"];
    if (typeof process.getuid === "function" && process.getuid() === 0) args.push("--no-sandbox");
    const chrome = spawn(chromium, args, { stdio: ["ignore", "ignore", "pipe"] });
    chrome.on("error", () => {});

    try {
      // --remote-debugging-port=0 picks its own port and announces the ws URL.
      const wsUrl = await new Promise((resolve, reject) => {
        let text = "";
        chrome.stderr.on("data", (chunk) => {
          text += chunk;
          const found = text.match(/DevTools listening on (ws:\/\/\S+)/);
          if (found) resolve(found[1]);
        });
        chrome.on("close", (code) => reject(new Error(`chromium exited (${code}) before announcing CDP:\n${text}`)));
        setTimeout(() => reject(new Error(`chromium announced no CDP endpoint:\n${text}`)), 20_000);
      });
      const debugPort = new URL(wsUrl).port;

      const CDP = loadCDP();
      const created = await CDP.New({ port: debugPort });
      const client = await CDP({ target: created.webSocketDebuggerUrl });
      try {
        await client.Page.enable();
        await client.Page.navigate({ url: `http://127.0.0.1:${port}/` });

        let probe;
        const deadline = Date.now() + 60_000;
        for (;;) {
          const answer = await client.Runtime.evaluate({
            expression: "JSON.stringify(window.__probe || { done: false })", returnByValue: true,
          });
          probe = JSON.parse(answer.result.value);
          if (probe.done) break;
          if (Date.now() > deadline) throw new Error("the bundle probe never finished in the page");
          await new Promise((resolve) => setTimeout(resolve, 250));
        }
        if (probe.error) throw new Error(`page: ${probe.error}`);

        assert.equal(probe.version, OPAL_VERSION, "the bundle carries the checkout's version");
        assert.equal(probe.def, "DefNode");
        assert.equal(probe.errors, 0, "clean source parses clean in the browser");
        assert.ok(probe.tokens > 0, "the wantTokens leg answers in the page");
        assert.equal(probe.startLine, 3, "the options POJO rides the bundle");
        assert.deepEqual(probe.lexStates, ["number", "number", "number", "number"], "lexWithMetadata states");
        assert.equal(probe.recovery, "def_params_term_paren", "error recovery in the page too");
        assert.deepEqual(probe.fromWorker, { type: "ProgramNode", version: OPAL_VERSION },
          "the module worker imports the same bundle by URL");
      } finally {
        await client.close();
        await CDP.Close({ port: debugPort, id: created.id });
      }
    } finally {
      chrome.kill();
      // chromium keeps writing into its profile until the process is gone;
      // removing the directory before that races with ENOTEMPTY.
      await new Promise((resolve) => {
        chrome.once("close", resolve);
        setTimeout(resolve, 5000);
      });
      server.close();
      rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
    }
  });
