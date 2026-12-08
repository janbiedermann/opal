#!/usr/bin/env node
// Assembles the VS Code extension: copies the built exe bundles into
// vscode/vendor/ (the payload the extension ships and runs - VS CODE.md §4.2)
// and packages the VSIX. The bundles are gitignored build outputs like the
// other exe/* files: run `npm run build` first (or npm run build-vscode after
// the individual bundle tasks). SEA outputs (*.exe) are never packaged.
import { copyFileSync, cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { spawnSync } from "node:child_process";
import { ROOT } from "./testing/common.mjs";
import { OPAL_VERSION } from "../opal/corelib/version.mjs";
import { buildAdapterBundle } from "./vscode/bundle.mjs";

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

// The `opal` DAP adapter (VSDEBUG.md §11) is not an exe/* snapshot - it is
// built from vscode/adapter/ at assembly time (tasks/vscode/bundle.mjs),
// so the vendored copy can never drift from the adapter tree the way an
// exe snapshot can go stale.

// The version policy (VS CODE.md §7 M7): the extension's version is the Opal
// version it bundles - the same `opal/corelib/version.mjs` answer the server
// reports as serverInfo.version / RUBY_ENGINE_VERSION. The Marketplace only
// accepts `major.minor.patch` (no semver labels), so the `dev` of a development
// engine version cannot ride in the number: a dev line packages as a
// *pre-release* VSIX (--pre-release) of the core version, and the release of
// that core is what drops the `dev` marker. Keeping the number in the manifest
// (rather than stamping it at build time) is what lets the manifest, the
// CHANGELOG and the store listing stay readable; the gate below is what keeps
// them honest.
const ENGINE_CORE = /^(\d+\.\d+\.\d+)/;

function engineVersionCore(engineVersion = OPAL_VERSION) {
  const match = ENGINE_CORE.exec(engineVersion);
  return match ? match[1] : null;
}

// "3.2.0dev" / "3.2.0.dev" / "3.2.0-dev" - the development lines of the engine.
function engineIsDevelopment(engineVersion = OPAL_VERSION) {
  const core = engineVersionCore(engineVersion);
  return core !== null && /dev/i.test(engineVersion.slice(core.length));
}

// The packaging gate: manifest version vs the engine version.
function checkVersion({ manifestVersion, engineVersion = OPAL_VERSION } = {}) {
  const core = engineVersionCore(engineVersion);
  if (core === null) {
    return { ok: false, message: `opal: cannot read a version out of the engine version "${engineVersion}"` };
  }
  if (!/^\d+\.\d+\.\d+$/.test(manifestVersion)) {
    return { ok: false, message: `opal: vscode/package.json version "${manifestVersion}" is not major.minor.patch - the Marketplace rejects anything else` };
  }
  if (manifestVersion !== core) {
    return {
      ok: false,
      message: `opal: the extension version ${manifestVersion} does not track the engine version ${engineVersion} (${core}) - ` +
        "set vscode/package.json's version to it (or pass --allow-version-drift)",
    };
  }
  return {
    ok: true,
    message: `opal: extension ${manifestVersion} tracks the engine ${engineVersion}` +
      (engineIsDevelopment(engineVersion) ? " (a development line: package with --pre-release)" : ""),
  };
}

async function assemble() {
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
  const adapter = await buildAdapterBundle();
  writeFileSync(join(VENDOR, "opal-dap.mjs"), `#!/usr/bin/env node\n${adapter}`);
  console.log(`built vscode/vendor/opal-dap.mjs (${(statSync(join(VENDOR, "opal-dap.mjs")).size / 1024).toFixed(0)} kB)`);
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

// Only a direct run packages; importing the module (the `vscode` leg pins the
// version policy) must not.
if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const version = checkVersion({
    manifestVersion: JSON.parse(readFileSync(join(EXT, "package.json"), "utf8")).version,
  });
  console.log(version.message);
  if (!version.ok && !args.includes("--allow-version-drift")) process.exitCode = 1;
  else if (!(await assemble())) process.exitCode = 1;
  else if (!args.includes("--assemble-only")) process.exitCode = packageVsix({ allowPreRelease: args.includes("--pre-release") });
}

export { engineVersionCore, engineIsDevelopment, checkVersion, BUNDLES, TREES };
