// What exe/drill answers when the program dies outside the Ruby exception
// model: a raw JavaScript throw (an x-string bridge, a JS library) and a
// require the platform loader cannot answer.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";

// exe/drill is a build output: rebuild it once per spec file, into a private
// tmp/ OUT (two rebuilds must not truncate one tracked exe).
const EXE = (() => {
  const build = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "drill.mjs")], { encoding: "utf8", env: { ...process.env, OUT: `tmp/opal-drill-uncaught-${process.pid}` } });
  assert.equal(build.status, 0, build.stderr);
  return join(OPAL_ROOT, `tmp/opal-drill-uncaught-${process.pid}`);
})();

// Writes the files to a temporary directory and runs the first one; the
// report is the point of these cases, so stderr comes back as it is.
function run(files, args = []) {
  const dir = mkdtempSync(join(tmpdir(), "opal-uncaught-"));
  try {
    for (const [name, source] of Object.entries(files)) writeFileSync(join(dir, name), source);
    return spawnSync(process.execPath, [EXE, "--no-source-map", "-I", dir, ...args, join(dir, Object.keys(files)[0])], { encoding: "utf8", env: { ...process.env } });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test("a raw JavaScript throw reports as a Ruby error", () => {
  const result = run({
    "main.rb": '# backtick_javascript: true\nputs "before"\n%x{\n  throw "boom-string"\n}\nputs "after"\n',
  });
  assert.equal(result.status, 1);
  assert.equal(result.stdout, "before\n");
  assert.match(result.stderr, /boom-string \(RuntimeError\)/);
  // The handler used to die on its own bookkeeping instead of reporting.
  assert.doesNotMatch(result.stderr, /Cannot create property|\$nil\? is not a function/);
});

test("$! carries the wrapped error to the at_exit blocks", () => {
  const result = run({
    "main.rb": '# backtick_javascript: true\nat_exit { p $!.class; p $!.message; p $!.is_a?(StandardError) }\n%x{\n  throw "boom-string"\n}\n',
  });
  assert.equal(result.status, 1);
  assert.equal(result.stdout, "RuntimeError\n\"boom-string\"\ntrue\n");
});

test("a raw JavaScript Error keeps the Ruby exception shape", () => {
  // Exception is bridged to Error, so a JS error answers $$is_exception and
  // its .stack is the backtrace; only the class stays the generic one.
  const result = run({
    "main.rb": '# backtick_javascript: true\nputs "before"\n%x{\n  throw new TypeError("raw boom")\n}\nputs "after"\n',
  });
  assert.equal(result.status, 1);
  assert.equal(result.stdout, "before\n");
  assert.match(result.stderr, /raw boom/);
  assert.doesNotMatch(result.stderr, /is not a function|Cannot create property/);
});

test("the platform loader raises LoadError for a source it cannot compile", () => {
  // No opal-parser in this program, so Kernel#eval cannot compile: CRuby
  // answers LoadError for a load failure, not a bare JavaScript Error.
  const result = run({ "main.rb": 'p eval("1")\n' });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /\(LoadError\)/);
  assert.match(result.stderr, /please require 'opal-parser' first/);
});

test("a method ending in a statement x-string still runs", () => {
  // The tail position asks the x-string for a value; prepending a return to
  // the spliced `throw` made the whole program a JavaScript SyntaxError.
  const result = run({
    "main.rb": '# backtick_javascript: true\nclass C\n  def self.boom\n    %x{\n      throw "tail-boom"\n    }\n  end\nend\nputs "before"\nC.boom\n',
  });
  assert.equal(result.status, 1);
  assert.equal(result.stdout, "before\n");
  assert.match(result.stderr, /tail-boom \(RuntimeError\)/);
});
