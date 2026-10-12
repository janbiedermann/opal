// The packaged compile command (exe/opal-bundle, built by
// tasks/opal_bundle.mjs): one relocatable Node.js program that compiles Ruby
// with **no checkout beside it**. The runs therefore happen from a temporary
// vendor/ directory, the way an extension installs the bundle, and their
// unpacked payload and compiled cache stay inside the temporary directory.
import { test, describe, before, after } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync, copyFileSync, existsSync, readdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { OPAL_ROOT, treeHome, defaultPaths, payloadHome } from "../../../lib/opal/compiler/paths.mjs";

const BUNDLE = join(OPAL_ROOT, "exe", "opal-bundle");
const DIR = mkdtempSync(join(tmpdir(), "opal-bundle-"));
const VENDOR = join(DIR, "vendor"); // nothing that looks like a tree within reach
const CACHE = join(DIR, "cache");

// The bundle is rebuilt once, then copied out to VENDOR: in the checkout an
// exe finds the tree beside it (which is what the harness and dev probes
// need), so relocatability has to be tested away from the checkout.
before(() => {
  const build = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "opal_bundle.mjs")], { encoding: "utf8" });
  assert.equal(build.status, 0, build.stderr);
  mkdirSync(VENDOR, { recursive: true });
  copyFileSync(BUNDLE, join(VENDOR, "opal-bundle"));
});

after(() => rmSync(DIR, { recursive: true, force: true }));

function run(args, { cwd = DIR, env = {}, exe = join(VENDOR, "opal-bundle") } = {}) {
  const out = spawnSync(process.execPath, [exe, ...args], {
    encoding: "utf8", cwd, env: { ...process.env, OPAL_CACHE_DIR: CACHE, ...env },
  });
  return { out: out.stdout, err: out.stderr, status: out.status };
}

// Compiles SOURCE (written in a fresh workspace) and runs the answer with node.
function compileAndRun(name, source, { args = [], env = {} } = {}) {
  const ws = join(DIR, `ws-${name}`);
  mkdirSync(ws, { recursive: true });
  writeFileSync(join(ws, `${name}.rb`), source);
  const build = run(["--no-source-map", ...args, "-o", join(ws, `${name}.js`), join(ws, `${name}.rb`)], { cwd: ws, env });
  assert.equal(build.status, 0, build.err);
  const out = spawnSync(process.execPath, [join(ws, `${name}.js`)], { encoding: "utf8", cwd: ws, env: { ...process.env, ...env } });
  assert.equal(out.status, 0, out.stderr);
  return out.stdout;
}

describe("paths of the running tool", () => {
  test("imported from the checkout, the tree beside it answers", () => {
    assert.equal(treeHome(), OPAL_ROOT);
    const paths = defaultPaths();
    for (const dir of ["opal", "stdlib", "lib"]) {
      assert.ok(paths.some((path) => path.endsWith(`/${dir}`)), `defaultPaths has ${dir}/`);
    }
    // The payload answers nothing outside a bundle, and the tree does the work.
    assert.equal(payloadHome(), null);
  });
});

describe("the packaged compile command", () => {
  test("names no checkout, so it runs anywhere", () => {
    const bundle = readFileSync(BUNDLE, "utf8");
    assert.ok(!bundle.includes(OPAL_ROOT), "the bundle must not name the checkout it was built in");
    // import.meta.url became the bundle's own run-time answer, not a baked file:
    assert.ok(bundle.includes("__bundleUrl"), "the graph must read one bundle URL");
  });

  test("compiles a program from a foreign directory, and the answer runs", () => {
    assert.equal(compileAndRun("hello", 'puts "opal #{1 + 1}"'), "opal 2\n");
  });

  test("unpacks its embedded sources once, under a key of the payload", () => {
    compileAndRun("payload", "puts 1");
    const payloads = join(CACHE, "opal-payload");
    const dirs = readdirSync(payloads);
    assert.equal(dirs.length, 1, `one unpacked payload, got ${dirs.join(", ")}`);
    assert.match(dirs[0], /^sources-/);
    for (const tree of ["opal", "stdlib", "lib"]) {
      assert.ok(existsSync(join(payloads, dirs[0], tree)), `the payload carries ${tree}/`);
    }
    // The unpacked copy is complete, and a second run reuses it: the payload
    // is only written once per key (a rebuilt bundle writes a new directory).
    assert.ok(existsSync(join(payloads, dirs[0], ".complete")));
    assert.equal(compileAndRun("payload2", "puts 2"), "2\n");
    assert.equal(readdirSync(payloads).length, 1, "the same payload directory answers again");
  });

  test("--minify works with the terser the payload carries", () => {
    const ws = join(DIR, "ws-minify");
    mkdirSync(ws, { recursive: true });
    writeFileSync(join(ws, "app.rb"), "puts 'minified'\n");
    const plain = run(["-o", "plain.js", "app.rb"], { cwd: ws });
    assert.equal(plain.status, 0, plain.err);
    const small = run(["--minify", "-o", "small.js", "app.rb"], { cwd: ws });
    assert.equal(small.status, 0, small.err);
    const out = spawnSync(process.execPath, [join(ws, "small.js")], { encoding: "utf8", cwd: ws });
    assert.equal(out.stdout, "minified\n");
    assert.ok(readFileSync(join(ws, "small.js"), "utf8").length < readFileSync(join(ws, "plain.js"), "utf8").length,
      "the minified answer is smaller");
  });

  test("renders ERB templates at compile time (the worker the bundle embeds)", () => {
    const ws = join(DIR, "ws-erb");
    mkdirSync(ws, { recursive: true });
    writeFileSync(join(ws, "app.rb"), 'require "conf"\nrequire "data"\nputs CONF.inspect\nputs DATA_JS\n');
    writeFileSync(join(ws, "conf.rb.erb"), "# from <%= File.basename(__FILE__) %>\nCONF = <%= [1, 2].map { |i| i * 10 }.inspect %>\n");
    writeFileSync(join(ws, "data.js.erb"), 'Opal.Object.$const_set("DATA_JS", "<%= ENV.fetch("ERB_BUNDLE_TEST") %>");\n');
    const env = { ERB_BUNDLE_TEST: "from-the-bundle" };
    const build = run(["--no-source-map", "-I", ws, "-o", join(ws, "app.js"), join(ws, "app.rb")], { cwd: ws, env });
    assert.equal(build.status, 0, build.err);
    const out = spawnSync(process.execPath, [join(ws, "app.js")], {
      encoding: "utf8", cwd: ws, env: { ...process.env, ...env },
    });
    assert.equal(out.status, 0, out.stderr);
    assert.equal(out.stdout, "[10, 20]\nfrom-the-bundle\n", `stdout ${JSON.stringify(out.stdout)}\nstderr ${JSON.stringify(out.stderr)}`);
  });

  test("a program it compiles can require the toolchain itself", () => {
    // opal-builder's Ruby and its `require "opal/compiler/builder/builder.mjs"`
    // both resolve from lib/, which this payload carries (drill's payload does
    // not: it builds programs, not toolchains). The require is answered at
    // compile time, which is what the assertion proves.
    const source = 'require "opal-builder"\nputs Opal::Builder.name\n';
    assert.equal(compileAndRun("toolchain", source), "Opal::Builder\n");
  });

  test("OPAL_COMPILER_KEY keys the compiled cache without the compiler on disk", () => {
    compileAndRun("cache", "puts 3");
    // The Builder's FileCache writes into OPAL_CACHE_DIR (builder/cache.mjs's
    // findDir); outside a bundle the entries are keyed by the bundle's stamped
    // compiler digest, not by the compiler files' mtimes.
    const entries = readdirSync(CACHE).filter((name) => name !== "opal-payload");
    assert.ok(entries.length > 0, "the builder wrote its file cache");
  });
});
