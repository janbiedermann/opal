// The Opal extension: activation gating (the first-run compatibility notice
// and the recorded choice), the language server over the bundled payload, the
// status bar, and the restart plumbing. The decisions that can go wrong -
// which Node.js hosts the toolchain, which environment it gets, and whether
// the server may run at all - live in ./host.js and ./state.js, away from the
// vscode API, so they are unit-tested without an editor.
"use strict";

const vscode = require("vscode");
const fs = require("node:fs");
const path = require("node:path");
const { execFile } = require("node:child_process");
const { LanguageClient, Trace } = require("vscode-languageclient/node");
const { nodeHost, toolchainEnv, whichExecutable } = require("./host.js");
const {
  effectiveChoice, shouldAskFirstRun, NOTICE_ACTIONS, COMPATIBILITY_TEXT, detectOpalHome, statusText, statusTooltip,
} = require("./state.js");
const {
  syntaxTreeDocument, compileToJsDocument, lintCheckArgs, parseLintPayload, lintEntries, lintSummaryText,
} = require("./features.js");
const {
  runArgv, compileArgv, sexpArgv, compiledPath, browserFound, BROWSER_ENV,
} = require("./toolchain.js");
const {
  resolveSeaNode, downloadPlan, downloadSeaNode, exeOutputPath, buildExeArgv, DIST_URL, SEA_NODE_MAJOR,
} = require("./executables.js");
const {
  GEM_COMMANDS, BUNDLER_COMMANDS, gemArgv, bundlerArgv, irbArgv, serveArgv, serveUrl, waitForPort, resolveConfigPath,
} = require("./projects.js");

const ENABLED_KEY = "opal.server.enabled";
const ASKED_KEY = "opal.firstRunAsked";

let client = null;
let status = null;
let output = null;
let lintCollection = null; // the `Opal: Lint Workspace` findings
let lastRun = null; // the last Run command's spawn, for Run Again
let watchTerminal = null; // one watch at a time
let extensionContext = null; // activate()'s context, for the vendored bundles
let serveTerminal = null; // one `Opal: Serve` at a time
let lastServe = null; // { port }, for `Opal: Open Preview`
let restarting = null; // the in-flight restart, so settings bursts restart once

function config() {
  return vscode.workspace.getConfiguration();
}

function choice() {
  const enabled = config().inspect(ENABLED_KEY);
  return effectiveChoice({ user: enabled && enabled.globalValue, workspace: enabled && enabled.workspaceValue });
}

function serverSettings() {
  const get = (key) => config().get(key);
  return {
    // An explicit opal.server.opalHome wins; otherwise a workspace that *is*
    // an Opal checkout initializes with it set, so navigation lands in the
    // checkout and a drifted corelib re-indexes (§5, global_state.mjs).
    opalHome: get("opal.server.opalHome") ||
      detectOpalHome((vscode.workspace.workspaceFolders || []).map((f) => f.uri.fsPath), fs.existsSync),
    formatter: get("opal.server.formatter") || "",
    trace: get("opal.server.trace") || "off",
    nodePath: get("opal.node.path") || "",
    nodeDownload: get("opal.node.download") || "ask",
    seaPath: get("opal.node.seaPath") || "",
    gemPaths: get("opal.gemPaths") || [],
  };
}

function resolveHost(settings) {
  const host = nodeHost({ setting: settings.nodePath });
  if (!host || host.kind === "setting-missing") {
    vscode.window.showErrorMessage(
      host ? `Opal: opal.node.path points at ${host.command}, which is not an executable.`
        : "Opal: no Node.js found to run the toolchain (set opal.node.path).",
      "Open settings",
    ).then((answer) => {
      if (answer === "Open settings") {
        vscode.commands.executeCommand("workbench.action.openSettings", "opal.node.path");
      }
    });
    return null;
  }
  return host;
}

function bundledTool(context, name) {
  const bundle = context.asAbsolutePath(path.join("vendor", name));
  if (!fs.existsSync(bundle)) {
    vscode.window.showWarningMessage(
      `Opal: the toolchain payload is missing (vendor/${name}). In a development checkout, build it with \`npm run build-vscode\`.`,
    );
    return null;
  }
  return bundle;
}

function bundledServer(context) {
  return bundledTool(context, "opal-lsp.mjs");
}

// The opal.compiler.* / opal.compile.* / opal.run.* / opal.browser.* settings
// as one flat record for toolchain.js (the argv mapping itself is pure and
// unit-tested there).
function toolchainSettings() {
  const get = (key) => config().get(key);
  return {
    arityCheck: !!get("opal.compiler.arityCheck"),
    await: !!get("opal.compiler.await"),
    sourceLocation: !!get("opal.compiler.sourceLocation"),
    dynamicRequire: get("opal.compiler.dynamicRequire") || "error",
    missingRequire: get("opal.compiler.missingRequire") || "error",
    gems: get("opal.compiler.gems") || [],
    minify: !!get("opal.compile.minify"),
    mangle: !!get("opal.compile.mangle"),
    dce: !!get("opal.compile.dce"),
    esm: !!get("opal.compile.esm"),
    library: !!get("opal.compile.library"),
    noOpal: !!get("opal.compile.noOpal"),
    outputDirectory: get("opal.compile.outputDirectory") || "build",
    runArguments: get("opal.run.arguments") || [],
    browserChrome: get("opal.browser.chrome") || "",
    browserFirefox: get("opal.browser.firefox") || "",
  };
}

// opal.browser.* answer the runner's own env seams (AGENTS.md: the browser
// runners find the system binary in PATH, these vars point elsewhere).
function browserEnv(settings) {
  const env = {};
  if (settings.browserChrome) env[BROWSER_ENV.chrome] = settings.browserChrome;
  if (settings.browserFirefox) env[BROWSER_ENV.firefox] = settings.browserFirefox;
  return env;
}

function toolchainEnvFor(settings, host) {
  return toolchainEnv(host, {
    gemPaths: settings.gemPaths,
    nodeDownload: settings.nodeDownload,
    extra: browserEnv(settings),
  });
}

function updateSetting(key, value, target) {
  return config().update(key, value, target);
}

function refreshStatus(running) {
  const current = choice();
  status.text = statusText({ choice: current, running });
  status.tooltip = statusTooltip(current);
  status.show();
}

// Start the language client over the bundled server (vendor/opal-lsp.mjs,
// assembled by tasks/vscode.mjs). Answers true when it connected.
async function startServer(context) {
  const settings = serverSettings();
  const bundle = bundledServer(context);
  if (!bundle) return false;
  const host = resolveHost(settings);
  if (!host) return false;
  const env = toolchainEnv(host, { gemPaths: settings.gemPaths, nodeDownload: settings.nodeDownload });
  const initializationOptions = {
    opalHome: settings.opalHome || undefined,
    formatter: settings.formatter || undefined,
  };
  client = new LanguageClient("opal", "Opal Language Server",
    { run: { command: host.command, args: [bundle, "--stdio"], options: { env } }, debug: { command: host.command, args: [bundle, "--stdio"], options: { env } } },
    {
      documentSelector: [{ scheme: "file", language: "ruby" }, { scheme: "untitled", language: "ruby" }],
      synchronize: { fileEvents: vscode.workspace.createFileSystemWatcher("**/*.rb") },
      initializationOptions,
      outputChannelName: "Opal",
    });
  try {
    await client.start();
  } catch (e) {
    vscode.window.showErrorMessage(`Opal: the language server failed to start: ${e && e.message ? e.message : e}`);
    client = null;
    return false;
  }
  applyTrace(settings.trace);
  output = client.outputChannel || output;
  refreshStatus(true);
  return true;
}

function applyTrace(trace) {
  if (!client) return;
  const level = trace === "verbose" ? Trace.Verbose : trace === "messages" ? Trace.Messages : Trace.Off;
  client.setTrace?.(level);
}

async function stopServer() {
  if (client) {
    try {
      await client.stop(2000);
    } catch {
      // a dead server needs no ceremony
    }
    client = null;
  }
  refreshStatus(false);
}

async function restartServer(context) {
  if (restarting) return restarting;
  restarting = (async () => {
    await stopServer();
    if (choice().enabled === true) await startServer(context);
  })().finally(() => { restarting = null; });
  return restarting;
}

// The one non-modal notice (the plan's §8.2 text): buttons record the choice
// where each says, and the asked flag keeps it to a single appearance.
function askFirstRun(context) {
  context.globalState.update(ASKED_KEY, true);
  return vscode.window
    .showInformationMessage(
      "Opal: enable Opal's analysis of Ruby files here?",
      { detail: COMPATIBILITY_TEXT, modal: false },
      "Enable everywhere", "Enable here", "Not now",
    )
    .then((answer) => {
      const action = answer === "Enable everywhere" ? NOTICE_ACTIONS.everywhere
        : answer === "Enable here" ? NOTICE_ACTIONS.here
          : NOTICE_ACTIONS.notNow;
      if (action.scope) {
        updateSetting(ENABLED_KEY, action.value,
          action.scope === "user" ? vscode.ConfigurationTarget.Global : vscode.ConfigurationTarget.Workspace)
          .then(() => { if (action.value === true) startServer(context); });
      } else {
        refreshStatus(false);
      }
    });
}

function maybeAskFirstRun(context) {
  if (!shouldAskFirstRun({ choice: choice(), asked: context.globalState.get(ASKED_KEY) })) return;
  askFirstRun(context);
}

function showMenu(context) {
  const current = choice();
  vscode.window.showQuickPick([
    { label: "$(check) Enable everywhere", description: "opal.server.enabled = true", id: "everywhere" },
    { label: "$(check) Enable for this workspace", description: "opal.server.enabled [workspace] = true", id: "here" },
    { label: "$(diffRemoved) Disable for this workspace", description: "opal.server.enabled [workspace] = false", id: "disable",
      picked: current.enabled === false && current.scope === "workspace" },
    { label: "$(debug-restart) Restart the language server", id: "restart", enabled: current.enabled === true },
    { label: "$(output) Show language server output", id: "output", enabled: current.enabled === true },
  ], { placeHolder: `Opal: ${current.enabled === true ? "on" : current.enabled === false ? "off" : "no choice recorded yet"}` })
    .then((item) => {
      if (!item) return;
      switch (item.id) {
        case "everywhere":
          updateSetting(ENABLED_KEY, true, vscode.ConfigurationTarget.Global).then(() => startServer(context));
          break;
        case "here":
          updateSetting(ENABLED_KEY, true, vscode.ConfigurationTarget.Workspace).then(() => startServer(context));
          break;
        case "disable":
          updateSetting(ENABLED_KEY, false, vscode.ConfigurationTarget.Workspace).then(() => stopServer());
          break;
        case "restart": restartServer(context); break;
        case "output":
          if (output) output.show();
          break;
      }
    });
}

// ---- T0 commands (M3): the custom requests and the headless lint gate ----

function messageOf(e) {
  return e && e.message ? e.message : String(e);
}

function rubyEditor() {
  const editor = vscode.window.activeTextEditor;
  return editor && editor.document.languageId === "ruby" ? editor : null;
}

function serverNotRunning() {
  vscode.window.showInformationMessage(
    "Opal: the language server is not running - record the choice first (`Opal: Enable for this workspace`).",
  );
}

function execFileP(command, commandArgs, options) {
  return new Promise((resolve, reject) => {
    execFile(command, commandArgs, options, (error, stdout, stderr) => {
      if (!error) resolve({ stdout, stderr });
      else {
        error.stdout = stdout; // a non-zero exit is the gate's answer, not a crash
        error.stderr = stderr;
        reject(error);
      }
    });
  });
}

function toDiagnostic(d) {
  const diagnostic = new vscode.Diagnostic(
    new vscode.Range(d.range.start.line, d.range.start.character, d.range.end.line, d.range.end.character),
    d.message,
    d.severity - 1, // LSP severities 1..4, VS Code's enum 0..3
  );
  if (d.code) diagnostic.code = d.code;
  if (d.source) diagnostic.source = d.source;
  return diagnostic;
}

async function showSyntaxTree() {
  if (!client) { serverNotRunning(); return; }
  const editor = rubyEditor();
  if (!editor) { vscode.window.showInformationMessage("Opal: open a Ruby file to see its syntax tree."); return; }
  try {
    const answer = await client.sendRequest("opalLsp/showSyntaxTree", { textDocument: { uri: editor.document.uri.toString() } });
    const doc = syntaxTreeDocument(answer.ast, answer.errors);
    const opened = await vscode.workspace.openTextDocument({ language: doc.language, content: doc.content });
    await vscode.window.showTextDocument(opened, { preview: true });
  } catch (e) {
    vscode.window.showErrorMessage(`Opal: the syntax tree request failed: ${messageOf(e)}`);
  }
}

async function compileToJs() {
  if (!client) { serverNotRunning(); return; }
  const editor = rubyEditor();
  if (!editor) { vscode.window.showInformationMessage("Opal: open a Ruby file to compile."); return; }
  try {
    const answer = compileToJsDocument(await client.sendRequest("opalLsp/compileToJs", { textDocument: { uri: editor.document.uri.toString() } }));
    if (answer.kind === "error") {
      vscode.window.showErrorMessage(`Opal: ${answer.message}`);
      return;
    }
    const opened = await vscode.workspace.openTextDocument({ language: answer.language, content: answer.content });
    await vscode.window.showTextDocument(opened, { preview: true });
  } catch (e) {
    vscode.window.showErrorMessage(`Opal: the compile request failed: ${messageOf(e)}`);
  }
}

// One gate run over a folder (`--check DIR --json`, S3): the same parse +
// x-string JavaScript gates the editor shows per file, published to the
// Problems view. The bundle answers exit 1 when it found errors - that is
// the payload, not a failure.
async function lintWorkspace(context) {
  const folders = vscode.workspace.workspaceFolders || [];
  if (!folders.length) { vscode.window.showInformationMessage("Opal: open a folder to lint its Ruby files."); return; }
  let folder = folders[0];
  if (folders.length > 1) {
    const picked = await vscode.window.showQuickPick(
      folders.map((f) => ({ label: f.name, description: f.uri.fsPath, folder: f })),
      { placeHolder: "Opal: which folder to lint" },
    );
    if (!picked) return;
    folder = picked.folder;
  }
  const settings = serverSettings();
  const bundle = bundledServer(context);
  if (!bundle) return;
  const host = resolveHost(settings);
  if (!host) return;
  const env = toolchainEnv(host, { gemPaths: settings.gemPaths, nodeDownload: settings.nodeDownload });
  try {
    await vscode.window.withProgress(
      { location: vscode.ProgressLocation.Window, title: "Opal: linting workspace" },
      async () => {
        let stdout;
        try {
          stdout = (await execFileP(host.command, lintCheckArgs(bundle, folder.uri.fsPath), { env, maxBuffer: 64 * 1024 * 1024 })).stdout;
        } catch (e) {
          if (!e.stdout) throw e;
          stdout = e.stdout;
        }
        const payload = parseLintPayload(stdout);
        if (!lintCollection) {
          lintCollection = vscode.languages.createDiagnosticCollection("opal");
          context.subscriptions.push(lintCollection);
        }
        lintCollection.clear();
        for (const [uri, diagnostics] of lintEntries(payload, (file) => vscode.Uri.file(file))) {
          lintCollection.set(uri, diagnostics.map(toDiagnostic));
        }
        if (payload.summary.errors) {
          vscode.window.showWarningMessage(`${lintSummaryText(payload.summary)}`, "Show problems")
            .then((answer) => { if (answer === "Show problems") vscode.commands.executeCommand("workbench.action.problems.focus"); });
        } else {
          vscode.window.showInformationMessage(lintSummaryText(payload.summary));
        }
      },
    );
  } catch (e) {
    vscode.window.showErrorMessage(`Opal: the workspace lint failed: ${messageOf(e)}`);
  }
}

// ---- T1 commands (M4): run, compile, watch, over the vendored bundles ----

function workspaceCwd(file) {
  const folder = vscode.workspace.getWorkspaceFolder(vscode.Uri.file(file));
  return folder ? folder.uri.fsPath : path.dirname(file);
}

function activeRubyDocument() {
  const editor = rubyEditor();
  if (!editor) { vscode.window.showInformationMessage("Opal: open a Ruby file first."); return null; }
  const doc = editor.document;
  if (doc.isUntitled() || doc.uri.scheme !== "file") {
    vscode.window.showInformationMessage("Opal: save the file before running or compiling it.");
    return null;
  }
  return doc;
}

// Run a toolchain command in a dedicated terminal: the editor binary (or the
// configured Node) is the shell, argv goes through shellArgs untouched (no
// quoting layer), and the env is the S12 policy.
function spawnToolTerminal(label, argv, cwd) {
  const settings = serverSettings();
  const host = resolveHost(settings);
  if (!host) return null;
  const terminal = vscode.window.createTerminal({
    name: label, shell: host.command, shellArgs: argv, cwd, env: toolchainEnvFor(settings, host),
  });
  terminal.show(true);
  return { label, argv, cwd, terminal };
}

function runFile(runner = null) {
  const doc = activeRubyDocument();
  if (!doc) return;
  const bundle = bundledTool(extensionContext, "opal-run.cjs");
  if (!bundle) return;
  const settings = toolchainSettings();
  if (runner && !browserFound(runner, { env: browserEnv(settings), which: whichExecutable })) {
    vscode.window.showWarningMessage(
      `Opal: no ${runner} browser found to run the program - install it or point opal.browser.${runner} at it.`,
    );
    return;
  }
  const label = `Opal: run${runner ? ` (${runner})` : ""} ${path.basename(doc.uri.fsPath)}`;
  lastRun = spawnToolTerminal(label,
    runArgv({ bundle, runner, file: doc.uri.fsPath, args: settings.runArguments, settings }),
    workspaceCwd(doc.uri.fsPath));
}

function runSelection() {
  const editor = rubyEditor();
  if (!editor) { vscode.window.showInformationMessage("Opal: open a Ruby file first."); return; }
  const code = editor.document.getText(editor.selection);
  if (!code) { vscode.window.showInformationMessage("Opal: select the code to run."); return; }
  const bundle = bundledTool(extensionContext, "opal-run.cjs");
  if (!bundle) return;
  const file = editor.document.uri.scheme === "file" ? editor.document.uri.fsPath : null;
  lastRun = spawnToolTerminal("Opal: run selection",
    runArgv({ bundle, code, settings: toolchainSettings() }),
    file ? workspaceCwd(file) : undefined);
}

function runAgain() {
  if (!lastRun) { vscode.window.showInformationMessage("Opal: nothing to run again yet."); return; }
  lastRun = spawnToolTerminal(lastRun.label, lastRun.argv, lastRun.cwd);
}

function compileFile() {
  const doc = activeRubyDocument();
  if (!doc) return;
  const bundle = bundledTool(extensionContext, "opal-build.mjs");
  if (!bundle) return;
  const settings = toolchainSettings();
  const file = doc.uri.fsPath;
  lastRun = spawnToolTerminal(`Opal: compile ${path.basename(file)}`,
    compileArgv({ bundle, file, out: compiledPath(file), settings }), workspaceCwd(file));
}

function compileApp() {
  const doc = activeRubyDocument();
  if (!doc) return;
  const bundle = bundledTool(extensionContext, "opal-build.mjs");
  if (!bundle) return;
  const settings = toolchainSettings();
  const file = doc.uri.fsPath;
  const root = outputRoot(file, settings);
  fs.mkdirSync(root, { recursive: true }); // the CLI opens the output path as given
  lastRun = spawnToolTerminal(`Opal: compile app ${path.basename(file)}`,
    compileArgv({
      bundle, file,
      out: compiledPath(file, { dir: root }),
      mapFile: compiledPath(file, { dir: root, extension: ".js.map" }),
      settings,
    }), workspaceCwd(file));
}

function watchFile() {
  const doc = activeRubyDocument();
  if (!doc) return;
  const bundle = bundledTool(extensionContext, "opal-build.mjs");
  if (!bundle) return;
  const settings = toolchainSettings();
  const file = doc.uri.fsPath;
  if (watchTerminal) watchTerminal.dispose(); // one watch at a time
  const run = spawnToolTerminal(`Opal: watch ${path.basename(file)}`,
    compileArgv({ bundle, file, out: compiledPath(file), watch: true, settings }), workspaceCwd(file));
  watchTerminal = run ? run.terminal : null;
}

async function showSexp() {
  const doc = activeRubyDocument();
  if (!doc) return;
  const bundle = bundledTool(extensionContext, "opal-build.mjs");
  if (!bundle) return;
  const settings = serverSettings();
  const host = resolveHost(settings);
  if (!host) return;
  try {
    let stdout;
    try {
      stdout = (await execFileP(host.command, sexpArgv({ bundle, file: doc.uri.fsPath }),
        { env: toolchainEnvFor(settings, host), maxBuffer: 32 * 1024 * 1024 })).stdout;
    } catch (e) {
      if (!e.stdout) throw e; // the tree prints even when the parse has errors
      stdout = e.stdout;
    }
    const opened = await vscode.workspace.openTextDocument({ language: "plaintext", content: stdout });
    await vscode.window.showTextDocument(opened, { preview: true });
  } catch (e) {
    vscode.window.showErrorMessage(`Opal: the s-expression view failed: ${messageOf(e)}`);
  }
}

// ---- T2 commands (M5): building standalone executables ----

// The Compile App / Build Executable output root: opal.compile.outputDirectory,
// relative to the workspace folder or absolute.
function outputRoot(file, settings) {
  return path.isAbsolute(settings.outputDirectory)
    ? settings.outputDirectory
    : path.join(workspaceCwd(file), settings.outputDirectory);
}

// The Node.js to build with, in executables.js's order (setting, env, host,
// nvm, download cache). Nothing capable and the policy allows it: offer the
// official download - version, size and destination named *before* anything
// is fetched, the consent S12 set for the CLI and this the editor's shape
// (the CLI never prompts a non-TTY, and its re-run path skips .mjs entries).
async function seaNodeForBuild(settings) {
  const host = resolveHost(settings);
  if (!host) return null;
  const found = resolveSeaNode({
    seaPath: settings.seaPath,
    execPath: host.command,
    // (only the editor's own binary has its version already known here; any
    // other candidate is probed with --version by the resolver)
    ...(host.command === process.execPath ? { execPathVersion: process.versions.node } : {}),
  });
  if (found.node) return found;
  const tried = found.searched.join("; ");
  if (settings.nodeDownload === "never") {
    vscode.window.showWarningMessage(
      `Opal: no Node.js that can build a single-file executable was found (${tried}). Set opal.node.seaPath to one, or allow the download with opal.node.download.`,
    );
    return null;
  }
  let plan;
  try {
    const res = await fetch(`${DIST_URL}/index.json`);
    if (!res.ok) throw new Error(`${DIST_URL}/index.json answered ${res.status}`);
    plan = downloadPlan(await res.json());
  } catch (e) {
    vscode.window.showWarningMessage(`Opal: ${messageOf(e)}; no Node.js ${SEA_NODE_MAJOR} release could be found to download.`);
    return null;
  }
  if (!plan) {
    vscode.window.showWarningMessage(`Opal: no Node.js ${SEA_NODE_MAJOR} release at ${DIST_URL} to download.`);
    return null;
  }
  if (settings.nodeDownload === "ask") {
    const answer = await vscode.window.showInformationMessage(
      `Opal: building the executable needs a Node.js with the single-executable-application fuse (tried: ${tried}). ` +
      `Download the official Node.js ${plan.version} (about 50 MB, ${plan.url}, verified against SHASUMS256.txt) into ${plan.cacheDir}?`,
      { modal: false }, "Download", "Cancel",
    );
    if (answer !== "Download") return null;
  }
  try {
    const node = await vscode.window.withProgress(
      { location: vscode.ProgressLocation.Notification, title: `Opal: downloading Node.js ${plan.version}`, cancellable: false },
      (progress) => downloadSeaNode(plan, {
        onProgress: (p) => { if (p.stage === "downloaded") progress.report({ message: `${Math.round(p.bytes / 1048576)} MB, verifying` }); },
      }),
    );
    if (!node) throw new Error("the download produced no usable node");
    return { node, version: plan.version, source: "downloaded" };
  } catch (e) {
    vscode.window.showErrorMessage(`Opal: the Node.js download failed: ${messageOf(e)}`);
    return null;
  }
}

function offerToRunExecutable(out, settings) {
  vscode.window.showInformationMessage(`Opal: executable built at ${out}`, "Run").then((answer) => {
    if (answer !== "Run") return;
    const terminal = vscode.window.createTerminal({
      name: `Opal: ${path.basename(out)}`, shell: out, shellArgs: settings.runArguments,
    });
    terminal.show(true);
  });
}

// `Opal: Build Executable`: the build runs in a terminal whose *shell* is the
// resolved SEA-capable Node, so the CLI's own fuse gate passes immediately
// and nothing resolves twice; OPAL_NODE_DOWNLOAD=never keeps the CLI from
// offering a download of its own behind the editor's back. On a clean exit
// the finished executable is offered for a run.
async function buildExe() {
  const doc = activeRubyDocument();
  if (!doc) return;
  const bundle = bundledTool(extensionContext, "opal-build.mjs");
  if (!bundle) return;
  const settings = { ...toolchainSettings(), ...serverSettings() };
  const file = doc.uri.fsPath;
  const sea = await seaNodeForBuild(settings);
  if (!sea) return;
  const root = outputRoot(file, settings);
  fs.mkdirSync(root, { recursive: true }); // the CLI opens the output path as given
  const out = exeOutputPath(file, { dir: root });
  const argv = buildExeArgv({ bundle, file, out, args: settings.runArguments, settings });
  const terminal = vscode.window.createTerminal({
    name: `Opal: build exe ${path.basename(file)}`,
    shell: sea.node,
    shellArgs: argv,
    cwd: workspaceCwd(file),
    env: {
      ...toolchainEnvFor({ ...settings, nodeDownload: "never" }, { kind: "setting", command: sea.node }),
      OPAL_SEA_NODE: sea.node,
    },
  });
  const watchClose = vscode.window.onDidCloseTerminal((t) => {
    if (t !== terminal) return;
    watchClose.dispose();
    if (t.exitStatus === 0 && fs.existsSync(out)) offerToRunExecutable(out, settings);
    else if (t.exitStatus !== 0) vscode.window.showWarningMessage(`Opal: the executable build exited with ${t.exitStatus}; see the terminal.`);
  });
  terminal.show(true);
}

// ---- T3 commands (M6): gems, Bundler, the console, serve ----

function cwdForTool() {
  const folders = vscode.workspace.workspaceFolders || [];
  return folders.length ? folders[0].uri.fsPath : undefined;
}

function splitArgs(text) {
  return text.trim().length ? text.trim().split(/\s+/) : [];
}

// A known subcommand or free arguments - the quick pick keeps the whole CLI
// reachable without a wall of commands.
async function pickSubcommand(commands, placeHolder) {
  const picked = await vscode.window.showQuickPick(
    [{ label: "Other arguments\u2026", sub: null }, ...commands.map((c) => ({ label: c, sub: c }))],
    { placeHolder },
  );
  if (!picked) return null;
  if (picked.sub !== null) return picked.sub;
  const text = await vscode.window.showInputBox({ prompt: placeHolder });
  return text === undefined ? null : text;
}

async function toolTerminal(bundleName, commands, name, argvFor) {
  const bundle = bundledTool(extensionContext, bundleName);
  if (!bundle) return;
  const choice = await pickSubcommand(commands, `Opal: ${name} command (a subcommand, or arguments of your own)`);
  if (choice === null) return;
  const args = splitArgs(choice);
  spawnToolTerminal(`Opal: ${name} ${args.join(" ")}`.trim(), argvFor({ bundle, args }), cwdForTool());
}

function gemCommand() {
  return toolTerminal("opal-gem.cjs", GEM_COMMANDS, "gem", gemArgv);
}

function bundlerCommand() {
  return toolTerminal("opal-bundler.cjs", BUNDLER_COMMANDS, "bundle", bundlerArgv);
}

// The REPL: a terminal whose shell is the host Node running the vendored
// irb - the editor's pty is a TTY, so reline takes its raw-mode driver.
function openConsole() {
  const bundle = bundledTool(extensionContext, "opal-irb.cjs");
  if (!bundle) return;
  spawnToolTerminal("Opal: IRB console", irbArgv({ bundle }), cwdForTool());
}

function serveSettings() {
  return {
    port: Number(config().get("opal.serve.port")) || 3000,
    configPath: config().get("opal.serve.configPath") || "config.ru",
  };
}

// `Opal: Serve`: exe/up on opal.serve.port, one server at a time. exe/up
// prints no ready line, so waitForPort is the signal that the preview can
// open; rack itself arrives through `Opal: bundle install` (examples/up).
async function serve() {
  const bundle = bundledTool(extensionContext, "opal-up.cjs");
  if (!bundle) return;
  const { port, configPath } = serveSettings();
  const cwd = cwdForTool();
  const ru = resolveConfigPath(configPath, { cwd, exists: fs.existsSync });
  if (!fs.existsSync(ru)) {
    vscode.window.showWarningMessage(`Opal: nothing to serve: no ${ru}. Open the application's folder or set opal.serve.configPath.`);
    return;
  }
  if (serveTerminal) serveTerminal.dispose(); // one server at a time
  const run = spawnToolTerminal(`Opal: serve :${port}`, serveArgv({ bundle, port, configPath: ru }), cwd);
  serveTerminal = run ? run.terminal : null;
  lastServe = { port };
  if (await waitForPort(port)) {
    const answer = await vscode.window.showInformationMessage(`Opal: serving ${ru} at ${serveUrl(port)}`, "Open preview");
    if (answer === "Open preview") openPreview();
  }
}

function openPreview() {
  if (!lastServe) {
    vscode.window.showInformationMessage("Opal: nothing is being served yet - run Opal: Serve.");
    return;
  }
  vscode.commands.executeCommand("vscode.open", vscode.Uri.parse(serveUrl(lastServe.port)));
}

function activate(context) {
  extensionContext = context;
  status = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 90);
  status.command = "opal.menu";
  context.subscriptions.push(status);
  refreshStatus(false);

  context.subscriptions.push(
    vscode.commands.registerCommand("opal.menu", () => showMenu(context)),
    vscode.commands.registerCommand("opal.enableWorkspace", () =>
      updateSetting(ENABLED_KEY, true, vscode.ConfigurationTarget.Workspace).then(() => startServer(context))),
    vscode.commands.registerCommand("opal.disable", () =>
      updateSetting(ENABLED_KEY, false, vscode.ConfigurationTarget.Workspace).then(() => stopServer())),
    vscode.commands.registerCommand("opal.restart", () => restartServer(context)),
    vscode.commands.registerCommand("opal.showOutput", () => { if (output) output.show(); }),
    vscode.commands.registerCommand("opal.syntaxTree", showSyntaxTree),
    vscode.commands.registerCommand("opal.compileToJs", compileToJs),
    vscode.commands.registerCommand("opal.lintWorkspace", () => lintWorkspace(context)),
    vscode.commands.registerCommand("opal.runFile", () => runFile()),
    vscode.commands.registerCommand("opal.runSelection", runSelection),
    vscode.commands.registerCommand("opal.runAgain", runAgain),
    vscode.commands.registerCommand("opal.runChrome", () => runFile("chrome")),
    vscode.commands.registerCommand("opal.runFirefox", () => runFile("firefox")),
    vscode.commands.registerCommand("opal.compileFile", compileFile),
    vscode.commands.registerCommand("opal.compileApp", compileApp),
    vscode.commands.registerCommand("opal.watchFile", watchFile),
    vscode.commands.registerCommand("opal.showSexp", showSexp),
    vscode.commands.registerCommand("opal.buildExe", buildExe),
    vscode.commands.registerCommand("opal.gemCommand", gemCommand),
    vscode.commands.registerCommand("opal.bundlerCommand", bundlerCommand),
    vscode.commands.registerCommand("opal.openConsole", openConsole),
    vscode.commands.registerCommand("opal.serve", serve),
    vscode.commands.registerCommand("opal.openPreview", openPreview),
  );

  // The server never reads workspace/didChangeConfiguration (it is a stdio
  // server, and the plan keeps it that way), so client-side restart is the
  // one place settings can apply: restart on the keys the server reads, once
  // per burst (S4).
  context.subscriptions.push(vscode.workspace.onDidChangeConfiguration((e) => {
    const affectsServer = ["opal.server.opalHome", "opal.server.formatter", "opal.server.trace",
      "opal.node.path", "opal.node.download", "opal.gemPaths"].some((k) => e.affectsConfiguration(k));
    const before = choice();
    if (e.affectsConfiguration(ENABLED_KEY)) {
      const after = choice();
      if (after.enabled === true && before.enabled !== true) { startServer(context); return; }
      if (after.enabled !== true && client) { stopServer(); return; }
    }
    if (affectsServer && client) restartServer(context);
  }));

  context.subscriptions.push(vscode.workspace.onDidOpenTextDocument((doc) => {
    if (doc.languageId === "ruby") maybeAskFirstRun(context);
  }));

  refreshStatus(false);
  if (choice().enabled === true) return startServer(context);
  if (vscode.window.visibleTextEditors.some((editor) => editor.document.languageId === "ruby")) maybeAskFirstRun(context);
  return undefined;
}

function deactivate() {
  return stopServer();
}

module.exports = { activate, deactivate };
