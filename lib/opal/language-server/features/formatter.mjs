// The builtin textDocument/formatting layouter (VSFORMAT.md §5 option C,
// stage F1; the delegation seam stays features/formatting.mjs, docs/LSP.md
// §9 P7). It edits whitespace only: the document is lexed to Opal-parser
// tokens (sorted by offset - prism's lex order emits heredoc bodies before
// the invocation line's tokens, VSFORMAT.md §4) and only the inter-token
// gaps and blank-line runs are rewritten. Tokens themselves emit verbatim,
// so x-string and regexp bodies, %w separators (WORDS_SEP tokens), heredoc
// bodies, comment text and the __END__ DATA section - all token interiors -
// can never change, which is the dialect-safety promise. A document that
// does not parse, or has no tokens, answers null (the parse gate owns
// broken files; formatting must not reflow what it flagged).
//
// Policies as landed in F1: line-leading indent is kept verbatim (F2 sets
// it); same-line whitespace runs collapse to one space; end-of-line
// whitespace is stripped (a CRLF's \r belongs to the newline and stays);
// runs of blank-line tokens collapse to one blank line, dropping at the
// file start and end; the document gets a final newline unless it is
// empty or ends inside __END__.
import { parseWithMetadata } from "../../parser/index.mjs";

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

  // Gap rewrite, plus blank-line runs (runs of consecutive BLANK_TOKENs,
  // which is how prism lexes blank lines, VSFORMAT.md §7 F1 note).
  let heredoc = 0;
  let cursor = 0;
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i];
    const gap = source.slice(cursor, t.start);
    const prev = toks[i - 1] ?? null;
    if (gap !== "" && heredoc === 0) pushGap(push, source, cursor, t, gap, prev);
    if (t.type === "PM_TOKEN_HEREDOC_START") heredoc += 1;
    else if (t.type === "PM_TOKEN_HEREDOC_END") heredoc = Math.max(0, heredoc - 1);
    cursor = t.end;
  }

  // Blank-line runs: maximal runs of consecutive blank tokens with only
  // whitespace between them. Interior runs keep their first token (max one
  // blank line); a run touching the file start or end drops entirely.
  let i = 0;
  while (i < toks.length) {
    if (toks[i].type !== BLANK_TOKEN) { i++; continue; }
    let j = i;
    while (j + 1 < toks.length && toks[j + 1].type === BLANK_TOKEN &&
      BLANKISH.test(source.slice(toks[j].end, toks[j + 1].start))) j++;
    const atStart = toks.slice(0, i).every((t) => t.type === BLANK_TOKEN);
    const atEnd = toks.slice(j + 1).every((t) => t.type === BLANK_TOKEN);
    // Interior runs keep their first blank token (one blank line); a run
    // touching the file start or end drops entirely.
    const from = atStart || atEnd ? i : i + 1;
    for (let k = from; k <= j; k++) push(toks[k].start, toks[k].end, "");
    i = j + 1;
  }

  // Final newline, except for documents whose last token is __END__ (the
  // token spans the DATA section to EOF) - the tail gap itself is also
  // whitespace-trimmed.
  const last = toks[toks.length - 1];
  if (last.type !== "PM_TOKEN___END__") {
    const tail = source.slice(cursor);
    if (BLANKISH.test(tail)) {
      const text = /[\n\r]$/.test(source) ? "" : "\n";
      push(cursor, source.length, text);
    }
  }

  return mergeOps(ops);
}

// The desired text of one inter-token whitespace gap.
function pushGap(push, source, start, tok, gap, prev) {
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
    // Line-leading whitespace: the indent - F2's territory, kept verbatim.
  } else if (HORIZONTAL.test(gap)) {
    push(start, end, " ");
  }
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
