// Runs the program with Bun (the node-compatible engine; lib/opal/drill/
// runners/bun.mjs). Modeled on the nodejs runner: the source-map shim
// rides along (Bun takes --require as a preload, and mspec's backtrace
// specs need the shim's Error.prepareStackTrace - Bun's own mapping does
// not replace it). Differences: no NODE_PATH (Bun ignores it), and
// --no-install: Bun silently resolves unresolvable npm requires from
// its global install cache, which can run a different version than node
// finds - the flag keeps resolution as deterministic as node's (BUN_OPTS
// flags follow it, so BUN_OPTS=--install restores Bun's default).
import { join } from "node:path";
import { bunExecutable, bunTooOld, MIN_BUN_VERSION } from "../../compiler/cli/exe_compiler.mjs";
import { drillHome } from "../paths.mjs";
import { systemRunner, shellwords, RunnerError } from "./system.mjs";

export function bun(data) {
  const home = drillHome();
  const argv = [...(data.argv || [])];
  if (argv.length) argv.unshift("--");
  const opts = shellwords(process.env.BUN_OPTS);
  // a too old Bun is refused, not run with (its differences surface as
  // confusing failures far from here); an undiscovered one keeps the
  // placeholder below: the ENOENT then answers the missing message
  let exe = bunExecutable();
  if (!exe) {
    const old = bunTooOld();
    if (old) throw new RunnerError(`the bun runner needs Bun ${MIN_BUN_VERSION} or newer, but ${old.exe} answers ${old.version}`);
    exe = "bun";
  }
  // $0 stamping rides the environment, as in the nodejs runner.
  const program_name = data.programName ?? (argv.length ? argv.find((a) => a !== "--") : null);
  if (program_name)
    data = { ...data, options: { ...(data.options || {}), env: { ...(data.options?.env || {}), OPAL_PROGRAM_NAME: program_name } } };
  return systemRunner(data, (path) => {
    const args = [exe, "--no-install"];
    if (home) args.push("--require", join(home, "lib", "opal", "dependencies", "source-map-support-node"));
    args.push(...opts, path, ...argv);
    return args;
  }, { missing: process.env.BUN_EXE ? `${process.env.BUN_EXE} (from BUN_EXE) not found` : "Please install Bun to be able to run Opal scripts." });
}
