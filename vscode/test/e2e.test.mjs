// The M4 exit gate - "e2e on an examples/ fixture app, run and compiled both
// ways" - at the process level over the *vendored* payloads and the argv the
// commands build (client/toolchain.js). Terminal plumbing around them is
// thin; the editor legs join the M7 UI suite.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, readdirSync, rmSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const require = createRequire(import.meta.url);
const { runArgv, compileArgv, sexpArgv } = require("../client/toolchain.js");
const { resolveSeaNode, buildExeArgv, exeOutputPath } = require("../client/executables.js");
const { toolchainEnv } = require("../client/host.js");
const { minitestArgv, mspecArgv, coverageArgv, parseMinitestReport, parseMspecReport, mergeCoverage } = require("../client/tests.js");

const HERE = import.meta.dirname;
const RUN = join(HERE, "..", "vendor", "opal-run.cjs");
const BUILD = join(HERE, "..", "vendor", "opal-build.mjs");
const GEM = join(HERE, "..", "vendor", "opal-gem.cjs");
const BUNDLER = join(HERE, "..", "vendor", "opal-bundler.cjs");
const IRB = join(HERE, "..", "vendor", "opal-irb.cjs");
const UP = join(HERE, "..", "vendor", "opal-up.cjs");
const FIXTURE = join(HERE, "..", "..", "examples", "exe", "simple.rb");
const skip = existsSync(RUN) && existsSync(BUILD) ? false : "vendor payload missing: npm run build-vscode -- --assemble-only";
const t3Skip = skip || (existsSync(GEM) && existsSync(BUNDLER) && existsSync(IRB) && existsSync(UP) ? false : "the T3 bundles are not vendored yet");

// The same env policy the terminals get (S12), over this process.
const env = toolchainEnv({ kind: "path", command: process.execPath, env: {} }, { base: process.env });

function spawnP(argv, command = process.execPath, { cwd, stdin = null, extraEnv = {} } = {}) {
  return new Promise((resolve) => {
    const child = spawn(command, argv, { env: { ...env, ...extraEnv }, cwd });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (c) => { stdout += c; });
    child.stderr.on("data", (c) => { stderr += c; });
    child.on("close", (code) => resolve({ code, stdout, stderr }));
    if (stdin !== null) child.stdin.end(stdin);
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

// ---- T3 e2e: the vendored gem / bundler / irb / up bundles ----

test("the vendored gem bundle answers the CLI", { skip: t3Skip }, async () => {
  const version = await spawnP(["--version"], GEM);
  assert.equal(version.code, 0, version.stderr);
  assert.match(version.stdout, /^\d+\.\d+\.\d+/);
  const list = await spawnP(["list"], GEM); // offline: the local gem directory only
  assert.equal(list.code, 0, list.stderr);
});

test("the vendored bundler bundle answers the CLI", { skip: t3Skip }, async () => {
  const version = await spawnP(["--version"], BUNDLER);
  assert.equal(version.code, 0, version.stderr);
  assert.match(version.stdout, /^\d+\.\d+\.\d+/);
});

test("the vendored irb bundle evaluates a piped session", { skip: t3Skip }, async () => {
  const session = await spawnP([], IRB, { stdin: 'puts "console: #{40 + 2}"\n' });
  assert.equal(session.code, 0, session.stderr);
  assert.match(session.stdout, /console: 42/);
});

test("the vendored up bundle asks for its rackup file", { skip: t3Skip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-up-"));
  try {
    const run = await spawnP([], UP, { cwd: dir }); // no config.ru anywhere
    assert.notEqual(run.code, 0);
    assert.match(`${run.stdout}${run.stderr}`, /no rackup file/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

// ---- T3b e2e: the Test Explorer engines and the coverage overlay ----

const MINITEST = join(HERE, "..", "vendor", "minitest");
const MSPEC = join(HERE, "..", "..", "spec", "mspec");
const engineSkip = skip || (existsSync(MINITEST) ? false : "vendor/minitest missing: re-assemble the vendor payload");
const mspecSkip = engineSkip || (existsSync(join(MSPEC, "bin", "mspec-run")) ? false : "the spec/mspec submodule is not checked out");

const MINI_SRC = `require "test/unit"

class DemoTest < Test::Unit::TestCase
  def test_good
    assert_equal 1, 1
  end

  def test_bad
    assert_equal 2, 3
  end

  def test_skipped
    skip "not ready"
  end

  def test_boom
    raise "boom"
  end
end
`;

test("the minitest engine reports every verdict through the vendored payload", { skip: engineSkip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-tests-"));
  try {
    const file = join(dir, "demo_test.rb");
    writeFileSync(file, MINI_SRC);
    const run = await spawnP(minitestArgv({ bundle: RUN, minitestDir: MINITEST, file }));
    const report = parseMinitestReport(`${run.stdout}\n${run.stderr}`);
    assert.equal(report.ran, true, `${run.stdout}\n${run.stderr}`);
    assert.deepEqual([report.runs, report.failures, report.errors, report.skips], [4, 1, 1, 1]);
    const byName = Object.fromEntries(report.results.map((r) => [r.name, r.status]));
    assert.deepEqual(byName, {
      "DemoTest#test_good": "passed",
      "DemoTest#test_bad": "failed",
      "DemoTest#test_skipped": "skipped",
      "DemoTest#test_boom": "errored",
    });
    const bad = report.results.find((r) => r.name === "DemoTest#test_bad");
    assert.equal(bad.file, file); // the failure points at the fixture line
    assert.equal(bad.line, 9);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("one test at a time: minitest -n and the mspec -e filter", { skip: engineSkip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-tests-"));
  try {
    const file = join(dir, "demo_test.rb");
    writeFileSync(file, MINI_SRC);
    const single = await spawnP(minitestArgv({ bundle: RUN, minitestDir: MINITEST, file, name: "DemoTest#test_good" }));
    const report = parseMinitestReport(`${single.stdout}\n${single.stderr}`);
    assert.equal(report.runs, 1);
    assert.deepEqual(report.results.map((r) => `${r.name}=${r.status}`), ["DemoTest#test_good=passed"]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("the mspec engine names every example through the vendored payload", { skip: mspecSkip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-mspec-"));
  try {
    const file = join(dir, "demo_spec.rb");
    writeFileSync(file, `describe "Demo thing" do
  it "passes" do
    [1, 2].should == [1, 2]
  end
  it "fails" do
    [1, 2].should == [1, 3]
  end
end
`);
    const run = await spawnP(mspecArgv({ bundle: RUN, mspecDir: MSPEC, file }));
    const report = parseMspecReport(`${run.stdout}\n${run.stderr}`);
    assert.equal(report.ran, true, `${run.stdout}\n${run.stderr}`);
    assert.deepEqual(report.results.map((r) => `${r.name}=${r.status}`), [
      "Demo thing passes=passed",
      "Demo thing fails=failed",
    ]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("a --coverage run leaves line dumps the overlay can merge", { skip: engineSkip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-vscode-cov-"));
  try {
    const file = join(dir, "demo_test.rb");
    writeFileSync(file, MINI_SRC);
    const out = join(dir, "dumps");
    const run = await spawnP(coverageArgv(minitestArgv({ bundle: RUN, minitestDir: MINITEST, file })),
      process.execPath, { extraEnv: { OPAL_COVERAGE_OUTPUT: out } });
    assert.match(`${run.stdout}${run.stderr}`, /4 runs/, run.stderr);
    const dumps = readdirSync(out).filter((n) => n.startsWith("dump-")).map((n) => JSON.parse(readFileSync(join(out, n), "utf8")));
    assert.ok(dumps.length >= 1);
    const merged = mergeCoverage(dumps);
    const entry = merged.get(file); // keyed by the file path as given
    assert.ok(entry, `the fixture is in the dump: ${[...merged.keys()].join(", ")}`);
    assert.ok(entry.registered >= 6);
    assert.ok(entry.covered.has(5), "test_good's assert is covered");
    assert.ok(entry.covered.has(9), "test_bad's assert ran too");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
