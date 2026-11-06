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
