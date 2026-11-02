// JS dependency inclusion (lib/opal/compiler/builder/js_linker.mjs): the
// builder links the whole require()/import graph behind a literal
// `require "x.js" / "x.mjs" / "x.cjs"`, and only those files. Companion to
// the ESM cases in builder.test.mjs; here the CJS side: .cjs/.json/
// extension-less edges, builtins, dynamic requires left alone, cycles,
// sharing, and the marker-free .js verbatim path.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, sep } from "node:path";
import { Builder } from "../../../lib/opal/compiler/builder/builder.mjs";
import { NullCache } from "../../../lib/opal/compiler/builder/cache.mjs";
import { link, linkModules, LinkError } from "../../../lib/opal/compiler/builder/js_linker.mjs";

const newBuilder = (options = {}) => new Builder({ cache: new NullCache(), ...options });

// mkFixture({"a.js": "...", "lib/b.cjs": "..."}) -> a directory with files
function mkFixture(files, prefix) {
  const dir = mkdtempSync(join(tmpdir(), `opal-${prefix}-`));
  for (const [name, source] of Object.entries(files)) {
    const path = join(dir, name);
    mkdirSync(join(path, ".."), { recursive: true });
    writeFileSync(path, source);
  }
  return dir;
}

describe("CJS graph linking", () => {
  // index.js -> ./lib/a.cjs -> ../b (extensionless) -> ./c.mjs (ESM edge),
  // plus .json files, node: and bare builtins, and a require that the
  // resolver cannot answer (it stays dynamic).
  const graphFiles = {
    "index.js": [
      "'use strict';",
      'const a = require("./lib/a.cjs");',
      'const data = require("./data.json");',
      'const nodePath = require("node:path");',
      'const events = require("events");',
      'let optional = "unresolved";',
      'try { require("./no-such-file"); optional = "found"; } catch (e) { optional = "dynamic-miss"; }',
      "module.exports = { a, data, pathSep: nodePath.sep, events: typeof events.EventEmitter, optional };",
      "",
    ].join("\n"),
    "lib/a.cjs": 'const b = require("../b");\nconst dep = require("../dep.json");\nmodule.exports = { name: "a", bName: b.name, cMade: b.cMade, depValue: dep.value };\n',
    "b.js": 'const c = require("./c.mjs");\nmodule.exports = { name: "b", cMade: c.made };\n',
    "c.mjs": 'export const made = "esm-c";\n',
    "data.json": '{"value": 42}\n',
    "dep.json": '{"value": 7}\n',
  };

  test("links the require graph of an entry .js and answers its exports", () => {
    const dir = mkFixture(graphFiles, "jsdep-graph");
    try {
      const exports = (0, eval)(link(join(dir, "index.js")));
      assert.equal(exports.a.name, "a");
      assert.equal(exports.a.bName, "b"); // (the extensionless edge resolved to b.js)
      assert.equal(exports.a.cMade, "esm-c"); // (b.js required the ESM c.mjs)
      assert.equal(exports.a.depValue, 7); // (.json through a.cjs)
      assert.equal(exports.data.value, 42); // (.json through the entry)
      assert.equal(exports.pathSep, sep); // (node:path builtin)
      assert.equal(exports.events, "function"); // (bare builtin)
      assert.equal(exports.optional, "dynamic-miss"); // (the miss stayed a live require())
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("rewrites builtins to __builtin and leaves unresolved requires alone", () => {
    const dir = mkFixture(graphFiles, "jsdep-emit");
    try {
      const script = link(join(dir, "index.js"));
      assert.ok(script.includes('__builtin("node:path")') && script.includes('__builtin("events")'));
      assert.ok(script.includes('require("./no-such-file")')); // still dynamic
      // the graph is wrapped per kind and cached per registry
      assert.match(script, /__cjs\["[^"]*b\.js"\] = function \(module, exports, require\) \{/);
      assert.match(script, /__modules\["[^"]*c\.mjs"\] = function\(__exports\) \{/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("a CJS cycle links and carries node's partial-exports semantics", () => {
    const dir = mkFixture({
      "x.js": 'exports.seen = "partial";\nconst y = require("./y.js");\nmodule.exports = { name: "x", yName: y.name, yXSeen: y.xSeen };\n',
      "y.js": 'const x = require("./x.js");\nmodule.exports = { name: "y", xSeen: x.seen, xName: x.name };\n',
    }, "jsdep-cycle");
    try {
      // x -> y -> x: y reads x's exports mid-evaluation ("partial", no name)
      assert.deepEqual((0, eval)(link(join(dir, "x.js"))), { name: "x", yName: "y", yXSeen: "partial" });
      // every edge of the cycle is CJS: it may be a .mjs file too, kinds count
      const g = linkModules(join(dir, "x.js"));
      assert.deepEqual(g.modules.map((m) => m.kind), ["cjs", "cjs"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("a pure-ESM import cycle stays a LinkError", () => {
    const dir = mkFixture({
      "a.mjs": 'import { b } from "./b.mjs";\nexport const a = 1;\n',
      "b.mjs": 'import { a } from "./a.mjs";\nexport const b = 2;\n',
    }, "jsdep-esm-cycle");
    try {
      assert.throws(() => link(join(dir, "a.mjs")), (e) => e instanceof LinkError && /import cycle: a\.mjs -> b\.mjs -> a\.mjs/.test(e.message));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("an ESM import of a CJS module binds node's interop default", () => {
    const dir = mkFixture({
      "main.mjs": 'import b from "./bcjs.js";\nexport const out = [b.name, b.default === b];\n',
      "bcjs.js": 'module.exports = { name: "bcjs" };\n',
    }, "jsdep-interop");
    try {
      assert.deepEqual((0, eval)(link(join(dir, "main.mjs"))).out, ["bcjs", true]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("JS graphs in a build", () => {
  test("a CJS module required by two entries is included once, and shared", () => {
    const dir = mkFixture({
      "shared.js": 'let n = 0;\nexports.bump = () => ++n;\nexports.count = () => n;\n',
      "one.js": 'require("./shared.js").bump();\nmodule.exports = { tag: "one" };\n',
      "two.js": 'const s = require("./shared.js");\ns.bump();\nmodule.exports = { tag: "two", count: s.count() };\n',
      "main.rb": 'require "one.js"\nrequire "two.js"\n',
    }, "jsdep-shared");
    try {
      const builder = newBuilder();
      builder.appendPaths(dir);
      builder.build("main.rb");
      const one = builder.processed.find((p) => p.filename.endsWith("one.js")).source;
      const two = builder.processed.find((p) => p.filename.endsWith("two.js")).source;
      assert.equal(one.split("shared.js\"] = function").length - 1, 1);
      assert.equal(two.split("shared.js\"] = function").length - 1, 0);
      assert.match(two, /__require\("[^"]*shared\.js"\)/); // (still asked for, just not carried)
      const Opal = { loaded() {}, modules: {} };
      new Function("Opal", one + two)(Opal);
      // the Opal.esm key keeps the extension (as required)
      assert.equal(Opal.esm["one.js"].tag, "one");
      assert.deepEqual([Opal.esm["two.js"].tag, Opal.esm["two.js"].count], ["two", 2]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("a marker-free .js file stays spliced verbatim", () => {
    const dir = mkFixture({
      "plain.js": "globalThis.__opal_verbatim_probe = (globalThis.__opal_verbatim_probe || 0) + 1;\n",
    }, "jsdep-verbatim");
    try {
      const builder = newBuilder();
      builder.appendPaths(dir);
      builder.buildStr('require "plain.js"', "main.rb");
      const source = builder.processed.find((p) => p.filename.endsWith("plain.js")).source;
      assert.ok(source.includes("__opal_verbatim_probe"));
      assert.ok(!source.includes("__cjs["));
      assert.ok(!source.includes("Opal.esm"));
      assert.ok(source.includes('Opal.loaded("./plain.js")'));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("dependentFiles covers the linked graph, not just the entry", () => {
    const dir = mkFixture(graphFiles2(), "jsdep-watch");
    try {
      const builder = newBuilder();
      builder.appendPaths(dir);
      builder.buildStr('require "index.js"', "main.rb");
      const deps = builder.dependentFiles;
      for (const name of ["index.js", "lib/a.cjs", "b.js", "c.mjs", "data.json", "dep.json"]) {
        assert.ok(deps.some((f) => f.endsWith(name)), name);
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

function graphFiles2() {
  return {
    "index.js": 'const a = require("./lib/a.cjs");\nconst data = require("./data.json");\nmodule.exports = { a, data };\n',
    "lib/a.cjs": 'const b = require("../b");\nconst dep = require("../dep.json");\nmodule.exports = { b, dep };\n',
    "b.js": 'const c = require("./c.mjs");\nmodule.exports = { c };\n',
    "c.mjs": 'export const made = "esm-c";\n',
    "data.json": '{"value": 42}\n',
    "dep.json": '{"value": 7}\n',
  };
}
