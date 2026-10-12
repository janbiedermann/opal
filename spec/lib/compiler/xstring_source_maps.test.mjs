// X-string mirror sources: the `xstring_source_maps` option gives the
// JavaScript of each `%x{}` body its own source-map source, so a position
// inside the body maps to JavaScript instead of to the Ruby line the body sits
// in (lib/opal/compiler/source_map/xstring.mjs, VSDEBUG.md §5a(ii)).
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { join, dirname, normalize } from "node:path";
import { tmpdir } from "node:os";
import { Compiler } from "../../../lib/opal/compiler/compiler.mjs";
import { Builder } from "../../../lib/opal/compiler/builder/builder.mjs";
import { NullCache } from "../../../lib/opal/compiler/builder/cache.mjs";
import { decodeMappings } from "../../../lib/opal/compiler/source_map/vlq.mjs";

const SOURCE = "# backtick_javascript: true\n" +
  "class Foo\n" +
  "  def one\n" +
  "    %x{ return 1 + 2 }\n" +
  "  end\n" +
  "\n" +
  "  def two(path)\n" +
  "    %x{\n" +
  "      var p = #{path};\n" +
  "      if (p > 1) {\n" +
  "        return p + 1;\n" +
  "      }\n" +
  "      return 0;\n" +
  "    }\n" +
  "  end\n" +
  "\n" +
  "  def three\n" +
  "    %x{}\n" +
  "  end\n" +
  "end\n";

function compile(options = {}) {
  const compiler = new Compiler(SOURCE, { file: "probe.rb", ...options });
  const code = compiler.compile();
  return { compiler, code, map: compiler.sourceMap.map() };
}

// 0-based line and column of the first occurrence of needle in code.
function positionOf(needle, code) {
  const index = code.indexOf(needle);
  assert.notEqual(index, -1, `${needle} not found`);
  const before = code.slice(0, index);
  const line = before.split("\n").length - 1;
  return { line, column: index - (before.lastIndexOf("\n") + 1) };
}

// The [source, line, column] a generated position maps to: the last segment at
// or before that column, following the source index the segments carry.
function lookup(map, { line, column }) {
  let source = 0, origLine = 0, origColumn = 0;
  let found = null;
  decodeMappings(map.mappings).forEach((segments, l) => {
    let generatedColumn = 0;
    for (const segment of segments) {
      generatedColumn += segment[0];
      if (segment.length >= 4) {
        source += segment[1];
        origLine += segment[2];
        origColumn += segment[3];
      }
      if (l === line && generatedColumn <= column && segment.length >= 4) found = [map.sources[source], origLine, origColumn];
    }
  });
  return found;
}

function expectPosition(map, code, needle, file, line, column) {
  assert.deepEqual(lookup(map, positionOf(needle, code)), [file, line, column], needle);
}

describe("x-string source maps, off by default", () => {
  const { code, map } = compile();

  test("keeps one source, the Ruby file", () => {
    assert.deepEqual(map.sources, ["probe.rb"]);
    assert.deepEqual(map.sourcesContent, [SOURCE]);
  });

  test("maps a body line to the Ruby line it is written on", () => {
    expectPosition(map, code, "return p + 1", "probe.rb", 10, 0);
  });
});

describe("x-string mirror sources", () => {
  const { code, map } = compile({ xstring_source_maps: true });

  test("one mirror source per non-empty x-string body", () => {
    assert.deepEqual(map.sources, ["probe.rb", "probe.rb.x0.js", "probe.rb.x1.js"]);
    assert.equal(map.sourcesContent.length, 3);
  });

  test("a mirror is the body verbatim inside a function shell", () => {
    assert.equal(map.sourcesContent[1],
      "// Opal: the x-string #0 of probe.rb, at Ruby line 4\nfunction opal_xstr_0() {\n return 1 + 2 \n}\n");
    assert.equal(map.sourcesContent[2],
      "// Opal: the x-string #1 of probe.rb, at Ruby line 8\nfunction opal_xstr_1() {\n" +
      "\n      var p = #{path};\n      if (p > 1) {\n        return p + 1;\n      }\n      return 0;\n    \n}\n");
  });

  test("the body maps to the mirror, line by line", () => {
    // The mirror's body starts after its two shell lines.
    expectPosition(map, code, "var p = path;", "probe.rb.x1.js", 3, 0);
    expectPosition(map, code, "if (p > 1) {", "probe.rb.x1.js", 4, 0);
    expectPosition(map, code, "return p + 1", "probe.rb.x1.js", 5, 0);
    expectPosition(map, code, "return 0;", "probe.rb.x1.js", 7, 0);
  });

  test("a single-line body maps to its mirror line", () => {
    expectPosition(map, code, "return 1 + 2", "probe.rb.x0.js", 2, 0);
  });

  test("an interpolation keeps mapping to the Ruby file", () => {
    expectPosition(map, code, "path;", "probe.rb", 8, 16);
  });

  test("the Ruby code around the body keeps mapping to the Ruby file", () => {
    expectPosition(map, code, "$def(self, '$one'", "probe.rb", 2, 2);
    expectPosition(map, code, "$def(self, '$two'", "probe.rb", 6, 2);
  });

  test("a body keeps the name of the method that holds it", () => {
    assert.ok(map.names.includes("one"));
    assert.ok(map.names.includes("two"));
  });

  test("a command x-string (no backtick_javascript) has no mirror", () => {
    const compiler = new Compiler("def m\n  `id -u`\nend\n", { file: "cmd.rb" });
    compiler.compile();
    assert.deepEqual(compiler.sourceMap.map().sources, ["cmd.rb"]);
  });
});

describe("the builder writes the mirrors beside the sources", () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-xstr-mirrors-"));
  const withMaps = new Builder({ cache: new NullCache(), compilerOptions: { xstring_source_maps: true } });
  withMaps.buildStr(SOURCE, "probe.rb");
  withMaps.compileToDirectory(dir);

  test("the map lists the mirrors as sources, without embedding them", () => {
    // (the version directory comes from the builder that wrote the tree)
    const map = JSON.parse(readFileSync(join(dir, withMaps.versionPrefix, "probe.map"), "utf8"));
    assert.deepEqual(map.sources, ["probe.rb", "probe.rb.x0.js", "probe.rb.x1.js"]);
    assert.equal(map.sourcesContent, undefined);
  });

  test("the mirror files sit beside the copied Ruby source", () => {
    const mirror = readFileSync(join(dir, "opal", "src", "probe.rb.x1.js"), "utf8");
    assert.match(mirror, /^\/\/ Opal: the x-string #1 of probe\.rb, at Ruby line 8\nfunction opal_xstr_1\(\) \{\n/);
    assert.ok(mirror.includes("var p = #{path};"));
    assert.equal(readFileSync(join(dir, "opal", "src", "probe.rb"), "utf8"), SOURCE);
  });

  test("a bundle keeps the mirror content inside its index map", () => {
    const compiled = withMaps.toString();
    const sections = withMaps.sourceMap.map().sections;
    assert.deepEqual(sections[0].map.sources, ["probe.rb", "probe.rb.x0.js", "probe.rb.x1.js"]);
    assert.match(sections[0].map.sourcesContent[2], /var p = #\{path\};/);
    assert.ok(compiled.length > 0);
  });
});

// The debugger contract for absolute entries (VSDEBUG.md §10 M-A): the tool
// gets the entry path exactly as the user sees it, so the map's Ruby source
// must BE that absolute path (editor breakpoints bind with no path overrides),
// while the mirrors - which only exist in the copied tree - must be named
// relative to sourceRoot so they resolve onto their files.
describe("a directory build of an absolute entry bridges editor and copy", () => {
  const dir = mkdtempSync(join(tmpdir(), "opal-xstr-abs-out-"));
  const srcDir = mkdtempSync(join(tmpdir(), "opal-xstr-abs-src-"));
  const entry = join(srcDir, "probe.rb");
  writeFileSync(entry, SOURCE);
  const stripped = srcDir.replace(/^\/+/, "");

  const builder = new Builder({ cache: new NullCache(), compilerOptions: { xstring_source_maps: true } });
  builder.build(entry);
  builder.compileToDirectory(dir);

  const mapFile = join(dir, builder.versionPrefix, stripped, "probe.map");
  const map = JSON.parse(readFileSync(mapFile, "utf8"));

  test("the Ruby source stays absolute, the mirrors hang off sourceRoot", () => {
    assert.deepEqual(map.sources, [
      entry,
      `${stripped}/probe.rb.x0.js`,
      `${stripped}/probe.rb.x1.js`,
    ]);
  });

  test("sourceRoot climbs the module path (no phantom segment) to opal/src", () => {
    assert.equal(normalize(join(dirname(mapFile), map.sourceRoot)), join(dir, "opal", "src"));
  });

  test("every resolved source is a file that exists", () => {
    const root = normalize(join(dirname(mapFile), map.sourceRoot));
    for (const source of map.sources) {
      const path = source.startsWith("/") ? source : join(root, source);
      assert.ok(readFileSync(path).length > 0, `${path} unreadable`);
    }
    assert.equal(readFileSync(join(dir, "opal", "src", stripped, "probe.rb"), "utf8"), SOURCE);
  });
});
