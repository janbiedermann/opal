#!/usr/bin/env node
// Tracks the performance of the toolchain and of the corelib: measures the
// current checkout, and with a ref to compare against, measures that ref too
// and prints the comparison.
//
//   node tasks/performance.mjs             # only the current checkout
//   node tasks/performance.mjs <ref>       # compared with <ref>
//   GIT_BASE_REF=branch node tasks/performance.mjs   # the CI form
//
// What gets measured on a checkout:
//   * the parser:  benchmark/parser/bench_parser.mjs, warm in-process parses
//     of the corpus written by benchmark/parser/gen_corpus.mjs
//   * the compiler: benchmark/parser/bench_compiler.mjs on the same corpus,
//     split into parse / transform / codegen / total
//   * the corelib: every benchmark/corelib/*-performance.rb, run with
//     exe/drill (a ref without drill skips these, an older ref's benches are
//     found at benchmark/ top level); the environment (METHODS/SIZES/LENGTHS)
//     narrows them, and both sides then run the same narrowed grid
//
// The corpus is generated once with the current gen_corpus.mjs and shared by
// both measurements. The previous ref is checked out with its own task and
// bench scripts (--recurse-submodules, like tasks/codesize.mjs), rebuilt and
// measured there, then the checkout is restored.
//
// Times more than 5% slower are reported as failures (informative). Only the
// totals of a measurement fail the run: the individual lines are noisy and
// only marked "slower".
import { execSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { ROOT } from "./testing/common.mjs";

const PERF = join(ROOT, "tmp", "performance");
const CORPUS = join(PERF, "corpus");

const THRESHOLD = 5;
const failures = [];
const sh = (cmd, options = {}) => execSync(cmd, { cwd: ROOT, stdio: "inherit", shell: true, ...options });
const ms = (n) => `${n.toFixed(2).padStart(8)} ms`;
const ns = (n) => `${n.toFixed(1).padStart(9)} ns`;

function resolveRef(ref) {
  for (const candidate of [ref, `origin/${ref}`]) {
    if (spawnSync("git", ["rev-parse", "--verify", "-q", candidate], { cwd: ROOT }).status === 0) return candidate;
  }
  return null;
}

class Value {
  constructor(value) {
    this.value = value;
  }

  compareTo(previous, name, strict, fmt) {
    const change = (100 * (this.value - previous.value)) / previous.value;
    const slower = change > THRESHOLD;
    console.log(`${name.padStart(34)}: ${fmt(previous.value)} -> ${fmt(this.value)} (change: ${change >= 0 ? "+" : ""}${change.toFixed(2)}%)${slower ? (strict ? "  FAIL" : "  slower") : ""}`);
    if (slower && strict) failures.push(`${name} took more than ${THRESHOLD}% longer`);
  }
}

// The markdown tables of the parser and compiler benches: | name | ... |
function markdownRows(text) {
  const rows = [];
  for (const line of text.split("\n")) {
    if (!line.startsWith("|") || line.startsWith("|---") || /^\| file \|/.test(line)) continue;
    rows.push(line.split("|").slice(1, -1).map((c) => c.trim()));
  }
  return rows;
}

// bench_parser.mjs: { file: parse_ms }
function benchParser() {
  const result = spawnSync(`node benchmark/parser/bench_parser.mjs ${CORPUS}`, { cwd: ROOT, shell: true, encoding: "utf8", maxBuffer: 1 << 28 });
  if (result.status !== 0) throw new Error(`bench_parser.mjs failed:\n${result.stderr}`);
  const times = {};
  for (const cells of markdownRows(result.stdout)) {
    if (cells.length !== 3) continue;
    times[cells[0]] = Number(cells[2]);
  }
  return times;
}

// bench_compiler.mjs: { "<file> <stage>": ms }
const COMPILER_STAGES = ["parse", "transform", "codegen", "total"];
const UNITS = { parser: ms, compiler: ms, string: ns, array: ns, hash: ns };
function benchCompiler() {
  const result = spawnSync(`node benchmark/parser/bench_compiler.mjs ${CORPUS}`, { cwd: ROOT, shell: true, encoding: "utf8", maxBuffer: 1 << 28 });
  if (result.status !== 0) throw new Error(`bench_compiler.mjs failed:\n${result.stderr}`);
  const times = {};
  for (const cells of markdownRows(result.stdout)) {
    if (cells.length !== 7) continue;
    const [name, , ...stages] = cells;
    COMPILER_STAGES.forEach((stage, i) => {
      times[`${name} ${stage}`] = Number(stages[i]);
    });
  }
  return times;
}

// The corelib benches print grouped tables:
//   group name, then "method <size> <size>", then "<method> <ns> <ns>" rows.
// Returns { "<group> <method> <size>N": ns }.
function benchCorelib(file) {
  const result = spawnSync(`node exe/drill --no-cache ${file}`, { cwd: ROOT, shell: true, encoding: "utf8", maxBuffer: 1 << 28 });
  if (result.status !== 0) throw new Error(`${file} failed:\n${result.stderr}`);
  const times = {};
  let group = null, sizes = null;
  for (const line of result.stdout.split("\n")) {
    const cells = line.trim().split(/\s+/);
    if (cells[0] === "method") {
      sizes = cells.slice(1);
    } else if (/^----/.test(line.trim())) {
      // the separator row
    } else if (line.trim().endsWith(":") && !/^\d/.test(cells[cells.length - 1])) {
      // a group heading (every bench prints it with a trailing colon);
      // the key keeps the old colon-free spelling
      group = line.trim().replace(/:$/, "");
    } else if (cells.every((c) => !Number.isFinite(Number(c))) &&
        (!sizes || cells.length !== sizes.length + 1)) {
      // an old checkout's heading: all words, and not shaped like a case
      // row (a name plus one cell per size column)
      group = line.trim();
    } else if (sizes && cells.length >= 2 && !Number.isFinite(Number(cells[cells.length - 1]))) {
      // a case row whose measured cells are n/a (the method does not apply
      // to this receiver group): skip it, it is not a heading
    } else if (group && sizes && cells.length >= sizes.length + 1 && cells.slice(-sizes.length).every((c) => Number.isFinite(Number(c)))) {
      // the case name may be several words ("literal object small"); the
      // measured values are the last cells.length cells
      const name = cells.slice(0, cells.length - sizes.length).join(" ");
      cells.slice(-sizes.length).forEach((value, i) => {
        times[`${group} ${name} ${sizes[i]}`] = Number(value);
      });
    }
  }
  return times;
}

// What this checkout can measure, and the benches that measure it.
function measurements() {
  const list = [];
  if (existsSync(join(ROOT, "benchmark/parser/bench_parser.mjs"))) list.push({ name: "parser", format: ms, bench: benchParser });
  if (existsSync(join(ROOT, "benchmark/parser/bench_compiler.mjs"))) list.push({ name: "compiler", format: ms, bench: benchCompiler });
  const drillEra = existsSync(join(ROOT, "tasks/drill.mjs"));
  if (drillEra) {
    sh("node tasks/drill.mjs"); // drill is a build output: (re)build it from this checkout
    // the corelib benches live in benchmark/corelib; refs from before that
    // directory keep them at benchmark/ top level
    const dir = existsSync(join(ROOT, "benchmark", "corelib")) ? "benchmark/corelib" : "benchmark";
    const files = readdirSync(join(ROOT, dir), { encoding: "utf8" })
      .filter((f) => f.endsWith("-performance.rb")).sort();
    for (const file of files) {
      list.push({ name: file.replace("-performance.rb", ""), format: ns, bench: () => benchCorelib(`${dir}/${file}`) });
    }
  } else {
    console.log("* No tasks/drill.mjs in this checkout: the corelib benchmarks are skipped.");
  }
  return list;
}

// { measurement name: { key: value } }, measured with this checkout's scripts.
function measure(label) {
  console.log(`\n* Benchmarking ${label}...`);
  const result = {};
  for (const m of measurements()) {
    try {
      result[m.name] = m.bench();
    } catch (err) {
      console.log(`! ${m.name}: ${err.message.split("\n")[0]}`);
    }
  }
  return result;
}

function report(current) {
  console.log("\n=== Summary ===");
  for (const name of Object.keys(current)) {
    console.log(`\n${name}:`);
    for (const key of Object.keys(current[name])) {
      console.log(`  ${key.padStart(32)}: ${current[name][key].toFixed(2)}`);
    }
  }
}

function compare(current, previous) {
  console.log("\n=== Summary ===");
  for (const name of [...new Set([...Object.keys(current), ...Object.keys(previous)])]) {
    const fmt = UNITS[name] || ns; // corelib benches all report ns
    if (!Object.keys(current[name] || {}).length || !Object.keys(previous[name] || {}).length) {
      console.log(`\nComparison of ${name}:\n  measured on neither or only one of the checkouts (missing files, or METHODS/SIZES/LENGTHS narrowed the grid to nothing)`);
      continue;
    }
    console.log(`\nComparison of ${name}:`);
    const keys = [...new Set([...Object.keys(current[name]), ...Object.keys(previous[name])])];
    for (const key of keys) {
      if (!(key in current[name]) || !(key in previous[name])) continue;
      new Value(current[name][key]).compareTo(new Value(previous[name][key]), key, false, fmt);
    }
    const sum = (side) => keys.reduce((a, k) => a + (side[k] ?? 0), 0);
    new Value(sum(current[name])).compareTo(new Value(sum(previous[name])), `all ${name} total`, true, fmt);
    console.log("");
  }
}

function failReport() {
  if (!failures.length) return 0;
  console.log("--- Failures ---");
  for (const f of failures) console.log(` - ${f}`);
  console.log("\nThis run failed - some timing checks did not pass.");
  console.log("The CI matrix gates on this task, so it fails the build there; locally it");
  console.log("may be worth rerunning the task, rebasing the branch, or consulting those");
  console.log("results with a pull request reviewer.");
  return 1;
}

function main() {
  const requested = process.argv.slice(2).find((a) => !a.startsWith("-")) || process.env.GIT_BASE_REF;
  mkdirSync(CORPUS, { recursive: true });
  sh(`node benchmark/parser/gen_corpus.mjs ${CORPUS}`);

  const thisRef = execSync("git describe --tags --always", { cwd: ROOT, encoding: "utf8" }).trim();
  const current = measure("current");
  if (!requested) {
    report(current);
    return 0;
  }

  const ref = resolveRef(requested);
  if (!ref) {
    console.log(`The ref ${requested} is not available in this checkout (fetch the history,`);
    console.log("for example with fetch-depth 0).");
    return 1;
  }

  let previous;
  sh(`git checkout --recurse-submodules ${ref}`);
  try {
    sh("npm install > /dev/null 2>&1");
    previous = measure(`previous (${ref})`);
  } finally {
    sh("git checkout --recurse-submodules -");
  }

  console.log(`\nBenchmark summary between (previous) ${ref} and (current) ${thisRef}:`);
  compare(current, previous);
  return failReport();
}

process.exitCode = main();
