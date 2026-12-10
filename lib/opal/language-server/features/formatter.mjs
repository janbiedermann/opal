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
// keywords get indent-step assertions (one step per nesting level; G5
// parameterizes the step and the fit width through the LSP
// FormattingOptions - tabSize/insertSpaces plus a lineWidth), and only
// lines an assertion reaches are rewritten - continuation lines and
// heredoc/x-string interior lines are never asserted, so their layout
// stays verbatim.
import { parseWithMetadata } from "../../parser/index.mjs";
import { walk } from "../node.mjs";
import { bodyFormatOps } from "./xstring_format.mjs";

const BLANK_TOKEN = "PM_TOKEN_IGNORED_NEWLINE";
const NEWLINE_TOKENS = new Set(["PM_TOKEN_NEWLINE", BLANK_TOKEN]);

// Horizontal whitespace only (Ruby counts \f and \v as horizontal too).
const HORIZONTAL = /^[ \t\f\v]*$/;
// Pure whitespace, newlines included.
const BLANKISH = /^[ \t\f\v\r\n]*$/;

// G5 layout options (VSFORMAT.md): `tabSize` and `insertSpaces` arrive
// with the LSP FormattingOptions; `lineWidth` is the fit threshold - a
// non-standard FormattingOptions property, or the server's
// `formatterWidth` (initializationOptions / OPAL_LSP_FORMAT_WIDTH). The
// indent model stays in COLUMNS: one nesting level = tabSize columns, a
// hang = two levels. With insertSpaces: false an asserted indent renders
// as tabs (one per step, spaces for any remainder), and a tab counts as
// tabSize columns in EVERY width measure - so a tab-indented document is
// a fixed point under the next pass. Inter-token gaps stay one space:
// tabs are an indent device, not an alignment one.
function normalizeOptions(options) {
  const tabSize = Number.isInteger(options?.tabSize) && options.tabSize > 0
    ? options.tabSize : 2;
  const lineWidth = Number.isInteger(options?.lineWidth) && options.lineWidth > 0
    ? options.lineWidth : 120;
  return { tabSize, insertSpaces: options?.insertSpaces !== false, lineWidth };
}

// Render an asserted column count as indent whitespace under the options.
function indentText(cols, opts) {
  if (opts.insertSpaces) return " ".repeat(cols);
  return "\t".repeat(Math.floor(cols / opts.tabSize)) + " ".repeat(cols % opts.tabSize);
}

// The formatted text of a whole source string (specs and callers outside
// the server; the server uses perform() and answers TextEdits). Returns
// the source unchanged when layout() refuses (parse errors, no tokens).
// A single layout pass can leave its own output unfixed: a G4 chain
// break splits the line a block was anchored on, and the next pass
// re-anchors the block body under the new chain links. layout() is
// whitespace-only and its breaks never rejoin, so iterating to a
// fixed point (a small budget suffices) makes the answer idempotent by
// construction.
export function formatSource(source, options) {
  const opts = normalizeOptions(options);
  let cur = source;
  for (let pass = 0; pass < 4; pass++) {
    const next = applyLayout(cur, layout(cur, opts));
    if (next === cur) break;
    cur = next;
  }
  return cur;
}

function applyLayout(source, ops) {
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
// One pass suffices for a source whose layout is already a fixed point
// (the common case, and every idempotent document); when the first
// pass's output would move again, the settled text goes out as a single
// whole-document edit rather than a stale minimal list.
export function perform(document, options) {
  const opts = normalizeOptions(options);
  const source = document.source;
  const ops = layout(source, opts);
  if (ops === null || ops.length === 0) return null;
  const text1 = applyLayout(source, ops);
  const ops2 = layout(text1, opts);
  const result = document.parse();
  if (ops2 === null || ops2.length === 0) {
    return ops.map((op) => ({
      range: { start: result.position(op.start), end: result.position(op.end) },
      newText: op.text,
    }));
  }
  // Not a fixed point: continue the iteration from text1 (a restart
  // through formatSource would pay both layouts over again) and answer
  // one whole-document edit with the settled text - the same sequence
  // formatSource would produce, same 4-pass budget.
  let cur = applyLayout(text1, ops2);
  for (let pass = 2; pass < 4; pass++) {
    const next = applyLayout(cur, layout(cur, opts));
    if (next === cur) break;
    cur = next;
  }
  return [{
    range: { start: { line: 0, character: 0 }, end: result.position(source.length) },
    newText: cur,
  }];
}

// The layout pass: a sorted, non-overlapping list of {start, end, text}
// replacements over `source`, or null when the source is refused.
export function layout(source, options) {
  if (source === "") return null;
  const opts = normalizeOptions(options);
  const env = parseWithMetadata(source, null, true);
  if (env.errors.length > 0) return null;

  const toks = env.tokens.filter((t) => t.type !== "PM_TOKEN_EOF")
    .sort((a, b) => a.start - b.start);
  if (toks.length === 0) return null; // whitespace/BOM-only document

  const ops = [];
  const push = (start, end, text) => {
    if (source.slice(start, end) !== text) ops.push({ start, end, text });
  };

  // G1: per-token spacing sets (token part), then F2's line -> column
  // assertions; computeIndents' single AST walk stamps the spacing
  // sets' AST-decided entries too, so one tree traversal serves both.
  const policies = gapTokenPolicies(toks);
  const indents = computeIndents(env, toks, source, opts, policies);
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

  // G4: rubyfmt's fit rule (render_queue_writer.rs): a bracket group
  // renders on one line unless the line would exceed the lineWidth
  // (120 columns by default, G5). An over-long SINGLE-line group breaks:
  // newline after the opener, after
  // every top-level comma, and before the closer, with content at the
  // group's base + one indent step and the lone closer at the base -
  // exactly the shape
  // the G2 region rules assert once the region is multi-line, so the
  // next pass keeps it (idempotence). A nested group's base is the
  // parent's OUTPUT indent: every exploding ancestor moves the group's
  // line down one level, and the fit decision runs outermost first so
  // inner groups are measured at the indent they will really hold. Once
  // broken, the formatter never rejoins. Skipped: groups inside a string
  // interpolation, and groups holding a single-line string-family token -
  // prism lexes the newline after such a token as a NEWLINE separator
  // even inside open brackets, so a break there would change the token
  // stream (and prism's join rule re-fuses the line anyway, so the
  // break is not even stable).
  const breaks = new Map(); // gap start offset -> inserted line's columns
  {
    const MAX_LINE = opts.lineWidth;
    const step = opts.tabSize;
    const OPEN_T = new Set(["PM_TOKEN_PARENTHESIS_LEFT", "PM_TOKEN_BRACKET_LEFT",
      "PM_TOKEN_BRACKET_LEFT_ARRAY"]);
    const CLOSE_T = new Set(["PM_TOKEN_PARENTHESIS_RIGHT", "PM_TOKEN_BRACKET_RIGHT"]);
    const STRING_T = new Set([
      "PM_TOKEN_STRING_BEGIN", "PM_TOKEN_STRING_CONTENT", "PM_TOKEN_STRING_END",
      "PM_TOKEN_HEREDOC_START", "PM_TOKEN_REGEXP_BEGIN", "PM_TOKEN_REGEXP_END",
      "PM_TOKEN_PERCENT_LOWER_I", "PM_TOKEN_PERCENT_UPPER_I", "PM_TOKEN_PERCENT_LOWER_W",
      "PM_TOKEN_PERCENT_UPPER_W", "PM_TOKEN_PERCENT_LOWER_X",
    ]);
    // The source indent of a line (or its asserted indent when one owns it).
    const lineCols = (l) => {
      const a = indents.get(l);
      if (a !== undefined) return a;
      let i = lineStarts[l];
      let cols = 0;
      while (i < source.length && (source[i] === " " || source[i] === "\t")) {
        cols += source[i] === " " ? 1 : step;
        i++;
      }
      return cols;
    };
    // First code token index per line, for whole-line width.
    const firstIdxOfLine = new Map();
    for (let i = 0; i < toks.length; i++) {
      const t = toks[i];
      if (t.type === BLANK_TOKEN || NEWLINE_TOKENS.has(t.type)) continue;
      const l = lineOf(t.start);
      if (!firstIdxOfLine.has(l)) firstIdxOfLine.set(l, i);
    }
    // Rendered width of the token run [fromIdx..toIdx] given the line's
    // starting columns (gap policies applied, as the rewrite will do).
    const widthOf = (fromIdx, toIdx, startCols) => {
      let w = startCols;
      let prevT = null;
      for (let k = fromIdx; k <= toIdx; k++) {
        const tk = toks[k];
        if (tk.type === BLANK_TOKEN || NEWLINE_TOKENS.has(tk.type)) continue;
        if (prevT !== null) {
          const g = source.slice(prevT.end, tk.start);
          const pol = gapPolicy(prevT, tk, policies);
          w += pol === "hug" && !wouldMerge(prevT, tk, source) ? 0
            : pol === "pad" || g !== "" ? 1 : 0;
        }
        w += tk.end - tk.start;
        prevT = tk;
      }
      return w;
    };
    // A line whose first code token is a chain dot (a dot-continuation
    // line, already owned by the G3 anchor rules).
    const DOTLEAD_ANY = new Set(["PM_TOKEN_DOT", "PM_TOKEN_AMPERSAND_DOT",
      "PM_TOKEN_COLON_COLON"]);
    const dotLeadLine = (l) => {
      const i = firstIdxOfLine.get(l);
      return i !== undefined && DOTLEAD_ANY.has(toks[i].type);
    };
    // Bracket depth per token (braces and interpolations count too: no
    // dot inside a block, group or interpolation may be broken into).
    const DEPTH_OPEN = new Set([...OPEN_T, "PM_TOKEN_BRACE_LEFT",
      "PM_TOKEN_LAMBDA_BEGIN", "PM_TOKEN_EMBEXPR_BEGIN"]);
    const DEPTH_CLOSE = new Set([...CLOSE_T, "PM_TOKEN_BRACE_RIGHT", "PM_TOKEN_EMBEXPR_END"]);
    const depthAt = new Int32Array(toks.length);
    {
      let d = 0;
      let hd = 0;
      for (let i = 0; i < toks.length; i++) {
        const ty = toks[i].type;
        if (ty === "PM_TOKEN_HEREDOC_START") hd++;
        else if (ty === "PM_TOKEN_HEREDOC_END") hd = Math.max(0, hd - 1);
        depthAt[i] = d;
        if (hd === 0) {
          if (DEPTH_OPEN.has(ty)) d++;
          else if (DEPTH_CLOSE.has(ty) && d > 0) d--;
        }
      }
    }
    const chainDots = new Map(); // line -> depth-0 dot token indices
    for (let i = 0; i < toks.length; i++) {
      const ty = toks[i].type;
      if ((ty === "PM_TOKEN_DOT" || ty === "PM_TOKEN_AMPERSAND_DOT") && depthAt[i] === 0) {
        const l = lineOf(toks[i].start);
        if (!chainDots.has(l)) chainDots.set(l, []);
        chainDots.get(l).push(i);
      }
    }
    // Chain breaking (rubyfmt breaks a chain before exploding the
    // arguments of one call): a fully single-line message chain on an
    // over-long line splits before every top-level dot; links take the
    // statement line's indent + one step, the column the G3 chain
    // anchors give them once they are real dot-leading lines
    // (idempotence). A line
    // with a single dot gains nothing (the one link still overflows) -
    // the group rule owns it (probed: rubyfmt keeps the dot).
    const chainBreakLines = new Set();
    for (const [line, dots] of chainDots) {
      if (dots.length < 2) continue;
      if (dotLeadLine(line - 1) || dotLeadLine(line + 1)) continue;
      const firstIdx = firstIdxOfLine.get(line);
      if (firstIdx === undefined || toks[firstIdx].type === "PM_TOKEN_KEYWORD_DEF") {
        continue; // `def self.x` receivers must not split
      }
      let lastIdx = firstIdx;
      let bad = false;
      for (let k = firstIdx; k < toks.length && lineOf(toks[k].start) === line; k++) {
        const tk = toks[k];
        if (tk.type === BLANK_TOKEN || NEWLINE_TOKENS.has(tk.type)) continue;
        if (tk.type === "PM_TOKEN_SEMICOLON" || tk.type === "PM_TOKEN_EMBEXPR_BEGIN" ||
          tk.type === "PM_TOKEN_EMBEXPR_END") {
          bad = true;
          break;
        }
        lastIdx = k;
      }
      if (bad) continue;
      if (widthOf(firstIdx, lastIdx, lineCols(line)) <= MAX_LINE) continue;
      // rubyfmt breaks only a chain of CALLS: every link must carry a
      // call - `(`/`[` arguments, or a block (`{ }`, `lambda {`, `do`).
      // A bare hop (`Foo.bar` attribute, an argument-free method chain)
      // blocks the rule and the group rule owns the line instead
      // (probed: a 138-column `Bundler.settings.temporary(A) do` breaks
      // its group, never its chain, and a 124-column argument-free
      // chain stays one line).
      const CALL_OPEN = new Set([...OPEN_T, "PM_TOKEN_BRACE_LEFT",
        "PM_TOKEN_LAMBDA_BEGIN", "PM_TOKEN_KEYWORD_DO"]);
      const callLink = (di) => {
        let ni = di + 1;
        if (ni < toks.length && toks[ni].type === "PM_TOKEN_IDENTIFIER") ni++;
        else return false;
        while (ni < toks.length && (toks[ni].type === BLANK_TOKEN || NEWLINE_TOKENS.has(toks[ni].type))) ni++;
        return ni < toks.length && CALL_OPEN.has(toks[ni].type) &&
          lineOf(toks[ni].start) === lineOf(toks[di].start);
      };
      if (!dots.every(callLink)) continue;
      const linkCols = lineCols(line) + step;
      chainBreakLines.add(line);
      for (const di of dots) {
        let pi = di - 1;
        while (pi >= 0 && (toks[pi].type === BLANK_TOKEN || NEWLINE_TOKENS.has(toks[pi].type))) pi--;
        if (pi >= 0) breaks.set(toks[pi].end, linkCols);
      }
    }
    // Collect candidate single-line groups. Each entry keeps its depth
    // and a link to the enclosing open group (its parent) - counting
    // exploding ancestors walks that chain, and a per-open-token copy
    // of the whole ancestor stack is what this replaces (allocation:
    // one object per bracket in the file).
    const candidates = [];
    const stack = [];
    let embExpr = 0; // inside a string interpolation (EMBEXPR_BEGIN.._END)
    for (let i = 0; i < toks.length; i++) {
      const t = toks[i];
      if (t.type === "PM_TOKEN_EMBEXPR_BEGIN") { embExpr++; continue; }
      if (t.type === "PM_TOKEN_EMBEXPR_END") { embExpr = Math.max(0, embExpr - 1); continue; }
      if (OPEN_T.has(t.type)) {
        stack.push({ idx: i, emb: embExpr > 0, cand: undefined,
          depth: stack.length, parent: stack[stack.length - 1] ?? null });
        continue;
      }
      if (!CLOSE_T.has(t.type)) continue;
      const entry = stack.pop();
      const oi = entry?.idx;
      if (oi === undefined || i === oi + 1) continue; // unbalanced or empty group
      if (entry.emb) continue; // never break inside a string interpolation
      const open = toks[oi];
      const line = lineOf(open.start);
      if (lineOf(t.start) !== line) continue; // already broken: G2's job
      // A parenthesized block-parameter list (`do |(a, b)|`): the G3
      // block-parameter rule owns its hanging indent (two steps), so a
      // fit break (which hangs one step) would fight it.
      if (oi > 0 && toks[oi - 1].type === "PM_TOKEN_PIPE" && toks[oi - 1].end === open.start) {
        continue;
      }
      let ok = true;
      for (let k = oi; k <= i; k++) {
        const tk = toks[k];
        if (lineOf(tk.end - 1) !== line || STRING_T.has(tk.type)) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;
      // The rendered width through the closer, from the line's start -
      // or from the chain break that will precede the group, at that
      // link's indent, when the line's chain also explodes.
      let segStart = firstIdxOfLine.get(line);
      let segCols = lineCols(line);
      const lineDots = chainDots.get(line);
      if (lineDots !== undefined && chainBreakLines.has(line)) {
        for (const di of lineDots) {
          if (di <= oi) { segStart = di; segCols = lineCols(line) + step; }
          else break;
        }
      }
      const width = widthOf(segStart, i, segCols);
      candidates.push({ oi, ci: i, line, width, c0: segCols, entry });
    }
    // Fit decisions outermost first, so an inner group's base already
    // counts its exploding ancestors.
    candidates.sort((a, b) => a.entry.depth - b.entry.depth);
    for (const c of candidates) {
      let up = 0;
      for (let e = c.entry.parent; e !== null; e = e.parent) if (e.cand !== undefined) up++;
      if (c.width + step * up <= MAX_LINE) continue;
      c.entry.cand = c;
      const base = c.c0 + step * up;
      breaks.set(toks[c.oi].end, base + step);
      let depth = 0;
      for (let k = c.oi; k <= c.ci; k++) {
        const tk = toks[k];
        if (OPEN_T.has(tk.type)) depth++;
        else if (CLOSE_T.has(tk.type)) depth--;
        if (tk.type === "PM_TOKEN_COMMA" && depth === 1) breaks.set(tk.end, base + step);
      }
      // The closer gets its own line too - a trailing comma's break
      // (same offset) is simply set again.
      let ci2 = c.ci - 1;
      while (ci2 > c.oi &&
        (toks[ci2].type === BLANK_TOKEN || NEWLINE_TOKENS.has(toks[ci2].type))) ci2--;
      breaks.set(toks[ci2].end, base);
    }
  }

  // Gap rewrite, plus blank-line runs (runs of consecutive BLANK_TOKENs,
  // which is how prism lexes blank lines, VSFORMAT.md §7 F1 note).
  let heredoc = 0;
  let cursor = 0;
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i];
    const gap = source.slice(cursor, t.start);
    const prev = toks[i - 1] ?? null;
    if (heredoc === 0) pushGap(push, source, cursor, t, gap, prev, indents, lineOf, policies, breaks, opts);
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
  // First/last non-blank token index, so the touching-start/-end tests
  // are O(1) per run (per-run prefix copies made this scan quadratic).
  let firstCodeTok = 0;
  while (firstCodeTok < toks.length && toks[firstCodeTok].type === BLANK_TOKEN) firstCodeTok++;
  let lastCodeTok = toks.length - 1;
  while (lastCodeTok >= 0 && toks[lastCodeTok].type === BLANK_TOKEN) lastCodeTok--;
  let i = 0;
  while (i < toks.length) {
    if (toks[i].type !== BLANK_TOKEN) { i++; continue; }
    let j = i;
    while (j + 1 < toks.length && toks[j + 1].type === BLANK_TOKEN &&
      BLANKISH.test(source.slice(toks[j].end, toks[j + 1].start))) j++;
    const atStart = i <= firstCodeTok;
    const atEnd = j >= lastCodeTok;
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

  // Phases H1+H2 (VSFORMAT.md): x-string JavaScript body alignment and
  // gap policy (xstring_format.mjs). Body ops live strictly inside body
  // content spans; the Ruby-side ops never reach a body INTERIOR, but an
  // interpolation interior is Ruby and may carry Ruby ops, so any overlap
  // keeps the Ruby op.
  const rubyOps = mergeOps(ops);
  const bodyOps = bodyFormatOps(env, source, opts);
  if (bodyOps.length === 0) return rubyOps;
  const kept = [];
  bodyouter: for (const b of bodyOps) {
    for (const r of rubyOps) if (b.start < r.end && r.start < b.end) continue bodyouter;
    kept.push(b);
  }
  return mergeOps(rubyOps.concat(kept));
}

// The desired text of one inter-token whitespace gap.
function pushGap(push, source, start, tok, gap, prev, indents, lineOf, policies, breaks, opts) {
  const end = tok.start;
  if (!BLANKISH.test(gap)) return; // BOM, continuation backslash: verbatim
  if (NEWLINE_TOKENS.has(tok.type)) {
    // End-of-line whitespace: strip, but the \r of a CRLF belongs to the
    // newline character and stays.
    push(start, end, /\r+$/.exec(gap)?.[0] ?? "");
  } else if (/[\r\n]/.test(gap)) {
    // A newline inside a gap without a newline token (multi-line percent
    // literal content, heredoc-adjacent): verbatim.
  } else if (prev !== null && breaks.has(prev.end)) {
    // G4 fit: a break point of an over-long bracket group.
    push(start, end, "\n" + indentText(breaks.get(prev.end), opts));
  } else if (prev === null || source.charCodeAt(prev.end - 1) === 10) {
    // Line-leading whitespace: the F2 indent assertion when one reaches
    // this line, verbatim otherwise (continuation lines, heredoc bodies).
    const indent = indents.get(lineOf(tok.start));
    if (indent !== undefined) push(start, end, indentText(indent, opts));
  } else if (HORIZONTAL.test(gap)) {
    // G1: a hug policy empties the gap, a pad policy makes it one space,
    // and the default collapse of a multi-space run stays one space. A
    // hug blocked by wouldMerge still collapses (never re-joins tokens).
    const policy = gapPolicy(prev, tok, policies);
    if (policy === "hug" && !wouldMerge(prev, tok, source)) push(start, end, "");
    else if (policy === "pad") push(start, end, " ");
    else if (gap !== "") push(start, end, " "); // empty or unhugable: never grow
  }
}

// Would pulling these two tokens together create a DIFFERENT token
// (the masgn rest-parameter `* = x` must not become `*=`, and `- 2`
// must not fold into the UMINUS_NUM literal `-2`)?
function wouldMerge(prev, tok, source) {
  if (prev === null) return false;
  const a = source.charCodeAt(prev.end - 1);
  const b = source.charCodeAt(tok.start);
  if (b === 61 /* = */ && "+-*/%<>=&|^!~".includes(String.fromCharCode(a))) return true;
  if ((a === 43 || a === 45) && /^PM_TOKEN_(INTEGER|FLOAT)/.test(tok.type)) return true;
  return a === b && "<<>&|=".includes(String.fromCharCode(a));
}

// G1 spacing (the SpaceAfterComma / SpaceInside... / SpaceAroundOperators
// family, VSFORMAT.md §7 G1): per-offset sets decide the gaps that are
// NOT left as-is. HUG pulls tokens together (inside brackets and hash
// braces, before a comma); PAD forces one space (after a comma, around
// `=`, the binary operators, the lambda `->` and the inside of a brace
// block). This function is the token-level part (bracket kinds, `=`,
// commas, `->`); the AST-decided entries (hash braces vs brace blocks,
// and operator padding, where a token-level `^` or `!` may be a
// symbol's name, a `def`'s name, or an ambiguous splat) are stamped by
// computeIndents' SINGLE AST walk, which fills these same sets - one
// tree traversal serves both policies. Nothing is decided INSIDE a
// symbol literal (a `:^` token must stay glued to its colon). Ambiguous
// prefix operators stay tight via the AST unary rule; a bare `*` splat
// hugs through SplatNode.
const HUG_AFTER_TYPES = new Set(["PM_TOKEN_PARENTHESIS_LEFT", "PM_TOKEN_BRACKET_LEFT",
  "PM_TOKEN_BRACKET_LEFT_ARRAY"]);
const HUG_BEFORE_TYPES = new Set(["PM_TOKEN_PARENTHESIS_RIGHT", "PM_TOKEN_BRACKET_RIGHT"]);
// Operator-method texts an operator-message CallNode can answer; the
// receiver position decides binary (pad) from unary prefix (hug).
const OPERATOR_TEXTS = new Set(["+", "-", "*", "/", "%", "**", "==", "!=", "<",
  "<=", ">", ">=", "<=>", "===", "=~", "!~", "^", "<<", ">>", "&", "|", "!", "~"]);

function gapTokenPolicies(toks) {
  const hugAfter = new Set();
  const hugBefore = new Set();
  const padAfter = new Set();
  const padBefore = new Set();
  // A symbol literal's tokens keep their own shape: after SYMBOL_BEGIN
  // the next token (a simple symbol's operator name) or the run up to
  // STRING_END (a dynamic `:"..."`) carries no policy.
  let symbolEnd = -1;
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i];
    if (t.start < symbolEnd) continue;
    if (t.type === "PM_TOKEN_SYMBOL_BEGIN") {
      const next = toks[i + 1];
      symbolEnd = next ? next.end : t.end;
      if (next && (next.type === "PM_TOKEN_STRING_CONTENT" ||
        next.type === "PM_TOKEN_EMBEXPR_BEGIN")) {
        for (let k = i + 1; k < toks.length; k++) {
          if (toks[k].type === "PM_TOKEN_STRING_END") { symbolEnd = toks[k].end; break; }
        }
      }
      continue;
    }
    if (HUG_AFTER_TYPES.has(t.type)) hugAfter.add(t.start);
    if (HUG_BEFORE_TYPES.has(t.type)) hugBefore.add(t.start);
    if (t.type === "PM_TOKEN_EQUAL") { padAfter.add(t.start); padBefore.add(t.start); }
    if (t.type === "PM_TOKEN_COMMA") { hugBefore.add(t.start); padAfter.add(t.start); }
    if (t.type === "PM_TOKEN_MINUS_GREATER") padAfter.add(t.start); // `-> (x)`
    if (t.type === "PM_TOKEN_LAMBDA_BEGIN") { padAfter.add(t.start); padBefore.add(t.start); }
    // Brace kinds from the AST (the token alone cannot tell `{ k: 1 }`
    // from `bar { |x| x }`): hash braces hug, brace blocks pad - those
    // and the operator paddings below are stamped by computeIndents'
    // walk into these same sets (one tree traversal, both policies).
  }
  return { hugAfter, hugBefore, padAfter, padBefore };
}

// One gap's policy: hug beats pad (a `,)` closes tight, not ` , `).
function gapPolicy(prev, tok, policies) {
  if (prev !== null && policies.hugAfter.has(prev.start)) return "hug";
  if (policies.hugBefore.has(tok.start)) return "hug";
  if (prev !== null && policies.padAfter.has(prev.start)) return "pad";
  if (policies.padBefore.has(tok.start)) return "pad";
  return null;
}

// The F2 indent policy (VSFORMAT.md §7): one AST walk asserts the lines
// that start a statement or hold a construct's closing/clause keyword, at
// one indent step per nesting level (tabSize columns, default 2) -
// the repository's own .rubocop.yml style
// (RuboCop stays the contributor-flow authority; no promise to match it
// beyond the basics). Only asserted lines are rewritten: continuations,
// heredoc and literal interior lines never gain an assertion, so their
// layout stays verbatim. First assertion wins; the walk is pre-order, so
// an enclosing statement's line beats an inner construct's end landing on
// it, and a construct anchored on an unasserted line (`foo(\n  bar) do`)
// anchors on the line's continuation indent (the enclosing bracket's or
// unfinished-operator's line + one step), not on the drifted column.
function computeIndents(env, toks, source, opts, policies) {
  const step = opts.tabSize;
  // The G1 spacing sets from gapTokenPolicies: this single AST walk
  // stamps their AST-decided entries too (one tree traversal, both
  // policies - the two never read each other's results).
  const { hugAfter, hugBefore, padAfter, padBefore } = policies;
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
  // unfinished line (trailing operator/comma), + one step; it recurses to earlier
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
    let curLine = -1;
    let leadingCloser = false;
    for (const t of toks) {
      if (t.type === "PM_TOKEN_HEREDOC_START") heredoc += 1;
      else if (t.type === "PM_TOKEN_HEREDOC_END") heredoc = Math.max(0, heredoc - 1);
      if (heredoc > 0 && t.type !== "PM_TOKEN_HEREDOC_START") continue;
      const l = lineOfTok(t);
      if (l !== curLine) { curLine = l; leadingCloser = true; }
      const code = !NEWLINE_TOKENS.has(t.type) && t.type !== "PM_TOKEN_COMMENT" &&
        t.type !== "PM_TOKEN___END__";
      if (code) {
        if (!firstCodeTokenOfLine.has(l)) {
          firstCodeTokenOfLine.set(l, t);
          if (stack.length > 0) bracketOpener.set(l, stack[stack.length - 1]);
        }
        lastTokenOfLine.set(l, t);
        if (!CLOSER_TOKENS.has(t.type)) leadingCloser = false;
      }
      if (OPENER_TOKENS.has(t.type)) {
        stack.push(l);
        leadingCloser = false;
      } else if (CLOSER_TOKENS.has(t.type)) {
        // LIFO: the closer closes the most recent open bracket - same-line
        // or multi-line. (Popping only same-line openers left every later
        // line anchored inside a region that had already closed.)
        if (stack.length > 0) stack.pop();
        // A line LED by closer tokens is outside the regions those
        // closers end: re-anchor it on whatever remains open (`).map do`
        // continues the statement, not the region).
        if (leadingCloser && code) {
          if (stack.length > 0) bracketOpener.set(l, stack[stack.length - 1]);
          else bracketOpener.delete(l);
        }
      }
    }
  }
  const contMemo = new Map();
  const contIndent = (line) => {
    if (contMemo.has(line)) return contMemo.get(line);
    let v;
    const opener = bracketOpener.get(line);
    if (opener !== undefined && opener < line) {
      v = (indents.get(opener) ?? contIndent(opener)) + step;
    } else {
      for (let l = line - 1; l >= 0; l--) {
        const prev = lastTokenOfLine.get(l);
        if (prev === undefined) continue; // blanks
        if (CONT_TAIL.test(prev.type)) v = (indents.get(l) ?? contIndent(l)) + step;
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
      cols += source[i] === " " ? 1 : step;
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
  // clause keywords sit at the construct's indent, their bodies + one step.
  const clauseChain = (node, base) => {
    assertStmts(node.statements, base + step);
    for (let r = node.rescue_clause; r != null; r = r.subsequent) {
      assertLoc(r.keyword_loc, base);
      assertStmts(r.statements, base + step);
    }
    if (node.else_clause != null) {
      assertLoc(node.else_clause.else_keyword_loc, base);
      assertStmts(node.else_clause.statements, base + step);
    }
    if (node.ensure_clause != null) {
      assertLoc(node.ensure_clause.ensure_keyword_loc, base);
      assertStmts(node.ensure_clause.statements, base + step);
    }
  };
  const bodyOf = (node, base) => {
    const body = node.body;
    if (body == null) return;
    if (body.type === "BeginNode" &&
      (body.rescue_clause != null || body.else_clause != null || body.ensure_clause != null)) {
      clauseChain(body, base);
    } else {
      assertStmts(body, base + step);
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
        assertStmts(node.statements, base + step);
        const sub = node.subsequent;
        if (sub != null) {
          if (sub.type === "IfNode") {
            assertLoc(sub.if_keyword_loc, base); // `elsif` line
          } else {
            assertLoc(sub.else_keyword_loc, base);
            assertStmts(sub.statements, base + step);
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
        assertStmts(node.statements, base + step);
        const sub = node.subsequent; // `unless ... else`
        if (sub != null) {
          assertLoc(sub.else_keyword_loc, base);
          assertStmts(sub.statements, base + step);
        }
        break;
      }
      case "ForNode": {
        const base = baseOfLoc(node.for_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        assertStmts(node.statements, base + step);
        break;
      }
      case "CaseNode": {
        const base = baseOfLoc(node.case_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        for (const w of node.conditions ?? []) {
          assertLoc(w.when_keyword_loc, base);
          // A when-condition list that hangs below the keyword asserts its
          // pattern lines at two steps below the keyword's line (rubyfmt
          // renders a broken when-list this way and never rejoins it;
          // conditions on the keyword line are a no-op - the line is
          // already claimed).
          if (w.when_keyword_loc != null) {
            const wb = indents.get(lineOf(w.when_keyword_loc.start)) ?? base;
            const pats = w.conditions?.body ?? w.conditions ?? [];
            for (const pat of Array.isArray(pats) ? pats : []) {
              assertLoc(pat.location, wb + 2 * step);
            }
          }
          assertStmts(w.statements, base + step);
        }
        if (node.else_clause != null) {
          assertLoc(node.else_clause.else_keyword_loc, base);
          assertStmts(node.else_clause.statements, base + step);
        }
        break;
      }
      case "CaseMatchNode": {
        const base = baseOfLoc(node.case_keyword_loc);
        assertLoc(node.end_keyword_loc, base);
        for (const p of node.conditions ?? []) {
          assertLoc(p.in_keyword_loc, base);
          assertStmts(p.statements, base + step);
        }
        if (node.else_clause != null) {
          assertLoc(node.else_clause.else_keyword_loc, base);
          assertStmts(node.else_clause.statements, base + step);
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
        // `do end` and `{ }` (blocks and lambdas alike): body + one step,
        // the closing keyword under the line the opener sits on.
        const base = baseOfLoc(node.opening_loc);
        assertLoc(node.closing_loc, base);
        // The body's assertion skips the opener's own line: a statement
        // that BEGINS on the opener line (`{ |p| call(...) }`) has its
        // location there, and that line belongs to the enclosing
        // statement (or a chain link) - asserting it at body level
        // would steal the chain anchor (the doOnChain slide: the brace
        // block's call starting on the link line pushed every later
        // link +2 each pass).
        const opLine = lineOf(node.opening_loc.start);
        const body = node.body;
        if (body != null && body.type === "BeginNode" &&
          (body.rescue_clause != null || body.else_clause != null || body.ensure_clause != null)) {
          clauseChain(body, base);
        } else if (body != null) {
          const stmts = body.type === "StatementsNode" ? body.body ?? [] : [body];
          for (const s of stmts) {
            if (s.location != null && lineOf(s.location.start) !== opLine) {
              assertLoc(s.location, base + step);
            }
          }
        }
        // A multi-line block-parameter list hangs: the parameter lines at
        // two steps below the opener line, a lone closing `|` at one step
        // (rubyfmt). (The pojo
        // BlockNode field is `parameters`; prism-C's block_parameters is
        // not the generated name. A parameter line opened by a semicolon
        // is a fresh statement and rubyfmt leaves it at the source column.)
        const bp = node.parameters;
        if (bp?.opening_loc != null && bp.closing_loc != null &&
          lineOf(bp.opening_loc.start) !== lineOf(bp.closing_loc.start)) {
          const pLine = lineOf(bp.opening_loc.start);
          const cLine = lineOf(bp.closing_loc.start);
          for (let l = pLine + 1; l < cLine; l++) {
            const ftc = firstCodeTokenOfLine.get(l);
            if (ftc !== undefined && ftc.type !== "PM_TOKEN_SEMICOLON" && !indents.has(l)) {
              indents.set(l, base + 2 * step);
            }
          }
          const ft = firstCodeTokenOfLine.get(cLine);
          if (ft !== undefined && ft.start === bp.closing_loc.start && !indents.has(cLine)) {
            indents.set(cLine, base + step);
          }
        }
        break;
      }
      case "HashNode": {
        // A multi-line `{ }` literal: elements at the brace line's indent
        // + one step, a lone closing brace back at that indent (rubyfmt's).
        if (node.opening_loc == null || node.closing_loc == null ||
          source.charCodeAt(node.opening_loc.start) !== 123 /* { */ ||
          lineOf(node.opening_loc.start) === lineOf(node.closing_loc.start)) break;
        const base = baseOfLoc(node.opening_loc);
        const hashOpLine = lineOf(node.opening_loc.start);
        const closerLine = lineOf(node.closing_loc.start);
        if (firstCodeTokenOfLine.get(closerLine)?.start === node.closing_loc.start) {
          assertLoc(node.closing_loc, base);
        }
        // Elements starting on the brace's own line: the brace line is
        // owned by the enclosing statement (same skip as block bodies).
        for (const el of node.elements ?? []) {
          if (lineOf(el.location.start) !== hashOpLine) assertLoc(el.location, base + step);
        }
        break;
      }
      default:
    }
    // G1 AST entries (gapTokenPolicies' token scan could not decide
    // these): brace kinds and operator paddings, into the shared sets.
    if (node.type === "HashNode" && node.opening_loc != null && node.closing_loc != null &&
      source.charCodeAt(node.opening_loc.start) === 123 /* { */) {
      hugAfter.add(node.opening_loc.start);
      hugBefore.add(node.closing_loc.start);
    } else if ((node.type === "BlockNode" || node.type === "LambdaNode") &&
      node.opening_loc != null && node.closing_loc != null &&
      source.charCodeAt(node.opening_loc.start) === 123) {
      padAfter.add(node.opening_loc.start);
      padBefore.add(node.closing_loc.start);
    } else if ((node.type === "AndNode" || node.type === "OrNode") &&
      node.operator_loc != null) {
      padAfter.add(node.operator_loc.start);
      padBefore.add(node.operator_loc.start);
    } else if (node.type === "BitOperationNode" && node.operator_loc != null) {
      const rec = node.receiver;
      if (rec != null && rec.location != null && rec.location.start < node.operator_loc.start) {
        padAfter.add(node.operator_loc.start);
        padBefore.add(node.operator_loc.start);
      } else if (rec != null && !/^(Integer|Float|Rational|Imaginary)Node$/.test(rec.type)) {
        hugAfter.add(node.operator_loc.start); // unary `~`
      }
    } else if ((node.type === "SplatNode" || node.type === "KeywordSplatNode") &&
      node.operator_loc != null) {
      hugAfter.add(node.operator_loc.start); // `*args`, `**opts` hug their operand
    } else if (node.type === "CallNode" && node.message_loc != null) {
      const op = source.slice(node.message_loc.start, node.message_loc.end);
      // An operator-message call: `a - b` (pad) vs `-x`/`!z` (hug) - the
      // receiver sitting BEFORE the operator decides. `obj.+()` keeps its
      // explicit-call shape (no padding after the dot).
      if (OPERATOR_TEXTS.has(op) && source.charCodeAt(node.message_loc.start - 1) !== 46) {
        const rec = node.receiver;
        if (rec != null && rec.location != null && rec.location.start < node.message_loc.start) {
          padAfter.add(node.message_loc.start);
          padBefore.add(node.message_loc.start);
        } else if (rec != null && !/^(Integer|Float|Rational|Imaginary)Node$/.test(rec.type)) {
          // Unary prefix hugs its operand - but NOT a numeric literal
          // (`- 1r` must not fold into the `-1r` token, and rubyfmt
          // leaves the space there too).
          hugAfter.add(node.message_loc.start);
        }
      }
    }
  });

  // G2: multi-line bracket regions. When a call/array bracket opens and
  // closes on different lines, its content lines get an assertion at the
  // bracket's base + one step and a lone closing bracket at the base
  // (rubyfmt
  // renders breakable groups this way). Only gap whitespace can be
  // written, and literal interior lines (heredoc bodies, %w, x-strings,
  // regexp, comments) carry no line-leading gap between tokens, so they
  // are never touched. Lines an AST assertion already claimed keep it.
  // A line that starts with a leading dot is NOT plain region content -
  // it is a call-chain continuation and the G3 rule below owns it.
  const DOT_LEAD = new Set(["PM_TOKEN_DOT", "PM_TOKEN_AMPERSAND_DOT", "PM_TOKEN_COLON_COLON"]);
  const regionOpen = new Set(["PM_TOKEN_PARENTHESIS_LEFT", "PM_TOKEN_BRACKET_LEFT",
    "PM_TOKEN_BRACKET_LEFT_ARRAY"]);
  const regionClose = new Set(["PM_TOKEN_PARENTHESIS_RIGHT", "PM_TOKEN_BRACKET_RIGHT"]);
  const bracketStack = [];
  const regionAtLine = new Map(); // line -> innermost multi-line region enclosing it
  const chainRegion = new Set(); // lines of regions that OPEN on a chain link line
  for (const t of toks) {
    if (regionOpen.has(t.type)) {
      bracketStack.push({ line: lineOf(t.start), base: baseOfLoc(t) });
    } else if (regionClose.has(t.type)) {
      const open = bracketStack.pop();
      if (open === undefined || open.line === lineOf(t.start)) continue;
      const openFirst = firstCodeTokenOfLine.get(open.line);
      if (openFirst !== undefined && DOT_LEAD.has(openFirst.type)) {
        for (let l = open.line + 1; l <= lineOf(t.start); l++) chainRegion.add(l);
      }
      for (let l = lineOf(t.start) - 1; l > open.line; l--) {
        if (!regionAtLine.has(l)) regionAtLine.set(l, open);
      }
      for (let l = open.line + 1; l < lineOf(t.start); l++) {
        const ftc = firstCodeTokenOfLine.get(l);
        if (ftc !== undefined && !indents.has(l) && !DOT_LEAD.has(ftc.type)) {
          indents.set(l, open.base + step);
        }
      }
      const closerLine = lineOf(t.start);
      const ft = firstCodeTokenOfLine.get(closerLine);
      if (ft !== undefined && !indents.has(closerLine)) {
        // a lone closer sits at the base; a line that also holds content
        // (the last element) takes the content indent
        indents.set(closerLine, ft.start === t.start ? open.base : open.base + step);
      }
    }
  }

  // G3: a line whose first code token is a leading dot continues the
  // call chain above it, and every link of one chain shares an anchor:
  // inside a multi-line bracket region, rubyfmt hangs the chain off the
  // group (region base + content step + chain step); outside one,
  // the closest asserted line above (the receiver's statement line, or
  // the closer line of a multi-line receiver expression) + one step. Sibling
  // links walked during the scan keep their computed anchor rather than
  // chaining onto each other.
  const chainIndent = new Map(); // line -> cols, computed before asserting
  for (let l = 0; l < lineStarts.length; l++) {
    const ft = firstCodeTokenOfLine.get(l);
    if (ft === undefined || !DOT_LEAD.has(ft.type) || indents.has(l)) continue;
    const region = regionAtLine.get(l);
    if (region !== undefined) {
      chainIndent.set(l, region.base + 2 * step);
      continue;
    }
    let owner = -1;
    for (let p = l - 1; p >= 0; p--) {
      // A dot-leading line above is a sibling link of the same chain -
      // even one an AST assertion already claimed (a `{ }` block whose
      // closer sits at the end of the link's line asserts that line, and
      // the next link must not anchor on it: every link of one chain
      // shares the chain's single anchor, or each pass slides the chain
      // two more columns down). Lines of a bracket region opened on a
      // link line (a broken argument group under the link) belong to
      // that link and are skipped too.
      const pt = firstCodeTokenOfLine.get(p);
      if (pt !== undefined && (DOT_LEAD.has(pt.type) || chainRegion.has(p))) continue;
      if (indents.has(p)) {
        owner = indents.get(p);
        break;
      }
      break; // unasserted code or a blank: verbatim territory
    }
    if (owner >= 0) chainIndent.set(l, owner + step);
  }
  for (const [l, cols] of chainIndent) if (!indents.has(l)) indents.set(l, cols);

  // Whole-line comments take the indent of the next asserted line when
  // nothing unasserted (a continuation) stands between them - and when
  // that line is a closing or mid-body clause keyword (`end`, `rescue`,
  // `}`, ...), the comment belongs to the BODY that ends there, so it
  // takes that keyword's column + one step (rubyfmt's attachment: a trailing
  // comment before `end` stays at body level, and a comment-only block
  // gets the body indent too - the bare "next asserted line" rule gets
  // both wrong). `when`/`in` are not in the set: a comment above a
  // `when` sits at the case's level. `=begin` blocks stay verbatim (the
  // whole region is one token anyway, and its markers must keep their
  // column).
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
  const ENDS_A_BODY = new Set(["PM_TOKEN_KEYWORD_END", "PM_TOKEN_KEYWORD_RESCUE",
    "PM_TOKEN_KEYWORD_ENSURE", "PM_TOKEN_KEYWORD_ELSE", "PM_TOKEN_KEYWORD_ELSIF",
    "PM_TOKEN_BRACE_RIGHT", "PM_TOKEN_PARENTHESIS_RIGHT", "PM_TOKEN_BRACKET_RIGHT"]);
  for (const c of env.comments ?? []) {
    if (source.startsWith("=begin", c.start)) continue;
    const line = lineOf(c.start);
    if (!ownCommentLine(line) || firstAnyTokenOfLine.get(line).start !== c.start) continue;
    // Pass over blanks and other comment lines; stop at the first line
    // that has an assertion (adopt it) or unasserted code (keep verbatim).
    let l = line + 1;
    while (l < lineStarts.length && !indents.has(l) &&
      (!firstAnyTokenOfLine.has(l) || ownCommentLine(l))) l++;
    if (!indents.has(l)) continue;
    const ft = firstCodeTokenOfLine.get(l);
    const cols = ft !== undefined && ENDS_A_BODY.has(ft.type)
      ? indents.get(l) + step
      : indents.get(l);
    if (!indents.has(line)) indents.set(line, cols);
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
