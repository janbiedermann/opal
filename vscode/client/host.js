// Which Node.js runs the bundled toolchain (vendor/opal-*.mjs), decided in the
// order the plan settled (VS CODE.md §4.3): the opal.node.path setting, the
// editor's own Node (process.execPath under ELECTRON_RUN_AS_NODE - proven for
// lsp, drill and irb in the M0 spike), then the node on PATH. Answering null
// means nothing was found: the caller offers the official-build download or
// points at the setting.
//
// Pure module: the vscode API must not be required here, so the host probe is
// injected (execPath/versions/platform), and the file lookups are injected too
// - which is also what makes it testable with node --test.
"use strict";

// The environment the editor binary needs to behave as a plain Node.js.
const EDITOR_NODE_ENV = { ELECTRON_RUN_AS_NODE: "1" };

function defaultExists(path) {
  const fs = require("node:fs");
  try {
    fs.accessSync(path, fs.constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

// A bare program name on PATH: probe the PATH directories for an executable.
// Exported for the browser-presence check (toolchain.js#browserFound).
function whichExecutable(name) {
  const { delimiter, sep } = require("node:path");
  const dirs = (process.env.PATH || "").split(delimiter);
  const exts = process.platform === "win32" ? (process.env.PATHEXT || ".EXE;.CMD;.BAT").split(";") : [""];
  for (const dir of dirs) {
    if (!dir) continue;
    for (const ext of exts) {
      const file = `${dir}${sep}${name}${ext}`;
      if (defaultExists(file)) return file;
    }
  }
  return null;
}

// Answer {kind, command, args, env} for spawning a bundle file, or null.
// `file` is the vendor bundle path (argv after the binary).
function nodeHost({ setting = "", execPath = process.execPath, versions = process.versions, platform = process.platform, exists = defaultExists, which = whichExecutable } = {}) {
  if (setting) {
    // (an explicit setting wins even if it is wrong, so the error lands on it)
    return { kind: exists(setting) ? "setting" : "setting-missing", command: setting, env: {} };
  }
  if (versions.electron) {
    return { kind: "editor", command: execPath, env: { ...EDITOR_NODE_ENV } };
  }
  const found = which("node");
  if (found) return { kind: "path", command: found, env: {} };
  return null;
}

// The environment policy for every toolchain spawn: the machine's CRuby gem
// environment must never leak in (the AGENTS.md note, re-found in the M0
// spike: an inherited GEM_HOME/GEM_PATH/IRBRC sends exe/irb to
// Gem::MissingSpecError and steers the Gem specs at the RVM), while the host
// and the download policy ride explicit.
function toolchainEnv(host, { base = process.env, gemPaths = [], nodeDownload = "ask", nodeExe = null, extra = {} } = {}) {
  const env = { ...base };
  delete env.GEM_HOME;
  delete env.GEM_PATH;
  delete env.IRBRC;
  if (gemPaths.length) env.GEM_PATH = gemPaths.join(require("node:path").delimiter);
  Object.assign(env, host && host.env ? host.env : {});
  // (exe/drill's node runner spawns NODE_EXE || "node" for the program: name
  // the host binary, so program and toolchain run on the same Node.js)
  env.NODE_EXE = nodeExe || (host ? host.command : "node");
  env.OPAL_NODE_DOWNLOAD = nodeDownload;
  Object.assign(env, extra);
  return env;
}

module.exports = { nodeHost, toolchainEnv, whichExecutable, EDITOR_NODE_ENV };
