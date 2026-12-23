// The JS CLI (lib/opal/compiler/cli). Ported from spec/lib/cli_spec.rb and
// the compile-side parts of cli_runners_spec.rb; the runner cases (the
// server app, the browser runners) live in spec/lib/drill since the
// exe/opal / exe/drill split.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, existsSync, writeFileSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { spawnSync } from "node:child_process";
import { CLI } from "../../../lib/opal/compiler/cli/cli.mjs";
import { parseOptions, InvalidOption, helpText } from "../../../lib/opal/compiler/cli/options.mjs";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";
import { VERSION } from "../../../lib/opal/compiler/version.mjs";
import { seaConfig, seaUnsupported, seaBuildSupported, bunVersionOk, MIN_BUN_VERSION } from "../../../lib/opal/compiler/cli/exe_compiler.mjs";
import { npmRequires, bundleNpmPackages } from "../../../lib/opal/compiler/cli/npm_bundler.mjs";

const FIXTURES = resolve(OPAL_ROOT, "spec", "lib", "fixtures");
const FILE = join(FIXTURES, "opal_file.rb");
const EXE = join(OPAL_ROOT, "exe", "opal");
const VERSION_MAJOR_MINOR = VERSION.split(".").slice(0, 2).join(".");

// A Bun the compile could use: BUN_EXE when it answers, else bun in the PATH.
const reachableBun = () => (process.env.BUN_EXE && existsSync(process.env.BUN_EXE))
  ? process.env.BUN_EXE
  : spawnSync("sh", ["-c", "command -v bun"], { encoding: "utf8" }).stdout.trim();

// A writable stream collecting its output.
function sink() {
  const chunks = [];
  return { write: (s) => { chunks.push(String(s)); return true; }, get text() { return chunks.join(""); } };
}

async function outputOf(options) {
  const stdout = sink();
  const stderr = sink();
  const cli = new CLI({ no_cache: true, ...options, stdout, stderr });
  const status = await cli.run();
  return { output: stdout.text, errors: stderr.text, status, cli };
}

const compile = (options) => outputOf({ skip_opal_require: true, no_exit: true, ...options });

describe("CLI", () => {
  test("compiles a file given as the argument", async () => {
    const { output } = await compile({ argv: [FILE] });
    assert.ok(output.includes('.$puts("hi from opal!")'));
  });

  test("a Node.js executable gets Node.js's platform and no source map", () => {
    const cli = new CLI({ exe_type: "node", evals: ["puts 1"], requires: ["set"] });
    assert.deepEqual(cli.requires, ["opal", "set"]);
    assert.equal(cli.noSourceMap, true);
    assert.deepEqual(new CLI({ evals: ["puts 1"] }).requires, ["opal"]);
    // (a startup snapshot, else the code cache, goes into the executable;
    // no warning on every start)
    assert.deepEqual(seaConfig("main.js", { snapshot: true }), { main: "main.js", output: "sea-prep.blob", disableExperimentalSEAWarning: true, useSnapshot: true });
    assert.deepEqual(seaConfig("main.js"), { main: "main.js", output: "sea-prep.blob", disableExperimentalSEAWarning: true, useCodeCache: true });
  });

  test("a Node.js executable needs a Node.js with the application fuse", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-sea-"));
    try {
      const fused = join(dir, "node-fused");
      const plain = join(dir, "node-plain");
      // (the sentinel across the 1 MB chunks the binary is read in)
      writeFileSync(fused, Buffer.concat([Buffer.alloc((1 << 20) - 10), Buffer.from("NODE_SEA_FUSE_fce680ab2cc467b6e072b8b5df1996b2:0"), Buffer.alloc(100)]));
      writeFileSync(plain, Buffer.alloc(3 << 20));
      assert.equal(seaUnsupported(fused, "22.0.0"), null);
      assert.match(seaUnsupported(plain, "22.0.0"), /node-plain \(v22\.0\.0\) has no single executable application fuse.*official Node\.js build/);
      assert.match(seaUnsupported(fused, "18.20.0"), /is older than Node\.js 20/);
      assert.match(seaUnsupported(join(dir, "missing"), "22.0.0"), /can't be read/);
      // the CLI checks before compiling (with the Node.js running it)
      if (seaUnsupported()) {
        const { status, errors } = await outputOf({ exe_type: "node", evals: ["puts 1"], output: join(dir, "app") });
        assert.equal(status, 69);
        assert.match(errors, /--compile-to-exe node needs a Node\.js that supports single executable applications/);
        assert.equal(existsSync(join(dir, "app")), false);
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--build-sea builds the whole executable in one step (Node.js 26+)", () => {
    assert.equal(seaBuildSupported("26.0.0"), true);
    assert.equal(seaBuildSupported("25.9.9"), false);
    assert.equal(seaBuildSupported("22.23.2"), false);
    // with --build-sea the config's output is the executable, not a blob
    assert.deepEqual(seaConfig("main.js", { snapshot: true, output: "app" }), { main: "main.js", output: "app", disableExperimentalSEAWarning: true, useSnapshot: true });

    // below 26 the multi-step path runs; Bun reports a node 26 version but
    // has no single executable applications at all
    if (!seaBuildSupported() || process.versions.bun) return;
    const dir = mkdtempSync(join(tmpdir(), "opal-build-sea-"));
    try {
      const app = join(dir, "app");
      const build = spawnSync(process.execPath, [EXE, "--compile-to-exe", "node", "-o", app, "-e", 'puts "sea ok"'], { encoding: "utf8", timeout: 180000 });
      assert.equal(build.status, 0, build.stderr);
      assert.match(build.stdout, /Creating .*:\nGenerated single executable|Done\.\n/);
      const run = spawnSync(app, [], { encoding: "utf8", timeout: 60000 });
      assert.match(run.stdout, /sea ok\n/, run.stderr);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("the Bun version floor", () => {
    assert.equal(MIN_BUN_VERSION, "1.5");
    assert.equal(bunVersionOk("1.5.0"), true);
    assert.equal(bunVersionOk("1.5"), true);
    assert.equal(bunVersionOk("1.5.1-canary.20260101"), true);
    assert.equal(bunVersionOk("2.0"), true);
    assert.equal(bunVersionOk("1.4.99"), false);
    assert.equal(bunVersionOk("0.6.9"), false);
    assert.equal(bunVersionOk(""), false);
  });

  test("--compile-to-exe bun refuses a Bun older than the floor", () => {
    // a fake bun answers --version below the floor: with the download
    // refused (never, and an empty cache) the CLI names the version it
    // found instead of building with it
    const dir = mkdtempSync(join(tmpdir(), "opal-bun-old-"));
    try {
      const fake = join(dir, "bun");
      writeFileSync(fake, "#!/bin/sh\necho 1.4.9\n");
      chmodSync(fake, 0o755);
      const env = { ...process.env, BUN_EXE: fake, OPAL_BUN_DOWNLOAD: "never", OPAL_BUN_CACHE: join(dir, "empty-cache") };
      const app = join(dir, "app");
      const build = spawnSync(process.execPath, [EXE, "--compile-to-exe", "bun", "-o", app, FILE], { encoding: "utf8", env, timeout: 60000 });
      assert.equal(build.status, 69, `${build.stdout}\n${build.stderr}`); // EX_UNAVAILABLE
      assert.match(build.stderr, /found .*bun \(Bun 1\.4\.9\), but Bun 1\.5 or newer is required/);
      assert.match(build.stderr, /OPAL_BUN_DOWNLOAD=never refuses to fetch one/);
      assert.equal(existsSync(app), false);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--compile-to-exe bun builds a standalone Bun executable", () => {
    // the compile needs a reachable Bun (BUN_EXE, or bun in the PATH);
    // without one the CLI would be offered a download instead
    if (!reachableBun()) return;
    const dir = mkdtempSync(join(tmpdir(), "opal-bun-exe-"));
    try {
      const app = join(dir, "app");
      const build = spawnSync(process.execPath, [EXE, "--compile-to-exe", "bun", "-o", app, FILE], { encoding: "utf8", timeout: 180000 });
      assert.equal(build.status, 0, build.stderr);
      const run = spawnSync(app, [], { encoding: "utf8", timeout: 60000 });
      assert.equal(run.stdout, "hi from opal!\n", run.stderr);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--compile-to-exe bun offers the download policy when no Bun answers", () => {
    // the pinned environment leaves no Bun reachable (PATH without one, no
    // BUN_EXE, an empty download cache); OPAL_BUN_DOWNLOAD=never then
    // refuses where the ask policy would have offered the official release
    if (process.versions.bun) return; // a Bun-host CLI child always answers with its own execPath
    const env = { ...process.env, PATH: "/usr/bin:/bin", OPAL_BUN_DOWNLOAD: "never", OPAL_BUN_CACHE: join(OPAL_ROOT, "tmp", "bun-cache-none") };
    delete env.BUN_EXE;
    if (spawnSync("/usr/bin/env", ["sh", "-c", "command -v bun"], { encoding: "utf8", env }).stdout.trim()) return; // a system-wide Bun answers
    const dir = mkdtempSync(join(tmpdir(), "opal-bun-refuse-"));
    try {
      const app = join(dir, "app");
      const build = spawnSync(process.execPath, [EXE, "--compile-to-exe", "bun", "-o", app, FILE], { encoding: "utf8", env, timeout: 60000 });
      assert.equal(build.status, 69, `${build.stdout}\n${build.stderr}`); // EX_UNAVAILABLE, as for a Node.js without the fuse
      assert.match(build.stderr, /OPAL_BUN_DOWNLOAD=never refuses to fetch one/);
      assert.equal(existsSync(app), false); // the refusal comes before the compile
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("a Node.js executable has the npm packages the program requires", () => {
    assert.deepEqual(npmRequires('require("picomatch"); Opal.require("corelib/x"); self.$require("y"); require("fs"); require("node:path"); require("./z")'), ["picomatch"]);
    const dir = mkdtempSync(join(tmpdir(), "opal-npm-"));
    try {
      writeFileSync(join(dir, "a.rb"), "");
      writeFileSync(join(dir, "b.txt"), "");
      const program = join(dir, "program.js");
      // (the source arrives through stdin: -e belongs to drill now)
      const build = spawnSync(process.execPath, [EXE, "--no-source-map", "-o", program], { encoding: "utf8", input: 'p Dir.glob("*.{rb,txt}").sort' });
      assert.equal(build.status, 0, build.stderr);
      const npm = bundleNpmPackages(readFileSync(program, "utf8"), { cwd: dir, nodePath: "" });
      assert.deepEqual([npm.packages, npm.missing], [[], []]);
      writeFileSync(join(dir, "bundled.js"), npm.prelude + npm.wrap(readFileSync(program, "utf8")));
      // (without NODE_PATH, where picomatch can't be found)
      const env = { ...process.env };
      delete env.NODE_PATH;
      const run = spawnSync(process.execPath, ["bundled.js"], { cwd: dir, encoding: "utf8", env });
      assert.equal(run.stdout, '["a.rb", "b.txt"]\n', run.stderr);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("a program with Node.js's platform needs npm packages only when it uses them", () => {
    // (as in a single executable application, where only Node's own
    // modules can be required)
    const dir = mkdtempSync(join(tmpdir(), "opal-nodejs-platform-"));
    try {
      const out = join(dir, "program.js");
      const build = spawnSync(process.execPath, [EXE, "--no-source-map", "-o", out], { encoding: "utf8", input: "puts ARGV.inspect" });
      assert.equal(build.status, 0, build.stderr);
      const env = { ...process.env };
      delete env.NODE_PATH;
      const run = spawnSync(process.execPath, [out, "--", "a"], { encoding: "utf8", env, cwd: dir });
      assert.equal(run.stdout, '["a"]\n', run.stderr);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("raises with lib_only and a file or evals", () => {
    assert.throws(() => new CLI({ argv: [FILE], lib_only: true }), /library only/);
    assert.throws(() => new CLI({ evals: ['puts "hello"'], lib_only: true }), /library only/);
  });

  test("uses stdin without evals and paths", () => {
    const cli = new CLI({ stdin: "puts 1" });
    assert.equal(cli.filename, "-");
    assert.deepEqual(cli.argv, []);
    assert.equal(cli.source, "puts 1");
  });

  test("compiles only the libraries with lib_only", async () => {
    const { output } = await outputOf({ lib_only: true, no_exit: true });
    assert.ok(output.length > 1000);
    assert.throws(() => new CLI({ lib_only: true, skip_opal_require: true, no_exit: true }), /no libraries to compile/);
  });

  test("lib_only builds a library as a loaded module", async () => {
    // (what exe/opal-build used to answer, and better: -L -r LIB compiles LIB
    // into the boot index as a registered module, so a bundle loaded before
    // the program answers a later `require "LIB"` without recompiling)
    const dir = mkdtempSync(join(tmpdir(), "opal-libonly-"));
    writeFileSync(join(dir, "greet.rb"), "require 'greet_dep'\nmodule Greet\nend\n");
    writeFileSync(join(dir, "greet_dep.rb"), "module GreetDep\nend\n");
    const { output } = await outputOf({ lib_only: true, requires: ["greet"], load_paths: [dir] });
    assert.ok(output.includes('Opal.modules["greet"]'), "the library itself is registered");
    assert.ok(output.includes('Opal.modules["greet_dep"]'), "and its dependencies");
  });

  test("compiles one or many evals, in order", async () => {
    assert.ok((await compile({ evals: ['puts "hello"'] })).output.includes('.$puts("hello")'));
    const { output } = await compile({ evals: ['puts "hello"', 'puts "ciao"'] });
    assert.ok(output.indexOf('.$puts("hello")') < output.indexOf('.$puts("ciao")'));
  });

  test("considers a file path arg part of ARGV with evals", () => {
    const cli = new CLI({ evals: ['puts "hello"'], argv: [FILE] });
    assert.deepEqual(cli.argv, [FILE]);
    assert.equal(cli.source, 'puts "hello"');
    assert.equal(cli.filename, "-e");
  });

  test("appends a Kernel#exit unless no_exit", async () => {
    assert.ok((await compile({ evals: [""], no_exit: false })).output.includes(".$exit()"));
    assert.ok(!(await compile({ evals: [""], no_exit: true })).output.includes(".$exit();"));
  });

  test("requires files by absolute path or relative to a load path", async () => {
    assert.ok((await compile({ requires: [FILE], evals: [""] })).output.includes('.$puts("hi from opal!")'));
    assert.ok((await compile({ load_paths: [FIXTURES], requires: ["opal_file.rb"], evals: [""] })).output.includes('.$puts("hi from opal!")'));
  });

  test("stubs files as empty modules", async () => {
    const { output } = await compile({ stubs: ["an_unparsable_lib"], evals: ['require "an_unparsable_lib"'] });
    assert.ok(output.includes('Opal.modules["an_unparsable_lib"] = Opal.return_val(Opal.nil)'));
    assert.ok(output.includes('.$require("an_unparsable_lib")'));
  });

  test("ignores gems with a warning", async () => {
    const { errors } = await compile({ gems: ["ast"], evals: [""] });
    assert.ok(errors.includes("--gem ast"));
  });

  test("outputs the compiled javascript, and a map file", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-map-"));
    try {
      const mapFile = join(dir, "file.map");
      const { output } = await outputOf({ evals: ["puts 2342"], skip_opal_require: true, map_file: mapFile });
      assert.ok(output.includes(".$puts(2342)"));
      assert.ok(!output.includes("2342\n"));
      assert.ok(readFileSync(mapFile, "utf8").includes('"version":3'));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("writes the output to a file", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-out-"));
    try {
      const out = join(dir, "out.js");
      await compile({ evals: ["puts 1"], output: out });
      assert.ok(readFileSync(out, "utf8").includes(".$puts(1)"));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--minify and --mangle compress the compiled javascript", async () => {
    const evals = ["def greet(name)", "  puts \"hi #{name}\"", "end", "greet 'you'"];
    const plain = await compile({ evals });
    const min = await compile({ evals, minify: true, mangle: true });
    assert.ok(min.output.includes(".$puts"), "the Opal method calls survive mangling");
    assert.ok(min.output.length < plain.output.length / 2, "terser compressed the code");
    assert.ok(min.output.split("\n").length < plain.output.split("\n").length);
  });

  test("the minified bundle runs", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-min-"));
    try {
      const out = join(dir, "out.js");
      await outputOf({ evals: ["puts 42"], minify: true, mangle: true, output: out });
      const run = spawnSync(process.execPath, [out], { encoding: "utf8" });
      assert.equal(run.stdout, "42\n");
      assert.equal(run.status, 0);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--minify with --directory fails", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-dir-min-"));
    try {
      const { status, errors } = await outputOf({ evals: ["puts 1"], directory: true, output: dir, minify: true, skip_opal_require: true });
      assert.equal(status, 64);
      assert.match(errors, /--minify and --mangle don't apply/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("builds a directory", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-dir-"));
    try {
      await outputOf({ evals: ["puts 1"], directory: true, output: dir, skip_opal_require: true });
      assert.ok(existsSync(join(dir, "index.js")));
      assert.ok(existsSync(join(dir, "opal", VERSION_MAJOR_MINOR, "-e.js")));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("prints the syntax tree with sexp", async () => {
    const { output } = await outputOf({ evals: ["puts 4"], sexp: true });
    assert.ok(output.startsWith("(program"));
    assert.ok(output.includes("(call"));
    assert.ok(output.includes('name: "puts"'));
    assert.ok(output.includes("value: 4"));
  });

  test("sets $$comments with parse_comments", async () => {
    const { output } = await compile({ parse_comments: true, evals: ["        # multiline\n        # comment\n        def m\n        end\n"] });
    assert.ok(output.includes('$$comments: ["# multiline", "# comment"]'));
  });

  test("sets $$source_location with enable_source_location", async () => {
    const { output } = await compile({ enable_source_location: true, argv: [join(FIXTURES, "source_location_test.rb")] });
    assert.ok(output.includes("source_location_test.rb', 6]"));
  });

  test("counts statement lines with coverage", async () => {
    const { output } = await compile({ coverage: true, evals: ["x = 1\nputs x\n"] });
    // the file's counter array, registered where the file body runs, and a
    // hit before each statement line (transforms/coverage.mjs)
    assert.match(output, /\$cov\$ = Opal\.coverage_register\([\s\S]*?\[1,2]\)/);
    assert.ok(output.includes("$cov$[1]++"));
    assert.ok(output.includes("$cov$[2]++"));
    // (the CLI's boot line turns on the runtime-side flag the platform
    // loaders read for files the program requires at run time)
    const withOpal = await outputOf({ coverage: true, no_exit: true, evals: ["puts 1"] });
    assert.ok(withOpal.output.includes("Opal.coverage.compile_enabled = true"));
  });

  test("generates a source map visualization link with debug_source_map", async () => {
    const { output } = await outputOf({ debug_source_map: true, evals: ["puts 123"] });
    assert.ok(output.startsWith("https://sokra.github.io/source-map-visualization/#base64,"));
  });

  test("applies DCE and enables fragment caching", async () => {
    const cli = new CLI({ dce: ["const"], evals: ["puts :hi"], no_exit: true, skip_opal_require: true });
    const builder = cli.createBuilder();
    assert.deepEqual(builder.dce, ["const"]);
    assert.equal(builder.compilerOptions.cache_fragments, true);
    assert.ok((await compile({ dce: ["const"], evals: ["module M; X = 1; end"] })).output.includes("Removed by DCE: M"));
  });

  test("runs a plugin before compiling", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-plugin-"));
    try {
      const plugin = join(dir, "plugin.mjs");
      (await import("node:fs")).writeFileSync(plugin, "export default (cli) => { cli.compilerOptions.arity_check = true; };\n");
      assert.ok((await compile({ plugins: [plugin], evals: ["def foo; end"] })).output.includes("$$parameters: []"));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("rejects unknown options", () => {
    assert.throws(() => new CLI({ evals: [""], bogus: 1 }), /unknown options: bogus/);
    // the runner choice and the registry left the compiler with the exe
    // split (exe/drill owns both) - opal's CLI knows neither key
    assert.throws(() => new CLI({ evals: [""], runner: "nodejs", runners: {} }), /unknown options: runner/);
  });
});

describe("exe/opal", () => {
  const run = (args, input) => spawnSync(process.execPath, [EXE, ...args], { encoding: "utf8", input, env: { ...process.env, OPAL_CACHE_DISABLE: "1" } });

  test("compiles the provided source from stdin", () => {
    assert.ok(run(["--no-source-map", "-E", "-O"], "puts 123\n").stdout.includes("self.$puts(123)"));
  });

  test("compiles a file given as the argument (it no longer runs)", () => {
    // (the fixture requires "opal", so the compiled text goes to a file -
    // stdout would blow spawnSync's maxBuffer)
    const dir = mkdtempSync(join(tmpdir(), "opal-compile-only-"));
    try {
      const out = join(dir, "app.js");
      const compiled = run(["--no-source-map", "-E", "-O", "-o", out, FILE]);
      assert.equal(compiled.status, 0, compiled.stderr);
      assert.ok(readFileSync(out, "utf8").includes('.$puts("hi from opal!")'));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--output rewrites a longer previous output completely", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-rewrite-"));
    try {
      const out = join(dir, "app.js");
      writeFileSync(out, "x".repeat(5000));
      const compiled = run(["--no-source-map", "-E", "-O", "-o", out, FILE]);
      assert.equal(compiled.status, 0, compiled.stderr);
      const code = readFileSync(out, "utf8");
      assert.ok(!code.includes("xxxx"), "the old tail is gone");
      assert.ok(code.includes('.$puts("hi from opal!")'));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--output to a device like /dev/null works (no ftruncate there)", () => {
    const device = process.platform === "win32" ? "NUL" : "/dev/null";
    const compiled = run(["--no-source-map", "-E", "-O", "-o", device, FILE]);
    assert.equal(compiled.status, 0, compiled.stderr);
  });

  test("-e answers the pointer to the runners, not a script", () => {
    const result = run(["-e", "puts 1"]);
    assert.equal(result.status, 64);
    assert.match(result.stderr, /opal: .*this is the compiler.*exe\/ruby/);
  });

  test("-R answers the pointer to exe/drill", () => {
    const result = run(["-Rnode", FILE]);
    assert.equal(result.status, 64);
    assert.match(result.stderr, /opal: .*test matrix.*exe\/drill/);
  });

  test("exits with 64 for invalid options", () => {
    const result = run(["--bogus"]);
    assert.equal(result.status, 64);
    assert.match(result.stderr, /invalid option: --bogus/);
  });

  test("prints the version", () => {
    assert.equal(run(["--version"]).stdout, `Opal v${VERSION}\n`);
  });
});

describe("options", () => {
  const parse = (args) => {
    const out = [];
    return { ...parseOptions(args, { out: (s) => out.push(s), err: () => {}, exit: (s) => { throw s; } }), out };
  };

  test("parses clustered short flags and attached arguments", () => {
    const { options, argv } = parse(["-OE", "-Ilib", "-I", "spec", "-rjson", "file.rb", "arg"]);
    assert.equal(options.skip_opal_require, true);
    assert.equal(options.no_exit, true);
    assert.deepEqual(options.load_paths, ["lib", "spec"]);
    assert.deepEqual(options.requires, ["json"]);
    assert.deepEqual(argv, ["file.rb", "arg"]);
  });

  test("parses long options with = or a separate argument, and abbreviations", () => {
    const { options } = parse(["--output=x.js", "--no-source", "--missing-require", "warning"]);
    assert.equal(options.output, "x.js");
    assert.equal(options.no_source_map, true);
    assert.equal(options.missing_require_severity, "warning");
  });

  test("parses --minify and --mangle, which --compile-to-exe enables", () => {
    assert.equal(parse(["--minify", "--mangle", "x.rb"]).options.minify, true);
    assert.equal(parse(["--minify", "--mangle", "x.rb"]).options.mangle, true);
    const { options } = parse(["--compile-to-exe", "node", "x.rb"]);
    assert.equal(options.minify, true);
    assert.equal(options.mangle, true);
  });

  test("parses --dce with the default and a list", () => {
    assert.deepEqual(parse(["--dce"]).options.dce, ["method"]);
    assert.deepEqual(parse(["--dce", "method,const"]).options.dce, ["method", "const"]);
    assert.deepEqual(parse(["--dce=const"]).options.dce, ["const"]);
  });

  test("stops at --", () => {
    assert.deepEqual(parse(["-rjson", "--", "-c"]).argv, ["-c"]);
  });

  test("--enable accepts the features Opal already has and rejects the rest", () => {
    assert.deepEqual(parse(["--enable=frozen-string-literal", "x.rb"]).options, {});
    assert.deepEqual(parse(["--enable", "frozen_string_literal", "x.rb"]).options, {});
    assert.throws(() => parse(["--enable=shared"]), InvalidOption);
  });

  test("rejects invalid options and values", () => {
    assert.throws(() => parse(["-x"]), InvalidOption);
    // the run options moved to drill: opal's table doesn't carry them (-e
    // gets exe/opal's friendly pointer, but parsing itself is the gate)
    assert.throws(() => parse(["--runner", "nope"]), InvalidOption);
    assert.throws(() => parse(["-Rchrome"]), InvalidOption);
    assert.throws(() => parse(["-e"]), InvalidOption);
    // the --irb leftover of opal-repl is gone: IRB compiles with irb: true
    // in-process (opal-parser's Kernel#eval), the CLI never needed the flag
    assert.throws(() => parse(["--irb"]), InvalidOption);
    // -c/--compile are gone: exe/opal only compiles. --compile is now just
    // a prefix abbreviation of --compile-to-exe (the parser's shape), and
    // its RUNTIME argument check is what rejects it
    assert.throws(() => parse(["-c"]), InvalidOption);
    assert.throws(() => parse(["--compile", "x.rb"]), InvalidOption);
  });

  test("-v prints the version and turns on verbose mode", () => {
    const { options, out } = parse(["-v"]);
    assert.equal(options.verbose, true);
    assert.deepEqual(out, [`Opal v${VERSION}\n`]);
    assert.equal(parse(["--verbose"]).out.length, 0);
  });

  test("the help lists the options", () => {
    const help = helpText();
    assert.ok(help.startsWith("Usage: opal [options] -- [programfile]"));
    for (const flag of ["--compile-to-exe RUNTIME", "--dce [OPTIONS]", "--plugin MODULE", "--sexp"]) assert.ok(help.includes(flag), flag);
    // and not the ones drill owns:
    for (const gone of ["--eval SOURCE", "--runner RUNNER", "--server-port PORT"]) assert.ok(!help.includes(gone), gone);
  });
});
