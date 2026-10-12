// The `coverage` option over the whole tree: every corelib and stdlib file
// must still compile to valid JavaScript once its statement lines carry the
// $cov$ counters. Most files' plain (uninstrumented) output already parses,
// and the few that don't (a top-level backtick block with `return` in it,
// like corelib/comparable's) are compiled both ways and only reported when
// the instrumented one breaks what the plain one got right - the exact
// regression the first coverage runs found in corelib/array and corelib/hash
// (the ensure-body splice comma-inlined into `($cov$[N]++, if (p) ...)`).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import vm from "node:vm";
import { Compiler } from "../../../lib/opal/compiler/index.mjs";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";

const DIRS = ["opal/corelib", "opal/io", "stdlib"];

const compile = (source, file, coverage) =>
  new Compiler(source, { file, requirable: true, coverage, warning: () => {} }).compile();

const parses = (source) => {
  try {
    new vm.Script(source);
    return true;
  } catch {
    return false;
  }
};

function walk(dir, out = []) {
  for (const entry of readdirSync(join(OPAL_ROOT, dir), { recursive: true })) {
    const path = join(OPAL_ROOT, dir, String(entry));
    if (String(entry).endsWith(".rb") && !path.includes("node_modules")) out.push(path);
  }
  return out;
}

const files = DIRS.flatMap((dir) => walk(dir));

test(`${files.length} corelib and stdlib files compile with coverage`, () => {
  assert.ok(files.length > 400, "the scan found the whole tree");
  const broken = [];
  for (const file of files) {
    const name = file.slice(OPAL_ROOT.length + 1);
    const source = readFileSync(file, "utf8");
    let instrumented;
    try {
      instrumented = compile(source, name, true);
    } catch (e) {
      // a compile error is a hard failure either way
      assert.fail(`${name}: instrumented compile raised: ${e.message}`);
    }
    if (parses(instrumented)) continue;
    // (only a file whose uninstrumented output parses is a coverage bug)
    let plain;
    try {
      plain = compile(source, name, false);
    } catch {
      plain = null;
    }
    if (plain !== null && parses(plain)) broken.push(name);
  }
  assert.deepEqual(broken, []);
});
