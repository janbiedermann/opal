// The Test Explorer and coverage helpers (client/tests.js): the static scan,
// the run argv, the two report parsers (against the vendored payload's real
// output shape) and the coverage dump merge. All offline.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const {
  scanTestFile, minitestArgv, mspecArgv, coverageArgv,
  parseMinitestReport, parseMspecReport, mergeCoverage, coverageTotals, coverageSummaryHtml,
} = require("../client/tests.js");

describe("the test scan", () => {
  test("minitest classes and methods, plain classes left alone", () => {
    const src = [
      "require \"test/unit\"",
      "class Helper",
      "  def test_not_a_test; end",
      "end",
      "class DemoTest < Test::Unit::TestCase",
      "  def test_good",
      "  end",
      "  def self.test_class_level; end",
      "end",
      "class Other < Minitest::Test",
      "  def test_bang!",
      "  end",
      "end",
    ].join("\n");
    const names = scanTestFile(src).map((i) => `${i.kind} ${i.name} @${i.line}`);
    assert.deepEqual(names, [
      "minitest DemoTest#test_good @5",
      "minitest DemoTest#test_class_level @7",
      "minitest Other#test_bang! @10",
    ]);
  });

  test("mspec describe/it nesting builds the example names", () => {
    const src = [
      "require 'spec_helper'",
      "describe Foo do",
      "  it \"works\" do",
      "  end",
      "  describe \"under a String\" do",
      "    it 'breaks' do",
      "    end",
      "  end",
      "end",
    ].join("\n");
    const items = scanTestFile(src);
    assert.deepEqual(items.map((i) => `${i.kind} ${i.name} @${i.line}`), [
      "mspec Foo works @2",
      "mspec Foo under a String breaks @5",
    ]);
  });
});

describe("the run argv", () => {
  test("minitest rides the vendored minitest, its stubs and --verbose", () => {
    assert.deepEqual(
      minitestArgv({ bundle: "B", minitestDir: "/v/minitest", file: "/t/x_test.rb" }),
      ["B", "-I", "/v/minitest", "-s", "mutex_m", "-s", "monitor", "/t/x_test.rb", "--", "--verbose"],
    );
    assert.deepEqual(
      minitestArgv({ bundle: "B", minitestDir: "m", file: "f.rb", name: "DemoTest#test_bad" }),
      ["B", "-I", "m", "-s", "mutex_m", "-s", "monitor", "f.rb", "--", "--verbose", "-n", "test_bad"],
    );
  });

  test("mspec runs the workspace tree through the summary formatter", () => {
    assert.deepEqual(
      mspecArgv({ bundle: "B", mspecDir: "/w/spec/mspec", file: "/w/spec/opal/x_spec.rb" }),
      ["B", "-I", "/w/spec/mspec/lib", "-ropal-parser", "-s", "fiddle",
        "-s", "mspec/runner/formatters/launchable", "/w/spec/mspec/bin/mspec-run",
        "--", "-fs", "/w/spec/opal/x_spec.rb"],
    );
    assert.deepEqual(
      mspecArgv({ bundle: "B", mspecDir: "m", file: "f", example: "Demo thing fails" }),
      ["B", "-I", "m/lib", "-ropal-parser", "-s", "fiddle",
        "-s", "mspec/runner/formatters/launchable", "m/bin/mspec-run",
        "--", "-fs", "-e", "Demo thing fails", "f"],
    );
  });

  test("coverage adds the drill --coverage flag right after the bundle", () => {
    assert.deepEqual(coverageArgv(["B", "f.rb"]), ["B", "--coverage", "f.rb"]);
  });
});

describe("the minitest report", () => {
  // Trimmed from the vendored payload's real --verbose run of a fixture with
  // one failure, one error, one skip and one pass.
  const SAMPLE = `Run options: --verbose --seed 54903

# Running:

DemoTest#test_bad = 0.00 s = F
DemoTest#test_boom = 0.00 s = E
DemoTest#test_skip = 0.06 s = S
DemoTest#test_good = 0.00 s = .

Finished in 0.077000s, 51.9481 runs/s, 25.9740 assertions/s.

  1) Failure:
DemoTest#test_bad [/tmp/demo_test.rb:10]:
Expected: 2
  Actual: 3

  2) Error:
DemoTest#test_boom:
RuntimeError: boom
    /tmp/demo_test.rb:14:in '__send__'

4 runs, 2 assertions, 1 failures, 1 errors, 1 skips

You have skipped tests. Run with --verbose for details.
`;

  test("verdict lines give per-test states, blocks the messages", () => {
    const report = parseMinitestReport(SAMPLE);
    assert.equal(report.ran, true);
    assert.deepEqual([report.runs, report.failures, report.errors, report.skips], [4, 1, 1, 1]);
    const byName = Object.fromEntries(report.results.map((r) => [r.name, r.status]));
    assert.deepEqual(byName, {
      "DemoTest#test_bad": "failed",
      "DemoTest#test_boom": "errored",
      "DemoTest#test_skip": "skipped",
      "DemoTest#test_good": "passed",
    });
    const bad = report.results.find((r) => r.name === "DemoTest#test_bad");
    assert.equal(bad.message, "Expected: 2");
    assert.equal(bad.file, "/tmp/demo_test.rb");
    assert.equal(bad.line, 10);
    assert.equal(report.results.find((r) => r.name === "DemoTest#test_boom").message, "RuntimeError: boom");
  });

  test("a run that never reports reads as not-ran", () => {
    const report = parseMinitestReport("MissingRequire: can't find file: \"nope\"");
    assert.equal(report.ran, false);
    assert.equal(report.results.length, 0);
  });
});

describe("the mspec report", () => {
  // The -fs formatter's real shape from the vendored payload.
  const SAMPLE = `opal 3.2.0dev (2026-10-11 revision 0)

Demo thing
- passes
- fails (FAILED - 1)
- errors (ERROR - 2)


1)
Demo thing fails FAILED
Expected [1, 2] == [1, 3]
to be truthy but was false

2)
Demo thing errors ERROR
RuntimeError: boom

Finished in 0.037000 seconds

1 file, 3 examples, 2 expectations, 1 failure, 1 error, 0 tagged
`;

  test("every example is named with its state", () => {
    const report = parseMspecReport(SAMPLE);
    assert.equal(report.ran, true);
    assert.deepEqual([report.runs, report.failures, report.errors], [3, 1, 1]);
    assert.deepEqual(report.results.map((r) => `${r.name}=${r.status}`), [
      "Demo thing passes=passed",
      "Demo thing fails=failed",
      "Demo thing errors=errored",
    ]);
  });
});

describe("the coverage dump", () => {
  test("dumps merge on line index and answer covered sets", () => {
    const merged = mergeCoverage([
      { "app.rb": { total: 5, lines: [2, 4, 5], hits: [0, 0, 1, 0, 0, 0] } },
      { "app.rb": { total: 5, lines: [2, 4, 5], hits: [0, 0, 0, 0, 3, 0] } },
      { "other.rb": { total: 2, lines: [1], hits: [0, 0] } },
    ]);
    const app = merged.get("app.rb");
    assert.deepEqual(app.lines, [2, 4, 5]);
    assert.deepEqual([...app.covered].sort(), [2, 4]);
    assert.equal(app.percent, 67);
    assert.equal(merged.get("other.rb").percent, 0);
    assert.deepEqual(coverageTotals(merged), { registered: 4, covered: 2, percent: 50 });
  });

  test("the summary html names every file", () => {
    const merged = mergeCoverage([{ "a.rb": { total: 2, lines: [1, 2], hits: [0, 1, 0] } }]);
    const html = coverageSummaryHtml(merged);
    assert.match(html, /a\.rb/);
    assert.match(html, /50%/);
  });
});
