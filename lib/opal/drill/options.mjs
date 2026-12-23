// The `drill` runner CLI's option table (exe/drill). drill is not part of
// the compiler: it builds a program and runs it on a runner, so it carries
// the options that change what the program *does* (input, bundle boot,
// compiler settings, runner choice) and none of the output shaping
// (`-o -P --minify --mangle --watch -L -O --dce --compile-to-exe`) or the
// compile-time debug views (`--sexp --debug-source-map`) — those are
// `opal`'s, and drill rejects them with a pointer. Parsing is the compiler's
// machinery (clusters, attached arguments, prefix abbreviations), over this
// table. The runner choice below is drill's alone, so it is built here, not
// in the shared ENTRY table; drill's CLI composes its bag (and the shared
// --no-source-map, and directory mode) into the runner data.
import { ENTRY, choice } from "../compiler/cli/options.mjs";
import { RUNNERS, HOST_RUNNER } from "./runners/index.mjs";

const RUNNER_NAMES = Object.keys(RUNNERS);

// -R picks the runner; its own options arrive in a JSON bag
// (--runner-options) or through the one shortcut (--server-port).
const runnerOption = (key) => (o, v) => { (o.runner_options ||= {})[key] = v; };

const RUNNER = ["-R", "--runner RUNNER", "required", ["Choose the runner:", `${HOST_RUNNER} (default), ${RUNNER_NAMES.filter((r) => r !== HOST_RUNNER).join(", ")}`],
  (o, v) => { o.runner = choice(RUNNER_NAMES, "--runner")(v); }];

const SERVER_PORT = [null, "--server-port PORT", "required", ["Set the port for the server runner (default port: 3000)"],
  (o, v) => runnerOption("port")(o, parseInt(v, 10))];

const RUNNER_OPTIONS = [null, "--runner-options JSON", "required", ["Set options specific to the selected runner as a JSON string (e.g. port for server)"],
  (o, v) => { Object.assign((o.runner_options ||= {}), JSON.parse(v)); }];

export const DRILL_OPTIONS = [
  ["section", "Basic Options:"],
  ENTRY.verbose,
  ENTRY.verboseLong,
  ENTRY.debug,
  ENTRY.version,
  ENTRY.help,
  ENTRY.eval,
  ENTRY.require,
  ENTRY.plugin,
  ENTRY.include,
  ENTRY.stub,
  ENTRY.preload,
  ENTRY.gem,
  ["section", "Running Options:"],
  RUNNER,
  SERVER_PORT,
  RUNNER_OPTIONS,
  ["section", "Builder Options:"],
  ENTRY.noSourceMap,
  ENTRY.noCache,
  ENTRY.noExit,
  ["section", "Compiler Options:"],
  ENTRY.enable,
  ENTRY.useStrict,
  ENTRY.esm,
  ENTRY.directory,
  ENTRY.arityCheck,
  ENTRY.dynamicRequire,
  ENTRY.missingRequire,
  ENTRY.enableSourceLocation,
  ENTRY.xstringSourceMaps,
  ENTRY.coverage,
  ENTRY.parseComments,
  ENTRY.await,
  ENTRY.noMethodMissing,
  ENTRY.file,
  ENTRY.inlineOperators,
];

// The first line of drill's help: drill takes a program file and its args
// (everything the options don't consume goes to ARGV).
export const DRILL_USAGE = "Usage: drill [options] -- [programfile]";
DRILL_OPTIONS.usage = DRILL_USAGE;
