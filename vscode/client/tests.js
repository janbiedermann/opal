// The pure half of the Test Explorer and the coverage overlay (VS CODE.md §5
// T3): scanning Ruby test files for their items, the argv that runs them
// through the vendored payload, the parsers that turn minitest's and MSpec's
// reports into per-test verdicts, and the coverage dump merge that feeds the
// editor decorations. vscode-API-free, so `node --test` pins them.
"use strict";

// ---- discovery (static scan) ----

// Minitest: `class X < Test::Unit::TestCase` / `< Minitest::Test` plus
// `def test_*`. MSpec: `describe "X" do` / `it "y" do` nesting. The scan is
// line-based (a test tree only needs names and lines, not a parse).
function scanTestFile(source) {
  const items = [];
  const lines = source.split(/\r?\n/);
  let minitestClass = null;
  const describes = [];
  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    let m = line.match(/^\s*class\s+([A-Z]\w*(?:::\w+)*)\s*<\s*([-\w:]+)/);
    if (m) {
      minitestClass = /TestCase|Minitest::Test/.test(m[2]) ? m[1] : null;
      continue;
    }
    if (minitestClass && (m = line.match(/^\s*def\s+(?:self\.)?(test_\w+[?!]?)/))) {
      items.push({ name: `${minitestClass}#${m[1]}`, line: i, kind: "minitest" });
      continue;
    }
    if ((m = line.match(/^\s*describe\s+(?:"([^"]+)"|'([^']+)'|([A-Z]\w*(?:::\w+)*))/))) {
      describes.push(m[1] ?? m[2] ?? m[3]);
      continue;
    }
    if ((m = line.match(/^\s*it\s+(?:"([^"]+)"|'([^']+)')/))) {
      items.push({ name: [...describes, m[1] ?? m[2]].join(" "), line: i, kind: "mspec" });
    }
  }
  return items;
}

// ---- run argv ----

// Minitest: the repo's vendored-minitest rides an -I, the same stubs the
// repo's minitest task passes, and a single test through minitest's -n.
// --verbose makes minitest print one verdict line per test (it hides skip
// details otherwise), which is what gives the Test Explorer per-name states.
function minitestArgv({ bundle, minitestDir, file, name, stubs = ["mutex_m", "monitor"] }) {
  const argv = [bundle, "-I", minitestDir, ...stubs.flatMap((s) => ["-s", s])];
  argv.push(file, "--", "--verbose");
  if (name) argv.push("-n", name.replace(/^[^#]*#/, ""));
  return argv;
}

// MSpec: the workspace's spec/mspec tree (present in this checkout and in
// ruby/spec checkouts), specs loaded at run time through opal-parser, and
// the summary formatter whose report parseMspecOutput reads. The stubs
// match tasks/testing/mspec.mjs's STUBS entries the build-time scan needs.
function mspecArgv({ bundle, mspecDir, file, example, stubs = ["fiddle", "mspec/runner/formatters/launchable"] }) {
  const argv = [
    bundle, "-I", `${mspecDir}/lib`, "-ropal-parser",
    ...stubs.flatMap((s) => ["-s", s]),
    `${mspecDir}/bin/mspec-run`, "--", "-fs",
  ];
  if (example) argv.push("-e", example);
  argv.push(file);
  return argv;
}

// Coverage: the drill --coverage entry flag, right after the bundle (before
// the program file, so it stays a drill option); the dump directory rides
// the OPAL_COVERAGE_OUTPUT environment, read at dump time by the at_exit
// block.
function coverageArgv(argv) {
  return [argv[0], "--coverage", ...argv.slice(1)];
}

// ---- reports ----

// Minitest's verbose verdict lines (`Class#test = 0.00 s = F`) plus the
// N) Failure/Error/Skip blocks that carry the messages.
function parseMinitestReport(out) {
  const byName = new Map();
  const verdict = /^(\S+)#(\S+) = [\d.]+ s = ([.FES])(?:, (.*))?$/gm;
  let m;
  while ((m = verdict.exec(out))) {
    byName.set(`${m[1]}#${m[2]}`, {
      name: `${m[1]}#${m[2]}`,
      status: { ".": "passed", F: "failed", E: "errored", S: "skipped" }[m[3]],
      message: m[4] || undefined,
    });
  }
  const block = /^ {0,4}(\d+)\) (Failure|Error|Skip):\r?\n(\S+)#(\S+?)(?: \[([^\]:]+):(\d+)\])?:\r?\n([\s\S]*?)(?=\r?\n {0,4}\d+\) |$)/gm;
  while ((m = block.exec(out))) {
    const name = `${m[3]}#${m[4]}`;
    const result = byName.get(name) || { name, status: { Failure: "failed", Error: "errored", Skip: "skipped" }[m[2]] };
    result.message = m[7].trim().split(/\r?\n/)[0] || m[2];
    result.file = m[5];
    result.line = m[6] ? Number(m[6]) : undefined;
    byName.set(name, result);
  }
  const s = out.match(/(\d+) runs?, (\d+) assertions?, (\d+) failures?, (\d+) errors?, (\d+) skips?/);
  return {
    engine: "minitest",
    ran: Boolean(s),
    runs: s ? Number(s[1]) : 0,
    failures: s ? Number(s[3]) : 0,
    errors: s ? Number(s[4]) : 0,
    skips: s ? Number(s[5]) : 0,
    results: [...byName.values()],
  };
}

// MSpec's summary formatter: `describe` headers, `- example` lines marked
// `- example (FAILED - N)` / `(ERROR - N)`, then the detail blocks (not
// parsed here - the name marks are complete).
function parseMspecReport(out) {
  const results = [];
  const context = [];
  let failures = 0;
  let errors = 0;
  for (const line of out.split(/\r?\n/)) {
    if (/^\s*\d+\s*$/.test(line) && results.length) break; // the detail section
    let m = line.match(/^- (.+?)(?: \((FAILED|ERROR) - \d+\))?$/);
    if (m) {
      const failed = Boolean(m[2]);
      if (m[2] === "FAILED") failures += 1;
      if (m[2] === "ERROR") errors += 1;
      results.push({
        name: [...context, m[1]].join(" "),
        status: m[2] === "FAILED" ? "failed" : m[2] === "ERROR" ? "errored" : "passed",
        message: failed ? m[2] : undefined,
      });
      continue;
    }
    if (/^(Finished|\d+ files?,|\d+ file,)/.test(line)) break;
    if (line.trim() && !line.startsWith("opal ")) {
      context.length = 0;
      context.push(line.trim());
    }
  }
  const s = out.match(/(\d+) files?, (\d+) examples?, (\d+) expectations?, (\d+) failures?, (\d+) errors?/);
  return {
    engine: "mspec",
    ran: Boolean(s),
    runs: s ? Number(s[2]) : 0,
    failures: s ? Number(s[4]) : 0,
    errors: s ? Number(s[5]) : 0,
    skips: 0,
    results,
  };
}

// ---- coverage ----

// Merge the dump-<pid>.json files (tasks/coverage.mjs's model: per file the
// registered statement lines and a hit count per line index).
function mergeCoverage(dumps) {
  const files = new Map(); // path -> { lines: Set, hits: Map }
  for (const dump of dumps) {
    for (const [path, entry] of Object.entries(dump)) {
      let file = files.get(path);
      if (!file) files.set(path, file = { lines: new Set(), hits: new Map() });
      for (const line of entry.lines) file.lines.add(line);
      for (let i = 0; i < entry.hits.length; i += 1) {
        if (entry.hits[i] > 0) file.hits.set(i, (file.hits.get(i) ?? 0) + entry.hits[i]);
      }
    }
  }
  const out = new Map();
  for (const [path, file] of files) {
    const covered = [...file.lines].filter((line) => (file.hits.get(line) ?? 0) > 0);
    out.set(path, {
      lines: [...file.lines].sort((a, b) => a - b),
      covered: new Set(covered),
      registered: file.lines.size,
      percent: file.lines.size ? Math.round((covered.length / file.lines.size) * 100) : 0,
    });
  }
  return out;
}

// The whole-run numbers for the status bar: covered/registered over every
// file the overlay covers.
function coverageTotals(merged) {
  let registered = 0;
  let covered = 0;
  for (const file of merged.values()) {
    registered += file.registered;
    covered += file.covered.size;
  }
  return { registered, covered, percent: registered ? Math.round((covered / registered) * 100) : 0 };
}

function escapeHtml(text) {
  return String(text).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
}

// The coverage summary webview's table: every file, its covered lines and
// the percentage, worst last.
function coverageSummaryHtml(merged) {
  const rows = [...merged.entries()]
    .sort((a, b) => b[1].percent - a[1].percent)
    .map(([path, f]) => `<tr><td>${escapeHtml(path)}</td><td>${f.covered.size}/${f.registered}</td><td>${f.percent}%</td></tr>`)
    .join("");
  return `<!doctype html><html><head><meta charset="utf-8"></head><body>`
    + `<table><thead><tr><th>File</th><th>Lines</th><th>Covered</th></tr></thead>`
    + `<tbody>${rows}</tbody></table></body></html>`;
}

module.exports = {
  scanTestFile, minitestArgv, mspecArgv, coverageArgv,
  parseMinitestReport, parseMspecReport, mergeCoverage, coverageTotals, coverageSummaryHtml,
};
