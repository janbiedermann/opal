// The `drill` runner command (lib/opal/drill, exe/drill built by
// tasks/drill.mjs): the run-mode cases the opal CLI used to own, drill's
// cross-exe option rejections, and its registry.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, writeFileSync, chmodSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { helpText, parseOptions, InvalidOption } from "../../../lib/opal/compiler/cli/options.mjs";
import { DRILL_OPTIONS } from "../../../lib/opal/drill/options.mjs";
import { DRILL_RUNNERS } from "../../../lib/opal/drill/index.mjs";
import { shellwords } from "../../../lib/opal/drill/runners/system.mjs";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";
import { VERSION } from "../../../lib/opal/compiler/version.mjs";

const FIXTURES = join(OPAL_ROOT, "spec", "lib", "fixtures");
const FILE = join(FIXTURES, "opal_file.rb");

// exe/drill is a build output: rebuild it for this run (the gems/lsp specs
// do the same). Each spec file builds its own copy through a tmp/ OUT: node
// --test runs files in parallel processes, and two rebuilds truncating one
// tracked exe would be the phantom-failure trap. (OUT joins ROOT, so it is
// repo-relative - tmp/ is the gitignored scratch.)
const DRILL_OUT = `tmp/opal-drill-spec-${process.pid}`;
function buildDrill() {
  const build = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "drill.mjs")], { encoding: "utf8", env: { ...process.env, OUT: DRILL_OUT } });
  assert.equal(build.status, 0, build.stderr);
  return join(OPAL_ROOT, DRILL_OUT);
}

describe("exe/drill", () => {
  const EXE = buildDrill();

  const run = (args, input) => spawnSync(process.execPath, [EXE, ...args], { encoding: "utf8", input, env: { ...process.env } });

  test("runs a file", () => {
    const spawned = run(["--no-source-map", FILE]);
    assert.equal(spawned.stdout, "hi from opal!\n");
    assert.equal(spawned.status, 0);
  });

  test("--coverage instruments the program and the loaded corelib", () => {
    const dir = mkdtempSync(join(tmpdir(), "drill-coverage-"));
    try {
      const file = join(dir, "cov.rb");
      writeFileSync(file, [
        "# backtick_javascript: true",
        "def twice",
        "  yield",
        "  yield",
        "end",
        "n = 0",
        "twice { n += 1 }",
        "`var out = { probe: 0, core: 0 }`",
        "`for (var k in Opal.coverage.counters) { if (k.indexOf('cov.rb') >= 0) out.probe++; else if (k.indexOf('/corelib/') >= 0) out.core++; }`",
        "puts `out.probe`",
        "puts `out.core > 0`",
        "puts `Opal.coverage.compile_enabled`",
      ].join("\n") + "\n");
      const spawned = run(["--coverage", "--no-source-map", file]);
      assert.equal(spawned.status, 0, spawned.stderr);
      // one registered instrumented probe file, corelib instrumented too
      // (under its real path - the registry keys sources, not require
      // names), and the boot line that lets the platform loaders instrument
      // the run-time requires (lib/opal/compiler/cli/program.mjs)
      assert.equal(spawned.stdout, "1\ntrue\ntrue\n", spawned.stderr);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  // The boot line also registers an at_exit dump (opal/runtime/coverage.js,
  // lib/opal/compiler/cli/program.mjs): an OPAL_COVERAGE_OUTPUT directory
  // gets one dump-<pid>.json per instrumented process, keyed by the real
  // source path, carrying total/lines/hits for every instrumented file.
  test("--coverage dumps the counters to OPAL_COVERAGE_OUTPUT at exit", () => {
    const dir = mkdtempSync(join(tmpdir(), "drill-coverage-dump-"));
    const out = join(dir, "dumps");
    try {
      const file = join(dir, "dumped.rb");
      writeFileSync(file, "a = 1\nif a == 2\n  b = 3\nend\nexit\n");
      const spawned = spawnSync(process.execPath, [EXE, "--coverage", "--no-source-map", file],
        { encoding: "utf8", env: { ...process.env, OPAL_COVERAGE_OUTPUT: out } });
      assert.equal(spawned.status, 0, spawned.stderr);
      const dumps = readdirSync(out).filter((f) => /^dump-\d+\.json$/.test(f));
      assert.equal(dumps.length, 1, `${out}: ${spawned.stderr}`);
      const counters = JSON.parse(readFileSync(join(out, dumps[0]), "utf8"));
      const key = Object.keys(counters).find((k) => k.endsWith("dumped.rb"));
      assert.ok(key, "the probe file is in the dump");
      const probe = counters[key];
      assert.equal(probe.total, 5);
      assert.equal(probe.hits[1], 1); // a = 1
      assert.equal(probe.hits[2], 1); // if a == 2
      assert.equal(probe.hits[3], 0); // b = 3 never ran
      assert.equal(probe.hits[5], 1); // exit
      // the instrumented corelib rides along (the dump carries the registry)
      assert.ok(Object.keys(counters).some((k) => k.endsWith("/corelib/kernel.rb")));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  // The counters follow CRuby's line-event semantics: one event per move to
  // a new line, tracked per frame (a def body, a block call, a class body
  // each restart), and a loop body counted afresh every iteration
  // (nodes/coverage.mjs, nodes/scope.mjs, nodes/while.mjs).
  test("--coverage counts lines the way CRuby does", () => {
    const dir = mkdtempSync(join(tmpdir(), "drill-coverage-shapes-"));
    try {
      const shapes = join(dir, "shapes.rb");
      writeFileSync(shapes, [
        "x = 1; y = 2", // 1: two statements on one line, one event
        "c = 0", // 2: 1
        "c += 1 if true", // 3: the modifier if counts once
        "def twice", // 4: the def statement runs
        "  yield", // 5: the block body, per frame, one line event
        "  yield", // 6: another line, another event
        "end", // 7: nil, never a statement
        "n = 0", // 8: 1
        "twice { n += 1 }", // 9: the call + a frame per block call = 3
        "i = 0", // 10: 1
        "while i < 2", // 11: the loop line counts once, not per test
        "  i += 1", // 12: per iteration = 2
        "end", // 13: nil
        "class C", // 14: the class body is a frame
        "  X = 1", // 15: 1
        "end", // 16: nil
        "def called", // 17: 1
        "  42", // 18: the one call
        "end", // 19: nil
        "called", // 20: 1
        "",
      ].join("\n"));
      // read the shapes file's own counters through the registry (a
      // single-line backtick: a multiline body splices as statements)
      const driver = join(dir, "driver.rb");
      writeFileSync(driver, [
        "# backtick_javascript: true",
        "require 'opal-parser'",
        `path = ${JSON.stringify(join(dir, "shapes"))}`,
        "require path",
        "puts `JSON.stringify((function () { var k = Object.keys(Opal.coverage.counters).filter(function (k) { return k.indexOf('shapes') >= 0 && k.indexOf('driver') < 0; })[0]; var c = Opal.coverage.counters[k]; var arr = []; for (var i = 1; i <= c.total; i++) arr.push(c.lines.indexOf(i) >= 0 ? c.hits[i] : null); return arr; })())`",
        "",
      ].join("\n"));
      const spawned = run(["--coverage", "--no-source-map", driver]);
      assert.equal(spawned.status, 0, spawned.stderr);
      // ruby/spec's library/coverage specs pin the same shape
      assert.equal(spawned.stdout.trim(),
        "[1,1,1,1,1,1,null,1,3,1,1,2,null,1,1,null,1,1,null,1]");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("the node runner runs the program with the NODE_EXE executable", () => {
    const dir = mkdtempSync(join(tmpdir(), "drill-node-exe-"));
    try {
      const wrapper = join(dir, "marked-node");
      writeFileSync(wrapper, `#!/bin/sh\necho a marked node\nexec ${process.execPath} "$@"\n`);
      chmodSync(wrapper, 0o755);
      const marked = spawnSync(process.execPath, [EXE, "--no-source-map", "-Rnode", FILE], { encoding: "utf8", env: { ...process.env, NODE_EXE: wrapper } });
      assert.equal(marked.stdout, "a marked node\nhi from opal!\n", marked.stderr);
      assert.equal(marked.status, 0);
      // (a missing one is reported instead of running the program with node)
      const missing = spawnSync(process.execPath, [EXE, "--no-source-map", "-Rnode", FILE], { encoding: "utf8", env: { ...process.env, NODE_EXE: join(dir, "no-such-node") } });
      assert.match(missing.stderr, /no-such-node \(from NODE_EXE\) not found/);
      assert.notEqual(missing.status, 0);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("runs the provided source through pipes", () => {
    assert.equal(run(["--no-source-map", "-e", "puts gets.reverse"], "foo\n").stdout.trim(), "oof");
  });

  test("--verbose switches the :deprecated warning category on at boot", () => {
    // (CRuby fixes the warning categories from the boot verbose level: a
    // later $VERBOSE = true does not move Warning[:deprecated])
    assert.equal(run(["--no-source-map", "--verbose", "-e", "puts Warning[:deprecated]"]).stdout, "true\n");
    assert.equal(run(["--no-source-map", "-e", "puts Warning[:deprecated]"]).stdout, "false\n");
    const late = run(["--no-source-map", "-e", "$VERBOSE = true; puts Warning[:deprecated]"]);
    assert.equal(late.stdout, "false\n");
  });

  test("passes the program arguments", () => {
    assert.equal(run(["--no-source-map", "-e", "p ARGV", "--", "a", "-b"]).stdout, '["a", "-b"]\n');
  });

  test("returns the program's exit status", () => {
    assert.equal(run(["-e", "exit 3"]).status, 3);
  });

  test("prints the version", () => {
    assert.equal(run(["--version"]).stdout, `Opal v${VERSION}\n`);
  });

  test("the help is drill's own, run options and all", () => {
    const spawned = run(["-h"]);
    assert.equal(spawned.status, 0);
    assert.ok(spawned.stdout.startsWith("Usage: drill "), spawned.stdout);
    assert.ok(spawned.stdout.includes("--runner RUNNER"));
    assert.ok(spawned.stdout.includes("--eval SOURCE"));
  });

  test("compile options are answered with the pointer to exe/opal", () => {
    for (const args of [["-c", FILE], ["-o", "out.js", FILE], ["--sexp", "-e", "x"]]) {
      const spawned = run(args);
      assert.equal(spawned.status, 64, args.join(" "));
      assert.match(spawned.stderr, /drill: .*(use exe\/opal to compile|exe\/opal)/, args.join(" "));
    }
  });

  test("a file compiles to nothing on its own: drill runs it", () => {
    // (the exe/opal case that got its compile pointer: drill answers the
    // same invocation by running the file)
    assert.equal(run(["--no-source-map", FILE]).stdout, "hi from opal!\n");
  });
});

describe("drill runners", () => {
  test("node is an alias of nodejs", () => {
    assert.equal(DRILL_RUNNERS.node, DRILL_RUNNERS.nodejs);
  });

  test("the compile runner is not a drill runner", () => {
    // (opal's; -Rcompiler and -c can't reach it through drill)
    assert.equal(DRILL_RUNNERS.compiler, undefined);
  });

  test("shellwords splits like a shell", () => {
    assert.deepEqual(shellwords(`--a "b c" 'd e' f\\ g`), ["--a", "b c", "d e", "f g"]);
    assert.deepEqual(shellwords(undefined), []);
  });

  test("the help table is drill's", () => {
    const help = helpText(DRILL_OPTIONS);
    assert.ok(help.startsWith("Usage: drill "));
    for (const flag of ["--runner RUNNER", "--server-port PORT", "--eval SOURCE", "--gem GEM_NAME"]) assert.ok(help.includes(flag), flag);
    for (const gone of ["--compile", "--output FILE", "--minify", "--sexp", "--compile-to-exe"]) assert.ok(!help.includes(gone), gone);
  });

  test("drill's table carries the run options opal dropped", () => {
    const drillParse = (args) => parseOptions(args, { out: () => {}, err: () => {}, exit: (s) => { throw s; } }, DRILL_OPTIONS);
    const { options } = drillParse(["-e", "puts 1", "-R", "node"]);
    assert.deepEqual(options.evals, ["puts 1"]);
    assert.equal(options.runner, "node"); // (the nodejs alias, drill's registry)
    assert.throws(() => drillParse(["--runner", "nope"]), InvalidOption);
    assert.throws(() => drillParse(["-c"]), InvalidOption); // (opal's -c is gone too: no exe takes it now)
    // the runner bag and its one shortcut
    assert.deepEqual(drillParse(["--runner-options", '{"port":1234}', "--server-port", "4321", "-e", "x"]).options.runner_options, { port: 4321 });
    assert.equal(drillParse(["--no-source-map", "-e", "x"]).options.no_source_map, true);
  });
});
