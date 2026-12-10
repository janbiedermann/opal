// Phases H1+H2 of the x-string JavaScript formatter (VSFORMAT.md phase H):
// aligning and spacing the `%x{}` / backtick bodies of
// `# backtick_javascript: true` files.
//
// H1 fixes the body's ABSOLUTE alignment. A multi-line body keeps the
// relative indentation its author wrote (probed over the repository's own
// 1172 multi-line bodies: none has a line left of the body base, and
// JS-internal conventions - switch/case bodies one step deeper, closer
// lines back at their opener's level - make a naive absolute depth model
// WRONG for 23% of corpus lines, so no absolute model here). The whole body
// shifts by one uniform delta so its base column equals the closing
// delimiter's column + one indent step - the convention 1157/1172 corpus
// bodies already follow and the one broken by pasting a body into new
// nesting. When the closer is not alone on its line (`%x{\n  foo() }`) the
// base is meaningless and H1 leaves the body alone.
//
// H2 is G1's philosophy for JavaScript: fix only gaps the policy DECIDES,
// never restyle spacing that already satisfies it.
// - Hug (remove the whitespace): before `,` `;` `)` `]`, after `(` `[`.
// - Pad (a zero gap gets ONE space): after `,` `;` (except before
//   `}` `)` `]` `,` `;` `{`), around binary operators, before
//   `else`/`catch`/`finally` (after `)` `]` `}` `;`), after a control
//   keyword (`if` `for` `while` `switch` `catch`) before its `(`, and
//   before a block-opening `{` after `)` or `do`/`try`/`else`/`finally`.
//   Two spaces after a comma stay two spaces. Braces-inside and colons
//   stay out (object-vs-block and ternary-vs-label are ambiguous at token
//   level), and a keyword glued as a property (`obj.if(`, `.catch(`) is
//   not a keyword call.
// Binary vs unary follows acorn's OWN token stream: the bare tokenizer
// tracks exprAllowed, so regex literals arrive as one `regexp` token
// (never mis-split as divisions), `/ % **` are then binary by definition,
// and a `+`/`-`/`*` after an expression-ending token cannot be unary
// (else it is a sign or a spread). Template chunks arrive as one
// `template` token, so their content can never be touched by a gap edit -
// and the JS inside a template's `${ ... }` interpolations IS normal JS,
// correctly fixable there.
//
// The repository's own bodies are NOT clean under H2 (probed 300858 token
// pairs): the encoding-table x-strings (`sjis/jis_inverted`) and the
// vendored bignumber.js write dense generated-style JS, and corelib's hot
// loops use C-style `for(i=0;i<n;i++)` / `x|0` density. H2 normalizes them
// on format like prettier and like the Ruby side's own comma policy - the
// corpus gate therefore pins the SAFETY contract (bodies change by
// horizontal whitespace only, newlines never move) rather than a no-op.
//
// Safety model (the whitespace-only invariant):
// - Only horizontal whitespace changes. Newlines never move, so JavaScript
//   automatic semicolon insertion cannot change behavior, and no token
//   crosses a line. H1 edits leading whitespace of body lines; H2 edits
//   gaps strictly BETWEEN same-line tokens - the two never touch a range.
// - Bodies of files WITHOUT the backtick_javascript magic comment are
//   shell commands at run time: never touched.
// - Verbatim zones inside a body are untouched: lines starting inside a
//   `#{...}` interpolation (that text is Ruby), and lines starting inside a
//   JavaScript token or comment interior - a template literal chunk or a
//   string continued with `\`+newline carries its leading spaces as
//   CONTENT, and block-comment continuation lines stay as written. H2
//   skips any token pair touching an interpolation mask (a token that
//   absorbed mask characters is skipped too) and any pair whose gap holds
//   a comment.
// - A body whose JavaScript does not even tokenize is left verbatim (the
//   x-string lint reports it).
// - The single-line-body rule of the compiler (a one-content-line body
//   splices as an EXPRESSION, a multiline one as statements) is untouched:
//   H1/H2 never add or remove newlines and never change a body's first
//   token, which is what the JS_STATEMENT_HEAD splice decision reads.
//
// Interpolations are masked with `_` (same length, newlines KEPT) before
// tokenizing, the xstring_lint.mjs trick adapted so line structure
// survives. The acorn import is by path, never the bare specifier: the
// js_linker resolves relative paths only (see xstring_lint.mjs' header).
// The tokenizer runs ONLY when a fast textual prescan over the body's
// content spans suspects a change (a misalignment or one of the gap
// patterns below); each prescan alternative over-matches on purpose - a
// comment or string carrying `x=1` triggers a tokenize that then decides
// no-op - and none may miss a real candidate: every H2 gap lives inside a
// single content span (mask-touching pairs are skipped), so a per-span
// scan sees every candidate's tokens and gap.
import { walk } from "../node.mjs";
import { tokenizer } from "../../../../node_modules/acorn/dist/acorn.mjs";

const TOKENIZE_OPTS = { ecmaVersion: "latest", allowReturnOutsideFunction: true };

// ---- H2 gap policy ----
// Decisions key on acorn's token TYPE LABELS. Punctuation labels group the
// operators of a kind (`</>/<=/>=` holds `< <= > >=`, compound assignment
// is `_=`, ...), which is exactly the granularity this policy needs - and
// acorn carries no per-operator value for punctuation, so labels it is.
// Operators whose BINARY role follows from the label alone (note `/` here:
// the tokenizer's exprAllowed state makes a regex a separate `regexp`
// token, so a bare `/` is always a division; `%` and `**` have no unary
// form in JavaScript).
const BIN_ALWAYS = new Set(["=", "==/!=/===/!==", "_=", "&&", "||", "??",
  "<</>>/>>>", "</>/<=/>=", "=>", "|", "^", "&", "%", "**", "/"]);
// Context-dependent: `+/-` is binary only after an expression end (where a
// unary cannot sit), `*` binary only there too (else it is a spread).
const BIN_COND = new Set(["+/-", "*"]);
// Labels of tokens that END an expression.
const EXPR_END = new Set(["name", "num", "bigint", "string", "regexp", "`",
  ")", "]", "true", "false", "null", "this", "super"]);
const CONTROL_KW = new Set(["if", "for", "while", "switch", "catch"]);
const PAD_BEFORE_KW = new Set(["else", "catch", "finally"]);
const NO_PAD_AFTER = new Set(["}", ")", "]", ",", ";", "{"]);
const OPEN_BLOCK_KW = new Set(["do", "try", "else", "finally"]);

// Textual prescan (see header): no span matches => no shift and no gap
// edit is possible, and the tokenizer is skipped entirely.
const SUSPECT = new RegExp([
  "[ \\t][,;)\\]]", // hug before , ; ) ]
  "[(\\[][ \\t]", //   hug after ( [
  "[,;][^\\s]", //    pad after , ; (glued)
  "[)\\]};](?:else|catch|finally)\\b", // pad before continuation keyword
  "\\b(?:if|for|while|switch|catch)[(\\[]", // pad after control keyword
  // operator characters glued to an expression-looking neighbor. `!`/`~`
  // (always unary) and `?`/`:` (never padded) stay out; `++`/`--` and the
  // unary-prone `- + *` glued to another operator are excluded (a body
  // whose ONLY glue is `a*-1` simply stays unpolished - prescan misses
  // only cost a fix, never a wrong edit). Compound assignments fire on
  // their own marker.
  "[A-Za-z0-9_$)\\]][=<>%^&|]|\\?\\?",
  "[A-Za-z0-9_$)\\]][+\\-*/](?![+\\-*/=])",
  "[A-Za-z0-9_$)\\]][+\\-*/]=",
  "[=<>%^&|][A-Za-z0-9_$(]",
].join("|"));

// Render a column count as indent whitespace (same convention as the Ruby
// side's indentText: tabs when insertSpaces is false, one tab per step plus
// remainder spaces).
function indentText(cols, opts) {
  if (opts.insertSpaces) return " ".repeat(cols);
  return "\t".repeat(Math.floor(cols / opts.tabSize)) + " ".repeat(cols % opts.tabSize);
}

// Width of source[from..to) counting a tab as `step` columns (the formatter
// scan convention).
function colWidth(source, from, to, step) {
  let cols = 0;
  for (let i = from; i < to; i++) cols += source.charCodeAt(i) === 9 ? step : 1;
  return cols;
}

// The body's content spans and interpolation mask spans for an x-string
// node, or null for a part shape this pass does not understand.
function bodySpans(node) {
  const parts = node.type === "XStringNode" ? [node] : node.parts;
  if (parts == null || parts.length === 0) return null;
  const spans = [];
  for (const part of parts) {
    if (part.type === "XStringNode" || part.type === "StringNode") {
      const loc = part.content_loc ?? part.location;
      if (loc == null) return null;
      spans.push({ start: loc.start, end: loc.end, mask: false });
    } else if (part.type === "EmbeddedStatementsNode" || part.type === "EmbeddedVariableNode") {
      spans.push({ start: part.location.start, end: part.location.end, mask: true });
    } else {
      return null;
    }
  }
  return spans;
}

// The policy decisions for one body's token stream (all offsets relative
// to bodyStart): the H2 gap ops and the token/comment ranges ("opaque",
// the H1 verbatim zones). null for a body that does not tokenize.
function analyzeBody(masked, masksRel) {
  const toks = [];
  const opaque = [];
  try {
    const it = tokenizer(masked, {
      ...TOKENIZE_OPTS,
      onComment: (block, text, s, e) => opaque.push([s, e]),
    });
    for (;;) {
      const t = it.getToken();
      if (t.type.label === "eof") break;
      toks.push({ start: t.start, end: t.end, label: t.type.label });
      opaque.push([t.start, t.end]);
    }
  } catch {
    return null; // not even valid tokens: the whole body stays verbatim
  }

  const gaps = [];
  const onMask = (t) => masksRel.some(([ms, me]) => t.start < me && ms < t.end);
  for (let k = 1; k < toks.length; k++) {
    const a = toks[k - 1], b = toks[k], prev = k >= 2 ? toks[k - 2] : null;
    // A pair touching a mask (or whose context token for the unary test
    // touches one) is Ruby-side territory: skip.
    if (onMask(a) || onMask(b) || (prev !== null && onMask(prev))) continue;
    const gap = masked.slice(a.end, b.start);
    if (gap !== "" && !/^[ \t]+$/.test(gap)) continue; // comment, newline or none

    let want = null; // desired gap text, or null = keep as-is
    if (b.label === "," || b.label === ";") {
      if (gap !== "") want = "";
    } else if (a.label === "(" || a.label === "[") {
      if (gap !== "") want = "";
    } else if (b.label === ")" || b.label === "]") {
      if (gap !== "") want = "";
    } else if (gap === "") {
      const binAfter = BIN_ALWAYS.has(a.label) ||
        (BIN_COND.has(a.label) && prev !== null && EXPR_END.has(prev.label));
      const binBefore = BIN_ALWAYS.has(b.label) ||
        (BIN_COND.has(b.label) && EXPR_END.has(a.label));
      if ((a.label === "," || a.label === ";") && !NO_PAD_AFTER.has(b.label)) want = " ";
      else if (binAfter || binBefore) want = " ";
      else if (PAD_BEFORE_KW.has(b.label) &&
        (a.label === ")" || a.label === "]" || a.label === "}" || a.label === ";")) want = " ";
      else if (CONTROL_KW.has(a.label) && (b.label === "(" || b.label === "[") &&
        !(prev !== null && (prev.label === "." || prev.label === "?."))) want = " ";
      // After `=>` a `{` can only open a block body (an object literal
      // needs parentheses), so this pad is unambiguous.
      else if (b.label === "{" && (a.label === ")" || a.label === "=>" || OPEN_BLOCK_KW.has(a.label))) want = " ";
    }
    if (want !== null && want !== gap) gaps.push({ start: a.end, end: b.start, text: want });
  }
  return { gaps, opaque };
}

// Decisions are a pure function of the masked body text plus the mask
// positions, so they memoize exactly like the x-string lint memoizes its
// verdicts: one keystroke re-lays-out a document whose hundreds of bodies
// did not change, and only the edited body re-tokenizes. (The mask
// signature distinguishes `_` runs made by masking from literal
// underscores in the code.)
const ANALYSIS_CACHE = new Map();
function cachedAnalysis(masked, masksRel) {
  let sig = "";
  for (const [ms, me] of masksRel) sig += `${ms}:${me},`;
  const key = sig + "\u0000" + masked;
  const hit = ANALYSIS_CACHE.get(key);
  if (hit !== undefined) return hit;
  const entry = analyzeBody(masked, masksRel);
  if (ANALYSIS_CACHE.size > 2048) ANALYSIS_CACHE.clear();
  ANALYSIS_CACHE.set(key, entry);
  return entry;
}

// Ops for one x-string node (pushed into `ops`), over the source text.
function bodyOps(node, source, opts, env, ops) {
  const step = opts.tabSize;
  const spans = bodySpans(node);
  if (spans === null) return;
  const bodyStart = spans[0].start;
  const bodyEnd = spans[spans.length - 1].end;
  if (bodyEnd <= bodyStart) return;

  const multiLine = source.slice(bodyStart, bodyEnd).includes("\n");

  // H1 anchor: the closer must sit alone on its line (only whitespace
  // before it); that column is the body's alignment anchor. `%x{ ... }`
  // on one logical tail line has no anchor - H1 skips it, H2 can still fix
  // gaps.
  let target = null;
  let closerLineStart = -1;
  if (multiLine) {
    const closerAt = node.location.end - 1;
    const lineStarts = env.offsets;
    let lo = 0;
    let hi = lineStarts.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (lineStarts[mid] <= closerAt) lo = mid;
      else hi = mid - 1;
    }
    closerLineStart = lineStarts[lo];
    if (/^[\t ]*$/.test(source.slice(closerLineStart, closerAt))) {
      target = colWidth(source, closerLineStart, closerAt, step) + step;
    }
  }

  const masks = spans.filter((s) => s.mask).map((s) => [s.start, s.end]);
  const inMask = (off) => masks.some(([ms, me]) => ms <= off && off < me);

  // FAST path (taken by 1157/1172 corpus bodies): a mask-only line scan for
  // the smallest non-blank content column, using the interpolation masks
  // straight from the AST parts - no JavaScript tokenizer. (A template or
  // comment line sitting exactly at the target could hide a real shift
  // here; that only ever MISSES an alignment, never corrupts one.)
  let fastBase = Infinity;
  if (target !== null) {
    let off = source.indexOf("\n", bodyStart) + 1;
    while (off > 0 && off < bodyEnd && off < closerLineStart) {
      const nextNl = source.indexOf("\n", off);
      const lineEnd = nextNl < 0 || nextNl > bodyEnd ? bodyEnd : nextNl;
      if (!inMask(off)) {
        let ws = off;
        while (ws < lineEnd && (source.charCodeAt(ws) === 32 || source.charCodeAt(ws) === 9)) ws++;
        const ch = ws < lineEnd ? source.charCodeAt(ws) : -1;
        if (ch !== -1 && ch !== 10 /* \n */ && ch !== 13 /* \r */) {
          const cols = colWidth(source, off, ws, step);
          if (cols < fastBase) fastBase = cols;
        }
      }
      off = nextNl < 0 ? bodyEnd : nextNl + 1;
    }
  }

  // Gap prescan: per content span (see header why spans, not the joined
  // body). When neither H1 suspects a shift nor the scan suspects a gap,
  // the body is done without any tokenizing.
  let gapSuspect = false;
  for (const s of spans) {
    if (!s.mask && SUSPECT.test(source.slice(s.start, s.end))) { gapSuspect = true; break; }
  }
  if ((target === null || fastBase === target) && !gapSuspect) return;

  // Memoized analysis of the masked body (masking keeps newlines, so the
  // body's line structure survives; acorn's exprAllowed state separates
  // regex from division and keeps template chunks atomic). Offsets come
  // back relative to bodyStart.
  let masked = "";
  let cursor = bodyStart;
  for (const s of spans) {
    if (s.start > cursor) masked += source.slice(cursor, s.start);
    if (s.mask) {
      for (let i = s.start; i < s.end; i++) masked += source[i] === "\n" ? "\n" : "_";
    } else {
      masked += source.slice(s.start, s.end);
    }
    cursor = s.end;
  }
  const masksRel = spans.filter((s) => s.mask).map((s) => [s.start - bodyStart, s.end - bodyStart]);
  const analysis = cachedAnalysis(masked, masksRel);
  if (analysis === null) return;
  const opaque = analysis.opaque; // [start, end) relative: H1 verbatim zones

  // ---- H1: one uniform shift aligns the body base to closerCol + step.
  if (target !== null) {
    // The lines a shift may move ("owned"): start outside every mask and
    // outside every token/comment interior, and carry content (blank lines
    // take no part in the alignment - H1 shifts, it never trims).
    const owned = []; // { lineStart, wsEnd, cols }
    let off = source.indexOf("\n", bodyStart) + 1;
    while (off > 0 && off < bodyEnd && off < closerLineStart) {
      const nextNl = source.indexOf("\n", off);
      const lineEnd = nextNl < 0 || nextNl > bodyEnd ? bodyEnd : nextNl;
      const rel = off - bodyStart;
      if (!inMask(off) && !opaque.some(([ts, te]) => ts < rel && rel < te)) {
        let ws = off;
        while (ws < lineEnd && (source.charCodeAt(ws) === 32 || source.charCodeAt(ws) === 9)) ws++;
        const ch = ws < lineEnd ? source.charCodeAt(ws) : -1;
        if (ch !== -1 && ch !== 10 && ch !== 13) owned.push({ lineStart: off, wsEnd: ws, cols: colWidth(source, off, ws, step) });
      }
      off = nextNl < 0 ? bodyEnd : nextNl + 1;
    }
    if (owned.length > 0) {
      // The base is the minimum owned line's column - no owned line sits
      // left of it, probed.
      let base = Infinity;
      for (const l of owned) if (l.cols < base) base = l.cols;
      const delta = target - base;
      if (delta !== 0) {
        for (const l of owned) {
          const cols = Math.max(0, l.cols + delta);
          if (cols === l.cols) continue;
          ops.push({ start: l.lineStart, end: l.wsEnd, text: indentText(cols, opts) });
        }
      }
    }
  }

  // ---- H2: same-line gap policy (see header).
  if (gapSuspect) {
    for (const g of analysis.gaps) {
      ops.push({ start: g.start + bodyStart, end: g.end + bodyStart, text: g.text });
    }
  }
}

// Whitespace ops formatting every x-string body of a
// `# backtick_javascript: true` document. Sorted, non-overlapping; the
// caller drops any op that overlaps a Ruby-side op.
export function bodyFormatOps(env, source, opts) {
  if (!env.magic_comments.some((m) => m.key === "backtick_javascript" && m.value === "true")) {
    return [];
  }
  const nodes = [];
  walk(env.ast, (n) => {
    if (n.type === "XStringNode" || n.type === "InterpolatedXStringNode") nodes.push(n);
  });
  if (nodes.length === 0) return [];
  const ops = [];
  for (const node of nodes) bodyOps(node, source, opts, env, ops);
  ops.sort((a, b) => a.start - b.start || a.end - b.end);
  return ops;
}
