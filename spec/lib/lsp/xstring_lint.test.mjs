// The x-string JavaScript gate (ACORN.md): bodies of `# backtick_javascript:
// true` files parsed as JavaScript with acorn, diagnosed at file positions.
// Two halves: the shape/masking semantics over small fixtures, and a
// zero-false-positive gate over this repository's own x-strings - the same
// spirit as lsp_baked_index.test.mjs recomputing the bake over the live tree.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";
import { walk } from "../../../lib/opal/language-server/node.mjs";
import { Document } from "../../../lib/opal/language-server/document.mjs";
import { xstringDiagnostics, xstringBody } from "../../../lib/opal/language-server/features/xstring_lint.mjs";

// A one-document server state: the gate takes a Document like every other.
function diags(source) {
  return xstringDiagnostics(new Document({ uri: "file:///x.rb", source }));
}
const first = (source) => diags(source)[0] ?? null;

const JS = "# backtick_javascript: true\n";

describe("the gate is off unless the file opts into JavaScript", () => {
  test("no magic comment: a backtick body is a shell command, say nothing", () => {
    // the shape of stdlib/irb/command/irb_info.rb: `chcp` really runs sh
    const d = diags("# frozen_string_literal: true\nx = `chcp`.b\ny = `def(\"\n");
    assert.equal(d.length, 0);
  });

  test("the comment present with a false value is still no opt-in", () => {
    assert.equal(first("# backtick_javascript: false\nx = %x{ if ( }\n"), null);
  });

  test("a document that does not parse is left to the parse gate", () => {
    const d = diags(JS + "def broken(\nx = %x{ nope( }\n");
    assert.equal(d.length, 0); // prism's own error is the diagnostic
  });
});

describe("bodies the compiler splices are accepted in both positions", () => {
  test("a bare return (the tail-position splice)", () => {
    assert.equal(first(JS + "def m\n  %x{ return 1 + 2 }\nend\n"), null);
  });

  test("a statement body: var, function helpers, if, try", () => {
    const src = JS + "def m\n  %x{\n    var a = 1;\n    function h(x) { return x }\n    if (a) { try { h(a) } catch (e) { }\n    return h(a)\n  }\nend\n";
    assert.equal(first(src), null);
  });

  test("a throw/if tail (the JS_STATEMENT_HEAD shape the compiler refuses to prepend)", () => {
    assert.equal(first(JS + "def m\n  %x{\n    throw \"x\"\n  }\nend\n"), null);
    assert.equal(first(JS + "def m\n  %x{ if (c) return 1 }\nend\n"), null);
  });

  test("an object literal in tail position (`return {status: 1}`)", () => {
    // corelib/process.rb's real shape: valid only as an expression, which
    // is why the gate parses both shapes.
    assert.equal(first(JS + "def m\n  %x{ { status: 1, flags: 4 } }\nend\n"), null);
  });

  test("an anonymous function in argument position", () => {
    // opal/corelib/binding.rb's TOPLEVEL_BINDING shape: valid as an
    // expression, invalid as a statement.
    const src = JS + "C = B.new(\n  %x{\n    function(js) {\n      return js\n    }\n  },\n  [], self\n)\n";
    assert.equal(first(src), null);
  });

  test("a bare await, legal because the # await: poison makes the def async", () => {
    const src = JS + "# await: *\nmodule M\n  def m\n    %x{\n      result = await block.apply(self, args)\n    }\n  end\nend\n";
    assert.equal(first(src), null);
  });

  test("a non-ASCII character in the body is not re-encoded", () => {
    // the extraction assembles by slice: a `→` or あ copied as a code point
    // would splice as its decimal digits, and a digit run next to an
    // interpolation mask reads to acorn as a malformed numeric separator
    assert.equal(first(JS + "%x{\n  // 範囲 → 次\n  return 1\n}\n"), null);
    assert.equal(first(JS + "%x{\n  // 範囲 → #{x}\n  return 1\n}\n"), null);
  });

  test("modern JavaScript of the ES2024 target parses", () => {
    // one backslash reaches the JavaScript: `/\\p{...}` in this JS string is
    // `\p{...}` in the Ruby source, which is what a v-flag pattern needs
    // (a doubled backslash there is a real JS error, and gets flagged)
    const src = JS + "%x{\n  a ??= b?.c;\n  class C { #p = 1; static { this.x = 1 } }\n  var r = /\\p{ASCII}&&\\p{L}/v;\n  return Object.groupBy(x, y)\n}\n";
    assert.equal(first(src), null);
    const broken = JS + "%x{ var r = /\\\\p{ASCII}/v }\n";
    assert.match(first(broken).message, /Invalid regular expression/);
  });
});

describe("interpolations are masked, not stripped", () => {
  test("an interpolated expression keeps its operands valid", () => {
    // `#{x}` on its own is a value; stripping it would strand `+ 1`
    assert.equal(first(JS + "%x{ var a = #{x} + 1; return a }\n"), null);
  });

  test("an interpolated statement becomes one identifier", () => {
    assert.equal(first(JS + "%x{\n  #{::Kernel.raise \"no block given\"}\n}\n"), null);
  });

  test("the mask keeps every surrounding token at its file offset", () => {
    const src = JS + "%x{ var a = #{x} + ; }\n";
    const d = first(src);
    assert.notEqual(d, null);
    // the `;` is what acorn stops on, and masking #{x} must not have moved it
    const lineStart = src.indexOf("\n") + 1;
    assert.equal(d.range.start.line, 1);
    assert.equal(d.range.start.character, src.indexOf(";") - lineStart);
  });
});

describe("broken JavaScript is reported once per body, at its position", () => {
  test("an unbalanced call", () => {
    const src = JS + "def m\n  %x{ foo(bar }\nend\n";
    const d = first(src);
    assert(d !== null);
    assert.equal(d.severity, 1);
    assert.equal(d.source, "opal");
    assert.equal(d.code, "xstring-syntax");
    assert.match(d.message, /x-string JavaScript/);
    // inside the body's own span, on the body's line - never past it
    const lineStart = src.indexOf("\n", src.indexOf("def m")) + 1;
    const bodyOpen = src.indexOf("%x{") + 3; // first character of the body
    const bodyClose = src.indexOf("}", bodyOpen); // its last
    assert.equal(d.range.start.line, 2);
    assert(d.range.start.character >= bodyOpen - lineStart);
    assert(d.range.start.character <= bodyClose - lineStart + 1);
  });

  test("a statement keyword where an expression is needed", () => {
    const d = first(JS + "%x{ if (x return 1 }\n");
    assert.notEqual(d, null);
    assert.equal(d.range.start.line, 1);
  });

  test("a body that ends mid-expression is reported at its own end", () => {
    // %x{} counts braces in Ruby, so an unclosed `{` there breaks the Ruby
    // itself; an unclosed `(` keeps Ruby valid and exercises the clamp
    const src = JS + "def m\n  %x{\n    function f() (\n      1\n  }\nend\n";
    const d = first(src);
    assert.notEqual(d, null);
    assert(d.range.end.line <= 4); // never past the body into the Ruby
  });

  test("a backtick heredoc body is extracted like the other forms", () => {
    // no brace counting in `<<~EOS`, so the unclosed `{` survives as Ruby
    const src = JS + "def m\n  x = <<~`EOS`\n    function f() {\n      1\n  EOS\nend\n";
    const d = first(src);
    assert.notEqual(d, null);
    assert(d.range.start.line >= 2 && d.range.start.line <= 4);
  });

  test("an invalid regexp literal carries its own code and V8's message", () => {
    const d = first(JS + "%x{ var r = /x(/ }\n");
    assert.notEqual(d, null);
    assert.equal(d.code, "xstring-regexp");
    assert.match(d.message, /Unterminated group/);
    const flag = first(JS + "%x{ var r = /x/q }\n");
    assert.equal(flag.code, "xstring-regexp");
    assert.match(flag.message, /Invalid regular expression flag/);
  });

  test("acorn's own wrapper coordinates never reach the message", () => {
    // acorn ends its message with `(line:col)` in the synthetic wrapper's
    // frame; the diagnostic's range is the position, so that suffix would
    // only read as a number matching nothing on screen.
    const d = first(JS + "def m\n  %x{ var a = ( }\nend\n");
    assert.equal(d.message, "Unexpected token (in x-string JavaScript)");
    assert.doesNotMatch(d.message, /\(\d+:\d+\)/);
  });

  test("each broken body answers its own diagnostic", () => {
    const src = JS + "%x{ foo( }\ny = 1\n%x{ bar( }\n";
    const list = diags(src);
    assert.equal(list.length, 2);
    assert(list.every((d) => d.code === "xstring-syntax"));
  });

  test("a broken body among valid ones flags only the broken one", () => {
    const src = JS + "def a\n  %x{ return 1 }\nend\ndef b\n  %x{ return ( }\nend\n";
    const list = diags(src);
    assert.equal(list.length, 1);
    assert.equal(list[0].range.start.line, 5);
  });

  test("a body re-edited in place keeps being re-checked", () => {
    // the verdict memo keys on the body text, so an edit must not leave a
    // stale verdict behind: break a body, fix it, break it differently
    const doc = new Document({ uri: "file:///m.rb", source: JS + "%x{ var a = 1 }\n" });
    const rewrite = (line) => doc.pushEdits([{ range: { start: { line: 1, character: 0 },
      end: { line: 1, character: 200 } }, text: line }]); // the offset clamps to the line end
    assert.equal(xstringDiagnostics(doc).length, 0);
    rewrite("%x{ var a = ( }");
    const broken = xstringDiagnostics(doc);
    assert.equal(broken.length, 1);
    assert.equal(broken[0].code, "xstring-syntax");
    rewrite("%x{ var a = (1) }");
    assert.equal(xstringDiagnostics(doc).length, 0);
    rewrite("%x{ var a = * }");
    assert.equal(xstringDiagnostics(doc).length, 1);
  });
});

describe("xstringBody: the extracted text and its offset", () => {
  function bodyOf(source) {
    const doc = new Document({ uri: "file:///x.rb", source });
    let found = null;
    walk(doc.parse().ast, (n) => {
      if (found === null && (n.type === "XStringNode" || n.type === "InterpolatedXStringNode")) found = n;
    });
    return { body: xstringBody(found, doc.source), source: doc.source };
  }

  test("the content excludes the delimiters and maps back to the source", () => {
    const { body, source } = bodyOf(JS + "x = %x{ a + b }\n");
    assert.equal(body.text, " a + b ");
    // the invariant the whole position mapping rests on
    assert.equal(source.slice(body.start, body.start + body.text.length), body.text);
  });

  test("an interpolation is masked to exactly its own span", () => {
    const { body, source } = bodyOf(JS + "x = %x{ p(#{ruby_call}) }\n");
    const content = " p(#{ruby_call}) ";
    // the invariant is the LENGTH (not equality with the source: the mask
    // deliberately replaces the Ruby), so positions stay put
    assert.equal(body.text.length, content.length);
    assert(body.text.startsWith(" p("));
    assert(body.text.endsWith(") "));
    assert.equal(body.text.slice(3, content.length - 2), "_".repeat("#{ruby_call}".length));
    assert.equal(body.start, source.indexOf("p(") - 1);
  });
});

// The regression net that matters most: the repository's own x-strings are
// real, heavily exercised JavaScript, and every one of them must stay silent.
// A new false positive from a masking or shape change lands here, not on a
// user's editor.
describe("no false positive on this repository's own x-strings", () => {
  const ROOTS = ["opal", "stdlib", join("lib", "opal")];
  const SKIP = new Set(["dependencies", "fixtures", "node_modules"]);

  function* rubyFiles(dir) {
    for (const entry of readdirSync(join(OPAL_ROOT, dir))) {
      if (SKIP.has(entry)) continue;
      const rel = join(dir, entry);
      const st = statSync(join(OPAL_ROOT, rel));
      if (st.isDirectory()) yield* rubyFiles(rel);
      else if (entry.endsWith(".rb")) yield rel;
    }
  }

  test("every x-string body of opal/, stdlib/ and lib/opal/ parses", () => {
    let optedIn = 0;
    const failures = [];
    for (const root of ROOTS) {
      for (const rel of rubyFiles(root)) {
        const source = readFileSync(join(OPAL_ROOT, rel), "utf8");
        if (!source.includes("backtick_javascript")) continue;
        optedIn++;
        const list = diags(source);
        if (list.length > 0) {
          failures.push(`${rel}: ${list.map((d) => `${d.message} @${d.range.start.line}:${d.range.start.character}`).join("; ")}`);
        }
      }
    }
    assert.ok(optedIn > 100, `expected the repo's own JavaScript files, saw ${optedIn}`);
    assert.deepEqual(failures, []);
  });
});
