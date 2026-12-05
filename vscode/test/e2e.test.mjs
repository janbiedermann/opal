// The M4 exit gate - "e2e on an examples/ fixture app, run and compiled both
// ways" - at the process level over the *vendored* payloads and the argv the
// commands build (client/toolchain.js). Terminal plumbing around them is
// thin; the editor legs join the M7 UI suite.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const require = createRequire(import.meta.url);
const { runArgv, compileArgv, sexpArgv } = require("../client/toolchain.js");
const { resolveSeaNode, buildExeArgv, exeOutputPath } = require("../client/executables.js");
const { toolchainEnv } = require("../client/host.js");

const HERE = import.meta.dirname;
const RUN = join(HERE, "..", "vendor", "opal-run.cjs");
const BUILD = join(HERE, "..", "vendor", "opal-build.mjs");
const FIXTURE = join(HERE, "..", "..", "examples", "exe", "simple.rb");
const skip = existsSync(RUN) && existsSync(BUILD) ? false : "vendor payload missing: npm run build-vscode -- --assemble-only";

// The same env policy the terminals get (S12), over this process.
const env = toolchainEnv({ kind: "path", command: process.execPath, env: {} }, { base: process.env });

function spawnP(argv, command = process.execPath) {
  return new Promise((resolve) => {
    const child = spawn(command, argv, { env });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (c) => { stdout += c; });
    child.stderr.on("data", (c) => { stderr += c; });
    child.on("close", (code) => resolve({ code, stdout, stderr }));
  });
}

const OFF = { dynamicRequire: "error", missingRequire: "error" };

test("Run File executes the fixture app through the vendored runner", { skip }, async () => {
  const run = await spawnP(runArgv({ bundle: RUN, file: FIXTURE, args: ["--not-a-flag", "two"], settings: OFF }));
  assert.equal(run.code, 0, run.stderr);
  assert.match(run.stdout, /It works! Very cool app!/);
});

test("Run File hands $0 and ARGV to the program", { skip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-run-"));
  try {
    const app = join(dir, "probe.rb");
    writeFileSync(app, 'puts "dollar0=#{$0}"\nputs "argv=#{ARGV.inspect}"\n');
    const run = await spawnP(runArgv({ bundle: RUN, file: app, args: ["-n", "x"], settings: OFF }));
    assert.equal(run.code, 0, run.stderr);
    const esc = app.replace(/[.*+?^${}()|[\]\\]/g, (m) => `\\${m}`);
    assert.match(run.stdout, new RegExp(`dollar0=${esc}`));
    assert.match(run.stdout, /argv=\["-n", "x"\]/); // behind `--` the flags reach ARGV
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("Run Selection evaluates the selection with -e", { skip }, async () => {
  const run = await spawnP(runArgv({ bundle: RUN, code: 'puts "selected: #{1 + 41}"', settings: OFF }));
  assert.equal(run.code, 0, run.stderr);
  assert.match(run.stdout, /selected: 42/);
});

test("Compile File writes runnable JavaScript with an inline source map", { skip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-compile-"));
  try {
    const out = join(dir, "simple.js");
    const compiled = await spawnP(compileArgv({ bundle: BUILD, file: FIXTURE, out, settings: OFF }));
    assert.equal(compiled.code, 0, compiled.stderr);
    const js = readFileSync(out, "utf8");
    assert.match(js, /sourceMappingURL=data:/); // the default map rides inline
    const run = await spawnP([out]);
    assert.equal(run.code, 0, run.stderr);
    assert.match(run.stdout, /It works! Very cool app!/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

// The --minify/--mangle/--dce/--esm switches are pinned at the argv level
// (argv.test.mjs): running the --dce or --esm output on node hits
// pre-existing toolchain boot gaps (the experimental shapes are not covered
// by the repository's runtime matrix), which the extension is not in a
// position to paper over.
test("Compile App writes the external map and runs", { skip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-app-"));
  try {
    const out = join(dir, "build", "simple.js");
    const map = join(dir, "build", "simple.js.map");
    mkdirSync(join(dir, "build")); // the command mkdirs the app directory; the CLI does not
    const compiled = await spawnP(compileArgv({ bundle: BUILD, file: FIXTURE, out, mapFile: map, settings: OFF }));
    assert.equal(compiled.code, 0, compiled.stderr);
    // the CLI shape: -P writes the sidecar, and the compiled file also keeps
    // its inline data-URI map (--no-source-map would drop BOTH)
    assert.match(readFileSync(out, "utf8"), /sourceMappingURL=data:/);
    assert.match(readFileSync(map, "utf8"), /"mappings"/);
    const run = await spawnP([out]);
    assert.match(run.stdout, /It works! Very cool app!/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("the s-expression view answers the compiler tree", { skip }, async () => {
  const run = await spawnP(sexpArgv({ bundle: BUILD, file: FIXTURE }));
  assert.equal(run.code, 0, run.stderr);
  assert.match(run.stdout, /\(program/);
  assert.match(run.stdout, /\(call\s+name: "puts"/);
});

// The M5 exit gate - build a standalone executable end-to-end through the
// vendored bundle and run it. This needs a SEA-capable Node.js (an nvm
// install, OPAL_SEA_NODE, or a previous download): where none is found the
// leg skips, because fetching one inside a suite is not the point - the
// download itself is pinned offline in executables.test.mjs.
const sea = resolveSeaNode({ env: process.env });
const exeSkip = skip || (!sea.node && "no SEA-capable Node.js found (nvm install or OPAL_SEA_NODE)");

test("Build Executable produces a standalone program", { skip: exeSkip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-exe-"));
  try {
    const out = exeOutputPath(FIXTURE, { dir });
    // the build must run on the SEA-capable node: --build-sea copies *that*
    // binary into the executable
    const build = await spawnP(buildExeArgv({ bundle: BUILD, file: FIXTURE, out, settings: OFF }), sea.node);
    assert.equal(build.code, 0, build.stderr.slice(-4000));
    assert.ok(existsSync(out), "the executable lands at the requested path");
    const run = await spawnP([], out); // the exe needs no node beside it
    assert.equal(run.code, 0, run.stderr);
    assert.match(run.stdout, /It works! Very cool app!/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
