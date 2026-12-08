// The `opal` debug session (VSDEBUG.md §11): one DAP client on stdio,
// one CDP connection to a `node --inspect-brk` run of the M-A dir-mode
// artifact. B0/B1 scope: entry stop, Ruby + x-string-mirror breakpoints
// through the artifact's own source maps, mapped call stacks with
// js-debug-style skipFiles, scopes/variables as JS pass-through, stepping,
// stdout as DAP output, terminate. Exception breakpoints (B5): V8
// pause-on-exceptions is unusable under Opal (state "uncaught" never
// fires - the queue boundary catches everything; state "all" re-pauses
// one uncaught raise at every async boundary and wedges the shutdown),
// so the filters ride a CDP breakpoint on the artifact's compiled
// Kernel#raise - see applyExceptionPause.
import { spawn } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { Compiler } from "../../lib/opal/compiler/index.mjs";
import { CdpSession, inspectUrlFrom } from "./cdp.mjs";
import { DEBUG_HELPERS_SRC } from "./debug_helpers.mjs";
import { SourceIndex } from "./source_index.mjs";

const ENTRY_FALLBACK_MS = 2000; // synthesize the entry stop if "Break on start" never shows
const DEFAULT_INSPECT_PORT = 9229;
const DEFAULT_SKIP_FILES = ["**/opal/*/corelib/**", "**/opal/*/runtime/**", "**/opal/*/opal.js"];
// B6: how many hidden (machinery/skipped) stops one step verb may hop
// over before the stop is taken where it is. A Ruby call chain costs a
// handful of $send2/yieldX hops; the cap only bites on pathological JS
// loops inside corelib, and taking a late stop beats a stuck spinner.
const STEP_HOPS_MAX = 500;

// CDP pause reason -> DAP stopped reason (VSDEBUG.md §11.3 trap 3: step
// pauses report "step", breakpoint pauses "other").
const STOP_REASONS = {
  "Break on start": "entry",
  other: "breakpoint",
  step: "step",
  // V8 says "ambiguous" when the step handler and a live breakpoint match
  // at the same position (step out of a callee back onto the stepped-from
  // line - probe: tmp/dbg/b6_step_probe.mjs). It belongs to the step.
  ambiguous: "step",
  debugCommand: "pause",
  exception: "exception",
  Assert: "assert",
  OOM: "exception",
};

// The tiny glob dialect of js-debug's skipFiles (** / * / ?) -> RegExp.
function globToRegExp(glob) {
  let re = "";
  for (let i = 0; i < glob.length; i += 1) {
    const c = glob[i];
    if (c === "*") {
      if (glob[i + 1] === "*") { re += ".*"; i += (glob[i + 2] === "/") ? 2 : 1; }
      else re += "[^/]*";
    } else if (c === "?") re += "[^/]";
    else re += c.replace(/[.+^${}()[\]\\|]/g, "\\$&");
  }
  return new RegExp(`^${re}$`);
}

// fileURL (maps, scripts) <-> filesystem path.
const urlToPath = (url) => {
  try { return decodeURIComponent(new URL(url).pathname); } catch { return url; }
};

// B2 (VSDEBUG.md §11): the Opal dispatch machinery, judged on the SCRIPT
// url before any map lookup. Raw probe (tmp/dbg/b2_frames.mjs): a block
// inside corelib `each` shows 30 CDP frames, of which the runtime scripts
// (send/send2/yield*/proc/boot under opal/<v>/runtime/, plus opal.js) are
// pure dispatch - they map to .rb.x<N>.js mirrors, so the map can never
// tell them from app code; the script URL can. node internals, the
// dir-mode index.js launcher, and leftover name shapes (the bare
// $send2/$yieldX when a future bundle inlines them) go too.
const MACHINERY_URL = /\/opal\/[^/]+\/(runtime\/|opal\.js$)/;
const MACHINERY_NAME = /^(\$\$?(send2?|find_super|yield\w*|block_ac\w*|arity_check\w*|ac\d*)|Opal\.\$?(send2?|find_super|yield\w*|block_ac\w*|arity_check\w*)\.\w+|Opal\.queue|require|wrapModuleLoad|executeUserEntryPoint|Module[.\w]*)$/;

// Ruby-label helpers (B2): compiled defs whose bodies use their identity
// carry `$$each`-style names; blocks are `$$1` (named function
// expressions); anonymous app defs are recovered by scanning the mapped
// Ruby line up for its enclosing `def` (the source is already on disk -
// dir mode copies it under opal/src, and the entry rides its editor path).
const BLOCK_NAME = /^\$\$\d+$/;
const DEF_NAME = /^\$+([A-Za-z_]\w*)$/;

const SOURCE_LINES = new Map(); // path -> lines, for the def scan

function defNameAt(filePath, line1) {
  let lines = SOURCE_LINES.get(filePath);
  if (lines === undefined) {
    try { lines = readFileSync(filePath, "utf8").split("\n"); }
    catch { lines = null; }
    SOURCE_LINES.set(filePath, lines);
  }
  if (!lines) return "<main>";
  for (let i = line1 - 1; i >= 0; i -= 1) {
    const line = lines[i];
    if (!line.trim() || line.trimStart().startsWith("#")) continue;
    const def = line.match(/^\s*def\s+([A-Za-z_]\w*[?!=]?)/);
    if (def) return def[1];
    if (!/^\s/.test(line)) return "<main>"; // zero-indent non-def line: top level
  }
  return "<main>";
}

export class OpalSession {
  // event/respond/exit are the adapter's outward half (the entry point
  // owns the DAP sequence numbers and the wire).
  constructor({ event, respond, exit }) {
    this.emitEvent = event;
    this.emitResponse = respond;
    this.exit = exit;
    this.out = null;
    this.child = null;
    this.cdp = null;
    this.connected = null; // Promise -> CdpSession once attached
    this.paused = null; // last Debugger.paused params
    this.frames = []; // DAP frames of the current stop (frameId -> index)
    this.configured = false;
    this.entrySatisfied = false;
    this.entryHold = false; // configurationDone released the start wait
    this.stopOnEntry = true;
    this.sourceIndex = null;
    this.cdpBpsBySource = new Map(); // source path -> CDP breakpointIds
    this.scopeRefs = new Map(); // DAP variablesReference -> a js/locals/path handle
    this.scopeRefSeq = 0;
    this.helpersOk = false; // Opal.dbg injected (needs the Opal global, so lazily)
    this.skipRe = [];
    this.exceptionRaised = false; // the "raised" filter: pause on every raise
    this.exceptionNames = new Set(); // class names picked via setExceptionOptions
    this.exceptionDeny = new Set(["SystemExit"]); // the queue's exit hop is machinery
    this.raiseBpId = null; // CDP breakpoint on the artifact's compiled Kernel#raise
    this.raiseFunnel = undefined; // {url, line} body-entry anchor, computed once per session
    this.stepCommand = null; // B6: while stepping, the CDP verb being repeated
    this.stepHops = 0; // hidden stops hopped through for the current verb
    this.exceptionInfo = null; // the paused exception's {className, description}
  }

  event(name, body = {}) { this.emitEvent(name, body); }

  response(request, body = {}, success = true, message) {
    this.emitResponse(request, body, success, message);
  }

  log(text) { this.event("output", { category: "console", output: `${text}\n` }); }

  async cdpCall(method, params = {}) {
    const cdp = await this.connected;
    return cdp.send(method, params);
  }

  // The one request entry point; owns the error envelope so a debuggee
  // dying mid-command never takes the adapter down.
  async handle(request) {
    try {
      await this.dispatch(request);
    } catch (e) {
      this.response(request, {}, false, `${request.command} failed: ${e && e.message}`);
    }
  }

  async dispatch(request) {
    switch (request.command) {
      case "initialize": {
        const capabilities = {
          supportsConfigurationDoneRequest: true,
          supportsConditionalBreakpoints: false,
          supportsEvaluateForHovers: true,
          supportsExceptionOptions: true,
          supportsLoadedSourcesRequest: true,
          exceptionBreakpointFilters: [
            { filter: "raised", label: "Ruby raises (all, before rescue)" },
          ],
        };
        this.response(request, { capabilities });
        // Also push them as the DAP Capabilities EVENT: VS Code 1.149's
        // configurationDone gate reads raw.capabilities on the protocol
        // object, and only the event path merges body.capabilities UNWRAPPED
        // into that store (probed in the workbench bundle: the response-body
        // merge nests them under a `capabilities` key, the
        // `case "capabilities"` event handler calls mergeCapabilities
        // (body.capabilities) - without this event VS Code never sends
        // configurationDone and the session hangs before the entry stop).
        this.event("capabilities", { capabilities });
        break;
      }

      case "launch": {
        const args = request.arguments || {};
        let out = resolve(args.program || args.cwd || ".");
        if (out.endsWith(".js")) out = resolve(out, "..");
        const entry = join(out, "index.js");
        if (!existsSync(entry)) {
          this.response(request, {}, false, `no Opal debug artifact at ${entry} - run "Opal: Debug File" first`);
          break;
        }
        this.out = out;
        this.stopOnEntry = args.stopOnEntry !== false;
        const skip = Array.isArray(args.skipFiles) ? args.skipFiles : DEFAULT_SKIP_FILES;
        this.skipRe = skip.map(globToRegExp);
        try { this.sourceIndex = new SourceIndex(this.out); }
        catch (e) { this.log(`opal-dap: no source maps under ${this.out}: ${e.message}`); }
        this.response(request);

        const port = args.debugPort || DEFAULT_INSPECT_PORT;
        const node = args.runtimeExecutable || process.execPath;
        // The adapter may itself run inside an Electron host (VS Code spawns
        // stdio adapters from its own binary): process.execPath is then the
        // Electron executable, and a bare spawn of it opens a GUI instead of
        // running the script (probed: FATAL electron_main_delegate). ELECTRON_RUN_AS_NODE
        // turns that binary into a real Node.js (with --inspect-brk); real
        // Node.js ignores the variable, so it goes in unconditionally.
        const env = { ...process.env, ELECTRON_RUN_AS_NODE: "1" };
        const child = spawn(node, [`--inspect-brk=${port}`, entry], {
          cwd: args.cwd || this.out,
          env,
          stdio: ["ignore", "pipe", "pipe"],
        });
        this.child = child;
        child.stdout.on("data", (d) => this.event("output", { category: "stdout", output: d.toString() }));
        const other = [];
        this.connected = inspectUrlFrom(child.stderr, {
          onOther: (t) => {
            other.push(t);
            // An uncaught exception ends the program, but with an
            // inspector connection node does NOT exit - it prints
            // "Waiting for the debugger to disconnect..." and holds.
            // Dropping the CDP socket is what releases it (js-debug
            // detaches the same way), so exited/terminated actually land.
            if (/Waiting for the debugger to disconnect/.test(t) && this.cdp) this.cdp.close();
          },
        })
          .then(async (url) => {
            if (!url) throw new Error(`no inspect URL from ${node} (is it Node.js?)`);
            const cdp = new CdpSession(url);
            await cdp.open();
            this.cdp = cdp;
            cdp.onEvent = (msg) => this.onCdpEvent(msg);
            await cdp.send("Debugger.enable");
            await cdp.send("Runtime.enable");
            return cdp;
          });
        this.connected.catch((e) => { this.log(`opal-dap: ${e.message}`); this.event("terminated"); });

        child.on("exit", (code, signal) => {
          for (const text of other) if (!/^\(node:/.test(text)) this.event("output", { category: "stderr", output: text });
          this.event("exited", { exitCode: code ?? 0, exitMessage: signal ? `signal ${signal}` : undefined });
          this.event("terminated");
          setTimeout(() => this.exit(0), 100);
        });
        this.event("initialized");
        break;
      }

      case "setBreakpoints": {
        await this.connected;
        this.response(request, { breakpoints: await this.applyBreakpoints(request.arguments) });
        break;
      }

      case "setExceptionBreakpoints": {
        const filters = new Set(request.arguments.filters || []);
        this.exceptionRaised = filters.has("raised");
        await this.applyExceptionPause();
        this.response(request, { breakpoints: [] });
        break;
      }

      case "setExceptionOptions": {
        // VS Code's exception-breakpoint input sends path segments whose
        // names are, for this adapter, Ruby class names - "KeyError", or
        // "StandardError" to cover its subclasses too (the rescue-shaped
        // match, below); breakMode "never" excludes a class.
        this.exceptionNames = new Set();
        this.exceptionDeny = new Set(["SystemExit"]);
        for (const opt of request.arguments.exceptionOptions || []) {
          const names = [];
          const negated = [];
          for (const seg of opt.path || []) {
            if (!Array.isArray(seg.names)) continue;
            (seg.negate ? negated : names).push(...seg.names);
          }
          // A negated name segment (the "!KeyError" exception input) is an
          // exclusion whether the entry itself allows or never-breaks.
          negated.forEach((n) => this.exceptionDeny.add(n));
          if (opt.breakMode === "never") names.forEach((n) => this.exceptionDeny.add(n));
          else names.forEach((n) => this.exceptionNames.add(n));
        }
        await this.applyExceptionPause();
        this.response(request, {});
        break;
      }

      case "configurationDone": {
        this.configured = true;
        this.response(request);
        // The --inspect-brk hold releases ONLY through runIfWaitingFor-
        // Debugger; the "Break on start" pause arrives right after it
        // (VSDEBUG.md §11.3 trap 1 - Debugger.resume cannot release the hold).
        if (this.stopOnEntry) {
          await this.cdpCall("Runtime.runIfWaitingForDebugger");
          this.entryHold = true;
          setTimeout(() => {
            if (this.entrySatisfied || this.paused) return;
            this.entrySatisfied = true;
            this.event("stopped", { reason: "entry", threadId: 1, allThreadsStopped: true,
              description: "waiting for the entry pause" });
          }, ENTRY_FALLBACK_MS);
        } else {
          await this.cdpCall("Debugger.setBreakpointsActive", { active: true });
          await this.cdpCall("Runtime.runIfWaitingForDebugger");
          this.entrySatisfied = true;
        }
        break;
      }

      case "threads":
        this.response(request, { threads: [{ id: 1, name: "main" }] });
        break;

      // never await the CDP resume: its reply is not what matters and the
      // pause event may never come (a looping program). Respond first,
      // fire, forget.
      case "continue":
        this.stepCommand = null; // a step repeat that keeps hopping ends here
        this.response(request, { allThreadsContinued: true });
        this.cdpCall("Debugger.resume");
        break;
      // B6: one step verb, repeated until the stop is somewhere the user
      // can SEE (startStep + the step branch of onCdpEvent). A Ruby call
      // costs a handful of invisible $send2/yieldX/corelib stops; V8
      // would stop on every one of them.
      case "next":
        this.response(request);
        this.startStep("stepOver");
        break;
      case "stepIn":
        this.response(request);
        this.startStep("stepInto");
        break;
      case "stepOut":
        this.response(request);
        this.startStep("stepOut");
        break;
      case "pause":
        if (this.stepCommand && this.paused) {
          // Mid-hop through machinery the pause button means "stop
          // wherever you are": answer with the current (hidden) stop
          // rather than a step that never surfaces.
          this.stepCommand = null;
          this.response(request);
          this.event("stopped", { reason: "pause", threadId: 1, allThreadsStopped: true });
          break;
        }
        this.response(request);
        this.cdpCall("Debugger.pause");
        break;

      case "loadedSources": {
        // the Loaded Sources pane: the artifact's own source-map tables
        // ARE the registry - the Ruby files, the x-string mirrors, and
        // corelib/runtime Ruby sources (deemphasized like their frames).
        const sources = [];
        if (this.sourceIndex) {
          for (const path of this.sourceIndex.bySource.keys()) {
            const name = path.split(/[\\/]/).pop();
            sources.push({ name, path,
              presentationHint: this.isSkipped(path) ? "deemphasize" : undefined });
          }
        }
        this.response(request, { sources });
        break;
      }

      case "stackTrace": {
        this.response(request, { stackFrames: await this.framesFor(), totalFrames: this.frames.length });
        break;
      }

      case "scopes": {
        const frame = this.frames[(request.arguments.frameId || 1) - 1];
        const scopes = [];
        if (frame && this.paused) {
          // B3: a Ruby frame gets ONE "Ruby locals" scope - the values are
          // rendered by the debuggee itself through #inspect, and
          // containers expand lazily by path. A JavaScript frame (x-string
          // mirror, or unmapped JS) keeps the raw CDP pass-through: that is
          // exactly the M-A model, where a %x{} body is debugged AS
          // JavaScript.
          if (frame.ruby) {
            const names = await this.localNamesFor(frame);
            if (names && names.length) {
              this.scopeRefSeq += 1;
              this.scopeRefs.set(this.scopeRefSeq, { kind: "locals", frame: frame.index, names });
              scopes.push({ name: "Ruby locals", variablesReference: this.scopeRefSeq, expensive: false });
            }
          }
          if (!frame.ruby) {
            for (const sc of this.paused.callFrames[frame.index].scopeChain) {
              if (sc.type !== "local" && sc.type !== "closure") continue;
              const objectId = sc.object.objectId || null;
              if (!objectId) { scopes.push({ name: sc.name || sc.type, variablesReference: 0 }); continue; }
              this.scopeRefSeq += 1;
              this.scopeRefs.set(this.scopeRefSeq, { kind: "js", objectId });
              scopes.push({ name: sc.name || sc.type, variablesReference: this.scopeRefSeq });
            }
          }
        }
        this.response(request, { scopes });
        break;
      }

      case "variables": {
        const handle = this.scopeRefs.get(request.arguments.variablesReference);
        let variables = [];
        if (handle && handle.kind === "js") {
          const r = await this.cdpCall("Runtime.getProperties", { objectId: handle.objectId, ownProperties: true });
          variables = (((r.result && r.result.result) || []).map((p) => this.variableFor(p)));
        } else if (handle && handle.kind === "locals") {
          const rendered = await this.dbgEval(handle.frame,
            `globalThis.Opal.dbg.render({${handle.names.map((n) => `${n}: ${n}`).join(", ")}})`);
          variables = this.rubyVars(rendered, handle);
        } else if (handle && handle.kind === "path") {
          const box = await this.dbgEval(handle.frame,
            `globalThis.Opal.dbg.entries(globalThis.Opal.dbg.at(${handle.root}, ${JSON.stringify(handle.path)}))`);
          variables = this.rubyVars(box && box.entries, handle);
          if (box && box.total > (box.entries || []).length)
            variables.push({ name: "\u2026", value: `${box.total - box.entries.length} more`, variablesReference: 0 });
        }
        this.response(request, { variables });
        break;
      }

      case "exceptionInfo": {
        const info = this.exceptionInfo || {};
        this.response(request, {
          exceptionId: info.className || "Error",
          breakMode: "always",
          description: info.className,
          message: info.description,
        });
        break;
      }

      case "evaluate": {
        const res = await this.evaluateRequest(request.arguments);
        if (res.error) this.response(request, {}, false, res.error);
        else this.response(request, { result: res.result, variablesReference: 0 });
        break;
      }

      case "terminate":
        if (this.child) this.child.kill();
        this.response(request);
        this.event("terminated");
        setTimeout(() => this.exit(0), 100);
        break;

      case "disconnect":
        if (request.arguments.terminateDebuggee !== false && this.child) this.child.kill();
        else if (this.cdp || this.connected) { this.cdpCall("Runtime.runIfWaitingForDebugger"); this.cdpCall("Debugger.disable"); }
        this.response(request);
        setTimeout(() => this.exit(0), 100);
        break;

      default:
        this.response(request, {}, false, `${request.command} is not supported by the opal adapter yet`);
    }
  }

  // Replace semantics: every CDP breakpoint this source owned is removed
  // first, then each requested line maps through the artifact's .map to a
  // generated position (VSDEBUG.md §11 B1). A line with no mapped segment
  // answers verified:false; a pending CDP answer (locations: [] until the
  // script parses) IS verified at the entry hold (trap 3).
  async applyBreakpoints(args) {
    const src = args.source.path;
    for (const bpId of this.cdpBpsBySource.get(src) || []) this.cdpCall("Debugger.removeBreakpoint", { breakpointId: bpId });
    this.cdpBpsBySource.set(src, []);
    const out = [];
    for (const bp of args.breakpoints || []) {
      const hit = this.sourceIndex && this.sourceIndex.generatedFor(src, bp.line);
      if (!hit) { out.push({ id: bp.id ?? out.length, verified: false, line: bp.line, message: "no map entry for that line" }); continue; }
      const g = hit.segs[0]; // breakpoint at the first mapped column of the line (js-debug's snap)
      const r = await this.cdpCall("Debugger.setBreakpointByUrl", {
        url: hit.entry.scriptUrl, lineNumber: g.genLine0, columnNumber: g.genCol0,
      });
      if (r.result && r.result.breakpointId) this.cdpBpsBySource.get(src).push(r.result.breakpointId);
      out.push({ id: bp.id ?? out.length, verified: true, line: bp.line, source: { path: src } });
    }
    return out;
  }

  // B2 (VSDEBUG.md §11): the Ruby-ified call stack. Dispatch machinery is
  // HIDDEN by script URL (runtime scripts, node internals, the dir-mode
  // launcher) and by leftover dispatch names; consecutive frames mapping
  // to one Ruby line (the break/return IIFEs) collapse to the innermost.
  // Names: `$$N` blocks become "block in <nearest named ancestor>",
  // `$$each`-style compiled defs get "Array#each" class-qualified via one
  // evaluateOnCallFrame per stop (the receiver's $$class, cheap, and the
  // B5 probes pinned evaluate at ~23 ms), and anonymous app defs are read
  // back from the Ruby source around the mapped line. x-string frames keep
  // their JavaScript names, attributed to the mirror source.
  async framesFor() {
    this.frames = [];
    if (!this.paused || !this.cdp) return this.frames;
    const kept = [];
    let prev = null;
    for (const [index, f] of this.paused.callFrames.entries()) {
      const url = this.cdp.scriptUrlFor(f);
      if (!url || url.startsWith("node:") || MACHINERY_URL.test(url) || MACHINERY_NAME.test(f.functionName)) continue;
      if (urlToPath(url) === join(this.out, "index.js")) continue;
      const orig = url && this.sourceIndex && this.sourceIndex.originalFor(url, f.location.lineNumber, f.location.columnNumber);
      const path = orig ? orig.path : urlToPath(url);
      const line = orig ? orig.line : f.location.lineNumber + 1;
      if (!orig && !f.functionName) continue; // anonymous JS with no Ruby story
      if (orig && prev && prev.path === path && prev.line === line) continue; // IIFE duplicate
      prev = { path, line };
      kept.push({ index, frame: f, url, orig, path, line });
    }

    const labels = kept.map((k) => {
      if (!k.orig || /\.rb\.x\d+\.js$/.test(k.path)) return k.frame.functionName || "(x-string)";
      if (BLOCK_NAME.test(k.frame.functionName)) return null; // filled from the ancestor below
      const m = k.frame.functionName.match(DEF_NAME);
      return m ? { base: m[1], klass: /\/corelib\//.test(k.url) } : defNameAt(k.path, k.line);
    });
    const pick = (j) => {
      const l = labels[j];
      if (l == null || (typeof l === "string" && l.startsWith("block in "))) return null;
      return typeof l === "object" ? l.base : l;
    };
    const named = (i) => { // nearest non-block ancestor label, for "block in X"
      // A block belongs LEXICALLY to its method: prefer the nearest
      // ancestor in the same source file (the loop block of a program is
      // "block in <main>", not "block in Kernel#loop").
      for (let j = i + 1; j < labels.length; j += 1) {
        if (kept[j].path === kept[i].path) { const b = pick(j); if (b) return b; }
      }
      for (let j = i + 1; j < labels.length; j += 1) { const b = pick(j); if (b) return b; }
      return "<main>";
    };
    await Promise.all(kept.map(async (k, i) => {
      const l = labels[i];
      if (l && typeof l === "object") {
        const klass = l.klass ? await this.classOf(k.index) : null;
        labels[i] = klass ? `${klass}#${l.base}` : l.base;
      } else if (l === null) {
        labels[i] = `block in ${named(i)}`;
      }
    }));

    this.frames = kept.map((k, i) => ({
      id: i + 1,
      index: k.index,
      name: labels[i],
      line: k.line,
      column: k.frame.location.columnNumber + 1,
      // B3: Ruby frames (mapped, not a mirror) get the #inspect value view;
      // mirror and unmapped JavaScript frames keep the raw JS pass-through.
      ruby: !!(k.orig && !/\.rb\.x\d+\.js$/.test(k.path)),
      source: { path: k.path, presentationHint: this.isSkipped(k.path) ? "subtle" : "normal" },
      presentationHint: this.isSkipped(k.path) ? "deemphasize" : "normal",
    }));
    return this.frames;
  }

  // The receiver's Ruby class for "Array#each" labels - one value-return
  // evaluateOnCallFrame; null on any hiccup (the bare name stays).
  async classOf(cdpFrameIndex) {
    const frame = this.paused && this.paused.callFrames[cdpFrameIndex];
    if (!frame) return null;
    try {
      const r = await this.cdpCall("Debugger.evaluateOnCallFrame", {
        callFrameId: frame.callFrameId,
        expression: `(function () { try { var s = (typeof self !== "undefined" && self) || this; ` +
          `return s && s.$$class && s.$$class.$name ? s.$$class.$name() : null; } catch (e) { return null; } })()`,
        returnByValue: true,
      });
      const value = r.result && r.result.result && r.result.result.value;
      return typeof value === "string" && value ? value : null;
    } catch { return null; }
  }

  // B3 helpers (VSDEBUG.md §11): the Ruby value view.

  // The Ruby-visible local names of a frame: the CDP local + closure scope
  // properties, minus the compiler's bindings (the generated var line binds
  // $send/$dstr/..., nil and Opal; probe tmp/dbg/b3_scopes.mjs). Blocks
  // read the enclosing def's locals through the closure scopes, so all of
  // those merge into one Ruby view (dedup keeps the innermost name).
  async localNamesFor(frame) {
    const cf = this.paused && this.paused.callFrames[frame.index];
    if (!cf) return null;
    const names = [];
    for (const sc of cf.scopeChain) {
      if (sc.type !== "local" && sc.type !== "closure" || !sc.object.objectId) continue;
      try {
        const r = await this.cdpCall("Runtime.getProperties", { objectId: sc.object.objectId, ownProperties: true });
        for (const p of (r.result && r.result.result) || []) {
          const n = p.name;
          if (/^\$/.test(n) || n === "Opal" || n === "nil" || n === "arguments" || names.includes(n)) continue;
          names.push(n);
        }
      } catch { /* a scope that answers nothing simply contributes nothing */ }
    }
    return names;
  }

  // Inject the Opal.dbg serializer once (lazily - it needs the Opal
  // global, which does not exist yet at the entry pause). The probe pin:
  // a compiled app frame cannot see the bare `Opal` (it is the Opal.queue
  // callback's PARAMETER, and V8 keeps that slot out of the block's
  // closure context) - every injected expression must reach the runtime
  // through `globalThis.Opal`.
  async ensureHelpers() {
    if (this.helpersOk) return true;
    try {
      const inj = await this.cdpCall("Runtime.evaluate", {
        expression: `${DEBUG_HELPERS_SRC}\n;(typeof globalThis.Opal === "object" && !!globalThis.Opal.dbg)`,
        returnByValue: true,
      });
      this.helpersOk = !!(inj.result && !inj.result.exceptionDetails && inj.result.result && inj.result.result.value);
      return this.helpersOk;
    } catch { return false; }
  }

  // One value-returning evaluate in the frame, through Opal.dbg. null on
  // any failure.
  async dbgEval(cdpFrameIndex, expression) {
    const frame = this.paused && this.paused.callFrames[cdpFrameIndex];
    if (!frame) return null;
    try {
      if (!(await this.ensureHelpers())) return null;
      const r = await this.cdpCall("Debugger.evaluateOnCallFrame", { callFrameId: frame.callFrameId, expression, returnByValue: true });
      const res = r.result;
      if (!res || res.exceptionDetails || (res.result && res.result.subtype === "error")) return null;
      return res.result ? res.result.value : null;
    } catch { return null; }
  }

  // B4 (VSDEBUG.md §11): the Ruby console. A Ruby frame compiles the
  // input with the eval bridge (`eval: true` plus the frame's Ruby locals
  // as scope_variables - the same bridge exe/ruby's Kernel#eval rides) and
  // runs the program inside the paused frame through Opal.dbg.run, which
  // renders the value through #inspect and turns a Ruby raise into the
  // DAP error text. A JavaScript frame (mirror, unmapped JS) keeps the
  // M-A model: the console evaluates JavaScript there. Documented gaps:
  // a local the frame never READS has no V8 context slot (the B3 limit -
  // the console sees it as a NameError/NoMethodError), kwargs are invisible
  // to eval (AGENTS.md), and new locals assigned by console code live only
  // inside that one evaluation.
  async evaluateRequest(args) {
    if (!this.paused) return { error: "the program is not paused" };
    const frame = this.frames[(args.frameId || 1) - 1];
    if (!frame) return { error: "no such frame" };
    const cf = this.paused.callFrames[frame.index];
    const expression = String(args.expression ?? "");

    if (!frame.ruby) {
      const r = await this.cdpCall("Debugger.evaluateOnCallFrame", {
        callFrameId: cf.callFrameId, expression, generatePreview: true,
      });
      const res = r.result || {};
      if (res.exceptionDetails) {
        const d = res.exceptionDetails;
        return { error: String((d.exception && d.exception.description) || d.text || "JavaScript error") };
      }
      const v = res.result || {};
      return { result: v.description ?? (v.value !== undefined ? String(v.value) : v.type) };
    }

    if (!(await this.ensureHelpers())) return { error: "the Ruby runtime is not running at this stop" };
    if (expression.trim() === "") return { result: "nil" }; // CRuby's eval("")
    const names = (await this.localNamesFor(frame) || []).filter((n) => n !== "self");
    let program;
    try {
      // eval_return_orphan: a `return` in console input has no frame to
      // return from - the program raises CRuby's LocalJumpError itself
      // (the option the corelib eval bridge hands the compiler).
      program = new Compiler(expression,
        { eval: true, scope_variables: names, file: "(console)", eval_return_orphan: true }).compile();
    } catch (e) {
      return { error: `syntax error: ${e.message || e}` };
    }
    const r = await this.cdpCall("Debugger.evaluateOnCallFrame", {
      callFrameId: cf.callFrameId,
      // The wrapper parameter shadows the unreachable bare `Opal` for the
      // compiled program; `self` and the locals stay free variables of the
      // paused frame (probe tmp/dbg/b4_eval_probe.mjs).
      expression: `globalThis.Opal.dbg.run(function (Opal) { return ${program} })`,
      returnByValue: true,
    });
    const res = r.result || {};
    if (res.exceptionDetails) {
      const d = res.exceptionDetails;
      return { error: String((d.exception && d.exception.description) || d.text || "evaluation failed") };
    }
    const out = res.result && res.result.value;
    if (!out) return { error: "the console evaluation answered nothing" };
    if (out.err) return { error: String(out.err) };
    return { result: String(out.ok) };
  }

  // {name, key, repr, exp} rows -> DAP variables; expandable rows get a
  // handle that re-resolves the value by path when clicked.
  rubyVars(rows, handle) {
    const out = [];
    for (const it of rows || []) {
      let ref = 0;
      if (it.exp) {
        this.scopeRefSeq += 1;
        // A top-level local is its own root (path []); a nested entry
        // extends its parent's path.
        const root = handle.kind === "locals" ? it.key : handle.root;
        const path = handle.kind === "locals" ? [] : handle.path.concat([it.key]);
        this.scopeRefs.set(this.scopeRefSeq, { kind: "path", frame: handle.frame, root, path });
        ref = this.scopeRefSeq;
      }
      out.push({ name: String(it.name), value: String(it.repr), variablesReference: ref });
    }
    return out;
  }

  // The client is gone (main.mjs calls this on stdin end / SIGTERM): the
  // debuggee must not outlive the adapter.
  close() {
    if (this.child) { try { this.child.kill(); } catch { /* already gone */ } }
    if (this.cdp && this.cdp.ws) { try { this.cdp.ws.close(); } catch { /* already gone */ } }
  }

  isSkipped(path) {
    return !!path && this.skipRe.some((re) => re.test(path));
  }

  variableFor(p) {
    const v = p.value ?? p;
    const ref = v && v.objectId
      ? (() => { this.scopeRefSeq += 1; this.scopeRefs.set(this.scopeRefSeq, { kind: "js", objectId: v.objectId }); return this.scopeRefSeq; })()
      : 0;
    const value = v
      ? (v.value !== undefined ? String(v.value) : (v.description ?? v.unserializableValue ?? String(v.type)))
      : "";
    return { name: p.name, value, variablesReference: ref };
  }

  onCdpEvent(msg) {
    if (msg.method === "Debugger.resumed") { this.paused = null; return; }
    if (msg.method !== "Debugger.paused") return;
    const params = msg.params;
    this.paused = params;
    this.scopeRefs.clear(); // every handle belongs to the previous stop
    this.exceptionInfo = null;
    if (!this.configured) return; // before configurationDone nothing stops on its own
    if (this.raiseBpId && this.isRaiseFunnelPause(params)) {
      // B5 (VSDEBUG.md §11.3): one hit per Ruby raise, decided by the class
      // named at the raise site (rescue-shaped match through the ancestor
      // chain, read inside the debuggee). Not a generic exception pause:
      // the pause IS the compiled Kernel#raise being entered.
      const cf = (params.callFrames || [])[0];
      this.exceptionDecision(cf).then((info) => {
        if (!info) return; // filter rejected: already resumed
        this.stepCommand = null; // the raise stop is the user's stop
        this.exceptionInfo = info;
        this.event("stopped", {
          reason: "exception", threadId: 1, allThreadsStopped: true,
          description: info.className, text: info.description,
        });
      });
      return;
    }
    let reason = STOP_REASONS[params.reason] || params.reason;
    if (params.reason === "Break on start") {
      if (this.entrySatisfied) {
        // The entry hold materializes only AFTER runIfWaitingForDebugger
        // (§11.3 trap 1). With stopOnEntry:false the hold was already
        // accounted for in configurationDone - this late pause must be
        // resumed, or the runtime sits stopped at its own first line and
        // the program never runs.
        if (!this.stopOnEntry) this.cdpCall("Debugger.resume");
        return;
      }
      this.entrySatisfied = true;
      reason = "entry";
    }
    if (this.stepCommand && (params.reason === "step" || params.reason === "ambiguous")) {
      // B6: a stop inside hidden code (the $send2/yieldX chain, skipped
      // corelib/runtime, the launcher) is a stop the user's view cannot
      // show - repeat the verb and hop over it.
      if (this.stepVisibleHere(params) || (this.stepHops += 1) >= STEP_HOPS_MAX) {
        this.stepCommand = null;
      } else {
        this.cdpCall(`Debugger.${this.stepCommand}`);
        return;
      }
    }
    this.stepCommand = null; // any stop that surfaces ends the step repeat
    this.event("stopped", {
      reason,
      threadId: 1,
      allThreadsStopped: true,
    });
  }

  // B6: fire one step verb; the step branch of onCdpEvent repeats it
  // while the stop sits in code the Ruby view hides.
  startStep(command) {
    this.stepCommand = command;
    this.stepHops = 0;
    this.cdpCall(`Debugger.${command}`);
  }

  // Would framesFor() show this pause's top frame at all? The cheap form
  // of its filter (no evaluate, no source reads): dispatch machinery,
  // node internals, the launcher, user-skipped files (corelib/runtime by
  // default) and anonymous JS with no map entry are all invisible.
  stepVisibleHere(params) {
    const cf = (params.callFrames || [])[0];
    if (!cf || !this.cdp) return false;
    const url = this.cdp.scriptUrlFor(cf);
    if (!url || url.startsWith("node:") || MACHINERY_URL.test(url) || MACHINERY_NAME.test(cf.functionName)) return false;
    const path = urlToPath(url);
    if (path === join(this.out, "index.js")) return false;
    if (this.isSkipped(path)) return false;
    const orig = this.sourceIndex && this.sourceIndex.originalFor(url, cf.location.lineNumber, cf.location.columnNumber);
    if (!orig && !cf.functionName) return false; // anonymous JS with no Ruby story
    return true;
  }

  // B5 (VSDEBUG.md §11.3 verdict, revised by the B5 leg itself): V8
  // pause-on-exceptions cannot work here. State "uncaught" never fires
  // (the queue boundary catches everything); state "all" re-pauses the
  // SAME uncaught raise at every async boundary hop (Opal rethrows while
  // unwinding through queue/loop frames) and after the last hop the
  // shutdown never completes - the process wedges at exit. The filter is
  // instead a plain CDP breakpoint on the artifact's compiled
  // Kernel#raise (opal/<v>/corelib/kernel.js, `$def(self, '$raise',
  // function`): every Ruby raise form - bare raise, raise Klass, raise
  // Klass, msg, and the runtime's own $raise helper - funnels through
  // that one function body, while rethrows and the queue's SystemExit
  // exit path never re-enter it. One pause per raise, and the uncaught
  // death runs free afterwards.
  async applyExceptionPause() {
    if (this.exceptionRaised || this.exceptionNames.size > 0) await this.ensureRaiseBreakpoint();
    else if (this.raiseBpId) {
      try { await this.cdpCall("Debugger.removeBreakpoint", { breakpointId: this.raiseBpId }); } catch { /* gone */ }
      this.raiseBpId = null;
    }
  }

  // The body-entry anchor of the compiled Kernel#raise (computed once):
  // the line after the $def header, where V8 snaps to the function body's
  // first breakable position. The url is the file: URL node's
  // Debugger.scriptParsed reports for the dir-mode script.
  raiseFunnelLocation() {
    if (this.raiseFunnel !== undefined) return this.raiseFunnel;
    this.raiseFunnel = null;
    const opalDir = join(this.out, "opal");
    try {
      for (const version of readdirSync(opalDir)) {
        const file = join(opalDir, version, "corelib", "kernel.js");
        if (!existsSync(file)) continue;
        const lines = readFileSync(file, "utf8").split("\n");
        const i = lines.findIndex((l) => /\$def\(self, '\$raise', function/.test(l));
        if (i >= 0) { this.raiseFunnel = { url: pathToFileURL(file).href, line: i + 1 }; break; }
      }
    } catch { /* not a dir-mode artifact */ }
    return this.raiseFunnel;
  }

  async ensureRaiseBreakpoint() {
    if (this.raiseBpId) return;
    const loc = this.raiseFunnelLocation();
    if (!loc) { this.log("opal-dap: no compiled Kernel#raise in this artifact, exception filters stay off"); return; }
    // columnNumber is left out on purpose: V8 snaps a line-only bp to the
    // body's first breakable position, while an explicit column can pin
    // the bp to the $def line itself (probe: tmp/dbg/b5_funnel_probe.mjs
    // with the column - the bp never fired).
    const r = await this.cdpCall("Debugger.setBreakpointByUrl", { url: loc.url, lineNumber: loc.line });
    this.raiseBpId = (r.result && r.result.breakpointId) || null;
  }

  // A pause at the funnel: the top frame is the raise body's first
  // statement. CJS callFrames carry an empty url (§11.3 trap 2), so the
  // script url comes from the scriptParsed table (cdp.scriptUrlFor).
  isRaiseFunnelPause(params) {
    const cf = (params.callFrames || [])[0];
    const loc = this.raiseFunnel;
    if (!cf || !loc || !this.cdp) return false;
    const line = cf.location && cf.location.lineNumber;
    // the snap may land a few breakable positions past the $def line
    return this.cdp.scriptUrlFor(cf) === loc.url && line >= loc.line && line <= loc.line + 8;
  }

  // Decide at the funnel: read the raised class (CRuby's normalization:
  // bare raise repeats $!, a string/class argument becomes RuntimeError /
  // that class) and its ancestor-name chain inside the debuggee, then
  // match like a rescue. Answers the DAP stop info, or null when the
  // pause was already resumed.
  async exceptionDecision(cf) {
    let info = null;
    if (cf && (await this.ensureHelpers())) {
      try {
        // `arguments` is the raise body's own arguments object (the def
        // is function ($a) with args re-sliced from arguments).
        const r = await this.cdpCall("Debugger.evaluateOnCallFrame", {
          callFrameId: cf.callFrameId,
          expression: "globalThis.Opal.dbg.raiseInfo(arguments)",
          returnByValue: true,
        });
        const v = r.result && r.result.result && r.result.result.value;
        if (v && typeof v.name === "string") info = v;
      } catch { /* frame vanished: fall to the unclassified answer */ }
    }
    if (!info) info = { name: "RuntimeError", chain: ["RuntimeError"], message: "" };
    const chain = Array.isArray(info.chain) && info.chain.length ? info.chain.map(String) : [info.name];
    const stop = !chain.some((c) => this.exceptionDeny.has(c))
      && (this.exceptionRaised || chain.some((c) => this.exceptionNames.has(c)));
    if (!stop) {
      // Await the resume itself: issuing it while the (already answered)
      // evaluateOnCallFrame is the last paused-state command leaves V8 in
      // a state where the debugger never detaches - the raise unwinds,
      // node prints the uncaught trace, and the process never exits
      // (terminated never arrives). cdpCall never rejects, so this waits
      // on the response, not on the run continuing.
      await this.cdpCall("Debugger.resume");
      // a step repeat was interrupted by the raise funnel: re-issue its
      // verb, or the step never surfaces and the client spins.
      if (this.stepCommand) this.cdpCall(`Debugger.${this.stepCommand}`);
      return null;
    }
    return {
      className: info.name,
      description: info.message ? `${info.name}: ${info.message}` : info.name,
    };
  }
}
