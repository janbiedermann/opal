// Phase H1 of the x-string JavaScript formatter (VSFORMAT.md phase H):
// aligning `%x{}` / backtick bodies of `# backtick_javascript: true` files.
//
// What H1 does and does not do. A multi-line body keeps the relative
// indentation its author wrote (probed over the repository's own 1172
// multi-line bodies: none has a line left of the body base, and JS-internal
// conventions - switch/case bodies one step deeper, closer lines back at
// their opener's level - are what make a naive absolute depth model WRONG
// for 23% of corpus lines, so no absolute model here). What gets fixed is
// the body's ABSOLUTE alignment: the whole body shifts by one uniform delta
// so its base column equals the closing delimiter's column + one indent
// step - the convention 1157/1172 corpus bodies already follow and the one
// broken by pasting a body into new nesting. When the closer is not alone
// on its line (`%x{\n  foo() }`) the base is meaningless and the body is
// left verbatim. H1 SHIFTS and nothing else: it never trims blank-line
// whitespace, never touches a gap between tokens, never adds or removes a
// newline.
//
// Safety model (the whitespace-only invariant):
// - Only the leading whitespace of body lines changes. Newlines never
//   move, so JavaScript's automatic semicolon insertion cannot change
//   behavior, and no token crosses a line.
// - Bodies of files WITHOUT the backtick_javascript magic comment are
//   shell commands at run time: never touched.
// - Verbatim zones inside a body are not shifted: lines starting inside a
//   `#{...}` interpolation (that text is Ruby), and lines starting inside a
//   JavaScript token or comment - a template literal chunk or a string
//   continued with `\`+newline carries its leading spaces as CONTENT, and
//   block-comment continuation lines stay as written.
// - A body whose JavaScript does not even tokenize is left verbatim (the
//   x-string lint reports it).
// - The single-line-body rule of the compiler (a one-content-line body
//   splices as an EXPRESSION, a multiline one as statements) is untouched:
//   H1 never adds or removes newlines.
//
// Interpolations are masked with `_` (same length, newlines KEPT) before
// tokenizing, the xstring_lint.mjs trick adapted so line structure
// survives. The acorn import is by path, never the bare specifier: the
// js_linker resolves relative paths only (see xstring_lint.mjs' header).
import { walk } from "../node.mjs";
import { tokenizer } from "../../../../node_modules/acorn/dist/acorn.mjs";

const TOKENIZE_OPTS = { ecmaVersion: "latest", allowReturnOutsideFunction: true };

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

// Ops for one x-string node (pushed into `ops`), over the source text.
function bodyOps(node, source, opts, env, ops) {
  const step = opts.tabSize;
  const spans = bodySpans(node);
  if (spans === null) return;
  const bodyStart = spans[0].start;
  const bodyEnd = spans[spans.length - 1].end;
  if (bodyEnd <= bodyStart || !source.slice(bodyStart, bodyEnd).includes("\n")) return;

  // The closer must sit alone on its line (only whitespace before it): that
  // column is the body's alignment anchor. `%x{ ... }` on one logical tail
  // line has no anchor.
  const closerAt = node.location.end - 1;
  const lineStarts = env.offsets;
  let lo = 0;
  let hi = lineStarts.length - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (lineStarts[mid] <= closerAt) lo = mid;
    else hi = mid - 1;
  }
  const closerLineStart = lineStarts[lo];
  if (!/^[\t ]*$/.test(source.slice(closerLineStart, closerAt))) return;
  const closerCol = colWidth(source, closerLineStart, closerAt, step);

  const masks = spans.filter((s) => s.mask).map((s) => [s.start, s.end]);
  const inMask = (off) => masks.some(([ms, me]) => ms <= off && off < me);

  // FAST path (taken by 1157/1172 corpus bodies): a mask-only line scan for
  // the smallest non-blank content column, using the interpolation masks
  // straight from the AST parts - no JavaScript tokenizer. When that base
  // already equals closerCol + step there is nothing to shift and the body
  // is done. (A template/comment line sitting exactly at the target could
  // hide a real shift here; that only ever MISSES an alignment, never
  // corrupts one - the next edit surfaces it.)
  let fastBase = Infinity;
  {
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
  const target = closerCol + step;
  if (fastBase === target) return; // aligned: no shift, no tokenizer

  // Slow path (a real misalignment): tokenize the masked body for the
  // verbatim zones - which line starts sit inside a JavaScript token
  // (template chunk, continued string, ...) or a comment. Masking keeps
  // newlines so the body's line structure survives.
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
  const opaque = []; // [start, end) ranges whose interior lines stay verbatim
  try {
    const it = tokenizer(masked, {
      ...TOKENIZE_OPTS,
      onComment: (block, text, s, e) => opaque.push([bodyStart + s, bodyStart + e]),
    });
    for (;;) {
      const t = it.getToken();
      if (t.type.label === "eof") break;
      opaque.push([bodyStart + t.start, bodyStart + t.end]);
    }
  } catch {
    return; // not even valid tokens: leave the whole body verbatim
  }

  // The lines a shift may move ("owned"): start outside every mask and
  // outside every token/comment interior, and carry content (blank lines
  // take no part in the alignment - H1 shifts, it never trims).
  const owned = []; // { lineStart, wsEnd, cols }
  {
    let off = source.indexOf("\n", bodyStart) + 1;
    while (off > 0 && off < bodyEnd && off < closerLineStart) {
      const nextNl = source.indexOf("\n", off);
      const lineEnd = nextNl < 0 || nextNl > bodyEnd ? bodyEnd : nextNl;
      if (!inMask(off) && !opaque.some(([ts, te]) => ts < off && off < te)) {
        let ws = off;
        while (ws < lineEnd && (source.charCodeAt(ws) === 32 || source.charCodeAt(ws) === 9)) ws++;
        const ch = ws < lineEnd ? source.charCodeAt(ws) : -1;
        if (ch !== -1 && ch !== 10 && ch !== 13) owned.push({ lineStart: off, wsEnd: ws, cols: colWidth(source, off, ws, step) });
      }
      off = nextNl < 0 ? bodyEnd : nextNl + 1;
    }
  }
  if (owned.length === 0) return;

  // One uniform shift aligns the body base (the minimum owned line's
  // column - no owned line sits left of it, probed) to closerCol + step.
  let base = Infinity;
  for (const l of owned) if (l.cols < base) base = l.cols;
  const delta = target - base;
  if (delta === 0) return; // the fast base was held down by a verbatim line
  for (const l of owned) {
    const cols = Math.max(0, l.cols + delta);
    if (cols === l.cols) continue;
    ops.push({ start: l.lineStart, end: l.wsEnd, text: indentText(cols, opts) });
  }
}

// Whitespace ops aligning every multi-line x-string body of a
// `# backtick_javascript: true` document. Sorted, non-overlapping; the
// caller drops any op that overlaps a Ruby-side op.
export function bodyAlignOps(env, source, opts) {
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
