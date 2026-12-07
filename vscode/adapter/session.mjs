// The `opal` debug session (VSDEBUG.md §11): one DAP client on stdio,
// one CDP connection to a `node --inspect-brk` run of the M-A dir-mode
// artifact. B0/B1 scope: entry stop, Ruby + x-string-mirror breakpoints
// through the artifact's own source maps, mapped call stacks with
// js-debug-style skipFiles, scopes/variables as JS pass-through, stepping,
// stdout as DAP output, terminate. Exception breakpoints follow the B5
// verdict: CDP state "all" plus an adapter-level Ruby-class allow-list on
// Debugger.paused `data.description` (state "uncaught" is dead under
// Opal - the queue boundary catches everything).
import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { join, resolve } from "node:path";
import { CdpSession, inspectUrlFrom } from "./cdp.mjs";
import { SourceIndex } from "./source_index.mjs";

const ENTRY_FALLBACK_MS = 2000; // synthesize the entry stop if "Break on start" never shows
const DEFAULT_INSPECT_PORT = 9229;
const DEFAULT_SKIP_FILES = ["**/opal/*/corelib/**", "**/opal/*/runtime/**", "**/opal/*/opal.js"];

// CDP pause reason -> DAP stopped reason (VSDEBUG.md §11.3 trap 3: step
// pauses report "step", breakpoint pauses "other").
const STOP_REASONS = {
  "Break on start": "entry",
  other: "breakpoint",
  step: "step",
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
    this.scopeRefs = new Map(); // DAP variablesReference -> CDP objectId
    this.scopeRefSeq = 0;
    this.skipRe = [];
    this.exceptionAllow = null; // null: no exception pausing; Set: class names to stop on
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
          supportsTerminateDebuggee: true,
          supportsConditionalBreakpoints: false,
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
        this.connected = inspectUrlFrom(child.stderr, { onOther: (t) => other.push(t) })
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
        this.exceptionAllow = filters.has("raised") ? new Set() : null;
        for (const opt of request.arguments.exceptionOptions || []) {
          if (opt.breakMode === "never") continue;
          if (typeof opt.condition === "string" && opt.condition) this.exceptionAllow?.add(opt.condition);
          else if (Array.isArray(opt.condition)) opt.condition.forEach((c) => this.exceptionAllow?.add(c));
          else this.exceptionAllow = filters.has("raised") ? new Set() : null;
        }
        if (this.exceptionAllow) this.exceptionAllow.add("SystemExit"); // the queue's exit hop is machinery
        await this.cdpCall("Debugger.setPauseOnExceptions", { state: this.exceptionAllow ? "all" : "none" });
        this.response(request, { breakpoints: [] });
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
        this.response(request, { allThreadsContinued: true });
        this.cdpCall("Debugger.resume");
        break;
      case "next":
        this.response(request);
        this.cdpCall("Debugger.stepOver");
        break;
      case "stepIn":
        this.response(request);
        this.cdpCall("Debugger.stepInto");
        break;
      case "stepOut":
        this.response(request);
        this.cdpCall("Debugger.stepOut");
        break;
      case "pause":
        this.response(request);
        this.cdpCall("Debugger.pause");
        break;

      case "stackTrace": {
        this.response(request, { stackFrames: this.framesFor(request.arguments), totalFrames: this.frames.length });
        break;
      }

      case "scopes": {
        const frame = this.frames[(request.arguments.frameId || 1) - 1];
        const scopes = [];
        if (frame && this.paused) {
          for (const sc of this.paused.callFrames[frame.index].scopeChain) {
            if (sc.type !== "local" && sc.type !== "closure") continue;
            const objectId = sc.object.objectId || null;
            if (!objectId) { scopes.push({ name: sc.name || sc.type, variablesReference: 0 }); continue; }
            this.scopeRefSeq += 1;
            this.scopeRefs.set(this.scopeRefSeq, objectId);
            scopes.push({ name: sc.name || sc.type, variablesReference: this.scopeRefSeq });
          }
        }
        this.response(request, { scopes });
        break;
      }

      case "variables": {
        const objectId = this.scopeRefs.get(request.arguments.variablesReference);
        let variables = [];
        if (objectId) {
          const r = await this.cdpCall("Runtime.getProperties", { objectId, ownProperties: true });
          variables = ((r.result && r.result.result) || []).map((p) => this.variableFor(p));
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

  framesFor() {
    this.frames = [];
    if (!this.paused || !this.cdp) return this.frames;
    this.paused.callFrames.forEach((f, index) => {
      const url = this.cdp.scriptUrlFor(f);
      const orig = url && this.sourceIndex && this.sourceIndex.originalFor(url, f.location.lineNumber, f.location.columnNumber);
      const path = orig ? orig.path : (url ? urlToPath(url) : null);
      this.frames.push({
        id: this.frames.length + 1,
        index,
        name: f.functionName || "(anonymous)",
        line: orig ? orig.line : f.location.lineNumber + 1,
        column: f.location.columnNumber + 1,
        source: path ? { path, presentationHint: this.isSkipped(path) ? "subtle" : "normal" } : undefined,
        presentationHint: this.isSkipped(path) ? "deemphasize" : "normal",
      });
    });
    return this.frames;
  }

  isSkipped(path) {
    return !!path && this.skipRe.some((re) => re.test(path));
  }

  variableFor(p) {
    const v = p.value ?? p;
    const ref = v && v.objectId ? (() => { this.scopeRefSeq += 1; this.scopeRefs.set(this.scopeRefSeq, v.objectId); return this.scopeRefSeq; })() : 0;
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
    this.exceptionInfo = null;
    if (!this.configured) return; // before configurationDone nothing stops on its own
    if (params.reason === "exception" && this.exceptionAllow) {
      const info = this.exceptionInfoFor(params);
      if (!this.exceptionAllow.has(info.className)) { this.cdpCall("Debugger.resume"); return; }
      this.exceptionInfo = info;
    }
    let reason = STOP_REASONS[params.reason] || params.reason;
    if (params.reason === "Break on start") {
      if (this.entrySatisfied) return; // the synthesized fallback already covered it
      this.entrySatisfied = true;
      reason = "entry";
    }
    this.event("stopped", {
      reason,
      threadId: 1,
      allThreadsStopped: true,
      description: this.exceptionInfo ? this.exceptionInfo.className : undefined,
      text: this.exceptionInfo ? this.exceptionInfo.description : undefined,
    });
  }

  // B5 verdict: the raised object's first `description` line is exactly
  // "<RubyClass>: <message>" - the class filter needs no round trip.
  exceptionInfoFor(params) {
    const description = (params.data && params.data.description) || "";
    const first = String(description).split("\n", 1)[0];
    const colon = first.indexOf(":");
    return { className: colon > 0 ? first.slice(0, colon) : first, description };
  }
}
