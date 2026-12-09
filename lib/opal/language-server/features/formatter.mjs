// The builtin textDocument/formatting layouter (VSFORMAT.md §5 option C,
// stages F1+F2; the delegation seam stays features/formatting.mjs,
// docs/LSP.md §9 P7). It edits whitespace only: the document is lexed to
// Opal-parser tokens (sorted by offset - prism's lex order emits heredoc
// bodies before the invocation line's tokens, VSFORMAT.md §4) and only the
// inter-token gaps, blank-line runs and line-leading indents are
// rewritten. Tokens themselves emit verbatim, so x-string and regexp
// bodies, %w separators (WORDS_SEP tokens), heredoc bodies, comment text
// and the __END__ DATA section - all token interiors - can never change,
// which is the dialect-safety promise. A document that does not parse, or
// has no tokens, answers null (the parse gate owns broken files;
// formatting must not reflow what it flagged).
//
// Policies: same-line whitespace runs collapse to one space; end-of-line
// whitespace is stripped (a CRLF's \r belongs to the newline and stays);
// runs of blank-line tokens collapse to one blank line, dropping at the
// file start and end; the document gets a final newline unless it is
// empty or ends inside __END__. F2 adds the AST-driven indent policy
// (computeIndents): each construct's body, closing keywords and clause
// keywords get fixed 2-space assertions, and only lines an assertion
// reaches are rewritten - continuation lines and heredoc/x-string interior
// lines are never asserted, so their layout stays verbatim.
import { parseWithMetadata } from "../../parser/index.mjs";
import { walk } from "../node.mjs";

const BLANK_TOKEN = "PM_TOKEN_IGNORED_NEWLINE";
const NEWLINE_TOKENS = new Set(["PM_TOKEN_NEWLINE", BLANK_TOKEN]);

// Horizontal whitespace only (Ruby counts \f and \v as horizontal too).
const HORIZONTAL = /^[ \t\f\v]*$/;
// Pure whitespace, newlines included.
const BLANKISH = /^[ \t\f\v\r\n]*$/;

// The formatted text of a whole source string (specs and callers outside
// the server; the server uses perform() and answers TextEdits). Returns
// the source unchanged when layout() refuses (parse errors, no tokens).
export function formatSource(source) {
  const ops = layout(source);
  if (ops === null || ops.length === 0) return source;
  let out = "";
  let cursor = 0;
  for (const op of ops) {
    out += source.slice(cursor, op.start) + op.text;
    cursor = op.end;
  }
  return out + source.slice(cursor);
}

// TextEdits for the LSP request, or null when there is nothing to change
// (or the source is refused). Positions come from the Document's memoized
// parse; offsets and the edit ranges are both UTF-16 code-unit indices.
export function perform(document) {
  const ops = layout(document.source);
  if (ops === null || ops.length === 0) return null;
  const result = document.parse();
  return ops.map((op) => ({
    range: { start: result.position(op.start), end: result.position(op.end) },
    newText: op.text,
  }));
}

// The layout pass: a sorted, non-overlapping list of {start, end, text}
// replacements over `source`, or null when the source is refused.
export function layout(source) {
  if (source === "") return null;
  const env = parseWithMetadata(source, null, true);
  if (env.errors.length > 0) return null;

  const toks = env.tokens.filter((t) => t.type !== "PM_TOKEN_EOF")
    .sort((a, b) => a.start - b.start);
  if (toks.length === 0) return null; // whitespace/BOM-only document

  const ops = [];
  const push = (start, end, text) => {
    if (source.slice(start, end) !== text) ops.push({ start, end, text });
  };

  // F2: line -> column count for every line an indent assertion reaches.
  const indents = computeIndents(env, toks, source);
  const lineStarts = env.offsets;
  const lineOf = (offset) => {
    let lo = 0;
    let hi = lineStarts.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (lineStarts[mid] <= offset) lo = mid;
      else hi = mid - 1;
    }
    return lo;
  };

  // Gap rewrite, plus blank-line runs (runs of consecutive BLANK_TOKENs,
  // which is how prism lexes blank lines, VSFORMAT.md §7 F1 note).
  let heredoc = 0;
  let cursor = 0;
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i];
    const gap = source.slice(cursor, t.start);
    const prev = toks[i - 1] ?? null;
    if (heredoc === 0) pushGap(push, source, cursor, t, gap, prev, indents, lineOf);
    if (t.type === "PM_TOKEN_HEREDOC_START") heredoc += 1;
    else if (t.type === "PM_TOKEN_HEREDOC_END") heredoc = Math.max(0, heredoc - 1);
    cursor = t.end;
  }

  // Blank-line runs: maximal runs of consecutive blank tokens with only
  // whitespace between them. Blank lines = the run's newline count minus
  // one: the first newline closes the previous line whether it sits in the
  // run (a NEWLINE token, or an IGNORED_NEWLINE terminator - prism picks
  // by lex state) or was consumed by a COMMENT token's span. A comment
  // line's own newline lives inside the COMMENT token, so it closes that
  // line from outside the run (comment tokens carry through as line
  // closers). Interior runs keep at most one blank line; a run touching
  // the file start or end drops entirely.
  let i = 0;
  while (i < toks.length) {
    if (toks[i].type !== BLANK_TOKEN) { i++; continue; }
    let j = i;
    while (j + 1 < toks.length && toks[j + 1].type === BLANK_TOKEN &&
      BLANKISH.test(source.slice(toks[j].end, toks[j + 1].start))) j++;
    const atStart = toks.slice(0, i).every((t) => t.type === BLANK_TOKEN);
    const atEnd = toks.slice(j + 1).every((t) => t.type === BLANK_TOKEN);
    const prev = toks[i - 1] ?? null;
    // A line is closed by a NEWLINE token, by a blank token in the run
    // itself (prism lexes an open construct's terminator - after `do |x|`,
    // a trailing operator, a comment line - as IGNORED_NEWLINE), or by a
    // COMMENT token whose span ends in its newline. A NEWLINE token that
    // sits between two comment tokens (a `#`-then-`(` lex) is just a
    // separator: its line was already closed, so it counts as a blank.
    const prevClosesLine = prev === null || prev.type === "PM_TOKEN_COMMENT" ||
      (NEWLINE_TOKENS.has(prev.type) && !(prev.type === "PM_TOKEN_NEWLINE" &&
        toks[i - 2] != null && toks[i - 2].type === "PM_TOKEN_COMMENT"));
    const lines = source.slice(toks[i].start, toks[j].end).split("\n").length - 1;
    // When the run's own first newline is what closes the previous line
    // (open construct, unfinished expression), it is not a blank line.
    const blanks = Math.max(lines - (prevClosesLine ? 0 : 1), 0);
    const total = j - i + 1;
    // Keep the terminator (when it is a run token) plus at most one blank.
    const keep = atStart || atEnd ? 0 :
      Math.min(total, (prevClosesLine ? 0 : 1) + Math.min(blanks, 1));
    for (let k = i + keep; k <= j; k++) push(toks[k].start, toks[k].end, "");
    i = j + 1;
  }

  // Final newline, except for documents whose last token is __END__ (the
  // token spans the DATA section to EOF) - the tail gap itself is also
  // whitespace-trimmed.
  const last = toks[toks.length - 1];
  if (last.type !== "PM_TOKEN___END__") {
    const tail = source.slice(cursor);
    if (BLANKISH.test(tail)) {
      // A newline counts as present when the tokens end with one - a
      // space-only line after the last newline must not add a second.
      const text = /[\r\n]$/.test(source.slice(0, cursor)) ? "" : "\n";
      push(cursor, source.length, text);
    }
  }

  return mergeOps(ops);
}

// The desired text of one inter-token whitespace gap.
function pushGap(push, source, start, tok, gap, prev, indents, lineOf) {
  const end = tok.start;
  if (!BLANKISH.test(gap)) return; // BOM, continuation backslash: verbatim
  if (NEWLINE_TOKENS.has(tok.type)) {
    // End-of-line whitespace: strip, but the \r of a CRLF belongs to the
    // newline character and stays.
    push(start, end, /\r+$/.exec(gap)?.[0] ?? "");
  } else if (/[\r\n]/.test(gap)) {
    // A newline inside a gap without a newline token (multi-line percent
    // literal content, heredoc-adjacent): verbatim.
  } else if (prev === null || source.charCodeAt(prev.end - 1) === 10) {
    // Line-leading whitespace: the F2 indent assertion when one reaches
    // this line, verbatim otherwise (continuation lines, heredoc bodies).
    const indent = indents.get(lineOf(tok.start));
    if (indent !== undefined) push(start, end, " ".repeat(indent));
  } else if (HORIZONTAL.test(gap)) {
    if (gap !== "") push(start, end, " "); // empty same-line gap: tokens stay tight
  }
}

// The F2 indent policy (VSFORMAT.md §7): one AST walk asserts the lines
// that start a statement or hold a construct's closing/clause keyword, at
// two spaces per nesting level - the repository's own .rubocop.yml style
// (RuboCop stays the contributor-flow authority; no promise to match it
// beyond the basics). Only asserted lines are rewritten: continuations,
// heredoc and literal interior lines never gain an assertion, so their
// layout stays verbatim. First assertion wins; the walk is pre-order, so
// an enclosing statement's line beats an inner construct's end landing on
// it, and a construct anchored on an unasserted line (`foo(\n  bar) do`)
// anchors on the line's continuation indent (the enclosing bracket's or
// unfinished-operator's line + 2), not on the drifted column.
function computeIndents(env, toks, source) {
  const lineStarts = env.offsets;
  const lineOf = (offset) => {
    let lo = 0;
    let hi = lineStarts.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (lineStarts[mid] <= offset) lo = mid;
      else hi = mid - 1;
    }
    return lo;
  };

  const indents = new Map(); // line -> column count
  const assertLoc = (loc, cols) => {
    if (loc == null) return;
    const line = lineOf(loc.start);
    if (!indents.has(line)) indents.set(line, cols);
  };

  // Continuation anchors (F2): a construct anchored on a continuation line
  // (`foo(bar,\n  baz) do`) must derive its body/closer indent from the
  // line's *policy* indent, not its current column - or unaligned input
  // feeds its own drift back in. ContIndent(line) = the innermost bracket
  // opened on an earlier line that still encloses this line, or the last
  // unfinished line (trailing operator/comma), + 2; it recurses to earlier
  // lines only, so it terminates, and it is never an assertion - the
  // continuation lines themselves stay verbatim.
  const OPENER_TOKENS = new Set(["PM_TOKEN_PARENTHESIS_LEFT", "PM_TOKEN_BRACKET_LEFT",
    "PM_TOKEN_BRACKET_LEFT_ARRAY", "PM_TOKEN_BRACE_LEFT", "PM_TOKEN_LAMBDA_BEGIN",
    "PM_TOKEN_EMBEXPR_BEGIN"]);
  const CLOSER_TOKENS = new Set(["PM_TOKEN_PARENTHESIS_RIGHT", "PM_TOKEN_BRACKET_RIGHT",
    "PM_TOKEN_BRACE_RIGHT", "PM_TOKEN_EMBEXPR_END"]);
  // Unfinished-expression tails (trailing operators, commas, separators).
  const CONT_TAIL = /^(PM_TOKEN_(COMMA|EQUAL|PLUS|MINUS|STAR|STAR_STAR|SLASH|PERCENT|AMPERSAND|AMPERSAND_AMPERSAND|AMPERSAND_DOT|PIPE|PIPE_PIPE|CARET|TILDE|BANG|LESS|LESS_LESS|LESS_EQUAL|SPACESHIP|EQUAL_EQUAL|EQUAL_EQUAL_EQUAL|GREATER|GREATER_GREATER|GREATER_EQUAL|MATCH|NOT_EQUAL|NOT_EQUAL_TILDE|EQUAL_TILDE|QUESTION|COLON|COLON_COLON|DOT_DOT|DOT_DOT_DOT|PLUS_EQUAL|MINUS_EQUAL|STAR_EQUAL|SLASH_EQUAL|PERCENT_EQUAL|STAR_STAR_EQUAL|AMPERSAND_EQUAL|PIPE_EQUAL|CARET_EQUAL|LESS_LESS_EQUAL|GREATER_GREATER_EQUAL|AND|OR|OP_EQUAL|OP_AREF|OP_ASET))$/;
  const lineOfTok = (t) => lineOf(t.start);
  // Innermost open bracket at each line's start, and the first/last CODE
  // token per line (newline-family, blank and comment tokens do not count).
  const bracketOpener = new Map();
  const lastTokenOfLine = new Map();
  const firstCodeTokenOfLine = new Map();
  {
    const stack = [];
    let heredoc = 0;
    for (const t of toks) {
      if (t.type === "PM_TOKEN_HEREDOC_START") heredoc += 1;
      else if (t.type === "PM_TOKEN_HEREDOC_END") heredoc = Math.max(0, heredoc - 1);
      if (heredoc > 0 && t.type !== "PM_TOKEN_HEREDOC_START") continue;
      const l = lineOfTok(t);
      const code = !NEWLINE_TOKENS.has(t.type) && t.type !== "PM_TOKEN_COMMENT" &&
        t.type !== "PM_TOKEN___END__";
      if (code) {
        if (!firstCodeTokenOfLine.has(l)) {
          firstCodeTokenOfLine.set(l, t);
          if (stack.length > 0) bracketOpener.set(l, stack[stack.length - 1]);
        }
        lastTokenOfLine.set(l, t);
      }
      if (OPENER_TOKENS.has(t.type)) stack.push(l);
      else if (CLOSER_TOKENS.has(t.type)) {
        while (stack.length > 0 && stack[stack.length - 1] >= l) stack.pop();
      }
    }
  }
  const contMemo = new Map();
  const contIndent = (line) => {
    if (contMemo.has(line)) return contMemo.get(line);
    let v;
    const opener = bracketOpener.get(line);
    if (opener !== undefined && opener < line) {
      v = (indents.get(opener) ?? contIndent(opener)) + 2;
    } else {
      for (let l = line - 1; l >= 0; l--) {
        const prev = lastTokenOfLine.get(l);
        if (prev === undefined) continue; // blanks
        if (CONT_TAIL.test(prev.type)) v = (indents.get(l) ?? contIndent(l)) + 2;
        break; // only the immediately preceding code line matters
      }
    }
    contMemo.set(line, v);
    return v;
  };
  const baseOfLoc = (loc) => {
    const line = lineOf(loc.start);
    const a = indents.get(line);
    if (a !== undefined) return a;
    const cont = contIndent(line);
    if (cont !== undefined) return cont;
    let i = lineStarts[line];
    let cols = 0;
    while (i < source.length && (source[i] === " " || source[i] === "\t")) {
      cols += source[i] === " " ? 1 : 4;
      i++;
    }
    return cols;
  };
  const assertStmts = (stmts, cols) => {
    if (stmts == null) return;
    if (stmts.type === "StatementsNode") {
      for (const s of stmts.body ?? []) assertLoc(s.location, cols);
    } else {
      assertLoc(stmts.location, cols);
    }
  };
  // Bodies with rescue/else/ensure clauses (def/class/module/begin): the
  // clause keywords sit at the construct's indent, their bodies + 2.
  const clauseChain = (node, base) => {
    assertStmts(node.statements, base + 2);
    for (let r = node.rescue_clause; r != null; r = r.subsequent) {
      assertLoc(r.keyword_loc, base);
      assertStmts(r.statements, base + 2);
    }
    if (node.else_clause != null) {
      assertLoc(node.else_clause.else_keyword_loc, base);
      assertStmts(node.else_clause.statements, base + 2);
    }
    if (node.ensure_clause != null) {
      assertLoc(node.ensure_clause.ensure_keyword_loc, base);
      assertStmts(node.ensure_clause.statements, base + 2);
    }
  };
  const bodyOf = (node, base) => {
    const body = node.body;
    if (body == null) return;
    if (body.type === "BeginNode" &&
      (body.rescue_clause != null || body.else_clause != null || body.ensure_clause != null)) {
      clauseChain(body, base);
    } else {
      assertStmts(body, base + 2);
    }
  };

  // Top-level statements at column 0.
  assertStmts(env.ast.statements, 0);

  walk(env.ast, (node) => {
    switch (node.type) {
      case "IfNode": {
        if (node.end_keyword_loc == null) break; // modifier `x if y`
        const base = baseOfLoc(node.if_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        assertStmts(node.statements, base + 2);
        const sub = node.subsequent;
        if (sub != null) {
          if (sub.type === "IfNode") {
            assertLoc(sub.if_keyword_loc, base); // `elsif` line
          } else {
            assertLoc(sub.else_keyword_loc, base);
            assertStmts(sub.statements, base + 2);
          }
        }
        break;
      }
      case "WhileNode":
      case "UntilNode":
      case "UnlessNode": {
        if (node.end_keyword_loc == null) break; // modifier
        const kw = node.while_keyword_loc ?? node.until_keyword_loc ?? node.unless_keyword_loc;
        const base = baseOfLoc(kw);
        assertLoc(node.end_keyword_loc, base);
        assertStmts(node.statements, base + 2);
        const sub = node.subsequent; // `unless ... else`
        if (sub != null) {
          assertLoc(sub.else_keyword_loc, base);
          assertStmts(sub.statements, base + 2);
        }
        break;
      }
      case "ForNode": {
        const base = baseOfLoc(node.for_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        assertStmts(node.statements, base + 2);
        break;
      }
      case "CaseNode": {
        const base = baseOfLoc(node.case_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        for (const w of node.conditions ?? []) {
          assertLoc(w.when_keyword_loc, base);
          assertStmts(w.statements, base + 2);
        }
        if (node.else_clause != null) {
          assertLoc(node.else_clause.else_keyword_loc, base);
          assertStmts(node.else_clause.statements, base + 2);
        }
        break;
      }
      case "CaseMatchNode": {
        const base = baseOfLoc(node.case_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        for (const p of node.conditions ?? []) {
          assertLoc(p.in_keyword_loc, base);
          assertStmts(p.statements, base + 2);
        }
        if (node.else_clause != null) {
          assertLoc(node.else_clause.else_keyword_loc, base);
          assertStmts(node.else_clause.statements, base + 2);
        }
        break;
      }
      case "DefNode": {
        if (node.end_keyword_loc == null) break; // endless `def x = 1`
        const base = baseOfLoc(node.def_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        bodyOf(node, base);
        break;
      }
      case "ClassNode":
      case "SingletonClassNode": {
        const base = baseOfLoc(node.class_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        bodyOf(node, base);
        break;
      }
      case "ModuleNode": {
        const base = baseOfLoc(node.module_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        bodyOf(node, base);
        break;
      }
      case "BeginNode": {
        // `begin ... end` statements; the def/class body wrappers have no
        // begin keyword and were asserted by their construct already.
        if (node.begin_keyword_loc == null || node.end_keyword_loc == null) break;
        const base = baseOfLoc(node.begin_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        clauseChain(node, base);
        break;
      }
      case "BlockNode":
      case "LambdaNode": {
        // `do end` and `{ }` (blocks and lambdas alike): body + 2, the
        // closing keyword under the line the opener sits on.
        const base = baseOfLoc(node.opening_loc);
        assertLoc(node.closing_loc, base);
        bodyOf(node, base);
        break;
      }
      default:
    }
  });

  // Whole-line comments take the indent of the next asserted line when
  // nothing unasserted (a continuation) stands between them. `=begin`
  // blocks stay verbatim (the whole region is one token anyway, and its
  // markers must keep their column).
  const firstAnyTokenOfLine = new Map();
  for (const t of toks) {
    if (t.type === BLANK_TOKEN) continue; // blank/continuation newlines are not code lines
    const l = lineOf(t.start);
    if (!firstAnyTokenOfLine.has(l)) firstAnyTokenOfLine.set(l, t);
  }
  const ownCommentLine = (l) => {
    const t = firstAnyTokenOfLine.get(l);
    return t !== undefined && t.type === "PM_TOKEN_COMMENT";
  };
  for (const c of env.comments ?? []) {
    if (source.startsWith("=begin", c.start)) continue;
    const line = lineOf(c.start);
    if (!ownCommentLine(line) || firstAnyTokenOfLine.get(line).start !== c.start) continue;
    // Pass over blanks and other comment lines; stop at the first line
    // that has an assertion (adopt it) or unasserted code (keep verbatim).
    let l = line + 1;
    while (l < lineStarts.length && !indents.has(l) &&
      (!firstAnyTokenOfLine.has(l) || ownCommentLine(l))) l++;
    if (indents.has(l) && !indents.has(line)) indents.set(line, indents.get(l));
  }

  return indents;
}

// Sort and coalesce the replacements into a minimal, non-overlapping list.
function mergeOps(ops) {
  ops.sort((a, b) => a.start - b.start || a.end - b.end);
  const merged = [];
  for (const op of ops) {
    const last = merged[merged.length - 1];
    if (last && op.start <= last.end) {
      last.end = Math.max(last.end, op.end);
      last.text += op.text;
    } else {
      merged.push({ ...op });
    }
  }
  return merged;
}
