// The M7 UI leg (VS CODE.md §7.0): a real VS Code, the real extension, the
// vendored payload. The suite itself (test/integration/suite.cjs) runs inside
// the extension host; this half starts it and reads the summary. It needs the
// dev dependencies (`npm install --prefix vscode`) and the payload
// (`npm run build-vscode -- --assemble-only`), and a VS Code binary - either
// OPAL_VSCODE_BINARY (CI and a checkout that already has one) or the copy
// @vscode/test-electron downloads into vscode/.vscode-test/.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const require = createRequire(import.meta.url);
const HERE = import.meta.dirname;
const EXT = join(HERE, "..");

let runTests = null;
try {
  // @vscode/test-electron 3 renamed runTest to runTests; accept either.
  const mod = require("@vscode/test-electron");
  runTests = mod.runTests || mod.runTest || null;
} catch {
  runTests = null; // the devDependency is optional until someone installs it
}

const blockers = [
  [!runTests, "@vscode/test-electron is not installed: npm install --prefix vscode"],
  [!existsSync(join(EXT, "node_modules", "vscode-languageclient")), "the client dependencies are missing: npm install --prefix vscode"],
  [!existsSync(join(EXT, "vendor", "opal-lsp.mjs")), "the payload is not assembled: npm run build-vscode -- --assemble-only"],
  [process.env.OPAL_VSCODE_E2E === "never", "OPAL_VSCODE_E2E=never"],
];
const skipReason = blockers.find(([blocked]) => blocked);

// At least these flows must report, or the leg is not really running.
// (the eight M7 flows, the M-A.4 debug flow and the M-B.0 opal-type flow)
const EXPECTED_FLOWS = 10;

test("a real editor runs the extension's flows", { skip: skipReason ? skipReason[1] : false, timeout: 420_000 }, async () => {
  const userDataDir = mkdtempSync(join(tmpdir(), "opal-vscode-e2e-data-"));
  const workspaceDir = mkdtempSync(join(tmpdir(), "opal-vscode-e2e-ws-"));
  const lines = [];
  const write = process.stdout.write.bind(process.stdout);
  process.stdout.write = (chunk, ...rest) => {
    const text = typeof chunk === "string" ? chunk : String(chunk);
    for (const line of text.split("\n")) if (line.startsWith("ok - ") || line.startsWith("not ok - ") || line.startsWith("[opal-e2e]")) lines.push(line);
    return write(chunk, ...rest);
  };
  try {
    const exitCode = await runTests({
      extensionDevelopmentPath: EXT,
      extensionTestsPath: join(HERE, "integration", "suite.cjs"),
      launchArgs: [
        workspaceDir,
        "--disable-extensions", // the Ruby extensions of a real profile must not answer
        "--disable-workspace-trust",
        "--no-sandbox",
        "--disable-gpu",
        "--disable-updates",
        "--ozone-platform=headless", // no X server needed (the M2 headless gate)
        "--user-data-dir", userDataDir, // a fresh profile: no choice recorded yet
      ],
      ...(process.env.OPAL_VSCODE_BINARY ? { executablePath: process.env.OPAL_VSCODE_BINARY } : {}),
      // The download lands under vscode/ (gitignored) rather than the cwd of
      // whatever process started the suite.
      cachePath: process.env.OPAL_VSCODE_CACHE || join(EXT, ".vscode-test"),
    });
    const summary = lines.find((line) => line.startsWith("[opal-e2e]"));
    assert.ok(summary, `the session printed no summary (exit ${exitCode})`);
    const [, passed, failed] = /(\d+) passed, (\d+) failed/.exec(summary) || [];
    assert.equal(Number(failed), 0, summary);
    assert.ok(Number(passed) >= EXPECTED_FLOWS, `only ${passed} flows ran: ${lines.join(" / ")}`);
    assert.equal(exitCode, 0, summary);
  } finally {
    process.stdout.write = write;
    rmSync(userDataDir, { recursive: true, force: true });
    rmSync(workspaceDir, { recursive: true, force: true });
  }
});
