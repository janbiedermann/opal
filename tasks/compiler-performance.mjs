#!/usr/bin/env node
// Measures compiler speed on the parser's benchmark corpus with the current
// checkout: benchmark/parser/bench_compiler.mjs runs in-process and reports
// the median of its warm runs per file, split into parse (the parser),
// transform (the AST passes) and codegen.
//
//   node tasks/compiler-performance.mjs
//
// The comparison against another ref is tasks/performance.mjs's job: it
// drives this checkout and a checked-out ref through the same measurements.
//
// The corpus is the one of benchmark/parser/gen_corpus.mjs (the BASELINE.md
// samples plus the synthetic stress files), written to
// tmp/compiler_performance/corpus once and shared.
import { execSync, spawnSync } from "node:child_process";
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { ROOT } from "./testing/common.mjs";

const PERF = join(ROOT, "tmp", "compiler_performance");
const CORPUS = join(PERF, "corpus");
const BENCH = join(ROOT, "benchmark", "parser", "bench_compiler.mjs");
const GEN_CORPUS = join(ROOT, "benchmark", "parser", "gen_corpus.mjs");

const STAGES = ["parse", "transform", "codegen", "total"];
const ms = (n) => `${n.toFixed(2).padStart(8)} ms`;

// Runs bench_compiler.mjs on the corpus and reads back its markdown table.
function measure() {
  console.log("\n* Compiling the corpus...");
  const result = spawnSync(process.execPath, [BENCH, CORPUS], { cwd: ROOT, encoding: "utf8" });
  if (result.status !== 0) throw new Error(`bench_compiler.mjs failed:\n${result.stderr}`);

  const files = {};
  for (const line of result.stdout.split("\n")) {
    if (!line.startsWith("| ") || line.startsWith("| file") || line.startsWith("|---")) continue;
    const cells = line.split("|").slice(1, -1).map((c) => c.trim());
    if (cells.length !== 7) throw new Error(`unexpected bench_compiler.mjs line: ${line}`);
    const [name, bytes, ...times] = cells;
    files[name] = { bytes: Number(bytes), stages: Object.fromEntries(STAGES.map((s, i) => [s, Number(times[i])])) };
    for (const stage of STAGES) {
      if (!Number.isFinite(files[name].stages[stage])) throw new Error(`bench_compiler.mjs failed on ${name}`);
    }
  }
  return files;
}

const sum = (files, stage) => Object.values(files).reduce((a, f) => a + f.stages[stage], 0);

function report(files) {
  console.log("\n=== Summary ===");
  for (const name of Object.keys(files)) {
    const f = files[name];
    console.log(`${name.padStart(26)}: ${String(f.bytes).padStart(9)} B, parse ${ms(f.stages.parse)}, transform ${ms(f.stages.transform)}, codegen ${ms(f.stages.codegen)}, total ${ms(f.stages.total)}`);
  }
  for (const stage of STAGES) console.log(`${("all files " + stage)}`.padStart(26) + `: ${ms(sum(files, stage))}`);
}

mkdirSync(CORPUS, { recursive: true });
execSync(`node ${GEN_CORPUS} ${CORPUS}`, { cwd: ROOT, stdio: "inherit", shell: true });
report(measure());
