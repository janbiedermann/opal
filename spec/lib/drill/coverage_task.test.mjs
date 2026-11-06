// tasks/coverage.mjs (npm run coverage): the dump merge, the group
// bucketing and the comparison gate, exercised with synthetic dumps - no
// suite run and no git checkout here; the table itself comes out of the
// task run.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, writeFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { spawnSync } from "node:child_process";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";
import { mergeDumps, groupStats, groupOf, compareStats } from "../../../tasks/coverage.mjs";

describe("the coverage task", () => {
  const dir = join(tmpdir(), `coverage-task-${process.pid}`);
  const cmp = join(tmpdir(), `coverage-task-cmp-${process.pid}`);

  const writeDump = (where, name, counters) => {
    mkdirSync(where, { recursive: true });
    writeFileSync(join(where, name), JSON.stringify(counters));
  };

  // a second dump directory for the comparison fixtures
  const mergeOther = (label, files) => {
    const sub = join(cmp, label);
    for (const [name, data] of Object.entries(files)) writeDump(sub, name, data);
    return mergeDumps(sub);
  };

  mkdirSync(dir, { recursive: true });
  try {
    // Two processes ran the same file: the merge sums the hits per line.
    // The hits array is indexed by line number (Int32Array(total + 1)).
    writeDump(dir, "dump-1.json", {
      [`${OPAL_ROOT}/opal/corelib/kernel.rb`]: { total: 5, lines: [1, 3, 5], hits: [0, 1, 0, 2, 0, 0] },
      [`${OPAL_ROOT}/stdlib/set.rb`]: { total: 3, lines: [1, 2], hits: [0, 0, 0, 0] },
      [`${OPAL_ROOT}/spec/ruby/core/array/foo_spec.rb`]: { total: 4, lines: [1, 4], hits: [0, 1, 0, 0, 0] },
    });
    writeDump(dir, "dump-2.json", {
      [`${OPAL_ROOT}/opal/corelib/kernel.rb`]: { total: 5, lines: [1, 3, 5], hits: [0, 1, 0, 0, 0, 0] },
      // outside the checkout (a dump of an absolute path elsewhere)
      "/tmp/mspec_nodejs.rb": { total: 2, lines: [1, 2], hits: [0, 1, 1] },
    });

    const merged = mergeDumps(dir);
    assert.equal(merged.dumps, 2);
    const kernel = merged.files.get("opal/corelib/kernel.rb");
    assert.deepEqual(kernel, { covered: 2, registered: 3 }); // line 5 never hit
    const set = merged.files.get("stdlib/set.rb");
    assert.deepEqual(set, { covered: 0, registered: 2 });
    assert.ok(merged.files.get("/tmp/mspec_nodejs.rb"), "paths outside the root stay verbatim");

    assert.equal(groupOf("opal/corelib/kernel.rb").name, "corelib");
    assert.equal(groupOf("opal/runtime/coverage.js").name, "runtime");
    assert.equal(groupOf("stdlib/set.rb").name, "stdlib");
    assert.equal(groupOf("lib/opal/exe/ruby.rb").name, "lib");
    assert.equal(groupOf("spec/opal/core/kernel/foo_spec.rb").name, "spec");
    assert.equal(groupOf("tmp/whatever.rb").name, "other");

    // The gate: a percentage drop in a measured group fails, the same drop
    // in a reported group does not, and a vanished group fails.
    const stats = groupStats(merged);
    const core = stats.groups.get("corelib");
    assert.deepEqual(
      { covered: core.covered, registered: core.registered },
      { covered: 2, registered: 3 });

    const dropped = groupStats(mergeOther("up", {
      "a.json": {
        // corelib: line 3 now covered too - against the side above the
        // percentage only went up, and nothing else dropped: quiet gate
        [`${OPAL_ROOT}/opal/corelib/kernel.rb`]: { total: 5, lines: [1, 3, 5], hits: [0, 1, 0, 1, 0, 1] },
        [`${OPAL_ROOT}/stdlib/set.rb`]: { total: 3, lines: [1, 2], hits: [0, 1, 0, 0] },
        [`${OPAL_ROOT}/spec/ruby/core/array/foo_spec.rb`]: { total: 4, lines: [1, 4], hits: [0, 1, 0, 0, 1] },
      },
    }));
    assert.deepEqual(compareStats(dropped, stats).failures, [], compareStats(dropped, stats).failures.join("\n"));

    const previous = groupStats(mergeOther("down", {
      "b.json": {
        [`${OPAL_ROOT}/opal/corelib/kernel.rb`]: { total: 5, lines: [1, 3, 5], hits: [0, 1, 0, 1, 0, 1] }, // 3/3
        [`${OPAL_ROOT}/stdlib/set.rb`]: { total: 3, lines: [1, 2], hits: [0, 1, 1, 0] }, // 2/2
        [`${OPAL_ROOT}/spec/ruby/core/array/foo_spec.rb`]: { total: 4, lines: [1, 4], hits: [0, 1, 0, 0, 1] }, // 2/2
      },
    }));
    const gate = compareStats(stats, previous);
    assert.ok(gate.failures.some((f) => f.startsWith("corelib:")), gate.failures.join("\n"));
    // stdlib also dropped (0/2 against 2/2) and shows its regression file
    assert.ok(gate.failures.some((f) => f.startsWith("stdlib:")), gate.failures.join("\n"));
    assert.deepEqual(gate.regressions.map((r) => r.rel), ["stdlib/set.rb", "opal/corelib/kernel.rb"]);
    // the spec group dropped 100% -> 50% and is still not gated
    assert.ok(!gate.failures.some((f) => f.startsWith("spec:")), gate.failures.join("\n"));

    const vanished = groupStats(mergeOther("gone", {
      "c.json": { "/tmp/only.rb": { total: 1, lines: [1], hits: [0, 1] } },
    }));
    const gone = compareStats(vanished, stats);
    assert.ok(gone.failures.some((f) => f.includes("opal") || f.includes("corelib")));
  } finally {
    rmSync(dir, { recursive: true, force: true });
    rmSync(cmp, { recursive: true, force: true });
  }

  // the CLI surface: an unknown ref is an error that never checks anything
  // out and never runs a suite
  test("the CLI rejects an unknown ref without checking anything out", () => {
    const spawned = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "coverage.mjs"), "no-such-ref-xyz"],
      { encoding: "utf8", cwd: OPAL_ROOT });
    assert.notEqual(spawned.status, 0);
    assert.match(spawned.stdout + spawned.stderr, /no-such-ref-xyz/);
  });
});
