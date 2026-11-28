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
// The start's mode keywords ride along: eval_enabled lets the eval bridges
// (Kernel#eval, Module#module_eval, BasicObject#instance_eval) decide whether
// to instrument the string they compile, and hash_form records that the
// kwargs form was used, the one whose result values are {lines: [...]}
// hashes rather than the bare arrays.
Opal.coverage_start = function (eval_enabled, hash_form) {
  var coverage = Opal.coverage;
  coverage.session_id++;
  coverage.session = { files: [], seen: Object.create(null) };
  coverage.compile_enabled = true;
  coverage.eval_enabled = !!eval_enabled;
  coverage.hash_form = !!hash_form;
};

// True while an eval'd string should be instrumented: a session is running
// and it was started with the eval: mode.
Opal.coverage_eval_on = function () {
  var coverage = Opal.coverage;
  return coverage.session !== null && coverage.eval_enabled === true;
};

// The eval bridges' seam (the compiler's instance_eval/module_eval/
// class_eval/eval special forms, the corelib and opal-parser methods behind
// them, and stdlib/coverage.rb's Coverage.eval_coverage): when the running
// session started with the eval: mode, the string being eval'd is compiled
// with line counters keyed by its file argument, and the line argument is
// honored by padding newlines (the compiler takes no line offset), since
// CRuby folds those lines into the file's one array. A file-less eval gets
// CRuby's "(eval at FILE:LINE)" entry (callFile/callLine name the call
// site, compiled in): the string's shape, no line counted, and its own
// compile stays uninstrumented. Answers null when eval: mode is off.
Opal.coverage_eval_opts = function (source, file, lineno, callFile, callLine) {
  var coverage = Opal.coverage;
  if (coverage.session === null || coverage.eval_enabled !== true) return null;
  var opts;
  if (file && file.$$is_string) {
    // a Ruby nil answers false here (Opal's nil is an object), as intended
    var path = resolveEvalKey(String(file));
    lineno = Number(lineno);
    if (lineno > 1) source = "\n".repeat(lineno - 1) + source;
    opts = { coverage: true, coverage_path: path, source: source };
  } else {
    var anon = "(eval at " + callFile + ":" + callLine + ")";
    var lines = String(source).replace(/\n$/, "").split("\n").length;
    lineno = Number(lineno);
    if (lineno > lines) lines = lineno;
    Opal.coverage_register(anon, lines, []);
    opts = { source: source };
  }
  return opts;
};

// The file argument of an eval names the enclosing file by its requirable
// name (the __FILE__ literal) while the file's own registration is keyed
// by the real path the Builder read it from (coverage_path). Fold the
// argument onto that registered key when exactly one entry matches under
// the leading-slash and .rb spelling changes; CRuby keeps one array per
// file and the snippet belongs in it.
function resolveEvalKey(path) {
  var counters = Opal.coverage.counters;
  if (Object.hasOwn(counters, path)) return path;
  var bare = path.replace(/^\/+/, "").replace(/\.rb$/, "");
  var found = null, n = 0;
  for (var k in counters) {
    if (k.replace(/^\/+/, "").replace(/\.rb$/, "") === bare) {
      found = k;
      n++;
    }
  }
  return n === 1 ? found : path;
}

// The Ruby-side bridges' wrapper (stdlib/coverage.rb's eval_coverage):
// puts the instrumenting options into the method's options Hash and
// answers the (possibly padded) source.
Opal.coverage_apply_eval_opts = function (options, source, file, lineno, key, key_line) {
  var opts = Opal.coverage_eval_opts(source, file, lineno, key, key_line);
  if (opts === null) return source;
  if (opts.coverage) {
    Opal.hash_put(options, "coverage", true);
    Opal.hash_put(options, "coverage_path", opts.coverage_path);
  }
  return opts.source;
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
  if (entry === null || entry.session_id !== coverage.session_id) {
    // a first run or a run in a new session: fresh counters
    entry = counters[file] = {
      file: file, total: total, lines: lines,
      hits: new Int32Array(total + 1), session_id: coverage.session_id,
    };
  } else if (total > entry.total || lines.length > 0) {
    // the same path registered again within one session: the eval bridges
    // compile a snippet under the file argument it names, and CRuby folds
    // those lines into the file's one array - so the lines union, the total
    // grows, and the two compilations share one hits array.
    if (total > entry.total) {
      var hits = new Int32Array(total + 1);
      hits.set(entry.hits);
      entry.hits = hits;
      entry.total = total;
    }
    entry.lines = unionLines(entry.lines, lines);
  }
  var session = coverage.session;
  if (session !== null && !Object.hasOwn(session.seen, file)) {
    session.seen[file] = true;
    session.files.push(file);
  }
  return entry.hits;
};

// The sorted union of two registered line lists (each ascending with no
// duplicates of its own).
function unionLines(a, b) {
  if (b.length === 0) return a;
  if (a.length === 0) return b;
  var out = [], i = 0, j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] < b[j]) out.push(a[i++]);
    else if (a[i] > b[j]) out.push(b[j++]);
    else { out.push(a[i]); i++; j++; }
  }
  while (i < a.length) out.push(a[i++]);
  while (j < b.length) out.push(b[j++]);
  return out;
}
