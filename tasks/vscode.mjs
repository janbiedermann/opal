#!/usr/bin/env node
// Assembles the VS Code extension: copies the built exe bundles into
// vscode/vendor/ (the payload the extension ships and runs - VS CODE.md §4.2)
// and packages the VSIX. The bundles are gitignored build outputs like the
// other exe/* files: run `npm run build` first (or npm run build-vscode after
// the individual bundle tasks). SEA outputs (*.exe) are never packaged.
import { copyFileSync, cpSync, existsSync, mkdirSync, readdirSync, rmSync, statSync } from "node:fs";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { ROOT } from "./testing/common.mjs";

const EXT = join(ROOT, "vscode");
const VENDOR = join(EXT, "vendor");

// M2 ships the three bundles the editor needs; M6 adds the gem/bundler/up/irb
// ones for the terminal commands. The extension preserves each bundle's
// module format: only exe/lsp and exe/opal-bundle are ESM (.mjs) - pure
// js_linker graphs. exe/drill and the four T3 bundles carry spliced runtime
// JavaScript with raw `require`, so they are CommonJS (.cjs); renaming one of
// those .mjs answers "require is not defined" at boot, masked by
// $uncaught_exception's `e instanceof Opal.SystemExit` crash (the repo's
// extensionless exe/* parse as CJS for want of a package.json "type").
const BUNDLES = [
  ["exe/lsp", "opal-lsp.mjs"],
  ["exe/drill", "opal-run.cjs"],
  ["exe/opal-bundle", "opal-build.mjs"],
  ["exe/gem", "opal-gem.cjs"],
  ["exe/bundler", "opal-bundler.cjs"],
  ["exe/irb", "opal-irb.cjs"],
  ["exe/up", "opal-up.cjs"],
];

// The Test Explorer runs user minitest files through opal-run.cjs, and the
// drill payload carries no test frameworks - the repo's vendored-minitest
// (the same tree tasks/testing/minitest.mjs runs) rides along as Ruby
// sources behind an -I.
const TREES = [
  ["vendored-minitest", "minitest"],
];

function assemble() {
  rmSync(VENDOR, { recursive: true, force: true });
  mkdirSync(VENDOR, { recursive: true });
  let missing = false;
  for (const [source, name] of BUNDLES) {
    const from = join(ROOT, source);
    if (!existsSync(from)) {
      console.error(`opal: ${source} is not built yet; run \`npm run build\` (or the matching npm run build-*) first`);
      missing = true;
      continue;
    }
    copyFileSync(from, join(VENDOR, name));
    console.log(`vendored ${source} (${(statSync(from).size / 1024 / 1024).toFixed(1)} MB) -> vscode/vendor/${name}`);
  }
  for (const [source, name] of TREES) {
    const from = join(ROOT, source);
    if (!existsSync(from)) {
      console.error(`opal: ${source} is missing (a vendored tree of the checkout)`);
      missing = true;
      continue;
    }
    cpSync(from, join(VENDOR, name), { recursive: true });
    console.log(`vendored ${source}/ -> vscode/vendor/${name}/`);
  }
  return !missing;
}

function packageVsix({ allowPreRelease = false } = {}) {
  // (@vscode/vsce through npx: the packaging step is a release tool, not a
  // build dependency of the repository itself)
  const vsce = spawnSync("npx", ["--yes", "@vscode/vsce", "package", "--no-yarn", "--allow-missing-repository",
    ...(allowPreRelease ? ["--pre-release"] : [])], { cwd: EXT, stdio: "inherit" });
  if (vsce.status !== 0) {
    console.error("opal: vsce package failed; npx must be able to fetch @vscode/vsce (or install it)");
    return vsce.status === null ? 1 : vsce.status;
  }
  const vsix = readdirSync(EXT).filter((name) => name.endsWith(".vsix"));
  for (const name of vsix) console.log(`packaged vscode/${name}`);
  return 0;
}

const args = process.argv.slice(2);
if (!assemble()) process.exitCode = 1;
else if (!args.includes("--assemble-only")) process.exitCode = packageVsix({ allowPreRelease: args.includes("--pre-release") });
