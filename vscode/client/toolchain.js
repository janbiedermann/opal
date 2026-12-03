// The pure half of the T1 run/compile commands (VS CODE.md §5): settings ->
// argv for the two vendored bundles (opal-run.cjs = exe/drill, opal-build.mjs
// = exe/opal-bundle), and the browser-presence probe the -R chrome/firefox
// runners would otherwise answer at run time. The flag spellings mirror
// lib/opal/compiler/cli/options.mjs and lib/opal/drill/options.mjs; keeping
// the mapping here (no vscode API) is what makes every shape unit-testable.
"use strict";

// The -D / --missing-require levels (cli/options.mjs SEVERITIES).
const LEVELS = ["error", "warning", "ignore"];

function level(value, key) {
  if (!LEVELS.includes(value)) throw new Error(`${key} must be one of ${LEVELS.join(", ")}, got ${JSON.stringify(value)}`);
  return value;
}

// The compiler-option settings both CLIs take (the run side keeps what
// changes the program: drill's table carries -A/-D/--missing-require/
// --enable-source-location/--await/-g too).
function compilerFlags(settings) {
  const argv = [];
  if (settings.arityCheck) argv.push("-A");
  argv.push("-D", level(settings.dynamicRequire || "error", "opal.compiler.dynamicRequire"));
  argv.push("--missing-require", level(settings.missingRequire || "error", "opal.compiler.missingRequire"));
  if (settings.sourceLocation) argv.push("--enable-source-location");
  if (settings.await) argv.push("--await");
  for (const gem of settings.gems || []) argv.push("-g", gem);
  return argv;
}

// The output-shaping switches, compile side only (--minify --mangle --dce
// --esm --library --no-opal live in opal's table; drill answers them with
// the "use exe/opal" pointer).
function compileFlags(settings) {
  const argv = compilerFlags(settings);
  if (settings.minify) argv.push("--minify");
  if (settings.mangle) argv.push("--mangle");
  if (settings.dce) argv.push("--dce");
  if (settings.esm) argv.push("--esm");
  if (settings.library) argv.push("--library");
  if (settings.noOpal) argv.push("--no-opal");
  return argv;
}

// Program arguments ride after `--`: the CLI parser otherwise reads a `-x`
// program argument as its own option (parseOptions ends option parsing at
// the `--` and the rest reaches the program's ARGV).
function programSeparator(args) {
  return args.length ? ["--", ...args] : [];
}

// `Opal: Run File` (the default nodejs runner), `Run in Chrome/Firefox`, and
// `Run Selection` (-e, which drill owns).
function runArgv({ bundle, runner = null, file = null, code = null, args = [], settings = {} }) {
  const argv = [bundle];
  if (runner && runner !== "nodejs") argv.push("-R", runner);
  argv.push(...compilerFlags(settings));
  if (code !== null) argv.push("-e", code);
  if (file) argv.push(file, ...programSeparator(args));
  return argv;
}

// Compile File (-o, the inline source-map comment stays by default), Compile
// App (external map with -P) and Watch (--watch keeps the terminal alive).
// --minify/--mangle drop source maps (the CLI says so), so -P goes only when
// the answer can carry one.
function compileArgv({ bundle, file, out, mapFile = null, watch = false, settings = {} }) {
  const argv = [bundle, ...compileFlags(settings)];
  if (watch) argv.push("--watch");
  argv.push("-o", out);
  if (mapFile && !settings.minify && !settings.mangle) argv.push("-P", mapFile);
  argv.push(file);
  return argv;
}

// The `--sexp` view: the compiler's syntax tree on stdout, no -o.
function sexpArgv({ bundle, file }) {
  return [bundle, "--sexp", file];
}

// answer.rb -> build/app.js / app.js.map, the compiled output beside its
// source for Compile File, under the output directory for Compile App.
function compiledPath(file, { dir = null, extension = ".js" } = {}) {
  const path = require("node:path");
  const base = path.basename(file).replace(/\.rb$/, extension);
  return path.join(dir || path.dirname(file), base);
}

// The browser-presence check: the drill runners find the system browser by
// these names in PATH (AGENTS.md), and GOOGLE_CHROME_BINARY /
// MOZILLA_FIREFOX_BINARY point them at another one - the opal.browser.*
// settings become exactly those environment entries.
const BROWSER_ENV = { chrome: "GOOGLE_CHROME_BINARY", firefox: "MOZILLA_FIREFOX_BINARY" };
const BROWSER_NAMES = {
  chrome: ["google-chrome-stable", "chromium", "chromium-freeworld", "chromium-browser"],
  firefox: ["firefox", "firefox-esr"],
};

// Answers the found binary path, or null: the command then says so *before*
// starting a terminal that would die at the runner's own error.
function browserFound(runner, { env = {}, which = () => null } = {}) {
  if (env[BROWSER_ENV[runner]]) return env[BROWSER_ENV[runner]];
  return BROWSER_NAMES[runner].map(which).find(Boolean) || null;
}

module.exports = { compilerFlags, compileFlags, runArgv, compileArgv, sexpArgv, compiledPath, browserFound, BROWSER_ENV, LEVELS };
