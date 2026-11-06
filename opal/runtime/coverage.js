// The counter registry of the compiler's `coverage` option: each
// instrumented file's function registers itself with
// Opal.coverage_register when it runs (the $cov$ scope temp, injected by
// lib/opal/compiler/nodes/top.mjs from the lines transforms/coverage.mjs
// collected) and counts its statement lines with $cov$[<line>]++. The Ruby
// front-end is stdlib/coverage.rb; the session set (`Opal.coverage.session`)
// is what makes only files that *run* while coverage is started show up in
// the result.
Opal.coverage = {
  counters: Object.create(null), // file -> { file, total, lines, hits }
  session: null, // { files: [], seen: Object.create(null) } while running
};

Opal.coverage_register = function (file, total, lines) {
  var coverage = Opal.coverage;
  var counters = coverage.counters;
  if (!Object.hasOwn(counters, file)) {
    counters[file] = { file: file, total: total, lines: lines, hits: new Int32Array(total + 1) };
  }
  var session = coverage.session;
  if (session !== null && !Object.hasOwn(session.seen, file)) {
    session.seen[file] = true;
    session.files.push(file);
  }
  return counters[file].hits;
};
