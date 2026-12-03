// The M3 gate "integration tests per command", at the process level: the
// `Opal: Lint Workspace` command is a spawn of the *shipped* payload
// (vendor/opal-lsp.mjs --check DIR --json) under the *extension's* host and
// environment machinery (client/host.js). Editor-independent, so it runs in
// the plain `vscode` leg; the UI wrapper around it is thin.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import { mkdtempSync, writeFileSync, rmSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const require = createRequire(import.meta.url);
const { toolchainEnv } = require("../client/host.js");
const { lintCheckArgs, parseLintPayload, lintEntries, lintSummaryText } = require("../client/features.js");

const VENDOR = join(import.meta.dirname, "..", "vendor", "opal-lsp.mjs");
const skip = existsSync(VENDOR) ? false : "vendor payload missing: npm run build-vscode -- --assemble-only";

function runCheck(dir, env) {
  return new Promise((resolve) => {
    const child = spawn(process.execPath, lintCheckArgs(VENDOR, dir), { env });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (chunk) => { stdout += chunk; });
    child.stderr.on("data", (chunk) => { stderr += chunk; });
    child.on("close", (code) => resolve({ code, stdout, stderr }));
  });
}

test("the vendored bundle answers the lint payload under the extension env policy", { skip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-lint-"));
  try {
    writeFileSync(join(dir, "bad.rb"), "def foo(\nputs 1\n");
    writeFileSync(join(dir, "good.rb"), "puts 1\n");
    // A host like the editor's, and the S12 policy over a polluted base: the
    // run must answer with the poisoned GEM_HOME scrubbed out.
    const host = { kind: "path", command: process.execPath, env: {} };
    const env = toolchainEnv(host, { base: { ...process.env, GEM_HOME: "/nonexistent/rvm/gems", IRBRC: "/nope/.irbrc" } });
    assert.equal(env.GEM_HOME, undefined);

    const run = await runCheck(dir, env);
    assert.equal(run.code, 1, "findings mean exit 1 - the command treats that as the payload");
    const payload = parseLintPayload(run.stdout);
    assert.equal(payload.summary.files, 2);
    assert.ok(payload.summary.errors >= 1);
    const byPath = new Map(lintEntries(payload, (p) => p));
    assert.deepEqual(byPath.get(join(dir, "good.rb")), []);
    assert.ok(byPath.get(join(dir, "bad.rb")).some((d) => d.code === "def_term"));

    // and the summary line the command shows
    assert.match(lintSummaryText(payload.summary), /^Opal lint: 2 files, \d+ errors, \d+ warnings$/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
