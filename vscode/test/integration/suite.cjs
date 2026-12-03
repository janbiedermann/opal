// The M7 editor leg (VS CODE.md §7.0): a real VS Code running the real
// extension over the vendored payload, asserting the behaviour the unit legs
// can only decide - the first-run notice, the gating of the server, the
// diagnostics that arrive while typing, the quickfix, the settings restart and
// the custom request. @vscode/test-electron loads this file inside the
// extension host and calls run(); the node-side half (test/editor.test.mjs)
// reads the summary below.
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vscode = require("vscode");

const EXTENSION_ID = "opal.opal";
const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "..", "package.json"), "utf8"));

const passed = [];
const failed = [];

async function test(name, body) {
  try {
    await body();
    passed.push(name);
    console.log(`ok - ${name}`);
  } catch (e) {
    failed.push(name);
    const where = e && e.stack ? e.stack.split("\n").slice(0, 3).join(" | ") : String(e);
    console.log(`not ok - ${name}: ${where}`);
  }
}

async function waitFor(what, predicate, ms = 30000) {
  const deadline = Date.now() + ms;
  for (;;) {
    const value = await predicate();
    if (value) return value;
    if (Date.now() > deadline) throw new Error(`timed out waiting for ${what}`);
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
}

function workspaceDir() {
  const folder = (vscode.workspace.workspaceFolders || [])[0];
  assert.ok(folder, "the session has a workspace folder");
  return folder.uri.fsPath;
}

function write(name, text) {
  const file = path.join(workspaceDir(), name);
  fs.writeFileSync(file, text);
  return vscode.Uri.file(file);
}

async function open(uri) {
  const document = await vscode.workspace.openTextDocument(uri);
  await vscode.window.showTextDocument(document);
  return document;
}

function findDiagnostic(uri, code) {
  return vscode.languages.getDiagnostics(uri).find((d) => d.code === code) || false;
}

module.exports.run = async function run() {
  const extension = vscode.extensions.getExtension(EXTENSION_ID);
  assert.ok(extension, `the extension is installed as ${EXTENSION_ID}`);
  const api = await extension.activate();

  await test("every contributed command is registered", async () => {
    const commands = new Set(await vscode.commands.getCommands(true));
    for (const contributed of manifest.contributes.commands) {
      assert.ok(commands.has(contributed.command), `${contributed.command} is contributed but not registered`);
    }
  });

  await test("with no choice recorded the notice runs and the server stays down", async () => {
    await open(write("clean.rb", "puts 1\n"));
    const notice = await waitFor("the first-run notice", () => api.lastNotice());
    assert.match(notice.text, /enable Opal/);
    assert.deepEqual(notice.items, ["Enable everywhere", "Enable here", "Not now"]);
    assert.match(notice.detail, /Opal's own semantics, not CRuby's/);
    assert.equal(api.askedFirstRun(), true, "the notice is asked once");
    assert.equal(api.choice().enabled, null, "the notice does not decide for the user");
    assert.equal(api.serverRunning(), false, "no server until a choice exists");
  });

  await test("Opal: Enable for this workspace starts the vendored server", async () => {
    await vscode.commands.executeCommand("opal.enableWorkspace");
    await waitFor("the initialize handshake", () => api.serverReady());
    assert.equal(api.serverRunning(), true);
    // The version pairing (VS CODE.md §7 M7): the manifest version is the core
    // of the engine version the bundled server reports.
    const engine = await waitFor("serverInfo.version", () => api.engineVersion());
    assert.equal(manifest.version, String(engine).match(/^\d+\.\d+\.\d+/)[0],
      `extension ${manifest.version} vs server ${engine}`);
  });

  await test("a parse error typed into the editor lands as an Opal diagnostic", async () => {
    const uri = write("typing.rb", "x = 42\nputs x\n");
    await open(uri);
    const edit = new vscode.WorkspaceEdit();
    edit.insert(uri, new vscode.Position(0, 7), "("); // `x = 42(`
    assert.ok(await vscode.workspace.applyEdit(edit), "the keystroke applied");
    const found = await waitFor("a parse diagnostic", () => {
      const diagnostic = vscode.languages.getDiagnostics(uri).find((d) => d.source === "opal");
      return diagnostic || false;
    });
    assert.ok(found.code, "the parse gate names the Prism diagnostic type");
    assert.equal(found.range.start.line, 0, "the finding points at the edited line");
  });

  await test("Thread.new answers the Opal-API diagnostic with its quickfix", async () => {
    const uri = write("thread.rb", "puts Thread.new { 1 }\n");
    await open(uri);
    const found = await waitFor("the unsupported.thread diagnostic", () => findDiagnostic(uri, "unsupported.thread"));
    // The built-in bridge wants a CodeActionKind string ("quickfix"), not a
    // context object - the server's own `only` filter then narrows the same way.
    const actions = await vscode.commands.executeCommand("vscode.executeCodeActionProvider", uri, found.range, "quickfix");
    const titles = (actions || []).map((action) => action.title);
    assert.ok(titles.some((title) => /Remove this call/.test(title)), `no Opal quickfix among ${JSON.stringify(titles)}`);
  });

  await test("an opal.server.* change restarts the server (S4)", async () => {
    const before = api.restarts();
    await vscode.workspace.getConfiguration().update("opal.server.trace", "messages", vscode.ConfigurationTarget.Workspace);
    await waitFor("the restart", () => api.restarts() > before);
    await waitFor("the server back up", () => api.serverReady());
    assert.equal(api.serverRunning(), true);
  });

  await test("Opal: Compile to JavaScript shows the server's compilation", async () => {
    await open(write("compile.rb", "puts 6 * 7\n"));
    await vscode.commands.executeCommand("opal.compileToJs");
    const editor = await waitFor("a JavaScript editor with the compiled code", () =>
      vscode.window.visibleTextEditors.find((e) => e.document.languageId === "javascript" && e.document.getText().length > 0) || false);
    assert.match(editor.document.getText(), /Opal/);
  });

  await test("Opal: Lint Workspace fills the Problems view", async () => {
    const uri = write("workspace-bad.rb", "def oops(\n");
    await vscode.commands.executeCommand("opal.lintWorkspace");
    const found = await waitFor("the workspace gate's findings", () => {
      const diagnostic = vscode.languages.getDiagnostics(uri).find((d) => d.source === "opal");
      return diagnostic || false;
    });
    assert.ok(found.message, "the finding carries the parser's message");
  });

  // M-A.4 (VSDEBUG.md §10): the one-command debug story over the vendored
  // opal-build.mjs. Two harness facts the probes pinned (VSDEBUG.md §6.9-10):
  // with console: integratedTerminal the debug TARGET is the auto-attached
  // child session (the parent proxy answers loadedSources with []), and DAP
  // continue must be fired, not awaited - its response arrives at the next
  // pause, so a looping program would hang the wait.
  await test("Opal: Debug File breaks in the Ruby file and the x-string mirror", async () => {
    const name = "debug_app";
    const uri = write(`${name}.rb`, [
      "# backtick_javascript: true",
      "def greet(name)",
      "  msg = \"hello #{name}\"",
      "  `console.log(String(#{msg}))`",
      "  %x{",
      "    var doubled = #{msg} + #{msg};",
      "    return doubled;",
      "  }",
      "end",
      "",
      "loop do",
      "  puts greet('hi').length",
      "  sleep 0.2",
      "end",
      "",
    ].join("\n"));
    await open(uri);

    const events = [];
    const seenMessages = new Set();
    const trackers = ["node", "pwa-node"].map((type) => vscode.debug.registerDebugAdapterTrackerFactory(type, {
      createDebugAdapterTracker: () => ({ onDidSendMessage: (m) => { if (m && !seenMessages.has(m)) { seenMessages.add(m); events.push(m); } } }),
    }));
    const sessions = [];
    const watchStart = vscode.debug.onDidStartDebugSession((s) => sessions.push(s));
    const terminated = [];
    const watchEnd = vscode.debug.onDidTerminateDebugSession((s) => terminated.push(s));
    try {
      await vscode.commands.executeCommand("opal.debugFile");
      await waitFor("the debug session", () => sessions.length > 0, 180000);
      await waitFor("the entry pause", () => events.find((e) => e.event === "stopped" && e.body.reason === "entry") || false, 60000);
      const target = await waitFor("the target session", async () => {
        for (const s of sessions) {
          const loaded = await s.customRequest("loadedSources").catch(() => ({ sources: [] }));
          if (loaded.sources && loaded.sources.length > 0) return s;
        }
        return null;
      }, 30000);

      // A gutter breakpoint on the Ruby loop line stops with the frame
      // naming the EDITOR file - the dir map's absolute-entry bridge, no
      // sourceMapPathOverrides anywhere.
      const rbBp = new vscode.SourceBreakpoint(new vscode.Location(uri, new vscode.Position(11, 2)));
      await vscode.debug.addBreakpoints([rbBp]);
      await new Promise((resolve) => setTimeout(resolve, 1500));
      target.customRequest("continue", {}).catch(() => {});
      const rbStop = await waitFor("the Ruby breakpoint stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "breakpoint") || false, 25000);
      const rbFrame = (await target.customRequest("stackTrace", { threadId: rbStop.body.threadId, startFrame: 0, levels: 1 })).stackFrames[0];
      assert.equal(rbFrame.source && rbFrame.source.path, uri.fsPath, "the Ruby frame names the editor file");
      assert.equal(rbFrame.line, 12, "the frame stops on the loop line");

      // The x-string mirror beside the copied sources: a breakpoint there
      // stops inside the body as JavaScript, JS locals live in evaluate.
      const mirror = path.join(workspaceDir(), ".opal-debug", name, "opal", "src",
        workspaceDir().replace(/^\/+/, ""), `${name}.rb.x1.js`);
      assert.ok(fs.existsSync(mirror), `the artifact mirror exists (${mirror})`);
      const mirrorLine = fs.readFileSync(mirror, "utf8").split("\n").findIndex((l) => l.includes("return doubled")) + 1;
      assert.ok(mirrorLine > 0, "the mirror carries the x-string body");
      const earlierStops = events.filter((e) => e.event === "stopped" && e.body.reason === "breakpoint").slice();
      const jsBp = new vscode.SourceBreakpoint(new vscode.Location(vscode.Uri.file(mirror), new vscode.Position(mirrorLine - 1, 4)));
      await vscode.debug.addBreakpoints([jsBp]);
      await new Promise((resolve) => setTimeout(resolve, 1500));
      target.customRequest("continue", {}).catch(() => {});
      const jsStop = await waitFor("the mirror breakpoint stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "breakpoint" && !earlierStops.includes(e)) || false, 25000);
      const jsStack = await target.customRequest("stackTrace", { threadId: jsStop.body.threadId, startFrame: 0, levels: 5 });
      const jsFrame = jsStack.stackFrames[0];
      assert.ok(String((jsFrame.source && jsFrame.source.path) || "").endsWith(`${name}.rb.x1.js`), "the stop is inside the mirror");
      const value = await target.customRequest("evaluate", { expression: "doubled", frameId: jsFrame.id, context: "repl" });
      assert.equal(value.result, "'hello hihello hi'", "the body's JavaScript local reads in the REPL");
      const below = jsStack.stackFrames.slice(1).map((f) => String((f.source && f.source.path) || ""));
      // The app's Ruby frames resolve onto the EDITOR file (the absolute-entry
      // bridge); the corelib dispatch frames below resolve onto the copied
      // tree under opal/src.
      assert.ok(below.some((p) => p === uri.fsPath), `a frame below names the editor file: ${JSON.stringify(below)}`);
      assert.ok(below.some((p) => p.includes(path.join("opal", "src"))), `a deeper frame resolves onto the copied tree: ${JSON.stringify(below)}`);

      await vscode.debug.removeBreakpoints([rbBp, jsBp]);
      target.customRequest("terminate", {}).catch(() => {});
      await waitFor("the target session to end", () => terminated.includes(target) || !vscode.debug.activeDebugSession, 20000);
    } finally {
      trackers.forEach((d) => d.dispose());
      watchStart.dispose();
      watchEnd.dispose();
      const active = vscode.debug.activeDebugSession;
      if (active) await vscode.debug.stopDebugging(active).catch(() => {});
    }
  });

  // M-B.1 B1 (VSDEBUG.md §11): the product command over the contributed
  // `opal` type - Opal: Debug File (Ruby Adapter) dir-builds the same
  // artifact as M-A.4 and launches it through vendor/opal-dap.mjs (VS Code
  // spawns it itself, manifest program+runtime), no js-debug in the loop.
  // The adapter session is a SINGLE session (no auto-attached child):
  // breakpoints, frames and scopes all ride its own DAP connection, and
  // the map math is the adapter's, not js-debug's.
  await test("Opal: Debug File (Ruby Adapter) breaks in Ruby and the x-string mirror", async () => {
    const name = "ruby_adapter_app";
    const uri = write(`${name}.rb`, [
      "# backtick_javascript: true",
      "def greet(name)",
      "  msg = \"hello #{name}\"",
      "  `console.log(String(#{msg}))`",
      "  %x{",
      "    var doubled = #{msg} + #{msg};",
      "    return doubled;",
      "  }",
      "end",
      "",
      "counts = { 'hi' => [1, 2] }",
      "loop do",
      "  puts greet('hi').length, counts['hi'].length",
      "  sleep 0.2",
      "end",
      "",
    ].join("\n"));
    await open(uri);

    const events = [];
    const seenMessages = new Set();
    const tracker = vscode.debug.registerDebugAdapterTrackerFactory("opal", {
      createDebugAdapterTracker: () => ({ onDidSendMessage: (m) => { if (m && !seenMessages.has(m)) { seenMessages.add(m); events.push(m); } } }),
    });
    const sessions = [];
    const watchStart = vscode.debug.onDidStartDebugSession((s) => sessions.push(s));
    const terminated = [];
    const watchEnd = vscode.debug.onDidTerminateDebugSession((s) => terminated.push(s));
    try {
      await vscode.commands.executeCommand("opal.debugFileRuby");
      const session = await waitFor("the opal session", () => sessions.find((s) => s.type === "opal") || null, 180000);
      assert.ok(sessions.every((s) => s.type === "opal"),
        `the opal adapter adds no child sessions: ${sessions.map((s) => s.type).join(",")}`);
      await waitFor("the entry stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "entry") || false, 30000);

      // A gutter breakpoint on the Ruby loop line: VS Code sends it as a
      // setBreakpoints for the EDITOR path, the adapter maps it through the
      // artifact's own .map, and the stop's top frame names the editor file.
      const rbBp = new vscode.SourceBreakpoint(new vscode.Location(uri, new vscode.Position(12, 2)));
      await vscode.debug.addBreakpoints([rbBp]);
      await new Promise((resolve) => setTimeout(resolve, 1500));
      session.customRequest("continue", {}).catch(() => {});
      const rbStop = await waitFor("the Ruby breakpoint stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "breakpoint") || false, 25000);
      const rbFrame = (await session.customRequest("stackTrace", { threadId: rbStop.body.threadId, startFrame: 0, levels: 1 })).stackFrames[0];
      assert.equal(rbFrame.source && rbFrame.source.path, uri.fsPath, "the Ruby frame names the editor file");
      assert.equal(rbFrame.line, 13, "the frame stops on the loop line");
      // B2: the stack is Ruby-ified - this stop sits in the top-level loop
      // block, and the frame says so (the raw CDP stack is ~20 frames of
      // $send/yield machinery; those are hidden).
      assert.equal(rbFrame.name, "block in <main>", `frame label: ${rbFrame.name}`);

      // B3: the values are Ruby. One "Ruby locals" scope (the compiler's
      // bindings are filtered), #inspect rendering, and a container that
      // expands on click.
      const scopes = await session.customRequest("scopes", { frameId: rbFrame.id });
      assert.deepEqual(scopes.scopes.map((s) => s.name), ["Ruby locals"], "the adapter serves scopes");
      const vars = await session.customRequest("variables", { variablesReference: scopes.scopes[0].variablesReference });
      const counts = vars.variables.find((v) => v.name === "counts");
      assert.equal(counts.value, '{"hi" => [1, 2]}', "Hash#inspect in the editor UI");
      const pairs = await session.customRequest("variables", { variablesReference: counts.variablesReference });
      assert.deepEqual(pairs.variables.map((v) => [v.name, v.value]), [['"hi"', "[1, 2]"]]);

      // B4: the console speaks Ruby - the adapter compiles the input with
      // the eval bridge over this frame's locals and runs it in the frame.
      const ev = await session.customRequest("evaluate",
        { expression: "counts['hi'].length + 1", frameId: rbFrame.id, context: "repl" });
      assert.equal(ev.result, "3", "the debug console evaluates Ruby");

      // B6: stepping hops over the dispatch machinery - stepIn from the
      // loop line surfaces in visible code (greet's body or its x-string
      // mirror), never inside the $send2/corelib chain it dived through.
      session.customRequest("stepIn", { threadId: rbStop.body.threadId }).catch(() => {});
      const stepStop = await waitFor("the step stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "step") || false, 25000);
      const stepFrame = (await session.customRequest("stackTrace",
        { threadId: stepStop.body.threadId, startFrame: 0, levels: 1 })).stackFrames[0];
      const stepPath = String((stepFrame.source && stepFrame.source.path) || "");
      assert.ok(stepPath === uri.fsPath || /\.rb\.x\d+\.js$/.test(stepPath), `the step stop surfaced in ${stepPath}`);
      assert.ok(!/\/(corelib|runtime)\//.test(stepPath) && !stepPath.startsWith("node:"),
        `stepIn stopped in machinery: ${stepPath}`);

      // B6: the Loaded Sources list from the adapter's own source index.
      const sources = await session.customRequest("loadedSources", {});
      const paths = (sources.sources || []).map((s) => String(s.path || s.name || ""));
      assert.ok(paths.some((p) => p.endsWith(`${name}.rb`)), `loadedSources lists the program: ${paths[0]}`);
      assert.ok(paths.some((p) => new RegExp(`${name}\\.rb\\.x\\d+\\.js$`).test(p)), "loadedSources lists the mirror");

      // The x-string mirror through the adapter: a gutter breakpoint beside
      // the copied sources stops inside the body as JavaScript, on the
      // mirror's own line.
      const out = path.join(workspaceDir(), ".opal-debug", name);
      const mirror = path.join(out, "opal", "src", workspaceDir().replace(/^\/+/, ""), `${name}.rb.x1.js`);
      assert.ok(fs.existsSync(mirror), `the artifact mirror exists (${mirror})`);
      const mirrorLine = fs.readFileSync(mirror, "utf8").split("\n").findIndex((l) => l.includes("return doubled")) + 1;
      const jsBp = new vscode.SourceBreakpoint(new vscode.Location(vscode.Uri.file(mirror), new vscode.Position(mirrorLine - 1, 4)));
      await vscode.debug.addBreakpoints([jsBp]);
      await new Promise((resolve) => setTimeout(resolve, 1500));
      const earlierStops = events.filter((e) => e.event === "stopped" && e.body.reason === "breakpoint").slice();
      session.customRequest("continue", {}).catch(() => {});
      const jsStop = await waitFor("the mirror breakpoint stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "breakpoint" && !earlierStops.includes(e)) || false, 25000);
      const jsFrame = (await session.customRequest("stackTrace", { threadId: jsStop.body.threadId, startFrame: 0, levels: 1 })).stackFrames[0];
      assert.ok(String((jsFrame.source && jsFrame.source.path) || "").endsWith(`${name}.rb.x1.js`), "the stop is inside the mirror");
      assert.equal(jsFrame.line, mirrorLine, "the mirror frame names the mirror line");

      await vscode.debug.removeBreakpoints([rbBp, jsBp]);
      session.customRequest("terminate", {}).catch(() => {});
      await waitFor("the adapter session to end", () => terminated.includes(session) || !vscode.debug.activeDebugSession, 20000);
    } finally {
      tracker.dispose();
      watchStart.dispose();
      watchEnd.dispose();
      const active = vscode.debug.activeDebugSession;
      if (active) await vscode.debug.stopDebugging(active).catch(() => {});
    }
  });

  // B6: the Loaded Sources view. The adapter serves it from its own source
  // index (supportsLoadedSourcesRequest): the program's Ruby file, the
  // x-string mirror beside the copied sources, and the corelib/runtime
  // sources marked deemphasized.
  await test("loadedSources lists the mapped sources (B6)", async () => {
    const name = "ruby_adapter_loaded";
    const uri = write(`${name}.rb`, [
      "# backtick_javascript: true",
      "def greet(name)",
      "  `console.log(String(#{name}))`",
      "end",
      "",
      "loop do",
      "  greet('hi')",
      "  sleep 0.2",
      "end",
      "",
    ].join("\n"));
    await open(uri);
    const sessions = [];
    const watchStart = vscode.debug.onDidStartDebugSession((s) => sessions.push(s));
    try {
      await vscode.commands.executeCommand("opal.debugFileRuby");
      const session = await waitFor("the opal session", () => sessions.find((s) => s.type === "opal") || null, 180000);
      const sources = await session.customRequest("loadedSources", {});
      assert.ok(Array.isArray(sources.sources) && sources.sources.length > 0, "the adapter serves loadedSources");
      const paths = sources.sources.map((s) => String(s.path || s.name || ""));
      assert.ok(paths.some((p) => p.endsWith(`${name}.rb`)), `the program source is listed: ${paths[0]}`);
      assert.ok(paths.some((p) => new RegExp(`${name}\\.rb\\.x\\d+\\.js$`).test(p)), "the mirror source is listed");
      const core = sources.sources.filter((s) => /\/(corelib|runtime)\//.test(String(s.path || s.name || "")));
      assert.ok(core.length > 0, "the corelib sources are listed");
      assert.ok(core.every((s) => s.presentationHint === "deemphasize"), "the corelib sources are deemphasized");
      await session.customRequest("terminate", {}).catch(() => {});
    } finally {
      watchStart.dispose();
      const active = vscode.debug.activeDebugSession;
      if (active) await vscode.debug.stopDebugging(active).catch(() => {});
    }
  });

  // B6: machinery-transparent stepping through the editor UI. The app's
  // code lives in one file, so every frame's source is visible in the
  // stack: a stepIn from a call site surfaced inside a def body - never
  // inside corelib or the dispatch machinery.
  await test("stepIn lands in visible code through the editor (B6)", async () => {
    const name = "ruby_adapter_step";
    const uri = write(`${name}.rb`, [
      "def double(n)",
      "  n * 2",
      "end",
      "",
      "total = 0",
      "loop do",
      "  total = double(total)",
      "  sleep 0.2",
      "end",
      "",
    ].join("\n"));
    await open(uri);
    const events = [];
    const seenMessages = new Set();
    const tracker = vscode.debug.registerDebugAdapterTrackerFactory("opal", {
      createDebugAdapterTracker: () => ({ onDidSendMessage: (m) => { if (m && !seenMessages.has(m)) { seenMessages.add(m); events.push(m); } } }),
    });
    const sessions = [];
    const watchStart = vscode.debug.onDidStartDebugSession((s) => sessions.push(s));
    try {
      await vscode.commands.executeCommand("opal.debugFileRuby");
      const session = await waitFor("the opal session", () => sessions.find((s) => s.type === "opal") || null, 180000);
      await waitFor("the entry stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "entry") || false, 30000);
      const callBp = new vscode.SourceBreakpoint(new vscode.Location(uri, new vscode.Position(6, 2)));
      await vscode.debug.addBreakpoints([callBp]);
      await new Promise((resolve) => setTimeout(resolve, 1500));
      session.customRequest("continue", {}).catch(() => {});
      const bpStop = await waitFor("the call-site stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "breakpoint") || false, 25000);
      session.customRequest("stepIn", { threadId: bpStop.body.threadId }).catch(() => {});
      const stepStop = await waitFor("the step stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "step") || false, 25000);
      const frame = (await session.customRequest("stackTrace",
        { threadId: stepStop.body.threadId, startFrame: 0, levels: 1 })).stackFrames[0];
      assert.equal(frame.source && frame.source.path, uri.fsPath, "the step surfaced in the app file");
      assert.equal(frame.line, 2, `stepIn landed in the def body (line ${frame.line})`);
      await vscode.debug.removeBreakpoints([callBp]);
      session.customRequest("terminate", {}).catch(() => {});
    } finally {
      tracker.dispose();
      watchStart.dispose();
      const active = vscode.debug.activeDebugSession;
      if (active) await vscode.debug.stopDebugging(active).catch(() => {});
    }
  });

  // B5: the Ruby exception filters through the real UI. The "raised"
  // filter stops the raise BEFORE it propagates (name from the raise site,
  // the compiled Kernel#raise funnel), and continuing an UNCAUGHT raise
  // must still end the session: node holds a debugged process after
  // printing the uncaught trace ("Waiting for the debugger to
  // disconnect..."), and closing the CDP socket is what releases it.
  await test("the raised filter stops a Ruby raise in the editor (B5)", async () => {
    const name = "ruby_adapter_raises";
    const uri = write(`${name}.rb`, [
      "i = 0",
      "loop do",
      "  i += 1",
      "  raise KeyError, \"planned #{i}\" if i == 2",
      "  sleep 0.2",
      "  break if i >= 5",
      "end",
      "",
    ].join("\n"));
    await open(uri);
    const events = [];
    const seenMessages = new Set();
    const tracker = vscode.debug.registerDebugAdapterTrackerFactory("opal", {
      createDebugAdapterTracker: () => ({ onDidSendMessage: (m) => { if (m && !seenMessages.has(m)) { seenMessages.add(m); events.push(m); } } }),
    });
    const sessions = [];
    const watchStart = vscode.debug.onDidStartDebugSession((s) => sessions.push(s));
    const terminated = [];
    const watchEnd = vscode.debug.onDidTerminateDebugSession((s) => terminated.push(s));
    try {
      await vscode.commands.executeCommand("opal.debugFileRuby");
      const session = await waitFor("the opal session", () => sessions.find((s) => s.type === "opal") || null, 180000);
      await waitFor("the entry stop", () =>
        events.find((e) => e.event === "stopped" && e.body.reason === "entry") || false, 30000);
      await session.customRequest("setExceptionBreakpoints", { filters: ["raised"] });
      const mark = events.length;
      session.customRequest("continue", {}).catch(() => {});
      const stop = await waitFor("the exception stop", () =>
        events.slice(mark).find((e) => e.event === "stopped" && e.body.reason === "exception") || false, 30000);
      assert.equal(stop.body.description, "KeyError", `exception stop: ${JSON.stringify(stop.body)}`);
      const info = await session.customRequest("exceptionInfo", { threadId: stop.body.threadId });
      assert.equal(info.exceptionId, "KeyError", `exceptionInfo: ${JSON.stringify(info)}`);
      assert.match(info.message || "", /planned 2/);
      session.customRequest("continue", {}).catch(() => {});
      await waitFor("the session to end after the uncaught raise", () => terminated.includes(session), 30000);
    } finally {
      tracker.dispose();
      watchStart.dispose();
      watchEnd.dispose();
      const active = vscode.debug.activeDebugSession;
      if (active) await vscode.debug.stopDebugging(active).catch(() => {});
    }
  });

  console.log(`[opal-e2e] ${passed.length} passed, ${failed.length} failed`);
  if (failed.length) {
    console.log(`[opal-e2e] failed: ${failed.join("; ")}`);
    process.exitCode = 1;
  }
  return failed.length ? 1 : 0;
};
