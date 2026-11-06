// The counter registry of the compiler's `coverage` option: each
// instrumented file's function registers itself with
// Opal.coverage_register when it runs (the $cov$ scope temp, injected by
// lib/opal/compiler/nodes/top.mjs from the lines transforms/coverage.mjs
// collected) and counts its statement lines with the hits of
// nodes/coverage.mjs. The Ruby front-end is stdlib/coverage.rb.
//
// The session set (`Opal.coverage.session`) is what makes only the files
// that *run* while coverage is started show up in the result. session_id
// tells an entry of the current session from one a re-executed file leaves
// behind: Coverage.start bumps it, so a file whose body runs again in a new
// session (a re-require after $LOADED_FEATURES.delete, a Kernel#load)
// registers fresh counters instead of accumulating onto the old ones.
Opal.coverage = {
  counters: Object.create(null), // file -> { file, total, lines, hits, session_id }
  session: null, // { files: [], seen: Object.create(null) } while running
  session_id: 0,
};

// Called by Coverage.start: from here, the platform loaders also compile
// with coverage (they read compile_enabled), and registers join the session.
Opal.coverage_start = function () {
  var coverage = Opal.coverage;
  coverage.session_id++;
  coverage.session = { files: [], seen: Object.create(null) };
  coverage.compile_enabled = true;
};

Opal.coverage_stop = function () {
  Opal.coverage.session = null;
};

// The dump of a --coverage run: the boot line (compiler/cli/program.mjs)
// registers it as an at_exit block, so every instrumented process writes
// its counters out when it exits, under the OPAL_COVERAGE_OUTPUT directory.
// The dump carries the whole registry (not just the session): what ran is
// told by the hit counts. Browsers have no environment: the boot line
// stamps the directory into the payload as Opal.coverage.output_dir
// (compiler/cli/program.mjs) and the dump rides the runner server's
// /File.write POST route (runners/browser_server.mjs).
Opal.coverage_dump = function () {
  var coverage = Opal.coverage;
  var platform = Opal.platform;
  var files = Object.keys(coverage.counters);
  if (files.length === 0) return;
  var data = JSON.stringify((function () {
    var out = {};
    for (var i = 0; i < files.length; i++) {
      var c = coverage.counters[files[i]];
      out[files[i]] = { total: c.total, lines: c.lines, hits: Array.prototype.slice.call(c.hits) };
    }
    return out;
  })());

  if (platform.modules && platform.modules.fs) {
    var dir = coverage.output_dir || (typeof process !== "undefined" && process.env.OPAL_COVERAGE_OUTPUT);
    if (!dir) return;
    var fs = platform.modules.fs;
    fs.mkdirSync(String(dir), { recursive: true });
    var pid = platform.getpid ? platform.getpid() : "node";
    fs.writeFileSync(String(dir) + "/dump-" + pid + ".json", data);
  } else if (coverage.output_dir && typeof XMLHttpRequest !== "undefined" &&
      typeof window !== "undefined" && window.OPAL_CDP_SHARED_SECRET) {
    var token = Date.now() + "-" + Math.floor(Math.random() * 1000000);
    var http = new XMLHttpRequest();
    http.open("POST", "/File.write", false);
    http.setRequestHeader("Content-Type", "application/json");
    http.send(JSON.stringify({
      filename: coverage.output_dir + "/dump-browser-" + token + ".json",
      data: data,
      secret: window.OPAL_CDP_SHARED_SECRET,
    }));
  }
};

Opal.coverage_register = function (file, total, lines) {
  var coverage = Opal.coverage;
  var counters = coverage.counters;
  var entry = Object.hasOwn(counters, file) ? counters[file] : null;
  if (entry === null || entry.session_id !== coverage.session_id ||
    entry.total !== total || entry.lines.length !== lines.length || entry.lines[0] !== lines[0]) {
    // a first run, a run in a new session, or a recompiled file
    entry = counters[file] = {
      file: file, total: total, lines: lines,
      hits: new Int32Array(total + 1), session_id: coverage.session_id,
    };
  }
  var session = coverage.session;
  if (session !== null && !Object.hasOwn(session.seen, file)) {
    session.seen[file] = true;
    session.files.push(file);
  }
  return entry.hits;
};
