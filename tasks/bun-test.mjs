#!/usr/bin/env node
// Runs the JS specs on Bun (tasks/bun-test.mjs). Node.js stays the reference
// engine (tasks/test.mjs); this is the compatibility leg for the engine-
// neutral specs: everything under spec/lib except vscode/test, whose
// extension shims keep it Node-only. The executable is BUN_EXE (else bun in
// the PATH); --timeout 20000 because bun's per-test default is 5s, too tight
// for the process-spawning specs (drill, lsp, gems, up). The positional
// filters are ROOT-anchored absolute paths: bun test's filters are plain
// substrings of the discovered paths, so a bare directory name would also
// match the gitignored scratch worktrees under tmp/.
import { spawnSync } from "node:child_process";
import { resolve } from "node:path";
import { bunVersionOk, MIN_BUN_VERSION } from "../lib/opal/compiler/cli/exe_compiler.mjs";
import { glob } from "./testing/glob.mjs";
import { ROOT } from "./testing/common.mjs";

const exe = process.env.BUN_EXE || "bun";
const probe = spawnSync(exe, ["--version"], { encoding: "utf8" });
if (probe.status !== 0) {
  console.error(process.env.BUN_EXE
    ? `bun-test: ${process.env.BUN_EXE} (from BUN_EXE) not found`
    : "bun-test: Please install Bun to be able to run the JS specs on it.");
  process.exit(69);
}
const version = (probe.stdout.match(/\d+\.\d+(\.\d+)?/) || [])[0];
if (version && !bunVersionOk(version)) {
  console.error(`bun-test: ${exe} answers Bun ${version}, but Bun ${MIN_BUN_VERSION} or newer is required`);
  process.exit(69);
}

const groups = ["parser", "compiler", "drill", "ruby", "irb", "lsp", "gems", "up"];
const files = groups.flatMap((group) => glob(`spec/lib/${group}/**/*.test.mjs`)).map((file) => resolve(ROOT, file));

// (an explicitly set BUN_EXE is made absolute, so the drill specs reach a
// real Bun through it; with bun found in the PATH the specs' own lookup
// covers them, and no BUN_EXE is better than a wrong one)
const env = process.env.BUN_EXE ? { ...process.env, BUN_EXE: resolve(ROOT, process.env.BUN_EXE) } : process.env;
const result = spawnSync(exe, ["test", "--timeout", "20000", ...files], { cwd: ROOT, stdio: "inherit", env });
process.exitCode = result.status === null ? 1 : result.status;
