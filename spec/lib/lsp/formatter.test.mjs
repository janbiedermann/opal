// The builtin formatting layouter (VSFORMAT.md §5 C, F1): the unit
// semantics of the token-model layouter, the LSP edit shape, and the
// corpus gate - formatting this repository's own Ruby trees must never
// change a program (the token sequence survives up to the blank-run
// policy), must not create parse errors, and must be idempotent. The
// same "the repository is the corpus" pattern as xstring_lint.test.mjs.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { parseWithMetadata } from "../../../lib/opal/parser/index.mjs";
import { formatSource, perform } from "../../../lib/opal/language-server/features/formatter.mjs";
import { Document } from "../../../lib/opal/language-server/document.mjs";

const fmt = (source) => formatSource(source);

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

  test("line-leading indent is F2's territory: kept verbatim", () => {
    assert.equal(fmt("def m\n      x\n    end\n"), "def m\n      x\n    end\n");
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
  });

  test("line continuations survive (their newline is a blank token too)", () => {
    assert.equal(fmt("x = 1 +\n  2\n"), "x = 1 +\n  2\n");
    assert.equal(fmt("x = 1 +\n\n  2\n"), "x = 1 +\n  2\n");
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

  test("an already-formatted document answers null (no empty edit churn)", () => {
    const formatted = fmt("x = 1\n\ny  =  2\n\n\nz = 3\n");
    const edits = perform(new Document({ uri: "file:///p.rb", source: formatted }));
    assert.equal(edits, null);
  });
});

describe("the corpus gate: formatting Opal's own Ruby never changes a program", () => {
  const BLANK = "PM_TOKEN_IGNORED_NEWLINE";

  const tokens = (src) => parseWithMetadata(src, null, true).tokens
    .filter((t) => t.type !== "PM_TOKEN_EOF")
    .sort((a, b) => a.start - b.start)
    .map((t) => [t.type, src.slice(t.start, t.end)]);

  // The blank-run policy applied to a token sequence: interior runs of
  // blank tokens collapse to one, leading/trailing runs drop.
  const withPolicy = (ts) => {
    const out = [];
    for (let i = 0; i < ts.length; i++) {
      if (ts[i][0] !== BLANK) { out.push(ts[i]); continue; }
      let j = i;
      while (j + 1 < ts.length && ts[j + 1][0] === BLANK) j++;
      if (i > 0 && j + 1 < ts.length) out.push(ts[i]);
      i = j;
    }
    return out;
  };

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
      const a = withPolicy(tokens(src)).map(([t, x]) => `${t}\u0000${x}`).join("\u0001");
      const b = tokens(out).map(([t, x]) => `${t}\u0000${x}`).join("\u0001");
      if (a !== b) failures.push(`${f}: the token sequence changed`);
      if (fmt(out) !== out) failures.push(`${f}: not idempotent`);
    }
    assert.deepEqual(failures, []);
    assert.ok(changed > 100, `expected the corpus to exercise the formatter, saw ${changed} changed`);
  });
});
