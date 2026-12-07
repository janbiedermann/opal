// The pure half of the T3 project commands (VS CODE.md §5): argv for the
// vendored gem / bundler / irb / up bundles, the command tables the quick
// picks show, and the port probe that decides when the preview can open.
// vscode-API-free, so `node --test` pins the spellings; the subcommand lists
// come from what exe/gem and exe/bundler answer (VS CODE.md §4.2).
"use strict";

const GEM_COMMANDS = [
  "install", "uninstall", "list", "outdated", "search", "which", "contents",
  "specification", "info", "sources", "dependency", "environment", "fetch",
  "cleanup", "compile", "unpack", "build", "help",
];

const BUNDLER_COMMANDS = [
  "install", "update", "lock", "exec", "add", "remove", "list", "show",
  "check", "clean", "config", "platform", "init", "binstubs", "inject",
  "update --binstubs", "help",
];

// The command words the quick pick offers ("update --binstubs" is one entry).
function commandChoices(commands) {
  return commands;
}

function gemArgv({ bundle, args }) {
  return [bundle, ...args];
}

function bundlerArgv({ bundle, args }) {
  return [bundle, ...args];
}

function irbArgv({ bundle, args = [] }) {
  return [bundle, ...args];
}

// exe/up's own options table (-p PORT, config.ru as the positional); the
// port always rides so the preview knows where to look.
function serveArgv({ bundle, port, configPath }) {
  return [bundle, "-p", String(port), ...(configPath ? [configPath] : [])];
}

function serveUrl(port, host = "localhost") {
  return `http://${host}:${port}`;
}

// Whether something answers TCP on host:port (the preview gate: exe/up has
// no ready line to watch, so the probe is the signal). connect and wait are
// injectable; in the extension they are node:net and a real timer.
function portOpen(port, { host = "127.0.0.1", connect = require("node:net").connect, timeoutMs = 500 } = {}) {
  return new Promise((resolve) => {
    const socket = connect(port, host, () => {
      socket.destroy();
      resolve(true);
    });
    socket.setTimeout(timeoutMs, () => {
      socket.destroy();
      resolve(false);
    });
    socket.on("error", () => resolve(false));
  });
}

// Poll until the port answers or the deadline passes: true / false.
async function waitForPort(port, {
  host = "127.0.0.1", timeoutMs = 15000, intervalMs = 300,
  probe = (p) => portOpen(p, { host }), now = () => Date.now(), sleep,
} = {}) {
  const wait = sleep || ((ms) => new Promise((r) => setTimeout(r, ms)));
  const deadline = now() + timeoutMs;
  for (;;) {
    if (await probe(port)) return true;
    if (now() >= deadline) return false;
    await wait(Math.min(intervalMs, Math.max(0, deadline - now())));
  }
}

// The serve settings resolve against the workspace: a relative
// opal.serve.configPath belongs to the first workspace folder (the rack
// convention), an absolute one is taken as given.
function resolveConfigPath(configPath, { cwd = null, exists = () => false } = {}) {
  const path = require("node:path");
  if (path.isAbsolute(configPath)) return configPath;
  if (!cwd) return configPath;
  return path.join(cwd, configPath);
}

module.exports = {
  GEM_COMMANDS, BUNDLER_COMMANDS, commandChoices, gemArgv, bundlerArgv, irbArgv,
  serveArgv, serveUrl, portOpen, waitForPort, resolveConfigPath,
};
