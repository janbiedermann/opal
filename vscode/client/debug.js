// The pure half of the M-A debug integration (VSDEBUG.md §10): argv for the
// dir-mode debug build through the vendored opal-build.mjs, the dir-mode
// artifact layout, and the inline js-debug launch config. The §6 traps are
// avoided by construction here: the artifact lives inside the workspace (so
// js-debug's default resolveSourceMapLocations covers it), and the dir-mode
// map of an absolute entry bridges both languages by itself - the Ruby
// source is the editor file's own path (clicks bind, frames name the real
// file) and the x-string mirrors resolve through sourceRoot onto the copied
// tree (builder.mjs writeDirectory). Neither resolveSourceMapLocations nor
// sourceMapPathOverrides is ever emitted (traps 3 and 5 never fire).
"use strict";

const path = require("node:path");
const { compilerFlags } = require("./toolchain.js");

// `Opal: Debug File`'s build (VSDEBUG.md §10 M-A.1/M-A.3): dir mode - the
// per-file scripts + sibling .map shape §4 calls the best debug profile -
// plus x-string mirror sources, so ONE maps-on session debugs the Ruby and
// the JavaScript inside x-strings together (§5a(ii), verified by suite 6).
// settings.debugXstringSourceMaps === false drops only the mirror flag;
// --directory is not negotiable. The output-shaping settings (--esm
// --minify --mangle -P) never reach this argv - the artifact must boot and
// must carry its map - hence compilerFlags, not compileFlags.
function debugBuildArgv({ bundle, file, out, settings = {} }) {
  const argv = [bundle, "--directory"];
  if (settings.debugXstringSourceMaps !== false) argv.push("--xstring-source-maps");
  argv.push(...compilerFlags(settings), "-o", out, file);
  return argv;
}

// The dir-mode artifact layout (builder.mjs writeDirectory): an index.js
// launcher at the root, module scripts + .map under opal/<version>/, and the
// copied Ruby sources - with their .rb.x<N>.js mirrors beside them - under
// opal/src/. opalEntries is the (caller-read) directory listing of <out>/opal:
// the version directory comes from the build, it is never hardcoded here.
function debugArtifactLayout({ out, opalEntries = [] }) {
  const version = opalEntries.filter((entry) => entry !== "src" && !entry.startsWith(".")).sort()[0] ?? null;
  return {
    entry: path.join(out, "index.js"),
    modulesDir: version === null ? null : path.join(out, "opal", version),
    sourcesDir: path.join(out, "opal", "src"),
    version,
  };
}

// The artifact directory for one entry file: <workspaceFolder>/<outputDir>/
// <entry-basename>/ (outputDir is opal.debug.outputDir, absolute paths used
// as given). Disposable output; each entry gets its own directory so
// debugging a second file never disturbs the first.
function debugOutPath({ workspaceFolder, outputDir = ".opal-debug", file }) {
  const name = path.basename(file).replace(/\.rb$/, "");
  return path.join(path.isAbsolute(outputDir) ? outputDir : path.join(workspaceFolder, outputDir), name);
}

// js-debug skipFiles: corelib and runtime are the runtime's own machinery -
// stepped over by default, clickable through in the UI. The `*` slot matches
// both halves of the tree at once: opal/<version>/ (the compiled modules)
// and opal/src/ (the Ruby sources frames map to). Mirror sources are NOT
// skipped: x-string frames belong in the stack.
const SKIP_FILES = ["**/opal/*/corelib/**", "**/opal/*/runtime/**", "**/opal/*/opal.js"];

// The inline config for vscode.debug.startDebugging. stopOnEntry defaults to
// true - §6.2/§6.7: the entry pause is what lets early breakpoints bind
// while a big map parses. console stays the integrated terminal so the
// program's puts and the debugger share the panel.
function launchConfig({ name, out, stopOnEntry = true, skipCorelib = true }) {
  return {
    type: "node",
    request: "launch",
    name,
    program: path.join(out, "index.js"),
    cwd: out,
    console: "integratedTerminal",
    stopOnEntry,
    skipFiles: skipCorelib ? SKIP_FILES : [],
  };
}

// The inline config for the contributed `opal` adapter (VSDEBUG.md §11
// M-B.1 B1). Same artifact, same skipFiles dialect (the adapter implements
// the frame deemphasis itself); program is the ARTIFACT DIRECTORY - the
// adapter resolves index.js and the .map tables under it - and there is no
// console key: the debuggee's stdout streams into the session's output.
function opalLaunchConfig({ name, out, stopOnEntry = true, skipCorelib = true }) {
  return {
    type: "opal",
    request: "launch",
    name,
    program: out,
    cwd: out,
    stopOnEntry,
    skipFiles: skipCorelib ? SKIP_FILES : [],
  };
}

module.exports = { debugBuildArgv, debugOutPath, debugArtifactLayout, launchConfig, opalLaunchConfig, SKIP_FILES };
