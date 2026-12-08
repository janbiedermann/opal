// A minimal Chrome DevTools Protocol client over the global WebSocket
// (Node 22): the handful of domains the opal adapter drives. Deliberately
// not the vendored chrome-remote-interface - that tree is embedded into
// the drill/ruby payloads (AGENTS.md) and the browser runner's lifecycle
// machinery is dead weight for a single-page attach.
//
// The B0 CDP traps this encodes (VSDEBUG.md §11.3):
// - node CJS callFrames carry url:"" - scripts resolve ONLY through
//   location.scriptId against the Debugger.scriptParsed table kept here;
// - pending setBreakpointByUrl answers locations: [] and IS the verified
//   state while the script has not parsed yet.
export class CdpSession {
  constructor(url) {
    this.url = url;
    this.nextId = 1;
    this.pending = new Map();
    this.scriptUrls = new Map(); // scriptId -> url (Debugger.scriptParsed)
    this.onEvent = () => {};
    this.closed = false;
  }

  async open() {
    this.ws = new globalThis.WebSocket(this.url);
    await new Promise((res, rej) => { this.ws.onopen = res; this.ws.onerror = (e) => rej(e); });
    this.ws.onmessage = (m) => this.dispatch(JSON.parse(m.data.toString()));
    this.ws.onclose = () => { this.closed = true; };
  }

  // Let a process that is holding for the inspector finish exiting (node
  // waits for the debugger to disconnect after an uncaught exception).
  close() {
    if (this.closed) return;
    this.closed = true;
    try { this.ws.close(); } catch { /* already gone */ }
  }

  dispatch(msg) {
    if (msg.id !== undefined && this.pending.has(msg.id)) {
      this.pending.get(msg.id)(msg);
      this.pending.delete(msg.id);
      return;
    }
    if (msg.method === "Debugger.scriptParsed") this.scriptUrls.set(msg.params.scriptId, msg.params.url);
    if (msg.method) this.onEvent(msg);
  }

  // Resolves to the CDP reply ({result} or {error}) - never rejects: the
  // adapter answers DAP clients even when the debuggee dies mid-command.
  send(method, params = {}) {
    return new Promise((res) => {
      if (this.closed) { res({ error: { message: "CDP session closed" } }); return; }
      const id = this.nextId++;
      this.pending.set(id, res);
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }

  scriptUrlFor(frame) {
    return this.scriptUrls.get(frame.location.scriptId) || frame.url || null;
  }
}

// Waits for the "Debugger listening on ws://..." line on a --inspect
// child's stderr and resolves its url (Node prints the FALLBACK port when
// the requested one is busy, so the url - not a recomputed port - is the
// attach target).
export function inspectUrlFrom(stream, { onOther } = {}) {
  return new Promise((res) => {
    let settled = false;
    stream.setEncoding?.("utf8");
    stream.on("data", (chunk) => {
      const text = chunk.toString();
      const m = /(ws:\/\/\S+)/.exec(text);
      if (m && !settled) { settled = true; res(m[1]); return; }
      if (onOther) onOther(text);
    });
    stream.on("close", () => { if (!settled) { settled = true; res(null); } });
  });
}
