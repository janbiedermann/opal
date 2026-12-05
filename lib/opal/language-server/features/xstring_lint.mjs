// The x-string JavaScript gate (ACORN.md): every `%x{}` / backtick body of a
// `# backtick_javascript: true` file is parsed as JavaScript, so a body that
// is not valid JavaScript becomes a diagnostic at its exact position in the
// Ruby file - at keystroke speed, before any compilation. Until now broken
// x-string JS surfaced only through `npm run lint` (eslint over the
// *compiled* corelib/stdlib bundles) or at run time.
//
// The parser is acorn, and ACORN.md §1 records why not terser: terser's
// parser is an old acorn fork that *accepts invalid regex literals* (`/x(/`,
// `/x/q`) and is 3-4x slower per body; terser is also not in exe/lsp at run
// time (tasks/lsp/bundle.mjs uses it as the build tool only). The import is
// a path, not the bare specifier, because the builder's js_linker resolves
// relative paths only - it inlines this module into the exe/lsp bundle
// (+123 kB mangled for this half of the graph, measured through
// tasks/lsp/bundle.mjs' link + minify).
//
// What is actually parsed. An x-string body splices into the generated
// JavaScript in one of two positions, and lib/opal/compiler/nodes/x_string.mjs
// picks between them with context this gate does not reproduce (the `return `
// prepend of a tail position, the `(...)` wrap of a receiver position, the
// verbatim splice of a multiline body). So each body is parsed in BOTH
// shapes and only a body that fails *both* is reported - the union rule, which
// ACORN.md §3 settled after a tail-position analysis proved unsound: an
// argument-position body (`Binding.new %x{ function(js){...} }`) is valid as
// an expression and invalid as a statement. Measured over the 4245 x-string
// bodies of this repository: zero false positives, and 100% of the effective
// mutations of a mutation test caught (tmp/xslint/shapes.mjs, mutate.mjs).
//
// The wrappers are `async` because Opal's `# await:` poison rewrites call
// sites into `await ...` inside a plain def body (stdlib/await.rb is that
// shape), which is legal JavaScript only in an async function. Interpolations
// are masked with a same-length run of `_` - one identifier token, so every
// surrounding JS token keeps its file offset and the span is valid in both
// expression and statement position (whitespace would strand a dangling
// `+ 1`). An interpolation next to identifier characters merges with them
// (`a#{b}c` -> `a____c`), the one known imprecision; it cannot invent an
// error, only hide one in that token.
import { walk } from "../node.mjs";
import { parse as jsParse } from "../../../../node_modules/acorn/dist/acorn.mjs";

const ACORN_OPTIONS = {
  ecmaVersion: "latest",
  sourceType: "script",
  // x-string bodies splice into method bodies, so a bare `return` at the
  // top of one is normal (`return #{...}` shapes aside, the compiler's own
  // prepend of `return ` is exactly this).
  allowReturnOutsideFunction: true,
};

const SHAPES = [
  // the splice as a sequence of statements (tail position, block bodies)
  { head: "(async function $l(){\n", tail: "\n})" },
  // the splice as one expression (argument, receiver and assignment positions)
  { head: "(async function $l(){ __e = (\n", tail: "\n); })" },
];

// The JavaScript text of an x-string node, with the interpolations masked:
// { start, text }, where `start` is the UTF-16 offset of text[0] in the
// source, so a body-relative offset maps to a file offset by adding it.
export function xstringBody(node, source) {
  const parts = node.type === "XStringNode" ? [node] : node.parts;
  const spans = [];
  for (const part of parts) {
    if (part.type === "XStringNode" || part.type === "StringNode") {
      const loc = part.content_loc ?? part.location;
      spans.push({ start: loc.start, end: loc.end, mask: false });
    } else if (part.type === "EmbeddedStatementsNode" || part.type === "EmbeddedVariableNode") {
      spans.push({ start: part.location.start, end: part.location.end, mask: true });
    } else {
      return null; // an unexpected part shape: say nothing rather than guess
    }
  }
  if (spans.length === 0) return null;
  const start = spans[0].start;
  const end = spans[spans.length - 1].end;
  if (end <= start) return null;
  // Assemble by slice, never by char code: a non-ASCII character (the
  // Japanese comments corelib carries) copied as a code point would splice
  // as its decimal digits, and a digit run next to an interpolation mask
  // reads to acorn as a malformed numeric separator.
  let text = "";
  let cursor = start;
  for (const span of spans) {
    if (span.start > cursor) text += " ".repeat(span.start - cursor); // a delimiter gap
    text += span.mask ? "_".repeat(span.end - span.start) : source.slice(span.start, span.end);
    cursor = span.end;
  }
  if (text.trim() === "") return null;
  return { start, text };
}

// Every x-string node of a parsed document, in source order.
function collectXstrings(ast) {
  const out = [];
  walk(ast, (node) => {
    if (node.type === "XStringNode" || node.type === "InterpolatedXStringNode") out.push(node);
  });
  out.sort((a, b) => a.location.start - b.location.start);
  return out;
}

// The one acorn message family that deserves its own code: a broken regexp
// literal. acorn reports V8's own RegExp-constructor text, which espree
// answers identically, so the prefix is stable for the pinned acorn (a fixture
// pins it).
const REGEXP_ERROR = /^Invalid regular expression\b/;

// acorn ends every parse message with its own `(line:col)`. Those are
// *wrapper* coordinates, so the user reads a position that matches nothing
// on screen; the diagnostic's range is the position and the message should
// carry only the reason.
const ACORN_POSITION = / \(\d+:\d+\)$/;

// Parse one body in both shapes. Returns null when either shape accepts it,
// otherwise the error that parsed furthest into the body (the one whose
// position is deepest: the shallowest error of a shape that gave up early
// would point at noise).
function checkBody(text) {
  let deepest = null;
  for (const shape of SHAPES) {
    let error;
    try {
      jsParse(shape.head + text + shape.tail, ACORN_OPTIONS);
      return null;
    } catch (e) {
      error = e;
    }
    const offset = errorPosition(error) - shape.head.length;
    if (deepest === null || offset > deepest.offset) deepest = { error, offset };
  }
  return deepest;
}

// acorn gives an absolute character offset in `pos` (and a 1-based `loc`);
// fall back to the loc + the wrapper head for the rare error without a pos.
function errorPosition(error) {
  if (typeof error.pos === "number") return error.pos;
  const loc = error.loc;
  if (loc && loc.start) return loc.start.offset ?? 0;
  return 0;
}

// The gate, in the shape the other gates take: a Document in, LSP
// Diagnostics out. Files without `# backtick_javascript: true` are skipped:
// there a backtick body is a *shell command* at run time (the AGENTS.md
// warning), so parsing it as JavaScript would be wrong - stdlib/irb/command/
// irb_info.rb (`chcp`) is the pinned example.

// The acorn verdicts, memoized per Document by body *text*: the whole input
// of the parse maps to the failure or null. checkBody is a pure function of
// that text, and a keystroke changes one of the 230 bodies of
// opal/corelib/string.rb while the other 229 keep their text - without this
// the gate re-parses every body on every edit (measured: 11.4 ms of acorn for
// that file, the whole of the +7 ms keystroke cost, ACORN.md §7). Keyed
// weakly on the Document, so the memo dies with the document; MAX_VERDICTS
// keeps a long editing session in one body from growing it without bound.
const VERDICTS = new WeakMap();
const MAX_VERDICTS = 4096;

function verdictMemo(document) {
  let memo = VERDICTS.get(document);
  if (memo === undefined) {
    memo = new Map();
    VERDICTS.set(document, memo);
  } else if (memo.size > MAX_VERDICTS) {
    memo.clear(); // only a pathological session reaches this; a fresh map costs one re-parse
  }
  return memo;
}

export function xstringDiagnostics(document) {
  const parseResult = document.parse();
  if (parseResult.syntaxError) return []; // the parse gate already owns the file
  const magic = parseResult.envelope.magic_comments;
  if (!magic.some((m) => m.key === "backtick_javascript" && m.value === "true")) return [];

  const memo = verdictMemo(document);
  const source = document.source;
  const out = [];
  for (const node of collectXstrings(parseResult.ast)) {
    const body = xstringBody(node, source);
    if (body === null) continue;
    let failure;
    if (memo.has(body.text)) {
      failure = memo.get(body.text);
    } else {
      failure = checkBody(body.text);
      memo.set(body.text, failure);
    }
    if (failure === null) continue;

    // Clamp into the body: an error at the synthetic wrapper's closing
    // token (`unexpected end of input`) belongs at the body's last line.
    let offset = failure.offset;
    if (offset < 0) offset = 0;
    if (offset > body.text.length - 1) offset = body.text.length - 1;
    const start = parseResult.position(body.start + offset);
    out.push({
      range: { start, end: { line: start.line, character: start.character + 1 } },
      severity: 1,
      source: "opal",
      code: REGEXP_ERROR.test(failure.error.message) ? "xstring-regexp" : "xstring-syntax",
      message: `${failure.error.message.replace(ACORN_POSITION, "")} (in x-string JavaScript)`,
    });
  }
  return out;
}
