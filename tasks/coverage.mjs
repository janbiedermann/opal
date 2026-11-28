#!/usr/bin/env node
// Line coverage of the measured tree, read from the dumps an instrumented
// test run leaves behind (opal/runtime/coverage.js writes one
// dump-<pid>.json per process when --coverage runs with
// OPAL_COVERAGE_OUTPUT set; tasks/test.mjs --coverage arranges both).
//
//   npm run coverage                # only the current checkout
//   npm run coverage -- <ref>       # compared with <ref>
//   GIT_BASE_REF=master npm run coverage   # the CI form
//
// The suites run on Node.js (mspec_opal, mspec_ruby, minitest_cruby,
// minitest_node) with one pinned seed, so a comparison sees the same
// example order and selection on both sides. With a ref given, the
// suites run again with that ref checked out (a clean working tree is
// required, as with tasks/codesize.mjs). Percentages are covered lines /
// registered statement lines, per group; the measured groups' percentages
// may not go down: any drop fails the run, and a group the ref had is a
// failure when it is gone. The spec/test/examples/benchmark groups run and
// are reported, but never gate: they are the measuring stick, not the
// measured. The machine-readable result is tmp/coverage/<label>/report.json.
import { execSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { ROOT } from "./testing/common.mjs";

const COVERAGE = join(ROOT, "tmp", "coverage");

// The suites the drill-driven test matrix can run instrumented; the
// spec/lib/* node-test suites spawn exes and land with the coverage-built
// exes (COVERAGE.md phase 6).
const SUITES = ["mspec_opal", "mspec_ruby", "minitest_cruby", "minitest_node"];

// One seed for both sides of a comparison: the selection and example order
// must match, or the percentages drift.
const SEED = process.env.RANDOM_SEED || "4242";

// The gate holds for the measured groups; the rest is reported for
// context. Prefixes match repository-relative paths, first match wins.
const GROUPS = [
  { name: "corelib", prefix: "opal/corelib/", gate: true },
  { name: "runtime", prefix: "opal/runtime/", gate: true },
  { name: "stdlib", prefix: "stdlib/", gate: true },
  { name: "lib", prefix: "lib/", gate: true },
  { name: "spec", prefix: "spec/", gate: false },
  { name: "test", prefix: "test/", gate: false },
  { name: "examples", prefix: "examples/", gate: false },
  { name: "benchmark", prefix: "benchmark/", gate: false },
];

const failures = [];

// Merge every dump of one run side: one file can be executed by several
// processes (mspec spawns probes through RUBY_EXE), and one process can
// register it once, so the merge sums hit counts per line and unions the
// registered-line sets.
export function mergeDumps(dir) {
  const merged = new Map();
  let dumps = 0;
  for (const name of existsSync(dir) ? readdirSync(dir) : []) {
    if (!name.endsWith(".json")) continue;
    const data = JSON.parse(readFileSync(join(dir, name), "utf8"));
    dumps += 1;
    for (const [path, entry] of Object.entries(data)) {
      const rel = path.startsWith(ROOT + "/") ? path.slice(ROOT.length + 1) : path;
      let file = merged.get(rel);
      if (!file) merged.set(rel, file = { lines: new Set(), hits: new Map() });
      for (const line of entry.lines) file.lines.add(line);
      for (let line = 0; line < entry.hits.length; line++) {
        if (entry.hits[line] > 0) file.hits.set(line, (file.hits.get(line) ?? 0) + entry.hits[line]);
      }
    }
  }
  const files = new Map();
  for (const [rel, file] of merged) {
    let covered = 0;
    for (const line of file.lines) if ((file.hits.get(line) ?? 0) > 0) covered += 1;
    files.set(rel, { covered, registered: file.lines.size });
  }
  return { dumps, files };
}

export function groupOf(rel) {
  for (const group of GROUPS) if (rel.startsWith(group.prefix)) return group;
  return { name: "other", prefix: null, gate: false };
}

// Per-group sums over the merged dumps.
export function groupStats(merged) {
  const groups = new Map();
  for (const [rel, file] of merged.files) {
    const group = groupOf(rel);
    let stats = groups.get(group.name);
    if (!stats) groups.set(group.name, stats = { covered: 0, registered: 0, gate: group.gate, files: new Map() });
    stats.covered += file.covered;
    stats.registered += file.registered;
    stats.files.set(rel, file);
  }
  return { dumps: merged.dumps, groups };
}

const pct = (stats) => stats.registered > 0 ? (100 * stats.covered) / stats.registered : null;

// The gate: no measured group may lose percentage against the ref, and a
// group the ref covered must still be there. Percentages are pinned (same
// seed, same selection), so there is no slack; if runs ever drift, raise
// the constant - an env knob would gut the gate.
const EPSILON = 0;

export function compareStats(current, previous) {
  const failures = [];
  const regressions = [];
  for (const [name, prev] of previous.groups) {
    if (!prev.gate || prev.registered === 0) continue;
    const cur = current.groups.get(name);
    if (!cur || cur.registered === 0) {
      failures.push(`${name}: the ref measured ${prev.registered} lines, this run measured none`);
      continue;
    }
    const drop = pct(prev) - pct(cur);
    if (drop > EPSILON) {
      failures.push(`${name}: ${pct(prev).toFixed(2)}% -> ${pct(cur).toFixed(2)}% (-${drop.toFixed(2)} pp)`);
      for (const [rel, file] of prev.files) {
        const curFile = cur.files.get(rel);
        if (!curFile || curFile.covered < file.covered) {
          regressions.push({ group: name, rel, lost: file.covered - (curFile ? curFile.covered : 0) });
        }
      }
    }
  }
  regressions.sort((a, b) => b.lost - a.lost);
  return { failures, regressions: regressions.slice(0, 10) };
}

function line(name, current, previous) {
  const cur = pct(current);
  if (!previous) {
    console.log(`${name.padStart(10)}: ${cur === null ? "      n/a" : `${cur.toFixed(2).padStart(7)}%`} (${current.covered}/${current.registered})`);
    return;
  }
  const prev = pct(previous);
  let tail;
  if (cur === null || prev === null) tail = "";
  else {
    const change = cur - prev;
    tail = `  (${change >= 0 ? "+" : ""}${change.toFixed(2)} pp)`;
  }
  console.log(`${name.padStart(10)}: ${prev === null ? "      n/a" : `${prev.toFixed(2).padStart(7)}%`} (${previous.covered}/${previous.registered}) -> ` +
    `${cur === null ? "      n/a" : `${cur.toFixed(2).padStart(7)}%`} (${current.covered}/${current.registered})${tail}`);
}

function printTable(current, previous) {
  for (const { name } of GROUPS) {
    if (!current.groups.has(name) && !(previous && previous.groups.has(name))) continue;
    line(name, current.groups.get(name) ?? { covered: 0, registered: 0 }, previous && previous.groups.get(name));
  }
  if (current.groups.has("other")) {
    line("other", current.groups.get("other"), previous && previous.groups.get("other"));
  }
}

function writeReport(label, stats) {
  const out = { label, seed: SEED, groups: {}, files: {} };
  for (const [name, group] of stats.groups) {
    out.groups[name] = { covered: group.covered, registered: group.registered, gate: group.gate };
    for (const [rel, file] of group.files) out.files[rel] = file;
  }
  writeFileSync(join(COVERAGE, label, "report.json"), JSON.stringify(out, null, 1) + "\n");
}

// Runs the instrumented suites into tmp/coverage/<label>/ and merges the
// dumps. The suite drivers (tasks/testing/{mspec,minitest}.mjs) turn
// COVERAGE/OPAL_COVERAGE_OUTPUT from the environment into --coverage.
async function measure(label) {
  const dir = join(COVERAGE, label);
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  console.log(`\n* Running ${SUITES.join(", ")} with coverage (seed ${SEED})...`);
  const status = spawnSync(process.execPath, [join(ROOT, "tasks", "test.mjs"), "--coverage", ...SUITES], {
    cwd: ROOT,
    stdio: "inherit",
    env: { ...process.env, OPAL_COVERAGE_OUTPUT: dir, RANDOM_SEED: SEED },
  }).status;
  if (status !== 0) throw new Error(`the coverage suite run failed (exit ${status})`);
  const stats = groupStats(mergeDumps(dir));
  if (stats.dumps === 0) throw new Error(`no coverage dumps landed in ${dir}`);
  console.log(`(merged ${stats.dumps} dump files)`);
  writeReport(label, stats);
  return stats;
}

function resolveRef(ref) {
  for (const candidate of [ref, `origin/${ref}`]) {
    if (spawnSync("git", ["rev-parse", "--verify", "-q", candidate], { cwd: ROOT }).status === 0) return candidate;
  }
  return null;
}

const sh = (cmd) => execSync(cmd, { cwd: ROOT, stdio: "inherit" });

// A ref predating the compiler's coverage support, or the test task's
// OPAL_COVERAGE_OUTPUT seam, cannot be measured - probed without a
// checkout. CI (asking through GIT_BASE_REF) gets a warning, an explicit
// ref an error.
function refCanMeasureCoverage(ref) {
  const probe = (args) => spawnSync("git", args, { cwd: ROOT }).status === 0;
  if (!probe(["cat-file", "-e", `${ref}:lib/opal/compiler/transforms/coverage.mjs`])) return false;
  const out = spawnSync("git", ["show", `${ref}:tasks/test.mjs`], { cwd: ROOT, encoding: "utf8" }).stdout;
  return !!out && out.includes("OPAL_COVERAGE_OUTPUT");
}

async function compare(requested, explicit) {
  const ref = resolveRef(requested);
  if (!ref) {
    console.log(`The ref ${requested} is not available in this checkout (fetch the history,`);
    console.log("for example with fetch-depth 0).");
    return 1;
  }
  if (execSync("git status --porcelain --untracked-files=no", { cwd: ROOT, encoding: "utf8" }).trim()) {
    console.log("A comparison checks the working tree out to the ref: commit or stash your changes first.");
    return 1;
  }

  // Probed without a checkout first: a ref predating the feature gets
  // answered before either side pays for a suite run.
  if (!refCanMeasureCoverage(ref)) {
    console.log(`\nThe ref ${ref} predates the coverage measurement task - its suite cannot be measured.`);
    return explicit ? 1 : 0;
  }

  const thisRef = execSync("git describe --tags --always", { cwd: ROOT, encoding: "utf8" }).trim();

  // Where we started, to check back out at the end: `git checkout -` is
  // not safe here - after the detach below it restores the *last branch
  // switched from*, which is not where we were when HEAD was detached or
  // the repo had other checkouts since.
  const startBranch = spawnSync("git", ["symbolic-ref", "-q", "--short", "HEAD"], { cwd: ROOT, encoding: "utf8" }).stdout.trim();
  const startPosition = startBranch || execSync("git rev-parse HEAD", { cwd: ROOT, encoding: "utf8" }).trim();

  const current = await measure("current");

  let previous;
  sh(`git checkout --recurse-submodules ${ref}`);
  try {
    previous = await measure("previous");
  } finally {
    sh(`git checkout --recurse-submodules ${startPosition}`);
  }

  console.log("\n=== Summary ===");
  console.log(`Coverage of (previous) ${ref} vs (current) ${thisRef}:\n`);
  printTable(current, previous);

  const gate = compareStats(current, previous);
  failures.push(...gate.failures);
  if (failures.length) {
    console.log("\n--- Failures ---");
    for (const f of failures) console.log(` - ${f}`);
    if (gate.regressions.length) {
      console.log("\nMost-covered-line losses in the failed groups (covered lines lost):");
      for (const r of gate.regressions) console.log(` - ${r.group}: ${r.rel} (-${r.lost})`);
    }
    console.log("\nThis run failed - coverage did not hold against the ref.");
    console.log("The CI matrix gates on this task, so it fails the build there; a line that");
    console.log("stopped being covered is a removed or filtered spec, or deleted code: worth");
    console.log("checking with a pull request reviewer.");
    return 1;
  }
  return 0;
}

async function current() {
  const stats = await measure("current");
  console.log("\n=== Summary ===");
  printTable(stats, null);
  return 0;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const explicit = process.argv.slice(2).find((a) => !a.startsWith("-"));
  const requested = explicit || process.env.GIT_BASE_REF;
  process.exitCode = requested ? await compare(requested, !!explicit) : await current();
}
