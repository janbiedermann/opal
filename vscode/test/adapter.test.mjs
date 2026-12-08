// The `opal` DAP adapter (VSDEBUG.md §11 M-B): the vscode/adapter/ tree
// bundled into the vendored opal-dap.mjs. Four legs:
//   framing      - the DAP Content-Length codec;
//   SourceIndex  - the dir-mode .map tables (Ruby line -> generated
//                  position -> back), on a real artifact;
//   bundle       - js_linker + terser produce a relocatable file;
//   session e2e  - the DAP<->CDP spine over the built bundle: entry stop,
//                  Ruby-line and x-string-mirror breakpoints, the
//                  Ruby-ified call stack (B2), Ruby values through the
//                  debuggee's own #inspect with lazy expansion (B3) next to
//                  the JavaScript view of the x-string body, the Ruby
//                  console with its raise/syntax-error answers (B4),
//                  terminate, and the debuggee dying with the client.
// The fixture artifact is a dir build of an ABSOLUTE entry path - exactly
// what M-A's Debug File produces and what the map bridge pins.
import { test, describe, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync, existsSync } from "node:fs";
import net from "node:net";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

import { encodeMessage, makeReader } from "../adapter/framing.mjs";
import { SourceIndex } from "../adapter/source_index.mjs";
import { buildAdapterBundle } from "../../tasks/vscode/bundle.mjs";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..", "..");

const APP_SOURCE = `# backtick_javascript: true

def greet(name)
  msg = "hello #{name}"
  %x{
    var doubled = #{msg} + #{msg};
    return doubled;
  }
end

i = 0; data = { "a" => [1, 2, 3] } # (one line: the line-number pins below)
loop do
  puts data["a"].length, greet("hi").length
  i += 1
  break if i >= 3
  sleep 0.2
end
`;

const DIR = mkdtempSync(join(tmpdir(), "opal-adapter-"));
const WS = join(DIR, "app"); // the "workspace": the fixture app lives here, at an absolute path
const OUT = join(DIR, "out");
const ADAPTER = join(DIR, "opal-dap.mjs");
let index = null;

// B5's fixture: a raise nothing rescues, so the exception filters are the
// only thing that can stop it (and the uncaught exit + its SystemExit hop
// must not stop either).
const RAISE_SOURCE = `i = 0
loop do
  i += 1
  raise KeyError, "planned #{i}" if i == 2
  sleep 0.2
  break if i >= 5
end
puts "reached the end"
`;
const OUT2 = join(DIR, "out2");

before(async () => {
  mkdirSync(WS, { recursive: true });
  const app = join(WS, "app.rb");
  writeFileSync(app, APP_SOURCE);
  // Dir-mode debug build with mirrors, the M-A contract, through the CLI.
  const build = spawnSync(process.execPath, [join(ROOT, "exe", "opal"), "--directory", "--xstring-source-maps", "-o", OUT, app],
    { cwd: ROOT, encoding: "utf8" });
  assert.equal(build.status, 0, `artifact build failed: ${build.stderr}`);
  const app2 = join(WS, "raises.rb");
  writeFileSync(app2, RAISE_SOURCE);
  const build2 = spawnSync(process.execPath, [join(ROOT, "exe", "opal"), "--directory", "-o", OUT2, app2],
    { cwd: ROOT, encoding: "utf8" });
  assert.equal(build2.status, 0, `raise fixture build failed: ${build2.stderr}`);
  const bundle = await buildAdapterBundle();
  writeFileSync(ADAPTER, `#!/usr/bin/env node\n${bundle}`);
  index = new SourceIndex(OUT);
});

after(() => rmSync(DIR, { recursive: true, force: true }));

describe("the DAP framing", () => {
  test("encodes and re-reads messages across arbitrary chunk splits", () => {
    const out = [];
    encodeMessage({ seq: 1, type: "event", event: "x", body: { t: "héllo" } }, (s) => out.push(s));
    const bytes = Buffer.from(out.join(""));
    const got = [];
    const feed = makeReader((m) => got.push(m));
    for (let i = 0; i < bytes.length; i += 3) feed(bytes.subarray(i, i + 3));
    assert.deepEqual(got, [{ seq: 1, type: "event", event: "x", body: { t: "héllo" } }]);
  });
});

describe("the source-map index of a dir-mode artifact", () => {
  const app = () => join(WS, "app.rb");

  test("keys the Ruby source by its absolute editor path (the M-A bridge)", () => {
    assert.ok(index.bySource.has(app()), [...index.bySource.keys()].filter((k) => k.includes("app.rb")).join(", "));
  });

  test("resolves x-string mirror sources under opal/src (sourceRoot URL math)", () => {
    const mirror = [...index.bySource.keys()].find((k) => /app\.rb\.x\d+\.js$/.test(k));
    assert.ok(mirror, "no mirror source indexed");
    assert.ok(mirror.startsWith(join(OUT, "opal", "src")), mirror);
  });

  test("Ruby lines map to generated positions and back", () => {
    const hit = index.generatedFor(app(), 13); // the puts line
    assert.ok(hit && hit.segs.length > 0, "no segments for the puts line");
    const g = hit.segs[0];
    const back = index.originalFor(hit.entry.scriptUrl, g.genLine0, g.genCol0);
    assert.equal(back.path, app());
    assert.equal(back.line, 13);
  });

  test("lines with no mapping answer null", () => {
    assert.equal(index.generatedFor(app(), 1000), null);
  });
});

describe("the adapter bundle", () => {
  test("is relocatable: no checkout path baked into the file", async () => {
    const bundle = await buildAdapterBundle();
    assert.ok(!bundle.includes(ROOT), "the bundle names the checkout directory");
    assert.ok(existsSync(ADAPTER));
  });
});

// The spine, over the BUILT bundle (the same file the extension ships).
describe("the debug session end to end", () => {
  const PORT = 9411;

  test("entry stop, mapped breakpoints, mapped frames, variables, terminate", async () => {
    const app = join(WS, "app.rb");
    const mirror = [...index.bySource.keys()].find((k) => /app\.rb\.x\d+\.js$/.test(k));
    assert.ok(mirror, "no mirror source in the index");
    const child = spawn(process.execPath, [ADAPTER], { stdio: ["pipe", "pipe", "pipe"] });
    const events = [];
    const responses = new Map();
    const adapterLog = [];
    child.stdout.on("data", makeReader((m) => {
      if (m.type === "event") events.push(m);
      else if (m.type === "response") responses.set(m.request_seq, m);
    }));
    child.stderr.on("data", (d) => adapterLog.push(d.toString()));

    let seq = 0;
    const request = (command, args = {}) => {
      seq += 1;
      encodeMessage({ seq, type: "request", command, arguments: args }, (s) => child.stdin.write(s));
      return seq;
    };
    const wait = (label, find, ms = 15000) => new Promise((res, rej) => {
      const started = Date.now();
      const iv = setInterval(() => {
        const hit = find();
        if (hit) { clearInterval(iv); res(hit); return; }
        if (Date.now() - started > ms) {
          clearInterval(iv);
          rej(new Error(`timeout: ${label}; events=${JSON.stringify(events.map((e) => e.event))} stderr=${adapterLog.join("").slice(0, 500)}`));
        }
      }, 20);
    });
    const stoppedAfter = (mark) => () => events.slice(mark).find((e) => e.event === "stopped");

    try {
      request("initialize", { adapterID: "opal" });
      const init = await wait("initialize", () => responses.get(seq));
      assert.equal(init.success, true, init.message);
      // VS Code needs the capabilities declared AND pushed as the DAP
      // Capabilities event: 1.149's configurationDone gate only sees the
      // event-path merge (probe: without the event the editor leg stalls
      // before configurationDone, and the entry stop never arrives).
      assert.ok(init.body.capabilities.supportsConfigurationDoneRequest);
      assert.ok(init.body.capabilities.supportsEvaluateForHovers, "hover/watch evaluation");
      await wait("capabilities event", () =>
        events.find((e) => e.event === "capabilities" &&
          e.body.capabilities.supportsConfigurationDoneRequest));

      request("launch", { program: OUT, stopOnEntry: true, debugPort: PORT });
      await wait("launch", () => responses.get(seq));
      await wait("initialized", () => events.find((e) => e.event === "initialized"));

      // Ruby breakpoint (editor path) and mirror breakpoint.
      request("setBreakpoints", { source: { path: app }, breakpoints: [{ line: 13 }] });
      const rb = await wait("setBreakpoints rb", () => responses.get(seq));
      assert.equal(rb.body.breakpoints[0].verified, true, `ruby bp: ${rb.message || ""}`);
      // Ruby breakpoint (editor path) and mirror breakpoint. The mirror
      // breakpoint lands on the body's `return` line (the mirror file is
      // the body verbatim in a 2-line function shell), so the body's own
      // JavaScript local `doubled` is already assigned at that stop.
      const mirrorLine = readFileSync(mirror, "utf8").split("\n").findIndex((l) => l.includes("return doubled")) + 1;
      assert.ok(mirrorLine > 1, "the mirror body line");
      request("setBreakpoints", { source: { path: mirror }, breakpoints: [{ line: mirrorLine }] });
      const mb = await wait("setBreakpoints mirror", () => responses.get(seq));
      assert.equal(mb.body.breakpoints[0].verified, true, `mirror bp: ${mb.message || ""}`);

      request("setExceptionBreakpoints", { filters: [] });
      request("configurationDone", {});

      let mark = events.length;
      const entry = await wait("entry stop", stoppedAfter(mark));
      assert.equal(entry.body.reason, "entry", JSON.stringify(entry.body));

      // First breakpoint hit: the puts line in the EDITOR file.
      mark = events.length;
      request("continue", { threadId: 1 }); // never await the resume leg
      const stop1 = await wait("stop at the puts line", stoppedAfter(mark));
      assert.equal(stop1.body.reason, "breakpoint");
      request("stackTrace", { threadId: 1, startFrame: 0, levels: 8 });
      const st = await wait("stackTrace", () => responses.get(seq));
      const top = st.body.stackFrames[0];
      assert.equal(top.source.path, app, `top frame ${top.source && top.source.path}`);
      assert.equal(top.line, 13, `top line ${top.line}`);

      request("scopes", { frameId: top.id });
      const sc = await wait("scopes", () => responses.get(seq));

      // B3 (VSDEBUG.md §11): a Ruby frame answers ONE "Ruby locals" scope
      // (the compiler's file bindings - $send, nil, Opal - are filtered
      // out), every value renders through the debuggee's own #inspect, and
      // a container expands lazily by path: clicking the Hash asks for its
      // pairs, clicking a pair asks for that Array's elements.
      assert.deepEqual(sc.body.scopes.map((s) => s.name), ["Ruby locals"]);
      request("variables", { variablesReference: sc.body.scopes[0].variablesReference });
      const vars = await wait("variables", () => responses.get(seq));
      const byName = new Map(vars.body.variables.map((v) => [v.name, v]));
      assert.ok(!byName.has("$send") && !byName.has("nil") && !byName.has("Opal"),
        `compiler bindings leaked: ${[...byName.keys()]}`);
      assert.equal(byName.get("i").value, "0", "Integer#inspect");
      assert.equal(byName.get("data").value, '{"a" => [1, 2, 3]}', "Hash#inspect");
      assert.ok(byName.get("data").variablesReference > 0, "a Hash must expand");
      const expand = async (vref) => {
        request("variables", { variablesReference: vref });
        return (await wait(`variables ${vref}`, () => responses.get(seq))).body.variables;
      };
      const pairs = await expand(byName.get("data").variablesReference);
      assert.deepEqual(pairs.map((v) => [v.name, v.value]), [['"a"', "[1, 2, 3]"]], "pairs keyed by the key's own inspect");
      const items = await expand(pairs[0].variablesReference);
      assert.deepEqual(items.map((v) => [v.name, v.value]), [["0", "1"], ["1", "2"], ["2", "3"]]);

      // B2 (VSDEBUG.md §11): the Ruby-ified call stack at this stop - the
      // raw CDP stack is ~20 frames (probe: 30 inside corelib each); the
      // adapter hides send/yield/Module/runtime machinery, collapses the
      // break-IIFE duplicates, labels the loop block "block in <main>"
      // and the corelib def "Klass#loop" (class from the receiver).
      request("stackTrace", { threadId: 1, startFrame: 0, levels: 20 });
      const st2 = await wait("stackTrace 2", () => responses.get(seq));
      const names = st2.body.stackFrames.map((f) => f.name);
      assert.equal(names[0], "block in <main>", `top frame: ${JSON.stringify(names)}`);
      assert.ok(names.some((n) => /#loop$/.test(n)), `no class-qualified loop frame: ${JSON.stringify(names)}`);
      assert.ok(st2.body.stackFrames.length <= 6, `too many frames: ${JSON.stringify(names)}`);
      assert.ok(!names.some((n) => /send|yield|\$\$\d|Module|Opal\./.test(n)), `machinery leaked: ${JSON.stringify(names)}`);

      // B4 (VSDEBUG.md §11): the Ruby console. The expression compiles
      // with the eval bridge over the frame's Ruby locals, runs inside the
      // paused frame through Opal.dbg.run, and renders through #inspect.
      // A raise answers a DAP error (and leaves no $! leak - the swallowed
      // push must pair with pop_exception); console puts lands in the
      // output events; a Ruby syntax error is named as one.
      request("evaluate", { expression: "data[\"a\"].length + i", frameId: 1, context: "repl" });
      const ev = await wait("evaluate repl", () => responses.get(seq));
      assert.equal(ev.body && ev.body.result, "3", `console evaluate: ${ev.message || ""}`);
      request("evaluate", { expression: "data", context: "hover" });
      assert.equal((await wait("evaluate hover", () => responses.get(seq))).body.result,
        '{"a" => [1, 2, 3]}', "hover renders through #inspect");
      request("evaluate", { expression: "raise \"boom\"", context: "repl" });
      const evRaise = await wait("evaluate raise", () => responses.get(seq));
      assert.equal(evRaise.success, false, "a raise must fail the evaluate");
      assert.match(evRaise.message, /RuntimeError: boom/);
      request("evaluate", { expression: "$!.nil?", context: "repl" });
      assert.equal((await wait("evaluate $!", () => responses.get(seq))).body.result, "true",
        "the swallowed raise must leave no $! leak (pop_exception pairing)");
      request("evaluate", { expression: "puts 'from the repl'", context: "repl" });
      assert.equal((await wait("evaluate puts", () => responses.get(seq))).body.result, "nil",
        "puts answers nil, like Kernel#puts");
      await wait("console output of puts", () =>
        events.find((e) => e.event === "output" && /from the repl/.test(e.body.output || "")),
        5000);
      request("evaluate", { expression: "1 +", context: "repl" });
      const evSyn = await wait("evaluate syntax error", () => responses.get(seq));
      assert.equal(evSyn.success, false);
      assert.match(evSyn.message, /syntax error/);
      // `return`/`next` in console input answer CRuby's own way: the
      // orphan-return option makes the program raise LocalJumpError, and
      // `next` outside a block is a parse error.
      request("evaluate", { expression: "return 5", context: "repl" });
      const evRet = await wait("evaluate return", () => responses.get(seq));
      assert.equal(evRet.success, false);
      assert.match(evRet.message, /LocalJumpError: unexpected return/);
      request("evaluate", { expression: "next", context: "repl" });
      const evNext = await wait("evaluate next", () => responses.get(seq));
      assert.equal(evNext.success, false);
      assert.match(evNext.message, /syntax error/);

      // B3's other half: the x-string body keeps the JAVASCRIPT view. The
      // mirror breakpoint (set above, line 4 = the body's `return doubled`)
      // stops inside the body; its frame is not a Ruby one, so the scopes
      // are the raw CDP JavaScript scopes and JS locals read as JS.
      mark = events.length;
      request("continue", { threadId: 1 });
      const stop2 = await wait("stop in the x-string body", stoppedAfter(mark));
      assert.equal(stop2.body.reason, "breakpoint");
      request("stackTrace", { threadId: 1, startFrame: 0, levels: 4 });
      const st3 = await wait("stackTrace 3", () => responses.get(seq));
      const jsTop = st3.body.stackFrames[0];
      assert.match(jsTop.source.path, /app\.rb\.x\d+\.js$/, `mirror frame: ${jsTop.source.path}`);
      request("scopes", { frameId: jsTop.id });
      const jsSc = await wait("js scopes", () => responses.get(seq));
      assert.ok(jsSc.body.scopes.length > 0 && !jsSc.body.scopes.some((s) => s.name === "Ruby locals"),
        `mirror frame scopes: ${jsSc.body.scopes.map((s) => s.name)}`);
      const jsVars = await expand(jsSc.body.scopes.find((s) => s.variablesReference).variablesReference);
      assert.equal(jsVars.find((v) => v.name === "doubled").value, "hello hihello hi", "JS locals of the %x{} body");

      // The console follows the frame's language (B4): in a mirror frame
      // the console evaluates JavaScript, like the M-A model.
      request("evaluate", { expression: "doubled.length", frameId: jsTop.id, context: "repl" });
      const evJs = await wait("evaluate js", () => responses.get(seq));
      assert.equal(evJs.body && evJs.body.result, "16", `js console: ${evJs.message || ""}`);

      mark = events.length;
      request("terminate", {});
      await wait("terminated", () => events.slice(mark).find((e) => e.event === "terminated"));
    } finally {
      child.kill();
    }
  });

  test("the debuggee dies when the client vanishes (no orphan on the inspect port)", async () => {
    const child = spawn(process.execPath, [ADAPTER], { stdio: ["pipe", "pipe", "pipe"] });
    const events = [];
    const responses = new Map();
    child.stdout.on("data", makeReader((m) => {
      if (m.type === "event") events.push(m);
      else responses.set(m.request_seq, m);
    }));
    let seq = 0;
    const request = (command, args = {}) => {
      seq += 1;
      encodeMessage({ seq, type: "request", command, arguments: args }, (s) => child.stdin.write(s));
      return seq;
    };
    const wait = (label, find, ms = 15000) => new Promise((res, rej) => {
      const started = Date.now();
      const iv = setInterval(() => {
        const hit = find();
        if (hit) { clearInterval(iv); res(hit); return; }
        if (Date.now() - started > ms) { clearInterval(iv); rej(new Error(`timeout: ${label}`)); }
      }, 20);
    });
    const portFree = () => new Promise((res) => {
      const so = net.connect(9412, "127.0.0.1");
      so.on("connect", () => { so.destroy(); res(false); });
      so.on("error", () => res(true));
    });
    try {
      request("initialize", { adapterID: "opal" });
      await wait("initialize", () => responses.get(seq));
      request("launch", { program: OUT, stopOnEntry: true, debugPort: 9412 });
      await wait("launch", () => responses.get(seq));
      request("setExceptionBreakpoints", { filters: [] });
      await wait("setExceptionBreakpoints", () => responses.get(seq));
      request("configurationDone", {});
      await wait("configurationDone", () => responses.get(seq));
      await wait("entry stop", () => events.find((e) => e.event === "stopped"));
      assert.equal(await portFree(), false, "the debuggee should hold its port while attached");

      // The client disappears without a terminate/disconnect (VS Code killed
      // the adapter, a test aborted): the adapter must take the --inspect-brk
      // child with it, or it sits at its breakpoint squatting the port.
      child.stdin.end();
      await wait("the inspect port to be released", () => portFree(), 15000);
    } finally {
      child.kill();
    }
  });
});

describe("the Ruby exception filters (B5)", () => {
  async function session() {
    const child = spawn(process.execPath, [ADAPTER], { stdio: ["pipe", "pipe", "pipe"] });
    const events = [];
    const responses = new Map();
    child.stdout.on("data", makeReader((m) => {
      if (m.type === "event") events.push(m);
      else responses.set(m.request_seq, m);
    }));
    let seq = 0;
    const request = (command, args = {}) => {
      seq += 1;
      encodeMessage({ seq, type: "request", command, arguments: args }, (s) => child.stdin.write(s));
      return seq;
    };
    const wait = (label, find, ms = 20000) => new Promise((res, rej) => {
      const started = Date.now();
      const iv = setInterval(() => {
        const hit = find();
        if (hit) { clearInterval(iv); res(hit); return; }
        if (Date.now() - started > ms) { clearInterval(iv); rej(new Error(`timeout: ${label}`)); }
      }, 20);
    });
    const send = async (command, args = {}) => {
      const s = request(command, args);
      return wait(command, () => responses.get(s));
    };
    const stops = (mark = 0) => events.slice(mark).filter((e) => e.event === "stopped");
    await send("initialize", { adapterID: "opal" });
    return { child, events, send, wait, stops };
  }

  // Walk the exception stops until the named class shows up (the "raised"
  // filter also stops real raises inside the runtime's own boot - the
  // label says ALL raises, before rescue - so a boot stop may need one
  // continue first).
  async function walkToStop(s, className) {
    let mark = 0;
    for (let guard = 0; guard < 12; guard += 1) {
      const stop = await s.wait(`exception stop (${className})`, () =>
        s.stops(mark).find((e) => e.body.reason === "exception"));
      if (stop.body.description === className) return stop;
      mark = s.events.indexOf(stop) + 1;
      s.send("continue", { threadId: 1 });
    }
    throw new Error(`no ${className} exception stop among ${s.stops().length} stops`);
  }

  test("the raised filter stops every raise; exceptionInfo names the Ruby class; the SystemExit hop does not stop", async () => {
    const s = await session();
    try {
      const init = await s.wait("capabilities event", () => s.events.find((e) => e.event === "capabilities"));
      assert.ok(init.body.capabilities.supportsExceptionOptions, "class filters need setExceptionOptions");
      await s.send("launch", { program: OUT2, stopOnEntry: false, debugPort: 9413 });
      await s.wait("initialized", () => s.events.find((e) => e.event === "initialized"));
      await s.send("setExceptionBreakpoints", { filters: ["raised"] });
      await s.send("configurationDone", {});
      const stop = await walkToStop(s, "KeyError");
      assert.match(stop.body.text || "", /planned 2/, `stopped text: ${stop.body.text}`);
      const info = await s.send("exceptionInfo", { threadId: 1 });
      assert.equal(info.body.exceptionId, "KeyError");
      assert.equal(info.body.breakMode, "always");
      assert.match(info.body.message, /planned 2/);
      // Uncaught: continuing lets the program die - and the queue's
      // SystemExit shutdown hop must never surface as a stop.
      const mark = s.events.length;
      s.send("continue", { threadId: 1 });
      await s.wait("terminated", () => s.events.slice(mark).find((e) => e.event === "terminated"));
      assert.equal(s.stops(mark).filter((e) => e.body.reason === "exception").length, 0,
        "the SystemExit exit hop is machinery, not a user raise");
    } finally {
      s.child.kill();
    }
  });

  test("a class filter matches like a rescue: StandardError catches the KeyError", async () => {
    const s = await session();
    try {
      await s.send("launch", { program: OUT2, stopOnEntry: false, debugPort: 9414 });
      await s.wait("initialized", () => s.events.find((e) => e.event === "initialized"));
      await s.send("setExceptionBreakpoints", { filters: [] });
      await s.send("setExceptionOptions", { exceptionOptions: [
        { path: [{ names: ["StandardError"] }], breakMode: "always" },
      ] });
      await s.send("configurationDone", {});
      const stop = await walkToStop(s, "KeyError"); // the ancestor chain did the match
      assert.match(stop.body.text || "", /planned 2/);
      const mark = s.events.length;
      s.send("continue", { threadId: 1 });
      await s.wait("terminated", () => s.events.slice(mark).find((e) => e.event === "terminated"));
    } finally {
      s.child.kill();
    }
  });

  test("a never-break class is excluded even inside a matched ancestor", async () => {
    const s = await session();
    try {
      await s.send("launch", { program: OUT2, stopOnEntry: false, debugPort: 9415 });
      await s.wait("initialized", () => s.events.find((e) => e.event === "initialized"));
      await s.send("setExceptionBreakpoints", { filters: [] });
      await s.send("setExceptionOptions", { exceptionOptions: [
        { path: [{ names: ["StandardError"] }], breakMode: "always" },
        { path: [{ names: ["KeyError"] }], breakMode: "never" },
      ] });
      await s.send("configurationDone", {});
      // The KeyError is denied, so the program just runs to its uncaught
      // death with no stop on it.
      await s.wait("terminated", () => s.events.find((e) => e.event === "terminated"));
      assert.equal(s.stops().filter((e) => e.body.reason === "exception").length, 0,
        `unwanted exception stops: ${JSON.stringify(s.stops())}`);
    } finally {
      s.child.kill();
    }
  });

  test("a negated name in the class filter excludes its class", async () => {
    const s = await session();
    try {
      await s.send("launch", { program: OUT2, stopOnEntry: false, debugPort: 9417 });
      await s.wait("initialized", () => s.events.find((e) => e.event === "initialized"));
      await s.send("setExceptionBreakpoints", { filters: ["raised"] });
      // VS Code's exception-input "!StandardError" arrives as a negated
      // name segment: the raised filter stays on, this chain stays out.
      await s.send("setExceptionOptions", { exceptionOptions: [
        { path: [{ names: ["StandardError"], negate: true }], breakMode: "always" },
      ] });
      await s.send("configurationDone", {});
      // The only user raise (the KeyError through StandardError) is negated,
      // so the program runs to its uncaught death with no stop on it.
      await s.wait("terminated", () => s.events.find((e) => e.event === "terminated"));
      assert.equal(s.stops().filter((e) => e.body.reason === "exception").length, 0,
        `the negated class still stopped: ${JSON.stringify(s.stops())}`);
    } finally {
      s.child.kill();
    }
  });
});

describe("stepping and loaded sources (B6)", () => {
  const PORT = 9416;

  test("steps hop over the dispatch machinery, and the maps list the sources", async () => {
    const app = join(WS, "app.rb");
    const child = spawn(process.execPath, [ADAPTER], { stdio: ["pipe", "pipe", "pipe"] });
    const events = [];
    const responses = new Map();
    child.stdout.on("data", makeReader((m) => {
      if (m.type === "event") events.push(m);
      else responses.set(m.request_seq, m);
    }));
    let seq = 0;
    const request = (command, args = {}) => {
      seq += 1;
      encodeMessage({ seq, type: "request", command, arguments: args }, (s) => child.stdin.write(s));
      return seq;
    };
    const wait = (label, find, ms = 25000) => new Promise((res, rej) => {
      const started = Date.now();
      const iv = setInterval(() => {
        const hit = find();
        if (hit) { clearInterval(iv); res(hit); return; }
        if (Date.now() - started > ms) { clearInterval(iv); rej(new Error(`timeout: ${label}`)); }
      }, 20);
    });
    const send = async (command, args = {}) => {
      const s = request(command, args);
      return wait(command, () => responses.get(s));
    };
    const stoppedAfter = (mark) => () => events.slice(mark).find((e) => e.event === "stopped");
    const topFrame = async (body) => {
      const s = request("stackTrace", { threadId: body.threadId, startFrame: 0, levels: 1 });
      const r = await wait("stackTrace", () => responses.get(s));
      return r.body.stackFrames[0];
    };
    const visible = (path, label) => {
      // app.rb or its x-string mirror - never corelib/runtime/node/launcher.
      assert.ok(path === app || /\.rb\.x\d+\.js$/.test(path), `${label} surfaced in ${path}`);
      assert.ok(!/\/(corelib|runtime)\//.test(path) && !path.startsWith("node:"), `${label} stopped in machinery: ${path}`);
    };

    try {
      await send("initialize", { adapterID: "opal" });
      const caps = await wait("capabilities event", () => events.find((e) => e.event === "capabilities"));
      assert.ok(caps.body.capabilities.supportsLoadedSourcesRequest, "the Loaded Sources pane needs the capability");
      await send("launch", { program: OUT, stopOnEntry: true, debugPort: PORT });
      await wait("initialized", () => events.find((e) => e.event === "initialized"));
      await send("setBreakpoints", { source: { path: app }, breakpoints: [{ line: 13 }] });
      await send("setExceptionBreakpoints", { filters: [] });
      await send("configurationDone", {});

      let mark = events.length;
      await wait("entry stop", stoppedAfter(mark));

      // Loaded Sources: the artifact's own maps ARE the registry - the
      // editor file, the mirror, and corelib Ruby sources (deemphasized
      // like their frames).
      const ls = await send("loadedSources", {});
      const paths = ls.body.sources.map((s) => s.path);
      assert.ok(paths.includes(app), "the editor file is a loaded source");
      assert.ok(paths.some((p) => /app\.rb\.x\d+\.js$/.test(p)), "the mirror is a loaded source");
      const kernel = ls.body.sources.find((s) => /corelib\/kernel\.rb$/.test(s.path));
      assert.ok(kernel, `no corelib kernel.rb among ${paths.length} sources`);
      assert.equal(kernel.presentationHint, "deemphasize");

      mark = events.length;
      request("continue", { threadId: 1 });
      const stop1 = await wait("the puts line", stoppedAfter(mark));
      assert.equal(stop1.body.reason, "breakpoint");

      // stepIn from `puts greet("hi")...` dives through $send2 and the
      // greet body's x-string splice; every hidden stop is hopped over -
      // the surfaced one is app code (or the mirror).
      mark = events.length;
      request("stepIn", { threadId: 1 });
      const si = await wait("stepIn stop", stoppedAfter(mark));
      assert.equal(si.body.reason, "step");
      visible((await topFrame(si.body)).source.path, "stepIn");

      // next from there: still visible code (the mirror body counts).
      mark = events.length;
      request("next", { threadId: 1 });
      const nx = await wait("next stop", stoppedAfter(mark));
      assert.equal(nx.body.reason, "step");
      visible((await topFrame(nx.body)).source.path, "next");

      // stepOut pops through the yield/Kernel#loop/send2 chain: exactly
      // ONE stop surfaces, in app code.
      mark = events.length;
      request("stepOut", { threadId: 1 });
      const so = await wait("stepOut stop", stoppedAfter(mark));
      assert.equal(so.body.reason, "step");
      assert.equal(events.slice(mark).filter((e) => e.event === "stopped").length, 1,
        "hidden hops must not surface as stops");
      visible((await topFrame(so.body)).source.path, "stepOut");
    } finally {
      child.kill();
    }
  });
});
