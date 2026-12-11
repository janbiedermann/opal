// The browser client of the Opal::Assets dev live channel: it opens a
// WebSocket to the middleware's /__opal_live__ path and applies what the
// server pushes. An {"type":"update","modules":[...],"entry":"app"} frame
// carries the compiled modules whose source moved: the client re-registers
// them, re-runs them, then replays the entry, so the page updates without
// a reload. A {"type":"reload"} frame asks for the whole page, and it is
// also the fallback: when an update cannot be applied (a module that raises
// when re-run, source that will not evaluate, no Opal runtime to patch),
// the client reports it and the server answers that one connection with a
// reload. The middleware serves this file at /__opal_live__/client.js in
// development mode; include it in the page next to the app bundle. It is
// plain (ES5) JavaScript on purpose: it runs before any application code.
(function () {
  "use strict";

  var url = (location.protocol === "https:" ? "wss://" : "ws://") + location.host + "/__opal_live__";

  // the newest frame this page has acted on: frames are numbered by the
  // server, so an ack can never be overtaken by a newer broadcast
  var handled = 0;

  function connect() {
    var ws = new WebSocket(url);
    ws.onmessage = function (event) { frame(ws, event.data); };
    ws.onopen = function () { open = true; };
    ws.onclose = function () { open = false; setTimeout(connect, 2000); };
    ws.onerror = function () { lastError = true; };
  }

  // the two flags a page can read to see the channel: they cost nothing
  // and make a broken live setup debuggable from the console
  var open = false, lastError = false;
  window.__opal_live = {
    connected: function () { return open; },
    failed: function () { return lastError; },
    handled: function () { return handled; },
  };

  function frame(ws, data) {
    var msg;
    try { msg = JSON.parse(data); } catch (err) { return; }
    var seq = Number(msg.seq) || 0;

    if (msg.type === "reload") {
      // the server's own decision (the graph changed shape, a build died)
      // or the answer to this page's failure report: the whole bundle
      if (seq > handled) {
        if (msg.reason) { console.warn("[opal live] reloading: " + msg.reason); }
        location.reload();
      }
      return;
    }
    if (msg.type !== "update" || seq <= handled) { return; }

    try {
      apply(msg);
      handled = seq;
    } catch (err) {
      // the fallback, asked for rather than taken: the server reloads this
      // page and leaves the ones that patched fine
      var why = String(err && err.message ? err.message : err);
      console.warn("[opal live] cannot patch in place (" + why + "), reloading");
      var note = {type: "failed", seq: seq, error: why};
      try { ws.send(JSON.stringify(note)); } catch (gone) {}
    }
  }

  // Every pushed module is re-registered first, then re-run in the order
  // the bundle loads them (a required file before the file that requires
  // it), and the entry goes last so the application's own top-level work
  // happens again against the new definitions. One file's compiled source
  // is exactly its Opal.modules assignment, so evaluating it replaces the
  // definition; the runtime's own loader then executes the new body the
  // way a require would, and raises a Ruby error out of here if the body
  // has one.
  function apply(msg) {
    if (typeof Opal === "undefined" || !Opal.modules || typeof Opal.load_normalized !== "function") {
      throw new Error("no Opal runtime to patch");
    }
    var modules = msg.modules || [];
    var i, entry = msg.entry;
    for (i = 0; i < modules.length; i++) {
      // the sourceURL keeps the re-run's stack frames pointing at the
      // pushed body, which no file on disk names
      new Function("Opal", modules[i].source + "\n//# sourceURL=" + modules[i].name + ".hot.js")(Opal);
    }
    for (i = 0; i < modules.length; i++) {
      Opal.load_normalized(modules[i].name);
    }
    // the entry replays only when the page really loaded it (a page that
    // asked for another bundle has no reason to run this one), and only
    // once: an entry that was itself pushed has already been re-run
    if (entry && Opal.modules[entry] && !wasPushed(modules, entry)) {
      Opal.load_normalized(entry);
    }
    // Opal buffers $stdout and only drains it at the tail of a queue: an
    // update applied from a WebSocket callback is outside any queue, so
    // flush what the re-run printed, or the page would patch itself in
    // silence (verified: the line sits in the buffer until a flush)
    try {
      if (Opal.gvars.stdout && Opal.gvars.stdout.$flush) { Opal.gvars.stdout.$flush(); }
      if (Opal.gvars.stderr && Opal.gvars.stderr.$flush) { Opal.gvars.stderr.$flush(); }
    } catch (err) {}
  }

  function wasPushed(modules, name) {
    for (var i = 0; i < modules.length; i++) {
      if (modules[i].name === name) { return true; }
    }
    return false;
  }

  connect();
})();
