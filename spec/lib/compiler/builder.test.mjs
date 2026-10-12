// The JS builder (lib/opal/compiler/builder). Ported from
// spec/lib/builder_spec.rb, builder_processors_spec.rb, path_reader_spec.rb,
// project_spec.rb, builder/post_processor_spec.rb and
// builder/post_processor/dce_spec.rb.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readdirSync, realpathSync, statSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, relative, resolve } from "node:path";
import { spawnSync } from "node:child_process";
import { Builder, MissingRequire } from "../../../lib/opal/compiler/builder/builder.mjs";
import { NullCache } from "../../../lib/opal/compiler/builder/cache.mjs";
import { JsProcessor, RubyProcessor } from "../../../lib/opal/compiler/builder/processors.mjs";
import { PathReader } from "../../../lib/opal/compiler/builder/path_reader.mjs";
import { locateRootDir } from "../../../lib/opal/compiler/builder/project.mjs";
import { link, LinkError } from "../../../lib/opal/compiler/builder/js_linker.mjs";
import { Fragment, Directive } from "../../../lib/opal/compiler/fragment.mjs";
import { defaultPaths, OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";
import { VERSION } from "../../../lib/opal/compiler/version.mjs";

const SPEC_LIB = resolve(OPAL_ROOT, "spec", "lib");
const FIXTURES = join(SPEC_LIB, "fixtures");
const VERSION_MAJOR_MINOR = VERSION.split(".").slice(0, 2).join(".");

const newBuilder = (options = {}) => new Builder({ cache: new NullCache(), ...options });
const builderWithPaths = (options = {}) => {
  const builder = newBuilder(options);
  builder.appendPaths(SPEC_LIB);
  return builder;
};

function filesIn(dir) {
  return readdirSync(dir).flatMap((entry) => {
    const path = join(dir, entry);
    return statSync(path).isDirectory() ? [path, ...filesIn(path)] : [path];
  });
}

describe("Builder", () => {
  test("compiles opal", () => {
    assert.match(newBuilder().build("opal").toString(), /\(Opal\);/);
  });

  test("respects require_tree calls", () => {
    assert.ok(builderWithPaths().build("fixtures/require_tree_test").toString().includes('Opal.modules["fixtures/required_tree_test/required_file1"]'));
  });

  test("compiles stubs as empty files", () => {
    const builder = newBuilder({ stubs: ["foo"] });
    builder.buildStr('require "foo"', "bar.rb");
    const foo = builder.processed.find((p) => p.filename.endsWith("foo.rb") || p.filename === "foo");
    assert.equal(foo.originalSource, "\n");
    assert.ok(builder.toString().includes('Opal.modules["foo"] = Opal.return_val(Opal.nil)'));
  });

  test("requires a native .js file with or without the extension", () => {
    for (const path of ["fixtures/required_file", "fixtures/required_file.js"]) {
      const builder = builderWithPaths();
      builder.buildStr(`require "${path}"`, "foo");
      assert.ok(builder.toString().includes("console.log('required file');"), path);
    }
  });

  test("passes the compiler options", () => {
    const withoutCheck = newBuilder({ compilerOptions: { arity_check: false } });
    withoutCheck.buildStr("def foo; end", "foo");
    assert.ok(!withoutCheck.toString().includes("$$parameters: []"));
    const withCheck = newBuilder({ compilerOptions: { arity_check: true } });
    withCheck.buildStr("def foo; end", "foo");
    assert.ok(withCheck.toString().includes("$$parameters: []"));
  });

  describe("missingRequireSeverity", () => {
    test("defaults to error", () => {
      assert.equal(newBuilder().missingRequireSeverity, "error");
      assert.throws(() => newBuilder().buildStr("require 'non-existen-file'", "foo.rb"), MissingRequire);
    });

    test("warns with warning", () => {
      const warnings = [];
      const builder = newBuilder({ missingRequireSeverity: "warning", warn: (m) => warnings.push(m) });
      builder.buildStr("require 'non-existen-file'", "foo.rb");
      assert.ok(warnings.length >= 1);
      assert.ok(warnings[0].startsWith(`Warning: can't find file: "non-existen-file"`));
    });

    test("does nothing with ignore", () => {
      const warnings = [];
      const builder = newBuilder({ missingRequireSeverity: "ignore", warn: (m) => warnings.push(m) });
      builder.buildStr("require 'non-existen-file'", "foo.rb");
      assert.deepEqual(warnings, []);
    });

    test("names the requiring file", () => {
      assert.throws(() => newBuilder().buildStr("require 'non-existen-file'", "foo.rb"), /A file required by "foo\.rb" wasn't found/);
    });
  });

  test("uses relative paths and front slashes as module names", () => {
    assert.ok(newBuilder().build("stringio", { requirable: true }).toString().includes('Opal.modules["stringio"]'));
  });

  test("registers an absolute-path module under the name Opal.normalize asks", () => {
    // Opal.normalize drops the leading "/" at require time (its segment walk
    // skips empty parts), so an absolute path the Builder bundles - like the
    // fixture()-expanded autoload target ruby/spec uses - must be registered
    // without it, or no runtime require can find the module back.
    const dir = mkdtempSync(join(tmpdir(), "opal-abs-mod-"));
    try {
      writeFileSync(join(dir, "target.rb"), "ABS_TARGET = 42");
      const out = newBuilder()
        .buildStr(`autoload :AbsTarget, ${JSON.stringify(join(dir, "target.rb"))}\n`, join(dir, "prog.rb"))
        .toString();
      assert.ok(out.includes(`Opal.modules["${join(dir, "target").slice(1)}"]`));
      assert.doesNotMatch(out, /Opal\.modules\["\/tmp\//);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("preserves the output order", () => {
    // (file5 is a .rb.erb template)
    const order = [...builderWithPaths().build("fixtures/build_order").toString().matchAll(/(FILE_[0-9]+)/g)].map((m) => m[1]);
    assert.deepEqual([...new Set(order)], ["FILE_1", "FILE_2", "FILE_3", "FILE_4", "FILE_51", "FILE_5", "FILE_61", "FILE_62", "FILE_63", "FILE_64", "FILE_6", "FILE_7"]);
  });

  for (const esm of [true, false]) {
    describe(`directory mode${esm ? " with ESM" : ""}`, () => {
      const ext = esm ? "mjs" : "js";
      const ver = VERSION_MAJOR_MINOR;

      test("builds a correct directory structure", () => {
        const dir = mkdtempSync(join(tmpdir(), "opal-test-"));
        try {
          const builder = newBuilder({ compilerOptions: { directory: true, esm } });
          builder.build("console");
          builder.compileToDirectory(join(dir, "UniqueString"));
          const files = filesIn(join(dir, "UniqueString")).map((f) => relative(join(dir, "UniqueString"), f));
          const expected = [`index.${ext}`, "opal", `opal/${ver}`, `opal/${ver}/console.${ext}`, `opal/${ver}/console.map`,
            `opal/${ver}/native.${ext}`, `opal/${ver}/native.map`, "opal/src", "opal/src/console.rb", "opal/src/native.rb"];
          if (esm) expected.push("index.html");
          assert.deepEqual(files.sort(), expected.sort());
        } finally {
          rmSync(dir, { recursive: true, force: true });
        }
      });

      test("builds a single file if requested", () => {
        const builder = newBuilder({ compilerOptions: { directory: true, esm } });
        builder.build("console");
        const file = builder.compileToDirectory(null, { singleFile: "opal/src/console.rb" });
        assert.equal(file, readFileSync(join(OPAL_ROOT, "stdlib", "console.rb"), "utf8"));
      });
    });
  }

  test("builds the same output with the file cache", () => {
    const cacheDir = mkdtempSync(join(tmpdir(), "opal-cache-test-"));
    const previous = process.env.OPAL_CACHE_DIR;
    process.env.OPAL_CACHE_DIR = cacheDir;
    try {
      const build = () => new Builder().buildStr("puts [1, 2].sum", "-e").toString();
      const fresh = build();
      assert.ok(readdirSync(cacheDir).length > 0);
      assert.equal(build(), fresh);
      assert.equal(fresh, newBuilder().buildStr("puts [1, 2].sum", "-e").toString());
    } finally {
      if (previous === undefined) delete process.env.OPAL_CACHE_DIR;
      else process.env.OPAL_CACHE_DIR = previous;
      rmSync(cacheDir, { recursive: true, force: true });
    }
  });

  test("appends an embedded source map", () => {
    const code = newBuilder().buildStr("puts 1", "-e").compiledSource();
    const m = /\/\/# sourceMappingURL=data:application\/json;base64,(\S+)$/.exec(code);
    assert.ok(m);
    const map = JSON.parse(Buffer.from(m[1], "base64").toString("utf8"));
    assert.equal(map.version, 3);
    assert.deepEqual(map.sections[0].offset, { line: 0, column: 0 });
  });

  describe("paths, source files and the file filter (Opal::Assets support)", () => {
    test("paths answers the defaults, then the appended ones", () => {
      assert.deepEqual(newBuilder().paths, defaultPaths());
      const builder = newBuilder();
      builder.appendPaths(join(FIXTURES, "required_file.js"));
      assert.ok(builder.paths.includes(resolve(join(FIXTURES, "required_file.js"))));
    });

    test("sourceFiles answers the processed graph, absolute", () => {
      const builder = builderWithPaths();
      builder.buildRequire("fixtures/require_tree_test");
      const files = builder.sourceFiles;
      assert.ok(files.includes(join(FIXTURES, "require_tree_test.rb")));
      assert.ok(files.some((f) => f.endsWith("required_file1.rb")));
      assert.ok(files.every((f) => resolve(f) === f));
    });

    test("expandPath resolves a name the way a build reads it", () => {
      const builder = builderWithPaths();
      // the search paths and the extensions are the Builder's own
      assert.equal(builder.expandPath("fixtures/require_tree_test"), join(FIXTURES, "require_tree_test.rb"));
      assert.equal(builder.expandPath(join(FIXTURES, "require_tree_test.rb")), join(FIXTURES, "require_tree_test.rb"));
      // a name nothing answers falls back to the current directory, which
      // names no file: a caller (Opal::Assets) checks existence first
      const missing = builder.expandPath("no/such/entry");
      assert.equal(missing, resolve("no/such/entry"));
      assert.throws(() => statSync(missing), { code: "ENOENT" });
    });

    test("a fileFilter gates every read: refused files fail as missing requires", () => {
      const dir = mkdtempSync(join(tmpdir(), "opal-file-filter-"));
      try {
        mkdirSync(join(dir, "lib"));
        writeFileSync(join(dir, "lib", "app.rb"), "require 'hidden'\nputs 1\n");
        writeFileSync(join(dir, "hidden.rb"), "puts 'SECRET'\n");
        const build = (severity) => {
          const builder = newBuilder({ missingRequireSeverity: severity });
          builder.appendPaths(join(dir, "lib"));
          const seen = [];
          builder.fileFilter = (file, logical) => {
            seen.push([file, logical]);
            return !file.startsWith(`${dir}/`) || file.startsWith(`${dir}/lib/`);
          };
          builder.buildRequire("app");
          return { builder, seen };
        };
        // error severity: the refused require raises like any missing file
        assert.throws(() => build("error"), MissingRequire);
        // and the blacklisted file is never bundled
        const { builder, seen } = build("ignore");
        const out = builder.toString();
        assert.ok(!out.includes("SECRET"));
        assert.ok(!out.includes('Opal.modules["hidden"]'));
        assert.ok(out.includes('Opal.modules["app"]'));
        // the gate sees every read attempt with the logical name (the
        // absolute path of an off-search-path name is the resolve()
        // fallback, not a found file)
        assert.ok(seen.some(([file, logical]) => logical === "hidden" && typeof file === "string"));
        // an accepted sibling still builds
        writeFileSync(join(dir, "lib", "hidden.rb"), "puts 'OK'\n");
        const ok = newBuilder();
        ok.appendPaths(join(dir, "lib"));
        ok.fileFilter = (file) => !file.startsWith(`${dir}/`) || file.startsWith(`${dir}/lib/`);
        ok.buildRequire("app");
        assert.ok(ok.toString().includes("Opal.modules[\"hidden\"]"));
      } finally {
        rmSync(dir, { recursive: true, force: true });
      }
    });
  });
});

describe("processors", () => {
  test("JsProcessor maps to one fragment per line", () => {
    const processor = new JsProcessor("line1\n line2\n  line3", "file.js");
    const map = processor.sourceMap;
    assert.deepEqual(map.fragments.map((f) => f.code), ["line1\n", " line2\n", "  line3\n", '(function () {if (Opal.modules["file"] == null) {Opal.loaded("file.js");}})();']);
  });

  test("JsProcessor adds loading code at the end of the source", () => {
    const processor = new JsProcessor("line1\n line2\n  line3", "file.js");
    // the mark is conditional: a JS file that registered a module of that
    // name (a gem's compiled file, D7) is still to be required by whoever
    // asked for it
    assert.equal(processor.source, 'line1\n line2\n  line3\n(function () {if (Opal.modules["file"] == null) {Opal.loaded("file.js");}})();');
  });

  test("RubyProcessor compiles ruby to js", () => {
    assert.ok(new RubyProcessor("puts 5", "-e").toString().includes("$puts(5)"));
  });

  test("RubyProcessor respects :requirable (default false)", () => {
    assert.ok(new RubyProcessor("puts 5", "-e", null, { requirable: true }).toString().includes("Opal.modules["));
    assert.ok(!new RubyProcessor("puts 5", "-e").toString().includes("Opal.modules["));
  });

  test("RubyProcessor fills requiredTrees", () => {
    assert.deepEqual(new RubyProcessor('require_tree "./pippo"', "-e").requiredTrees, ["./pippo"]);
  });

  test("an .mjs module is linked and its exports go to Opal.esm", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-esm-test-"));
    try {
      writeFileSync(join(dir, "dep.mjs"), "export const answer = 42;\nexport function double(x) { return x * 2; }\n");
      writeFileSync(join(dir, "main.mjs"), 'import { answer, double as twice } from "./dep.mjs";\nexport const result = twice(answer);\nexport { answer };\n');
      const processor = new JsProcessor(readFileSync(join(dir, "main.mjs"), "utf8"), "lib/main.mjs", join(dir, "main.mjs"));
      const Opal = { loaded() {}, modules: {} };
      new Function("Opal", processor.source)(Opal);
      assert.deepEqual({ ...Opal.esm["lib/main"] }, { result: 84, answer: 42 });
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("ES modules in a build", () => {
  test("a module imported by several .mjs files is included once and shared", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-esm-shared-"));
    try {
      writeFileSync(join(dir, "shared.mjs"), "export const box = { count: 0 };\nexport function bump() { return ++box.count; }\n");
      writeFileSync(join(dir, "a.mjs"), 'import { bump } from "./shared.mjs";\nexport const a = bump();\n');
      writeFileSync(join(dir, "b.mjs"), 'import { bump, box } from "./shared.mjs";\nexport const b = bump();\nexport { box };\n');
      writeFileSync(join(dir, "main.rb"), 'require "a.mjs"\nrequire "b.mjs"\n');
      const builder = newBuilder();
      builder.appendPaths(dir);
      builder.build("main.rb");
      const a = builder.processed.find((p) => p.filename.endsWith("a.mjs")).source;
      const b = builder.processed.find((p) => p.filename.endsWith("b.mjs")).source;
      assert.equal(a.split("shared.mjs\"] = function").length - 1, 1);
      assert.equal(b.split("shared.mjs\"] = function").length - 1, 0);
      const Opal = { loaded() {}, modules: {} };
      new Function("Opal", a + b)(Opal);
      assert.deepEqual([Opal.esm.a.a, Opal.esm.b.b, Opal.esm.b.box.count], [1, 2, 2]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("ES modules in a pruned build (esmPrune)", () => {
  test("modules export only what the build's modules use", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-esm-prune-"));
    try {
      writeFileSync(join(dir, "shared.mjs"), "export function used() { return 1; }\nexport function usedLater() { return 2; }\nexport function unused() { return 3; }\n");
      writeFileSync(join(dir, "ns.mjs"), "export const n1 = 4;\nexport const n2 = 5;\n");
      writeFileSync(join(dir, "a.mjs"), 'import { used } from "./shared.mjs";\nimport * as ns from "./ns.mjs";\nexport const a = used() + ns.n1;\nexport function aUnused() { return 0; }\n');
      // (b.mjs shares shared.mjs, linked with a.mjs, and uses another export)
      writeFileSync(join(dir, "b.mjs"), 'import { usedLater } from "./shared.mjs";\nexport const b = usedLater();\n');
      writeFileSync(join(dir, "main.rb"), 'require "a.mjs"\nrequire "b.mjs"\n');
      const builder = newBuilder({ esmPrune: true });
      builder.appendPaths(dir);
      builder.build("main.rb");
      const code = builder.toString();
      assert.ok(code.includes('__exports["used"]') && code.includes('__exports["usedLater"]'));
      assert.ok(!code.includes('__exports["unused"]'));
      assert.ok(code.includes('__exports["n2"]')); // (a namespace import uses all)
      assert.ok(code.includes('__exports["aUnused"]')); // (entry modules export all)
      assert.match(code, /__modules\["[^"]*shared\.mjs#[0-9a-f]+"\]/);
      const a = builder.processed.find((p) => p.filename.endsWith("a.mjs")).source;
      const b = builder.processed.find((p) => p.filename.endsWith("b.mjs")).source;
      const Opal = { loaded() {}, modules: {} };
      new Function("Opal", a + b)(Opal);
      assert.deepEqual([Opal.esm.a.a, Opal.esm.b.b], [5, 2]);
      // without esmPrune all exports stay
      const plain = newBuilder();
      plain.appendPaths(dir);
      plain.build("main.rb");
      assert.ok(plain.toString().includes('__exports["unused"]'));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("ESM linker", () => {
  test("links the compiler into a working script", () => {
    const ns = (0, eval)(link(join(OPAL_ROOT, "lib", "opal", "compiler", "index.mjs")));
    assert.equal(ns.VERSION, VERSION);
    assert.ok(ns.compile("puts 1").includes("$puts(1)"));
  });

  test("rejects import cycles and package imports", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-esm-test-"));
    try {
      writeFileSync(join(dir, "a.mjs"), 'import { b } from "./b.mjs";\nexport const a = 1;\n');
      writeFileSync(join(dir, "b.mjs"), 'import { a } from "./a.mjs";\nexport const b = 2;\n');
      assert.throws(() => link(join(dir, "a.mjs")), (e) => e instanceof LinkError && /import cycle: a\.mjs -> b\.mjs -> a\.mjs/.test(e.message));
      writeFileSync(join(dir, "c.mjs"), 'import x from "some-package";\nexport default x;\n');
      assert.throws(() => link(join(dir, "c.mjs")), /can't link the package import "some-package"/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("supports namespace, default, star and node: imports", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-esm-test-"));
    try {
      writeFileSync(join(dir, "dep.mjs"), "export const x = 1;\nexport default function f() { return 2; }\n");
      writeFileSync(join(dir, "star.mjs"), 'export * from "./dep.mjs";\nexport const y = 3;\n');
      writeFileSync(join(dir, "main.mjs"), [
        'import * as ns from "./star.mjs";',
        'import f, { x } from "./dep.mjs";',
        'import { join } from "node:path";',
        "export const out = [ns.x, ns.y, f(), x, join(\"a\", \"b\"), typeof import.meta.url];",
      ].join("\n"));
      assert.deepEqual((0, eval)(link(join(dir, "main.mjs"))).out, [1, 3, 2, 1, "a/b", "string"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("PathReader", () => {
  const reader = () => new PathReader(defaultPaths());

  test("includes Opal's paths", () => {
    const paths = reader().paths;
    for (const path of defaultPaths()) assert.ok(paths.includes(path));
  });

  test("reads files from the load paths, nil if missing", () => {
    const r = new PathReader([FIXTURES]);
    assert.equal(r.read("opal_file"), readFileSync(join(FIXTURES, "opal_file.rb"), "utf8"));
    assert.equal(r.read("unexpected-path!"), null);
  });

  test("works with absolute and relative paths", () => {
    const r = reader();
    assert.notEqual(r.read(join(OPAL_ROOT, "spec", "spec_helper.rb")), null);
    const cwd = process.cwd();
    try {
      process.chdir(OPAL_ROOT);
      assert.notEqual(r.read("./spec/spec_helper.rb"), null);
      assert.notEqual(r.read(`../${OPAL_ROOT.split("/").pop()}/spec/spec_helper.rb`), null);
    } finally {
      process.chdir(cwd);
    }
  });
});

describe("source encodings", () => {
  test("an ISO-8859-1 source is decoded one byte per character", async () => {
    const { decodeSource } = await import("../../../lib/opal/compiler/builder/path_reader.mjs");
    const bytes = Buffer.from([...Buffer.from("# encoding: iso-8859-1\n"), 0x80, 0x9f, 0xe9]);
    const text = decodeSource(bytes);
    assert.deepEqual([...text.slice(-3)].map((c) => c.charCodeAt(0)), [0x80, 0x9f, 0xe9]);
    assert.equal(decodeSource(Buffer.from("caf\u00e9")), "caf\u00e9");
  });

  test("the CLI decodes its main file by the magic comment", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-latin1-"));
    try {
      const file = join(dir, "main.rb");
      writeFileSync(file, Buffer.from([...Buffer.from('# encoding: iso-8859-1\np "caf'), 0xe9, ...Buffer.from('".bytes\n')]));
      // (compiled to a file and run by node: exe/opal is compiler-only now)
      const compiled = join(dir, "main.js");
      const build = spawnSync(process.execPath, [join(OPAL_ROOT, "exe", "opal"), "--no-source-map", "-o", compiled, file], { encoding: "utf8", env: { ...process.env, OPAL_CACHE_DISABLE: "1" } });
      assert.equal(build.status, 0, build.stderr);
      const result = spawnSync(process.execPath, [compiled], { encoding: "utf8" });
      assert.equal(result.stdout, "[99, 97, 102, 233]\n");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("projects", () => {
  test("locateRootDir finds the Gemfile or gemspec directory above a file", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-projects-"));
    try {
      mkdirSync(join(dir, "lib", "nested"), { recursive: true });
      const file = join(dir, "lib", "nested", "file.rb");
      writeFileSync(file, "");
      assert.equal(locateRootDir(file), null);
      writeFileSync(join(dir, "Gemfile"), "source \"https://rubygems.org\"\n");
      assert.equal(locateRootDir(file), realpathSync(dir));
      rmSync(join(dir, "Gemfile"));
      writeFileSync(join(dir, "lib", "own.gemspec"), "");
      assert.equal(locateRootDir(file), realpathSync(join(dir, "lib")));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("locateRootDir stops at a vendor directory and an Opalfile marks nothing", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-projects-"));
    try {
      writeFileSync(join(dir, "Gemfile"), "");
      writeFileSync(join(dir, "Opalfile"), "add_load_path 'x'\n");
      mkdirSync(join(dir, "vendor", "pkg"), { recursive: true });
      const file = join(dir, "vendor", "pkg", "file.rb");
      writeFileSync(file, "");
      // the Gemfile above is out of reach, and the Opalfile marks no root
      assert.equal(locateRootDir(file), null);
      rmSync(join(dir, "Gemfile"));
      assert.equal(locateRootDir(join(dir, "Opalfile")), null);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("the loaded projects are listed when a require is missing", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-projects-"));
    try {
      writeFileSync(join(dir, "Gemfile"), "");
      writeFileSync(join(dir, "main.rb"), "require \"absent_lib\"\n");
      const b = newBuilder();
      b.appendPaths(dir);
      assert.throws(() => b.build("main"), (err) => err instanceof MissingRequire && String(err.message).includes(realpathSync(dir)));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("doesn't break when adding a non-existent load path", () => {
    newBuilder().appendPaths(join(FIXTURES, "project", "non_existent"));
  });
});

describe("post-processors", () => {
  const SOURCE = "module Sample\n  VALUE = 1\n\n  def self.alpha\n    VALUE\n  end\n\n  def self.beta\n    VALUE + 1\n  end\nend\n";

  test("get the processed files and the builder", () => {
    const calls = [];
    const builder = newBuilder({ compilerOptions: { cache_fragments: true }, postProcessors: [(processed, b) => { calls.push([processed, b]); return processed; }] });
    builder.buildStr(SOURCE, "(sample)").toString();
    assert.equal(calls.length, 1);
    assert.equal(calls[0][1], builder);
    assert.ok(calls[0][0].every((p) => p instanceof RubyProcessor || p instanceof JsProcessor));
  });

  test("can replace everything, in the result and the source map", () => {
    const builder = newBuilder({ postProcessors: [() => [new JsProcessor("Replaced!", "replaced.js")]] });
    builder.buildStr(SOURCE, "(sample)");
    assert.ok(builder.toString().startsWith("Replaced!"));
    assert.ok(JSON.stringify(builder.sourceMap.map()).includes("Replaced!"));
  });

  test("can replace fragments", () => {
    const builder = newBuilder({
      compilerOptions: { cache_fragments: true },
      postProcessors: [(processed) => {
        for (const file of processed) {
          if (!file.compiler) continue;
          file.replaceFragments(file.compiler.fragments.filter((f) => f instanceof Fragment).map((f) => new Fragment("Badger", f.scope, f.node)));
        }
        return processed;
      }],
    });
    builder.buildStr(SOURCE, "(sample)");
    assert.ok(builder.toString().split("Badger").length - 1 > 5);
  });
});

describe("DCE", () => {
  const build = (code, dce) => newBuilder({ dce }).buildStr(code, "input.rb").toString();

  test("passes dce to the compiler, which then emits the directives", () => {
    const namedDirectives = (dce) => {
      let found = 0;
      // cache_fragments is what keeps the compiler on the processed file, so
      // it is forced on both ways to keep dce the only variable.
      const builder = newBuilder({ dce, compilerOptions: { cache_fragments: true }, postProcessors: [(processed) => {
        for (const file of processed) {
          if (!file.compiler) continue;
          for (const frag of file.compiler.fragments) if (frag instanceof Directive) found++;
        }
        return processed;
      }] });
      builder.buildStr("class Foo\n  def bar; 1; end\nend\n", "input.rb").toString();
      return found;
    };
    assert.equal(namedDirectives(false), 0);
    assert.ok(namedDirectives(["method"]) > 0);
  });

  test("strips methods that are never referenced", () => {
    const output = build("class Foo\n  def used; 1; end\n  def unused; 2; end\nend\n\nFoo.new.used\n", ["method"]);
    assert.ok(output.includes("$def(self, '$used'"));
    assert.ok(!output.includes("$def(self, '$unused'"));
    assert.ok(output.includes("Removed by DCE: unused"));
  });

  test("strips unused constant definitions with const DCE", () => {
    const output = build("module M\n  VALUE = 123\nend\n", ["const"]);
    assert.ok(output.includes("Removed by DCE: M"));
    assert.ok(!output.includes("VALUE"));
  });

  test("keeps constants without const DCE", () => {
    const output = build("module M\n  VALUE = 123\nend\n", ["method"]);
    assert.ok(output.includes("VALUE"));
    assert.ok(!output.includes("Removed by DCE"));
  });

  test("removes unused attr_* readers and writers", () => {
    const output = build("class Foo\n  attr_accessor :bar\nend\n", ["method"]);
    assert.ok(output.includes("Removed by DCE: [:bar, :bar=]"));
    assert.ok(!output.includes("$def(self, '$bar'"));
  });

  test("keeps aliased methods when the alias is used", () => {
    const output = build("class Foo\n  def bar; 1; end\n  alias_method :baz, :bar\n  baz\nend\n", ["method"]);
    assert.ok(output.includes("$def(self, '$bar'"));
    assert.ok(output.includes("alias_method"));
    assert.ok(!output.includes("Removed by DCE: bar"));
  });
});

describe("source maps", () => {
  test("data URI comments work without Buffer (browsers)", async () => {
    const { base64Utf8 } = await import("../../../lib/opal/compiler/source_map/vlq.mjs");
    const text = "puts 'こんにちは' # ✓".repeat(5000);
    const expected = Buffer.from(text, "utf8").toString("base64");
    const saved = globalThis.Buffer;
    try {
      delete globalThis.Buffer;
      assert.equal(base64Utf8(text), expected);
    } finally {
      globalThis.Buffer = saved;
    }
  });
});
