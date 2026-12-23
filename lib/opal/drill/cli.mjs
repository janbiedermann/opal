// The `drill` runner core (exe/drill's JavaScript side; the command entry is
// the Ruby program lib/opal/exe/drill.rb). drill builds the program through
// the compiler's Program class and runs it on one of drill's runners - the
// runner registry, the runner data and the runner options are all drill's
// own, on this side of the split. The flag spellings, clusters and prefix
// abbreviations are shared with `opal` by parsing through the same machinery
// - over drill's own table (DRILL_OPTIONS), which keeps what changes the
// program and drops what shapes output.
import { parseOptions, InvalidOption, movedOption } from "../compiler/cli/options.mjs";
import { Program } from "../compiler/cli/program.mjs";
import { DRILL_OPTIONS } from "./options.mjs";
import { RUNNERS, HOST_RUNNER } from "./runners/index.mjs";
import { RunnerError } from "./runners/system.mjs";
import { builderPaths, compilerKey } from "./paths.mjs";

// exe/opal owns these; drill answers a lost one with the pointer instead of
// a bare "invalid option" (the parse itself would reject them anyway - they
// are not in DRILL_OPTIONS).
const MOVED_TO_OPAL = new Map([
  ["-c", "use exe/opal to compile"],
  ["--compile", "use exe/opal to compile"],
  ["-o", "exe/opal writes the JavaScript (-o)"],
  ["--output", "exe/opal writes the JavaScript (--output)"],
  ["-P", "exe/opal writes the source map (-P)"],
  ["--map", "exe/opal writes the source map (--map)"],
  ["--minify", "exe/opal minifies (--minify)"],
  ["--mangle", "exe/opal mangles (--mangle)"],
  ["--watch", "exe/opal recompiles on change (--watch)"],
  ["-L", "exe/opal compiles libraries only (-L)"],
  ["--library", "exe/opal compiles libraries only (--library)"],
  ["-O", "exe/opal drops the opal boot (-O)"],
  ["--no-opal", "exe/opal drops the opal boot (--no-opal)"],
  ["--dce", "exe/opal eliminates dead code (--dce)"],
  ["--compile-to-exe", "exe/opal builds a standalone application (--compile-to-exe)"],
  ["--sexp", "exe/opal shows the syntax tree (--sexp)"],
  ["--debug-source-map", "exe/opal shows the source map (--debug-source-map)"],
]);

// exe/drill: returns the process exit status (the program's own status when
// a runner ran it; sysexits codes for command problems).
export async function main(args = process.argv.slice(2), io = {}) {
  const stdout = io.stdout || process.stdout;
  const stderr = io.stderr || process.stderr;
  let parsed;
  try {
    const moved = movedOption(args, DRILL_OPTIONS, MOVED_TO_OPAL);
    if (moved) {
      stderr.write(`drill: ${moved} (-h will show drill's options)\n`);
      return 64; // EX_USAGE
    }
    let exitNow = null;
    parsed = parseOptions(args, {
      out: (s) => stdout.write(s),
      err: (s) => stderr.write(s),
      exit: (s) => { exitNow = s; throw exitNow; },
    }, DRILL_OPTIONS);
  } catch (e) {
    if (typeof e === "string") {
      stdout.write(e);
      return 0;
    }
    if (e instanceof InvalidOption) {
      stderr.write(`drill: ${e.message} (-h will show drill's options)\n`);
      return 64; // EX_USAGE
    }
    throw e;
  }

  const options = parsed.options;
  options.argv = parsed.argv;
  try {
    // The load paths and the cache key answer where the *running* drill is
    // (tree next to the exe, embedded sources, or the tree it was imported
    // from) - a bundle bakes no checkout path.
    const program = new Program({
      ...options,
      stdout,
      stderr,
      stdin: io.stdin,
      builder_paths: builderPaths(),
      compiler_key: compilerKey(),
    });
    // drill's own keys: which runner runs the program, and the bag its
    // options arrive in. The runners read the map/directory answers from
    // this data (the Builder decides the directory shape, the runner keeps
    // or drops the map); everything else the table produced belongs to
    // Program, which answers the typos.
    const runnerName = program.take("runner", HOST_RUNNER);
    const runner = RUNNERS[runnerName];
    if (!runner) throw new Error(`unknown runner: ${runnerName}`);
    const runnerOptions = {
      ...program.take("runner_options", {}),
      no_source_map: !!program.take("no_source_map", false),
      directory: !!program.directory,
    };
    program.resolveInput();
    program.checkOptions();
    await program.loadPlugins();
    const status = await runner({
      options: runnerOptions,
      output: stdout,
      argv: program.argv,
      programName: program.filename,
      builder: () => program.createBuilder(),
      err: (s) => stderr.write(s),
    });
    return status || 0;
  } catch (e) {
    if (e instanceof RunnerError) {
      stderr.write(e.message + "\n");
      return 72; // EX_OSRELMAJOR: the runner's executable is missing
    }
    throw e;
  }
}
