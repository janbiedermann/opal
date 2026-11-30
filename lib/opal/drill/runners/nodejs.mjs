// Runs the program with Node.js (lib/opal/cli_runners/nodejs.rb).
import { delimiter, join } from "node:path";
import { systemRunner, shellwords } from "./system.mjs";
import { drillHome } from "../paths.mjs";

// NODE_PATH with stdlib's node_modules in it - the npm packages a program
// may require. Without a tree (a standalone exe/drill.exe) the program
// answers its npm requires from its own cwd and the inherited NODE_PATH.
export function nodeModules() {
  const paths = (process.env.NODE_PATH || "").split(delimiter).filter(Boolean);
  const home = drillHome();
  if (home) {
    const stdlibModules = join(home, "stdlib", "nodejs", "node_modules");
    if (!paths.includes(stdlibModules)) paths.push(stdlibModules);
  }
  return paths.join(delimiter);
}

export function nodejs(data) {
  const home = drillHome();
  // NODE_PATH and the source-map shim come from the tree beside the exe:
  // both are passed explicitly, and node --require fails hard on a path a
  // standalone exe can't have. (OPAL_HOME named this checkout for the gem
  // port's older synchronous transport; the async client's platform seam
  // needs no path, so the export is gone.)
  const env = {};
  if (home) {
    env.NODE_PATH = nodeModules();
  }
  data.options = { ...(data.options || {}), env };
  const argv = [...(data.argv || [])];
  if (argv.length) argv.unshift("--");
  const opts = shellwords(process.env.NODE_OPTS);
  const exe = process.env.NODE_EXE || "node";
  const program_name = data.programName ?? (argv.length ? argv.find((a) => a !== "--") : null);
  // ($0 stamping rides the environment, not the generated source: a prepended
  // line would shift every source-map position, and the runner's stack frames
  // and backtrace specs depend on those.)
  if (program_name)
    data = { ...data, options: { ...data.options, env: { ...(data.options?.env || {}), OPAL_PROGRAM_NAME: program_name } } };
  return systemRunner(data, (path) => {
    const args = [exe];
    if (home) args.push("--require", join(home, "lib", "opal", "dependencies", "source-map-support-node"));
    args.push(...opts, path, ...argv);
    if (process.env.NODE_FLAME) args.unshift("0x", "--");
    return args;
  }, { missing: process.env.NODE_EXE ? `${process.env.NODE_EXE} (from NODE_EXE) not found` : "Please install Node.js to be able to run Opal scripts." });
}
