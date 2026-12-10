// The builtin formatting layouter (VSFORMAT.md §5 C, F1): the unit
// semantics of the token-model layouter, the LSP edit shape, and the
// corpus gate - formatting this repository's own Ruby trees must never
// change a program (the CODE token sequence survives; NEWLINE-family
// tokens move under the blank-run and G4 fit policies, with a
// statement-count backstop), must not create parse errors, and must be
// idempotent. The same "the repository is the corpus" pattern as
// xstring_lint.test.mjs.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { parseWithMetadata } from "../../../lib/opal/parser/index.mjs";
import { formatSource, perform, layout } from "../../../lib/opal/language-server/features/formatter.mjs";
import { Document } from "../../../lib/opal/language-server/document.mjs";

const fmt = (source, options) => formatSource(source, options);
// One layout pass (no fixed-point iteration), for pinning that the
// iteration is load-bearing on a shape.
const once = (source, options) => {
  const ops = layout(source, options);
  if (ops === null || ops.length === 0) return source;
  let out = "", cursor = 0;
  for (const op of ops) {
    out += source.slice(cursor, op.start) + op.text;
    cursor = op.end;
  }
  return out + source.slice(cursor);
};

describe("whitespace edits, tokens untouched", () => {
  test("end-of-line whitespace is stripped", () => {
    assert.equal(fmt("x = 1  \ny = 2\n"), "x = 1\ny = 2\n");
    assert.equal(fmt("x = 1\t\n"), "x = 1\n");
  });

  test("a CRLF's \\r belongs to the newline and stays", () => {
    assert.equal(fmt("x = 1  \r\ny = 2\r\n"), "x = 1\r\ny = 2\r\n");
  });

  test("same-line whitespace runs collapse to one space", () => {
    assert.equal(fmt("x  =   1\n"), "x = 1\n");
    assert.equal(fmt("x = 1    # comment   text\n"), "x = 1 # comment   text\n");
  });

  test("F2: bodies, clause keywords and closers take a 2-space policy", () => {
    assert.equal(fmt("class A\ndef m\nx\nend\nend\n"),
      "class A\n  def m\n    x\n  end\nend\n");
    assert.equal(fmt("  x = 1\n    y = 2\n"), "x = 1\ny = 2\n");
    assert.equal(fmt("if a\nb\nelsif c\nd\nelse\ne\nend\n"),
      "if a\n  b\nelsif c\n  d\nelse\n  e\nend\n");
    assert.equal(fmt("def m\nx\nrescue E\ny\nensure\nz\nend\n"),
      "def m\n  x\nrescue E\n  y\nensure\n  z\nend\n");
    assert.equal(fmt("case c\nwhen 1\nd\nelse\ne\nend\n"),
      "case c\nwhen 1\n  d\nelse\n  e\nend\n");
    assert.equal(fmt("case c\nin Integer => e\nf\nend\n"),
      "case c\nin Integer => e\n  f\nend\n");
    assert.equal(fmt("begin\nb\nrescue\nr\nend\n"), "begin\n  b\nrescue\n  r\nend\n");
  });

  test("F2: do-blocks and braces indent the body and close under the opener line", () => {
    assert.equal(fmt("list.each do |v|\nv\nend\n"), "list.each do |v|\n  v\nend\n");
    assert.equal(fmt("list.map {\nv\n}\n"), "list.map {\n  v\n}\n");
  });

  test("F2: modifier forms gain nothing (they hold no body lines)", () => {
    assert.equal(fmt("x = 1 if y\nputs 2 unless z\nrun while n\n"),
      "x = 1 if y\nputs 2 unless z\nrun while n\n");
    assert.equal(fmt("def endless = 42\n"), "def endless = 42\n");
  });

  test("F2: unasserted lines - continuations, literals, heredoc bodies - stay verbatim", () => {
    // unfinished-operator continuations (no bracket) keep their column;
    // heredoc bodies keep theirs
    assert.equal(fmt("x = 1 +\n2\n"), "x = 1 +\n2\n");
    assert.equal(fmt("x = 1 +\n     2\n"), "x = 1 +\n     2\n");
    assert.equal(fmt("a = <<~H\n   body   \nH\n"), "a = <<~H\n   body   \nH\n");
  });

  test("G2: a multi-line bracket region asserts its content lines at base + 2", () => {
    // the closed region is a decided layout: contents at base + 2, a lone
    // closer at the base (rubyfmt's breakable-group rendering). A line
    // holding both content and the closer takes the CONTENT indent.
    assert.equal(fmt("x = [\n1,\n]\n"), "x = [\n  1,\n]\n");
    assert.equal(fmt("def m(a,\n     b)\nx\nend\n"), "def m(a,\n  b)\n  x\nend\n");
    assert.equal(fmt("foo(bar,\n   baz\n)\n"), "foo(bar,\n  baz\n)\n");
    assert.equal(fmt("foo(bar,\n   baz,\n   qux)\n"), "foo(bar,\n  baz,\n  qux)\n");
    // literal interiors inside a region stay verbatim (no inter-token gap);
    // the heredoc's start line participates in the region, its body and end
    // marker never do (the lexer keeps their whitespace inside tokens)
    assert.equal(fmt("x = [\n<<~H\n   body   \nH\n]\n"), "x = [\n  <<~H\n   body   \nH\n]\n");
    // a nested block inside a region keeps the AST assertions
    assert.equal(fmt("foo(\na,\nbar do\nb\nend,\n)\n"), "foo(\n  a,\n  bar do\n    b\n  end,\n)\n");
  });

  test("G3: leading-dot chains and block-parameter lists hang their lines", () => {
    // outside a bracket region, chain links anchor on the closest
    // asserted line above (the receiver line, or the closer line of a
    // multi-line receiver expression), + 2
    assert.equal(fmt("a(\n1\n)\n.b\n.c\n"), "a(\n  1\n)\n  .b\n  .c\n");
    assert.equal(fmt("m[\nx\n]\n.n\n.o\n"), "m[\n  x\n]\n  .n\n  .o\n");
    // inside a multi-line region the chain hangs off the group: base + 4
    const aref = "f(\n  1,\n  x.y[\n    :z\n  ]\n    .length\n)\n";
    assert.equal(fmt(aref), aref);
    // a chain after an unfinished-operator continuation stays verbatim
    assert.equal(fmt("x = 1 +\n2\n  .abs\n"), "x = 1 +\n2\n  .abs\n");
    // a multi-line block-parameter list: parameters at base + 4, a lone
    // closing pipe at base + 2
    assert.equal(fmt("a do |\n  x,\n  y\n|\nend\n"), "a do |\n    x,\n    y\n  |\nend\n");
    // idempotent throughout
    for (const s of ["a(\n1\n)\n.b\n.c\n", "a do |\n  x,\n  y\n|\nend\n", aref]) {
      assert.equal(fmt(fmt(s)), fmt(s));
    }
  });

  test("G4: an over-long single-line bracket group breaks at 120 columns", () => {
    const A = (n) => "a".repeat(n);
    // fits: untouched (the line is exactly at the limit: 120 columns)
    const fits = `foo(${A(115)})\n`; // foo( = 4, closer 1 => 115 + 5 = 120
    assert.equal(fmt(fits), fits);
    // overflow: newline after the opener, after every top-level comma,
    // and before the closer; content base + 2, lone closer at base
    assert.equal(
      fmt(`foo(${A(116)})\n`),
      `foo(\n  ${A(116)}\n)\n`
    );
    const twoArgs = `foo(${A(60)}, ${A(60)}) if ${A(20)}\n`;
    const broken = fmt(twoArgs);
    assert.ok(broken !== twoArgs && broken.trimEnd().split("\n").length === 4, broken);
    // nested groups: an exploding ancestor moves the child one level
    assert.equal(
      fmt(`foo(bar, baz(${A(55)}, ${A(55)})) if ${A(20)}\n`),
      `foo(\n  bar,\n  baz(\n    ${A(55)},\n    ${A(55)}\n  )\n) if ${A(20)}\n`
    );
    // never inside a string interpolation, and never through a
    // single-line string token (prism re-fuses those lines)
    const strInside = `foo("${A(118)}", ${A(30)})\n`;
    assert.equal(fmt(strInside), strInside);
    const emb = `puts "#{${A(110)}}"\n`;
    assert.equal(fmt(emb), emb);
    // an already-broken group is never rejoined (fit only breaks)
    const open = "foo(\n  1,\n  2\n)\n";
    assert.equal(fmt(open), open);
    // a block opening on the closer's line anchors OUTSIDE the closed
    // region (the completion.rb drift: a `{ |m| ... }` after `)` made
    // the second pass assert the closer line deeper than the first)
    const collect = `candidates = (${A(110)}).collect{ |m| m.to_s }\n`;
    assert.equal(fmt(collect), `candidates = (\n  ${A(110)}\n).collect{ |m| m.to_s }\n`);
    // a parenthesized block-parameter list is the G3 rule's territory,
    // never fit-broken
    const bpLong = `list.each do |(${A(52)}, ${A(52)})|\nx\nend\n`;
    assert.equal(fmt(bpLong).split("\n")[0], `list.each do |(${A(52)}, ${A(52)})|`);
    // idempotent throughout
    for (const s of [`foo(${A(116)})\n`, twoArgs, `foo(bar, baz(${A(55)}, ${A(55)})) if ${A(20)}\n`]) {
      assert.equal(fmt(fmt(s)), fmt(s));
    }
  });

  test("G4: a broken message chain shares one anchor and re-anchors its block body", () => {
    const A = (n) => "a".repeat(n);
    // rubyfmt breaks only a chain of CALLS (arguments or a block): 2+
    // top-level dots on an over-long line split before every dot, the
    // links taking the statement's column + 2.
    assert.equal(
      fmt(`result = object.method_one(${A(40)}).method_two(${A(40)}).method_three(${A(40)})\n`),
      "result = object\n" +
      `  .method_one(${A(40)})\n` +
      `  .method_two(${A(40)})\n` +
      `  .method_three(${A(40)})\n`
    );
    // safe-navigation calls chain the same way
    assert.equal(
      fmt(`value = object&.method_one(${A(50)})&.method_two(${A(50)})\n`).split("\n")[1],
      `  &.method_one(${A(50)})`
    );
    // a bare hop (`Foo.bar` attribute, or an argument-free chain link)
    // blocks the rule - the group rule owns the line instead (rubyfmt
    // probes dk4/cl9: the chain never splits)
    const attr = `def call\n  Bundler.settings.temporary(${A(105)}) do\n    x\n  end\nend\n`;
    assert.equal(fmt(attr), `def call\n  Bundler.settings.temporary(\n    ${A(105)}\n  ) do\n    x\n  end\nend\n`);
    const bare = "result = object" + Array.from({ length: 9 }, (_, i) => `.method_${i}`).join("") + "\n";
    assert.equal(fmt(bare), bare);
    // a single top-level dot gains nothing from a chain break
    assert.equal(
      fmt(`result = object.method_one(${A(112)})\n`),
      `result = object.method_one(\n  ${A(112)}\n)\n`
    );
    // a block on a chain link: the body follows the LINK (+2), the
    // closer sits under the link, and every link keeps the chain's one
    // anchor even when a `{ }` block closer or a broken argument group
    // sits on a link line (each asserted intermediate line is skipped)
    const doOnChain = `def call\n  things.sort_by { |p| some_long_expression_here(${A(90)}) }.each do |file|\n    next unless file\n  end\nend\n`;
    const settled = fmt(doOnChain);
    assert.equal(settled,
      "def call\n" +
      "  things\n" +
      `    .sort_by { |p| some_long_expression_here(\n` +
      `      ${A(90)}\n` +
      "    ) }\n" +
      "    .each do |file|\n" +
      "      next unless file\n" +
      "    end\n" +
      "end\n"
    );
    // one pass does not reach that layout (the chain split moves the
    // block's anchor line): formatSource iterates to a fixed point
    assert.notEqual(once(doOnChain), settled);
    assert.equal(fmt(settled), settled);
    // a bare hop anywhere in the chain blocks the split even when the
    // tail call's own group must break (the `.compact` link has no call)
    const sib = `separators = [File::SEPARATOR, File::ALT_SEPARATOR, File::PATH_SEPARATORS].compact.map { |sep| Regexp.escape(sep) }.join(${A(60)})\n`;
    const out = fmt(sib);
    assert.ok(out.startsWith("separators = [File::SEPARATOR") && !out.includes("\n  .compact"), out);
    assert.ok(out.includes(`.join(\n  ${A(60)}\n)`), out);
    assert.equal(fmt(out), out);
  });

  test("G4: a when-list hanging below the keyword asserts its patterns at keyword + 4", () => {
    // rubyfmt renders a broken when-list this way and never rejoins it
    assert.equal(
      fmt("case num\nwhen\n  1,\n  2\n  # a\nend\n"),
      "case num\nwhen\n    1,\n    2\n  # a\nend\n"
    );
    // conditions on the keyword line: the hang follows the source break
    assert.equal(fmt("case num\nwhen 1,\n  2\nend\n"), "case num\nwhen 1,\n    2\nend\n");
    // conditions on one line with the keyword: untouched
    assert.equal(fmt("def m\ncase num\nwhen 1, 2\nx\nend\nend\n"), "def m\n  case num\n  when 1, 2\n    x\n  end\nend\n");
  });

  test("F2: a construct anchored on a continuation line derives from the open bracket", () => {
    // the `do` sits on a continuation line; the region asserts that line
    // at base + 2, and the block's body/closer follow from it
    assert.equal(fmt("foo(bar,\nbaz) do\nx\nend\n"), "foo(bar,\n  baz) do\n    x\n  end\n");
    assert.equal(fmt("foo(bar,\nbaz) do\nx\nend\n") === fmt(fmt("foo(bar,\nbaz) do\nx\nend\n")), true);
  });

  test("F2: whole-line comments align with the next asserted line", () => {
    assert.equal(fmt("def m\n# c\nx\nend\n"), "def m\n  # c\n  x\nend\n");
    // inside a bracket region the comment takes the region's content indent
    assert.equal(fmt("foo(\n1,\n# inner\n2,\n)\n"), "foo(\n  1,\n  # inner\n  2,\n)\n");
  });

  test("a final newline is ensured", () => {
    assert.equal(fmt("x = 1"), "x = 1\n");
    assert.equal(fmt("x = 1   "), "x = 1\n");
    assert.equal(fmt("x = 1\n"), "x = 1\n");
  });

  test("blank-line runs collapse to one, drop at the file start and end", () => {
    assert.equal(fmt("x = 1\n\n\n\ny = 2\n"), "x = 1\n\ny = 2\n");
    assert.equal(fmt("x = 1\n  \n  \ny = 2\n"), "x = 1\n\ny = 2\n");
    assert.equal(fmt("\n\nx = 1\n"), "x = 1\n");
    assert.equal(fmt("x = 1\n\n\n"), "x = 1\n");
    assert.equal(fmt("x = 1\n\ny = 2\n"), "x = 1\n\ny = 2\n");
    // prism lexes the newline of an OPEN construct (its terminator needs no
    // NEWLINE token) as a blank token too: one blank line after `do |x|` is
    // one blank line, not two.
    assert.equal(fmt("foo do |x|\n\n  x\nend\n"), "foo do |x|\n\n  x\nend\n");
    assert.equal(fmt("foo do |x|\n\n\n  x\nend\n"), "foo do |x|\n\n  x\nend\n");
  });

  test("line continuations survive (their newline is a blank token too)", () => {
    // prism lexes the newline of an unfinished line (`+`) as IGNORED_NEWLINE
    // like a blank line's. The run's first newline closes the unfinished
    // line, so a blank line after it is a real blank and stays (max one).
    assert.equal(fmt("x = 1 +\n  2\n"), "x = 1 +\n  2\n");
    assert.equal(fmt("x = 1 +\n\n  2\n"), "x = 1 +\n\n  2\n");
    assert.equal(fmt("x = 1 +\n\n\n  2\n"), "x = 1 +\n\n  2\n");
  });

  test("a document that does not parse is left to the parse gate", () => {
    assert.equal(fmt("def broken(\nx  =  1\n"), "def broken(\nx  =  1\n");
    assert.equal(perform(new Document({ uri: "file:///bad.rb", source: "def x(\n" })), null);
  });

  test("empty documents answer null; a whitespace-only file empties", () => {
    assert.equal(perform(new Document({ uri: "file:///e.rb", source: "" })), null);
    // One blank run touching both the start and the end: it drops, and the
    // empty-document rule adds no final newline.
    assert.equal(fmt("\n\n"), "");
  });
});

describe("dialect content is token interior and never moves", () => {
  test("heredoc bodies and terminators are verbatim, blanks included", () => {
    const src = "a = <<~H\n  x  \n\n   y  \nH\nz = 1\n";
    assert.equal(fmt(src), src);
  });

  test("an indented heredoc terminator is verbatim", () => {
    const src = "a = <<~H\n  x\n    H\nb\n";
    assert.equal(fmt(src), src);
  });

  test("x-string and backtick bodies are verbatim", () => {
    const src = "# backtick_javascript: true\na = %x{\n  var s  = { a: 1,  b: 2 };\n  s\n}\n";
    assert.equal(fmt(src), src);
  });

  test("%w separators are WORDS_SEP tokens: verbatim", () => {
    assert.equal(fmt("a = %w[p  q   r]\n"), "a = %w[p  q   r]\n");
  });

  test("=begin blocks and comment text are verbatim", () => {
    const src = "=begin\n blk   \n=end\n# a   b\ny = 1\n";
    assert.equal(fmt(src), src);
  });

  test("the __END__ DATA section is verbatim, no final newline push", () => {
    const src = "x  =  1\n__END__\nraw   data  \n";
    assert.equal(fmt(src), "x = 1\n__END__\nraw   data  \n");
  });

  test("a BOM is kept", () => {
    assert.equal(fmt("\uFEFFx  =  1\n"), "\uFEFFx = 1\n");
  });

  test("magic comments stay put", () => {
    const src = "# frozen_string_literal: true\n# backtick_javascript: true\nx = 1\n";
    assert.equal(fmt(src), src);
  });
});

describe("the LSP request answers minimal edits", () => {
  test("edits are per-gap, not a whole-document replace", () => {
    const doc = new Document({ uri: "file:///p.rb", source: "x  =  1  \ny = 2\n" });
    const edits = perform(doc);
    assert.equal(edits.length, 3); // "= " collapses, "= " collapses, EOL strip
    assert.deepEqual(edits[0], {
      range: { start: { line: 0, character: 1 }, end: { line: 0, character: 3 } },
      newText: " ",
    });
    assert.deepEqual(edits[2].range,
      { start: { line: 0, character: 7 }, end: { line: 0, character: 9 } });
    assert.equal(edits[2].newText, "");
  });

  test("applying the edits yields the formatted source", () => {
    const source = "x = 1\n\n\n\ny  =  2\n";
    const doc = new Document({ uri: "file:///p.rb", source });
    const edits = perform(doc);
    let out = source;
    for (const e of [...edits].reverse()) {
      const before = doc.parse().offsetFor(e.range.start.line, e.range.start.character);
      const after = doc.parse().offsetFor(e.range.end.line, e.range.end.character);
      out = out.slice(0, before) + e.newText + out.slice(after);
    }
    assert.equal(out, fmt(source));
    assert.equal(out, "x = 1\n\ny = 2\n");
  });

  test("an unsettled first pass still applies: one whole-document edit at the fixed text", () => {
    // A chain break moves the anchor line of the block under it, so the
    // first layout is not a fixed point; perform() must not answer the
    // stale minimal list but one edit carrying the settled text.
    const A = (n) => "a".repeat(n);
    const source = `def call\n  things.sort_by { |p| some_long_expression_here(${A(90)}) }.each do |file|\n    next unless file\n  end\nend\n`;
    const doc = new Document({ uri: "file:///p.rb", source });
    const edits = perform(doc);
    assert.equal(edits.length, 1);
    assert.deepEqual(edits[0].range,
      { start: { line: 0, character: 0 }, end: { line: 5, character: 0 } });
    assert.equal(edits[0].newText, fmt(source));
  });

  test("an already-formatted document answers null (no empty edit churn)", () => {
    const formatted = fmt("x = 1\n\ny  =  2\n\n\nz = 3\n");
    const edits = perform(new Document({ uri: "file:///p.rb", source: formatted }));
    assert.equal(edits, null);
  });
});

describe("G5: request options steer the indent step, tab shape and width", () => {
  test("tabSize sets the indent step: one step per nesting level", () => {
    const src = "class A\n  def b\n    c\n  end\nend\n";
    assert.equal(fmt(src), src); // the default tabSize 2: already right
    assert.equal(fmt(src, { tabSize: 4 }),
      "class A\n    def b\n        c\n    end\nend\n");
    // Hangs move with it: a when-list pattern line sits two steps below
    // the keyword, the branch body one step below the case.
    assert.equal(fmt("case x\nwhen a,\n  b\n  c\nend\n", { tabSize: 4 }),
      "case x\nwhen a,\n        b\n    c\nend\n");
  });

  test("insertSpaces: false renders asserted indents as tabs, a fixed point", () => {
    const src = "class A\n  def b\n    c\n  end\nend\n";
    const out = fmt(src, { insertSpaces: false });
    assert.equal(out, "class A\n\tdef b\n\t\tc\n\tend\nend\n");
    assert.equal(fmt(out, { insertSpaces: false }), out);
    // A tab measures as tabSize columns, so the tab-rendered document is
    // already right at any step.
    assert.equal(fmt(out, { insertSpaces: false, tabSize: 4 }), out);
  });

  test("lineWidth moves the fit threshold for groups and chains", () => {
    const call = "short_call(alpha_value, beta_value, gamma_value_x)\n"; // 50 cols
    assert.equal(fmt(call), call); // default 120: the line fits
    assert.equal(fmt(call, { lineWidth: 40 }),
      "short_call(\n  alpha_value,\n  beta_value,\n  gamma_value_x\n)\n");
    assert.equal(fmt(call, { lineWidth: 40, tabSize: 4 }),
      "short_call(\n    alpha_value,\n    beta_value,\n    gamma_value_x\n)\n");
    const chain = "obj.method_one(argument).method_two(argument).method_three(argument)\n"; // 67
    assert.equal(fmt(chain), chain);
    // rubyfmt puts the bare receiver on its own line and breaks before
    // every top-level dot of the chain.
    assert.equal(fmt(chain, { lineWidth: 60 }),
      "obj\n  .method_one(argument)\n  .method_two(argument)\n  .method_three(argument)\n");
    assert.equal(fmt(chain, { lineWidth: 60, tabSize: 4 }),
      "obj\n    .method_one(argument)\n    .method_two(argument)\n    .method_three(argument)\n");
  });

  test("perform(document, options) threads the options into the edits", () => {
    const doc = new Document({ uri: "file:///g5.rb", source: "class A\n  def b\n  end\nend\n" });
    const edits = perform(doc, { tabSize: 4 });
    assert.deepEqual(edits, [
      { range: { start: { line: 1, character: 0 }, end: { line: 1, character: 2 } },
        newText: "    " },
      { range: { start: { line: 2, character: 0 }, end: { line: 2, character: 2 } },
        newText: "    " },
    ]);
  });
});

describe("the corpus gate: formatting Opal's own Ruby never changes a program", () => {
  const BLANK = "PM_TOKEN_IGNORED_NEWLINE";

  const tokens = (src) => parseWithMetadata(src, null, true).tokens
    .filter((t) => t.type !== "PM_TOKEN_EOF")
    .sort((a, b) => a.start - b.start)
    .map((t) => [t.type, src.slice(t.start, t.end)]);

  // The gate: code tokens survive. IGNORED_NEWLINE tokens (blank lines
  // and open-construct terminators) are pure line structure - the
  // blank-run policy in layout() moves them and the unit tests pin that
  // policy. NEWLINE tokens must match too, with two documented
  // exceptions: the final-newline rule adds one when the source lacks it
  // (a promise), and the G4 fit rule inserts one inside a bracket group
  // that must break (always between two tokens of ONE statement - the
  // statement-count guard below is what pins that down). As a backstop,
  // the total number of StatementsNode entries in the AST must match:
  // fusing two statements with a removed newline (or splitting one)
  // changes it, and no legal whitespace edit can. The same exception
  // covers a G4 chain break (newline before a top-level dot).
  const meaningful = (src) => tokens(src)
    .filter(([t]) => t !== BLANK)
    .map(([t, x]) => `${t}\u0000${x}`).join("\u0001");

  const countStatements = (src) => {
    let n = 0;
    const walk = (x) => {
      if (Array.isArray(x)) {
        for (const e of x) walk(e);
        return;
      }
      if (x == null || typeof x !== "object") return;
      if (x.type === "StatementsNode") n += x.body?.length ?? 0;
      for (const [k, v] of Object.entries(x)) {
        if (v && typeof v === "object" && !k.endsWith("_loc")) walk(v);
      }
    };
    walk(parseWithMetadata(src, null, false).ast);
    return n;
  };

  // NEWLINE-token differences that must be tolerated: count only, on the
  // newline-filtered code sequence (types+texts, which never changes -
  // that check runs separately and strictly).
  const codeOnly = (src) => tokens(src)
    .filter(([t]) => t !== BLANK && t !== "PM_TOKEN_NEWLINE")
    .map(([t, x]) => `${t}\u0000${x}`).join("\u0001");

  const files = [];
  const walk = (dir) => {
    for (const e of readdirSync(dir)) {
      const p = join(dir, e);
      if (statSync(p).isDirectory()) walk(p);
      else if (e.endsWith(".rb")) files.push(p);
    }
  };
  for (const d of ["opal/corelib", "opal/runtime", "opal", "stdlib"]) walk(d);

  test("every repository Ruby file survives formatting unchanged in tokens", () => {
    let changed = 0;
    const failures = [];
    for (const f of files) {
      const src = readFileSync(f, "utf8");
      const out = fmt(src);
      if (out === src) continue;
      changed++;
      if (parseWithMetadata(out).errors.length > 0) {
        failures.push(`${f}: formatting introduced a parse error`);
        continue;
      }
      const a = codeOnly(src);
      const b = codeOnly(out);
      if (a !== b) failures.push(`${f}: the token sequence changed`);
      // Statement terminators must survive: never fewer NEWLINE tokens
      // out than in, and the AST's statement structure is identical.
      const nl = (s) => tokens(s).filter(([t]) => t === "PM_TOKEN_NEWLINE").length;
      if (nl(out) < nl(src)) failures.push(`${f}: a statement separator was removed`);
      if (countStatements(src) !== countStatements(out)) {
        failures.push(`${f}: the statement structure changed`);
      }
      if (fmt(out) !== out) failures.push(`${f}: not idempotent`);
    }
    assert.deepEqual(failures, []);
    assert.ok(changed > 100, `expected the corpus to exercise the formatter, saw ${changed} changed`);
  });
});
