#!/usr/bin/env node
// Benchmarks Opal (formerly done with the benchmark-driver gem).
//
//   node tasks/bench.mjs run [-R runner]... [--ruby] [files...]
//   node tasks/bench.mjs report [result files...]
//   node tasks/bench.mjs ips [files...]   (needs BENCHMARK_IPS_LIB, below)
//   node tasks/bench.mjs clear
//
// `run` times the benchmarks (default: the list in benchmark/benchmarks) on
// the given runners (default nodejs; --ruby also runs them with the `ruby`
// on PATH) and writes the results to tmp/bench/<n>_<label>.txt. A
// benchmark is a Ruby script (timed as a whole) or a benchmark-driver YAML
// file (prelude, benchmark, loop_count). `report` compares result files,
// the first one being the base.
//
// `ips` runs benchmark-ips/bm_*.rb (or FILE / the given files) with the
// benchmark-ips library, which isn't part of Opal: set BENCHMARK_IPS_LIB to
// the lib directory of a benchmark-ips checkout or gem.
import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync, rmSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import { basename, extname, join, relative } from "node:path";
import { glob } from "./testing/glob.mjs";
import { ROOT, DRILL_EXE, ensureDrill } from "./testing/common.mjs";
import { VERSION } from "../lib/opal/compiler/version.mjs";

const require = createRequire(import.meta.url);
const BENCH_DIR = join(ROOT, "tmp", "bench");
const RUNNER_REQUIRES = {
  // opal-parser: the code-gen benchmarks (bm_dispatch_code_gen*, vm_eval,
  // vm_cvar, vm_iclass_super) compile Ruby at run time; boot cost sits
  // outside the timed BENCH window.
  nodejs: ["-rnodejs/file", "-ropal-parser"],
  chrome: ["-rheadless_browser/base", "-rheadless_browser/file"],
  firefox: ["-rheadless_browser/base", "-rheadless_browser/file"],
};

// [{ name, prelude, script, loopCount }] of a benchmark file
function benchmarksIn(file) {
  const source = readFileSync(join(ROOT, file), "utf8");
  if (extname(file) !== ".yml") return [{ name: basename(file, ".rb"), prelude: "", script: source, loopCount: 1 }];
  const yaml = require(join(ROOT, "stdlib", "js-yaml-3-6-1.js")); // the benchmark-driver YAML, vendored for stdlib/yaml.rb
  const spec = yaml.safeLoad(source);
  // loop_count may be the YAML 1.1 underscore form (20_000_000) and vendored
  // js-yaml hands it back as a string; the "BENCH <name> <s> <loops>" line's
  // parser wants an integer.
  const loopCount = parseInt(String(spec.loop_count ?? 1).replace(/_/g, ""), 10) || 1;
  let entries = spec.benchmark;
  if (typeof entries === "string") entries = { [basename(file, ".yml")]: entries };
  if (Array.isArray(entries)) entries = Object.fromEntries(entries.map((e) => (typeof e === "string" ? [e, e] : [e.name, e.script])));
  return Object.entries(entries).map(([name, script]) => ({ name, prelude: spec.prelude || "", script: String(script), loopCount }));
}

// A Ruby program timing the benchmarks; prints "BENCH <name> <seconds> <loops>".
// One benchmark in a file (every .rb script) runs bare at top level, as it
// would under MRI: its class/method definitions, `undef`s and output
// redefinitions (so_fannkuch's swallowed puts, so_binary_trees' undef of it,
// the class-defining bm_dispatch_*/bm_constant_* files) all work, and the
// BENCH line survives them because $stdout.write is out of their reach.
// Multiple benchmarks in one file (benchmark-driver YAML entries) need
// separate scopes, so those get top-level lambdas: legal for definitions
// unlike a def body (OpalSyntaxError), and those snippets don't undef.
// The %x{} bodies in the sources are JavaScript and the files carry no magic
// comment, so the generated script opts backtick_javascript in; the BENCH
// line starts with a newline so binary-output benchmarks (so_mandelbrot's
// PGM image) can't glue it onto their last line.
function program(benchmarks) {
  const timed = (b) => b.loopCount === 1 ? b.script : `${b.loopCount}.times do |__bmdv_i|\n${b.script}\nend`;
  const benchLine = (b) => `$stdout.write "\\nBENCH #{${JSON.stringify(b.name)}} #{Process.clock_gettime(Process::CLOCK_MONOTONIC) - __t} ${b.loopCount}\\n"`;
  const body = benchmarks.length === 1
    ? `${benchmarks[0].prelude}\n__t = Process.clock_gettime(Process::CLOCK_MONOTONIC)\n${timed(benchmarks[0])}\n${benchLine(benchmarks[0])}`
    : benchmarks.map((b) => `
-> {
${b.prelude}
__t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
${timed(b)}
${benchLine(b)}
}.call
`).join("\n");
  return "# backtick_javascript: true\n" + body;
}

function runBenchmarks(file, engine) {
  let benchmarks = benchmarksIn(file);
  if (engine === "ruby") {
    // To MRI a %x{} body is a shell command, not JavaScript: the
    // x-string benchmarks (bm_call_overhead's js_funcall ran one
    // `sh -c testing(...)` per iteration) cannot run there at all.
    // Catch both spellings: backticks and %x{}/%x[].
    const xString = /(`|%x[[({<])/;
    const runnable = benchmarks.filter((b) => !xString.test(`${b.prelude}\n${b.script}`));
    if (runnable.length < benchmarks.length)
      process.stderr.write(`Skipping ${benchmarks.length - runnable.length} benchmark(s) with Opal x-strings on ruby: ${file}\n`);
    benchmarks = runnable;
    if (!benchmarks.length) return [];
  }
  mkdirSync(BENCH_DIR, { recursive: true });
  const script = join(BENCH_DIR, "script.rb");
  writeFileSync(script, program(benchmarks));
  ensureDrill(); // exe/drill runs the benchmarks (exe/opal only compiles now)
  const cmd = engine === "ruby"
    ? ["ruby", [script]]
    : [process.execPath, [DRILL_EXE, `-R${engine}`, ...(RUNNER_REQUIRES[engine] || []), "--no-source-map", "--dynamic-require", "ignore", "--missing-require", "ignore", script]];
  const result = spawnSync(cmd[0], cmd[1], { cwd: ROOT, encoding: "utf8", maxBuffer: 1 << 28 });
  const out = (result.stdout || "") + (result.stderr || "");
  const results = [...out.matchAll(/^BENCH (.+) (\S+) (\d+)$/gm)].map((m) => ({ name: m[1], seconds: parseFloat(m[2]), loops: parseInt(m[3], 10) }));
  if (results.length < benchmarks.length) {
    const lines = out.split("\n");
    const shown = lines.length > 20 ? [...lines.slice(0, 10), "  ...", ...lines.slice(-10)] : lines;
    process.stderr.write(`ERROR in ${file} (${engine}):\n${shown.join("\n")}\n`);
  }
  return results;
}

function nextReport(label) {
  mkdirSync(BENCH_DIR, { recursive: true });
  const index = Math.max(0, ...readdirSync(BENCH_DIR).map((f) => parseInt(f, 10)).filter((n) => !Number.isNaN(n))) + 1;
  return join(BENCH_DIR, `${index}_${label.replaceAll(".", "-")}.txt`);
}

function run(args) {
  const engines = [];
  const files = [];
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "-R") engines.push(args[++i]);
    else if (args[i].startsWith("-R")) engines.push(args[i].slice(2));
    else if (args[i] === "--ruby") engines.push("ruby");
    else files.push(...(args[i].includes("*") ? glob(args[i]) : [args[i]]));
  }
  if (engines.length === 0) engines.push("nodejs");
  const list = files.length ? files : readFileSync(join(ROOT, "benchmark", "benchmarks"), "utf8").split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#"));
  for (const engine of engines) {
    const label = engine === "ruby" ? `ruby-${spawnSync("ruby", ["-e", "print RUBY_VERSION"], { encoding: "utf8" }).stdout}` : `opal-${engine}-${VERSION}`;
    const report = nextReport(label);
    const lines = [];
    for (const file of list) {
      if (!existsSync(join(ROOT, file))) {
        process.stderr.write(`Error: ${file} does not exist!\n`);
        continue;
      }
      process.stderr.write(`Benchmarking ${file} on ${engine}...\n`);
      for (const r of runBenchmarks(file, engine)) {
        const line = `${r.name} ${(r.loops / r.seconds).toFixed(3)} i/s - ${r.loops} times in ${r.seconds.toFixed(6)}s`;
        console.log(line);
        lines.push(line);
      }
    }
    writeFileSync(report, lines.join("\n") + "\n");
    process.stderr.write(`Results written to ${relative(ROOT, report)}\n`);
  }
}

function report(args) {
  // tmp/bench/*.txt from `run`, tmp/bench/SpecN from MSpec's BM mode
  const files = args.length ? args.map((f) => (existsSync(f) ? f : join(BENCH_DIR, f))) : readdirSync(BENCH_DIR).filter((f) => f.endsWith(".txt") || /^Spec\d+$/.test(f)).map((f) => join(BENCH_DIR, f));
  const reports = files.map((file) => {
    const results = new Map();
    for (const line of readFileSync(file, "utf8").split("\n")) {
      // "<name> <n> i/s ..." from `run`, "<name> <seconds>" from MSpec
      const m = /^(\S+)\s+([\d.]+)( i\/s)?/.exec(line);
      if (m) results.set(m[1], { value: parseFloat(m[2]), unit: m[3] ? "i/s" : "s" });
    }
    return { name: basename(file, ".txt"), results };
  });
  if (reports.length === 0) return console.log("no results in tmp/bench");
  const [base] = reports;
  const names = [...new Set(reports.flatMap((r) => [...r.results.keys()]))];
  console.log(`Base: ${base.name}`);
  const rows = [["Benchmark", ...reports.map((r) => r.name)]];
  for (const name of names) {
    rows.push([name, ...reports.map((r) => {
      const result = r.results.get(name);
      if (result === undefined) return "";
      const baseResult = base.results.get(name);
      const change = baseResult ? ((result.value / baseResult.value) - 1) * 100 : 0;
      const delta = r !== base && baseResult && baseResult.unit === result.unit ? `${`${change >= 0 ? "+" : ""}${change.toFixed(2)}`.padStart(8)}% ` : "";
      return `${delta}${result.value.toFixed(3)} ${result.unit}`;
    })]);
  }
  const widths = rows[0].map((_, i) => Math.max(...rows.map((row) => row[i].length)));
  for (const row of rows) console.log(row.map((cell, i) => (i === 0 ? cell.padEnd(widths[i]) : cell.padStart(widths[i]))).join("  "));
}

function ips(args) {
  const lib = process.env.BENCHMARK_IPS_LIB;
  if (!lib) throw new Error("set BENCHMARK_IPS_LIB to the lib directory of benchmark-ips (https://github.com/evanphx/benchmark-ips)");
  const files = args.length ? args : glob(process.env.FILE || "benchmark-ips/bm_*.rb");
  if (files.length === 0) throw new Error("no files provided");
  console.log(`=== Files: ${files.join(", ")}`);
  ensureDrill();
  for (const file of files) {
    const result = spawnSync(process.execPath, [DRILL_EXE, "--dynamic-require", "ignore", "--missing-require", "ignore", "-ropal/platform", `-I${lib}`, "-rbenchmark/ips", "-A", file], { cwd: ROOT, stdio: "inherit" });
    if (result.status !== 0) return result.status;
  }
  return 0;
}

const [command, ...args] = process.argv.slice(2);
const commands = { run, report, ips, clear: () => rmSync(BENCH_DIR, { recursive: true, force: true }) };
if (!commands[command]) {
  console.log("usage: node tasks/bench.mjs run [-R runner]... [--ruby] [files...] | report [files...] | ips [files...] | clear");
  process.exitCode = command ? 64 : 0;
} else {
  const status = commands[command](args);
  if (typeof status === "number") process.exitCode = status;
}
