#!/usr/bin/env node
// Runs Opal's test suites with Node.js only (no Ruby needed).
// Run it under Bun (`bun tasks/test.mjs`) and the same matrix runs there:
// the JS specs through bun test, the program legs through -R bun, the
// *_exe-engine-aware tasks included; vscode/test is the one skip.
//
//   node tasks/test.mjs                  # every Node.js suite
//   node tasks/test.mjs mspec_ruby       # one or more suites
//   node tasks/test.mjs -R chrome mspec  # browser runners for the Opal suites
//   node tasks/test.mjs --coverage mspec # compile everything with coverage
//                                        # counters; dumps land in
//                                        # tmp/coverage/current (npm run
//                                        # coverage reads them)
//   node tasks/test.mjs spec/opal/core/kernel spec/ruby/core/array/flatten_spec.rb test/opal/test_base64.rb
//   node tasks/test.mjs spec/opal/core/kernel spec/ruby/core/array/flatten_spec.rb test/opal/test_base64.rb
//
// Suites: parser, compiler, drill, ruby, irb, lsp, gems, up, mspec_opal,
// mspec_ruby, minitest_cruby,
// minitest_node; "mspec" and "minitest" name both of theirs. Files and
// directories run their specs/tests. The suites read the
// environment variables PATTERN, FILES, RANDOM_SEED, ... (see AGENTS.md).
import { join, relative, resolve } from "node:path";
import { existsSync, mkdirSync, rmSync, statSync } from "node:fs";
import { glob } from "./testing/glob.mjs";
import { ROOT, run } from "./testing/common.mjs";
import { bunExecutable, bunVersionOk, MIN_BUN_VERSION } from "../lib/opal/compiler/cli/exe_compiler.mjs";
import { mspec } from "./testing/mspec.mjs";
import { minitestCruby, minitestNode } from "./testing/minitest.mjs";

// The harness runs its JS specs on the engine that started it: under Bun,
// bunExecutable() also answers the host executable, and the program legs
// default to -R bun (the drill runner's own probe answers the same way).
const isBun = Boolean(process.versions.bun);
if (isBun && !bunVersionOk(process.versions.bun)) {
  // (bun test and the bun legs are what the harness measured at the floor:
  // an old host Bun must not run a matrix it cannot pass)
  console.error(`opal: this Bun is ${process.versions.bun}, and the Bun harness needs Bun ${MIN_BUN_VERSION} or newer. Install a newer Bun, or run the matrix on Node.js: node tasks/test.mjs`);
  process.exit(69); // EX_UNAVAILABLE, as in the *_exe tasks
}

const nodeTest = (pattern) => run(process.execPath, ["--test", ...glob(pattern)]);
// (bun's --test flag form predates its test runner and breaks on node:test
// suites, so Bun needs `bun test`: ROOT-anchored paths as filters - they
// are path substrings, and a bare name would sweep gitignored tmp/ scratch
// into the run - and --timeout 20000, since bun's 5s default is too tight
// for the process-spawning specs. BUN_EXE tells the drill specs which Bun
// they run against.)
const bunTest = (pattern) => run(bunExecutable(), ["test", "--timeout", "20000", ...glob(pattern).map((file) => resolve(ROOT, file))], { env: { ...process.env, BUN_EXE: process.execPath } });
const jsTest = isBun ? bunTest : nodeTest;
const skipped = (why) => { console.log(`opal: skipped, ${why}`); return 0; };

const SUITES = {
  parser: () => jsTest("spec/lib/parser/*.test.mjs"),
  compiler: () => jsTest("spec/lib/compiler/**/*.test.mjs"),
  drill: () => jsTest("spec/lib/drill/*.test.mjs"),
  ruby: () => jsTest("spec/lib/ruby/*.test.mjs"),
  irb: () => jsTest("spec/lib/irb/*.test.mjs"),
  lsp: () => jsTest("spec/lib/lsp/*.test.mjs"),
  gems: () => jsTest("spec/lib/gems/*.test.mjs"),
  up: () => jsTest("spec/lib/up/*.test.mjs"),
  // (the extension shims are Node-only: bun fails 7 of its specs)
  vscode: () => isBun ? skipped("the extension specs need Node.js") : nodeTest("vscode/test/*.test.mjs"),
  mspec_opal: (platform) => mspec("opal", platform),
  mspec_ruby: (platform) => mspec("ruby", platform),
  minitest_cruby: (platform) => minitestCruby(platform),
  minitest_node: () => minitestNode(),
};
const GROUPS = { mspec: ["mspec_opal", "mspec_ruby"], minitest: ["minitest_cruby", "minitest_node"] };
const ALL = ["parser", "compiler", "drill", "ruby", "irb", "lsp", "gems", "up", "vscode", "mspec_opal", "mspec_ruby", "minitest_cruby", "minitest_node"];

function usage(status) {
  console.log("usage: node tasks/test.mjs [-R platform] [--coverage] [suite | file | directory]...");
  console.log(`suites: ${ALL.join(", ")}, mspec, minitest`);
  process.exit(status);
}

async function main(args) {
  process.chdir(ROOT);
  let platform = isBun ? "bun" : "nodejs";
  let coverage = false;
  const suites = [];
  const files = [];
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === "-h" || a === "--help") usage(0);
    else if (a === "-R" || a === "--runner") platform = args[++i];
    else if (a.startsWith("-R")) platform = a.slice(2);
    else if (a === "--coverage") coverage = true;
    else if (SUITES[a]) suites.push(a);
    else if (GROUPS[a]) suites.push(...GROUPS[a]);
    else if (existsSync(resolve(a))) files.push(relative(ROOT, resolve(a)));
    else {
      console.error(`unknown suite or file: ${a}`);
      usage(64);
    }
  }

  // --coverage: COVERAGE=true turns on --coverage in the suite drivers
  // (tasks/testing/{mspec,minitest}.mjs), and every instrumented process
  // dumps its counters into this directory at exit (opal/runtime/
  // coverage.js); npm run coverage merges the dumps and prints the table.
  if (coverage) {
    // OPAL_COVERAGE_OUTPUT may already name the directory (tasks/coverage.mjs
    // picks one per compared side); the default is tmp/coverage/current.
    const output = process.env.OPAL_COVERAGE_OUTPUT ? resolve(process.env.OPAL_COVERAGE_OUTPUT) : join(ROOT, "tmp", "coverage", "current");
    rmSync(output, { recursive: true, force: true });
    mkdirSync(output, { recursive: true });
    process.env.COVERAGE = "true";
    process.env.OPAL_COVERAGE_OUTPUT = output;
  }

  const results = [];
  const record = async (name, fn) => {
    console.log(`\n=== ${name}${platform !== "nodejs" ? ` (${platform})` : ""}`);
    const started = Date.now();
    const status = await fn();
    results.push([name, status, Date.now() - started]);
  };

  if (files.length) {
    // specs and tests found in the given files/directories
    const expanded = files.flatMap((f) => (statSync(f).isDirectory() ? glob(`${f}/**/{*_spec.rb,test_*.rb}`) : [f]));
    const specs = expanded.filter((f) => f.endsWith("_spec.rb"));
    const tests = expanded.filter((f) => !f.endsWith("_spec.rb"));
    const opalspecs = specs.filter((f) => f.startsWith("spec/opal"));
    const rubyspecs = specs.filter((f) => !f.startsWith("spec/opal"));
    const pattern = (list) => `{${list.join(",")}}`;
    if (opalspecs.length) await record("mspec_opal", () => mspec("opal", platform, { ...process.env, PATTERN: pattern(opalspecs) }));
    if (rubyspecs.length) await record("mspec_ruby", () => mspec("ruby", platform, { ...process.env, PATTERN: pattern(rubyspecs) }));
    if (tests.length) {
      const env = { ...process.env, FILES: pattern(tests) };
      await record("minitest_cruby", () => minitestCruby(platform, env));
    }
  }
  // A driver on bun (or the -R bun selection) runs the whole matrix: the
  // JS specs on bun test and the program legs on bun. Browser platforms
  // keep the Opal legs alone (the JS specs don't run in a browser).
  if (!files.length && !suites.length) suites.push(...(platform === "nodejs" || platform === "bun" ? ALL : ["mspec_opal", "mspec_ruby", "minitest_cruby"]));
  for (const name of suites) await record(name, () => SUITES[name](platform));

  console.log("\n=== summary");
  for (const [name, status, ms] of results) console.log(`${status === 0 ? "ok  " : "FAIL"} ${name.padEnd(16)} ${(ms / 1000).toFixed(1)}s`);
  return results.some(([, status]) => status !== 0) ? 1 : 0;
}

main(process.argv.slice(2)).then((status) => { process.exitCode = status; });
