# @opal/parser

**Opal's Ruby parser, as an npm package.** A port of Ruby's [Prism](https://github.com/ruby/prism)
2.1 parser to plain ES2024 modules — no WASM, no native build, no runtime
dependencies. One ~1.3 MB package that parses Ruby **in process**, in Node.js 22+
and in current browsers (Chrome, Firefox, Safari). This is the same parser the
Opal toolchain and its language server parse Ruby with; the repository's browser
legs exercise it directly.

Not to be confused with `require "opal-parser"` — that is Opal's *Ruby-side*
compiler bridge (Ruby code that lets a Ruby program call the compiler). This
package is the **JavaScript library**: give it Ruby source, get a syntax tree.

## Install

```sh
npm install @opal/parser
```

ESM, everywhere:

```js
import { parse } from "@opal/parser";
```

CommonJS: on Node.js 22.12+ `require()` of an ES module works, otherwise use
`await import("@opal/parser")`.

Every `js` block in this README is extracted and executed against the packed
package by `npm run parser-readme-check`, so the documentation cannot rot.

## A sixty-second tour

```js
import assert from "node:assert";
import { parse } from "@opal/parser";

const code = "user.greet('Ada') if user";
const { value, errors } = parse(code);
assert.deepEqual(errors, []);

// The AST is plain objects: ProgramNode > StatementsNode > IfNode > ...
const statement = value.statements.body[0];
assert.equal(statement.type, "IfNode");
assert.equal(statement.statements.body[0].type, "CallNode");
assert.equal(statement.statements.body[0].name, "greet");

// Every node carries `location`: UTF-16 offsets into the string you passed,
// so code.slice() gives you the exact source text back:
assert.equal(
  code.slice(statement.location.start, statement.location.end),
  "user.greet('Ada') if user",
);
```

## The offset model

JavaScript strings are UTF-16, and every offset this parser reports — node
`location`s, `*_loc` spans, diagnostics, tokens, the `offsets` line table — is a
**UTF-16 code-unit index into the exact string you passed in**. That makes
`code.slice(loc.start, loc.end)` always exact, with no decoding step and no
character/byte confusion:

```js
import assert from "node:assert";
import { parseWithMetadata, envelopeOffsetsToBytes } from "@opal/parser";

const code = "😀 = 1\n";
const { ast } = parseWithMetadata(code);
const nameLoc = ast.statements.body[0].name_loc;
assert.deepEqual(nameLoc, { start: 0, end: 2 }); // 😀 is two UTF-16 code units
assert.equal(code.slice(nameLoc.start, nameLoc.end), "😀");
```

When you *do* want UTF-8 bytes — a wire format, a byte-indexed backend, or
byte-for-byte parity with CRuby's Prism — convert one envelope in place.
`envelopeOffsetsToBytes(envelope, source)` rewrites every offset key (and
`BigInt`s, see below) into the byte domain:

```js
import assert from "node:assert";
import { parseWithMetadata, envelopeOffsetsToBytes } from "@opal/parser";

const code = "😀 = 1\n";
const wire = parseWithMetadata(code);
envelopeOffsetsToBytes(wire, code);
assert.deepEqual(wire.ast.statements.body[0].name_loc, { start: 0, end: 4 }); // 4 UTF-8 bytes
```

## API

All paths below are from `@opal/parser` unless a subpath is shown.

### `parse(code) → { value, errors, warnings }`

The quick form. `value` is the `ProgramNode` (POJO — see *Reading the AST*),
`errors`/`warnings` are structured diagnostics. Parsing **never throws on bad
Ruby** — see *Error recovery*.

### `parseWithMetadata(code, options?, wantTokens?) → envelope`

The full envelope, the same shape the CLI prints:

```js
import assert from "node:assert";
import { parseWithMetadata } from "@opal/parser";

const code = "# a comment\n# frozen_string_literal: true\nx = 1\n__END__\ndata here\n";
const e = parseWithMetadata(code);

assert.deepEqual(e.ast.type, "ProgramNode");
assert.equal(e.comments[0].type, "inline");                       // comments: {type, start, end}
assert.deepEqual(e.magic_comments[0], {                          // resolved key/value + spans
  key: "frozen_string_literal", value: "true",
  key_start: 14, key_end: 35, value_start: 37, value_end: 41,
});
assert.equal(e.data_loc.end, code.length);                       // the __END__ payload, or null
assert.equal(e.offsets.at(1), 12);                               // line table: offset where each line starts
assert.equal(e.start_line, 1);
assert.equal(e.encoding, "UTF-8");                               // the declared encoding name
```

Pass `true` as the third argument to also get `tokens` (`{type, value, start,
end}`) from the same parse pass — cheaper than a separate `lexWithMetadata`.

### `lexWithMetadata(code, options?) → { tokens, errors, warnings, offsets, start_line, encoding }`

Lex-only: no AST is built. Each token carries its prism token **name**, its
source `value`, its UTF-16 span, and `lex_state` (the lexer state at emission,
as Ripper's token comparison needs):

```js
import assert from "node:assert";
import { lexWithMetadata } from "@opal/parser";

const { tokens } = lexWithMetadata("1 + 2");
assert.deepEqual(tokens.map((t) => t.type),
  ["PM_TOKEN_INTEGER", "PM_TOKEN_PLUS", "PM_TOKEN_INTEGER", "PM_TOKEN_EOF"]);
assert.equal(tokens[1].value, "+");
```

### `@opal/parser/ast` and `@opal/parser/token_type`

The envelope spells token types as **names** (`"PM_TOKEN_PLUS"`); `ast.mjs`
exports the numbers, `token_type.mjs` translates between them:

```js
import assert from "node:assert";
import { lexWithMetadata } from "@opal/parser";
import { PM_TOKEN_PLUS } from "@opal/parser/ast";
import { pm_token_type_name, pm_token_type_human } from "@opal/parser/token_type";

assert.equal(PM_TOKEN_PLUS, 136);
assert.equal(pm_token_type_name(PM_TOKEN_PLUS), "PLUS");
assert.equal(pm_token_type_human(PM_TOKEN_PLUS), "'+'"); // prism's human form for operators
```

### `getLastParseMs() → number`

Wall-clock milliseconds of the **last** `parse`/`parseWithMetadata`/
`lexWithMetadata` call (the parse pass itself, not conversion). Handy for
in-app instrumentation; the repo benchmarks are the place for authoritative
numbers (see *Performance*).

### `inspect(code) → string`

A pretty-printed tree dump (2-space JSON, `BigInt`s rendered as `1234n`) — a
debugger's friend, not a serialization format.

### `envelopeOffsetsToBytes(envelope, source) → envelope`

Mutates an envelope in place for the **wire format**: UTF-16 offsets become
UTF-8 byte offsets (via the line table, O(1) per lookup after one pass), and
`BigInt` literal values become `"@@1234…@@"` strings (`FloatNode` values
`"@@F:1.5@@"`), because JSON has no bigint. See *Reading the AST*.

### `version() → string`

The **Opal** version this parser was packaged from (the parser has no release of
its own; see *Versioning*). The grammar it implements is a separate fact — Prism
2.1 — documented here rather than answered as a number.

```js
import assert from "node:assert";
import { version } from "@opal/parser";
import pkg from "@opal/parser/package.json" with { type: "json" };

// version() and the manifest are the same release, in the two syntaxes
// (Opal spells a dev line "4.1.0dev", npm requires "4.1.0-dev"):
assert.equal(version().replace(/dev$/, "-dev"), pkg.version);
```

### Options

The `options?` argument is a plain object. Keys read directly:

| key | value | effect |
|---|---|---|
| `line` | number | first line of the source (`start_line` in the envelope) |
| `encoding` | string | declared encoding name (`encoding` in the envelope; no transcoding — see *What it is not*) |
| `frozen_string_literal` | `PM_OPTIONS_FROZEN_STRING_LITERAL_*` (a **number**) | adds the `frozen` flag to plain string literals |
| `partial_script` | boolean | the source is a fragment: `break`/`next`/`redo`/`yield` outside a loop/method are allowed |
| `main_script` | boolean | it is the program CRuby would run: shebang / `-x` handling |
| `command_line` | bitmask `PM_OPTIONS_COMMAND_LINE_*` | CRuby's `-aeflnpx` flags (see `cli.mjs`) |
| `version` | `PM_OPTIONS_VERSION_*` (a **number**) | parse as that CRuby grammar |
| `filepath` | string | kept on the parser for consumers; the envelope does not report it |

The `@opal/parser/options` subpath exports the `pm_options_*` setters and every
`PM_OPTIONS_*` constant. The setters are the faithful door: `version` **must**
go through `pm_options_version_set` to use a string (`"3.4"`, `"latest"` — it
returns `false` for an unknown one), and `command_line_set` accepts CRuby-style
letters (`"np"`). `scopes` is **not** a plain key: it carries `locals_count`
bookkeeping, so use the scope setters:

```js
import assert from "node:assert";
import { parse, parseWithMetadata } from "@opal/parser";
import {
  pm_options_scopes_init, pm_options_scope_get, pm_options_scope_init,
  pm_options_scope_forwarding_set, pm_options_version_set,
  PM_OPTIONS_SCOPE_FORWARDING_ALL, PM_OPTIONS_VERSION_CRUBY_3_3,
} from "@opal/parser/options";

// scopes: tell the parser which locals surround the fragment, exactly like
// CRuby's PRISM for eval. A bare `x` is a local read, not a method call:
const opts = {};
pm_options_scopes_init(opts, 1);
const scope = pm_options_scope_get(opts, 0);
pm_options_scope_init(scope, 1);
scope.locals[0] = "x";
assert.equal(parseWithMetadata("x", opts).ast.statements.body[0].type,
  "LocalVariableReadNode");
assert.equal(parse("x").value.statements.body[0].type, "CallNode"); // without it

// and `m(...)` needs the scope's forwarding flags:
pm_options_scope_forwarding_set(scope, PM_OPTIONS_SCOPE_FORWARDING_ALL);
assert.deepEqual(parseWithMetadata("m(...)", opts).errors, []);

// grammar version: the POJO takes the numeric enum — a string there is read as
// a number and silently ignored — while the setter accepts "3.3", "4.1",
// "latest" and returns false for anything else:
assert.equal(pm_options_version_set({}, "3.4", 3), true);
assert.equal(pm_options_version_set({}, "1.0", 3), false);
assert.equal(
  parseWithMetadata("if x = 1\nend\n", { version: PM_OPTIONS_VERSION_CRUBY_3_3 })
    .warnings[0].type,
  "equal_in_conditional_3_3", // versus "equal_in_conditional" on the latest grammar
);
```

## Reading the AST

Nodes are **POJOs** — plain objects with a `type`, never classes, never
`instanceof`. Common keys: `type`, `location` (`{start, end}`), `node_id` (a
per-parse id), `flags` (an array of names, e.g. `["static_literal", "frozen"]`)
and `locals` on scopes.

The trap that catches everyone: a field like `name` holds the **value** (`"greet"`),
while its **span** lives in a sibling `*_loc` key (`name_loc`). The same split
runs through the whole grammar — `def_keyword_loc`, `operator_loc`, `end_keyword_loc`,
`opening_loc`, `content_loc`, `closing_loc`, … — so you can always slice the
source a node was spelled from.

Literal values are real JS values: `IntegerNode`/`FloatNode` carry `Number`s,
and an integer beyond 2^53 carries a **`BigInt`** — which JSON cannot serialize:

```js expect-fail
import { parse } from "@opal/parser";
// TypeError: Do not know how to serialize a BigInt
JSON.stringify(parse("n = 123456789012345678901234567890\n").value);
```

For JSON transport, run the envelope through `envelopeOffsetsToBytes` first —
it replaces bigints with `"@@…@@"` wire strings and moves every offset to
UTF-8 bytes (CRuby's Prism reports bytes, so this form matches it):

```js
import assert from "node:assert";
import { parseWithMetadata, envelopeOffsetsToBytes } from "@opal/parser";

const src = "n = 123456789012345678901234567890\n";
const wire = parseWithMetadata(src);
envelopeOffsetsToBytes(wire, src);
assert.equal(wire.ast.statements.body[0].value.value,
  "@@123456789012345678901234567890@@");
JSON.parse(JSON.stringify(wire)); // round-trips
```

The full node grammar is the vendored
[`prism-2.1.0.config.yml`](https://github.com/opal/opal/blob/master/lib/opal/parser/prism-2.1.0.config.yml)
in the repository; `docs/parser.md` summarizes the model.

## Recipes

Walk every node (children are any object property that is a node or an array of
them):

```js
import assert from "node:assert";
import { parse } from "@opal/parser";

function walk(node, visit) {
  if (typeof node !== "object" || node === null) return;
  if (Array.isArray(node)) { for (const item of node) walk(item, visit); return; }
  if (typeof node.type === "string" && node.type.endsWith("Node")) visit(node);
  for (const child of Object.values(node)) walk(child, visit);
}

const names = [];
walk(parse("def m(a); a + n; end").value, (node) => {
  if (node.type === "CallNode") names.push(node.name);
});
assert.deepEqual(names, ["+", "n"]); // `def m` is a DefNode, not a CallNode
```

Find the first node of a type, breadth-first (shallowest node wins):

```js
import assert from "node:assert";
import { parse } from "@opal/parser";

function findNode(root, type) {
  const queue = [root];
  while (queue.length > 0) {
    const node = queue.shift();
    if (typeof node !== "object" || node === null) continue;
    if (node.type === type) return node;
    for (const value of Object.values(node))
      if (typeof value === "object" && value !== null) queue.push(value);
  }
  return null;
}

const hash = findNode(parse("opts = { a: 1 }").value, "IntegerNode");
assert.equal(hash.value, 1);
```

Report diagnostics with line/column, from the envelope's `offsets` line table:

```js
import assert from "node:assert";
import { parseWithMetadata } from "@opal/parser";

function locate(offsets, offset) {
  let line = 0;
  while (line + 1 < offsets.length && offsets[line + 1] <= offset) line++;
  return { line: line + 1, column: offset - offsets[line] + 1 };
}

const e = parseWithMetadata("a = 1\nfoo(\nbar\n");
const at = locate(e.offsets, e.errors[0].start);
assert.equal(e.errors[0].type, "argument_term_paren");
assert.deepEqual(at, { line: 3, column: 4 }); // UTF-16 columns: a code unit, not a character
```

Drive it from any language through the bundled CLI (`opal-parse`), which prints
the full envelope as JSON on stdout: `-e <code>`, `--stdin`, `--lex` (tokens),
`--json-in` (read `{source, filepath, line, lex}` from stdin) and `--time`
(parse timing on stderr).

```js
import assert from "node:assert";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const cli = fileURLToPath(import.meta.resolve("@opal/parser/cli"));
const run = spawnSync(process.execPath, [cli, "-e", "puts 1"], { encoding: "utf8" });
assert.equal(run.status, 0, run.stderr);
const envelope = JSON.parse(run.stdout);
assert.equal(envelope.ast.statements.body[0].type, "CallNode");
```

## Error recovery

Bad Ruby is data, not an exception. A truncated file still returns a tree —
recovered nodes are marked — plus a structured error per problem:

```js
import assert from "node:assert";
import { parse } from "@opal/parser";

const { value, errors } = parse("def x(");
assert.equal(value.type, "ProgramNode");          // a partial tree, never null
assert.ok(errors.some((e) => e.type === "def_params_term_paren"));
assert.equal(errors[0].level, "syntax");          // diagnostics: {type, message, level, start, end}
```

This is what makes the parser usable in editors and linters: parse on every
keystroke, act on `errors`/`warnings`.

## In the browser

The package is plain ESM and browser-clean: the modules outside `cli.mjs` and
`bin/` use no `process`, `require`, `Buffer` or Node builtins (a standing spec
enforces it), and the only host API is `performance.now()`. Serve it over
`http(s)` — `file://` imports are CORS-blocked — and import it directly:

```html
<script type="module">
  import { parse } from "https://esm.sh/@opal/parser";
  const { value, errors } = parse("puts 1");
</script>
```

### The single-file build

For one URL and no import graph, `dist/opal-parser.esm.js` is the whole parser
in one minified file (~410 kB, ~90 kB gzipped): the package modules flattened
by the repository's own linker and terser *name-mangled* — every export keeps
its name and type (`index.d.ts` covers it), only the internals are compressed.
CDNs serve it directly:

```html
<script type="module">
  import { parse } from "https://cdn.jsdelivr.net/npm/@opal/parser/dist/opal-parser.esm.js";
  const { value, errors } = parse("puts 1");
</script>
```

The same artifact is a package subpath, and Node resolves it like any other —
a chromium spec boots this exact file (module *and* module-worker import), and
the packaging contract runs this block from an installed tarball:

```js
import assert from "node:assert";
import { parse, version } from "@opal/parser/esm";

const { value, errors } = parse("x = 1 + 2");
assert.equal(value.type, "ProgramNode");
assert.deepEqual(errors, []);
assert.equal(typeof version(), "string");
```

It runs inside a module **worker** too — the entry below is a real parse and
runs under Node exactly as it does on the worker thread:

```js
import assert from "node:assert";
import { parse } from "@opal/parser";

// worker.mjs — served as /worker.mjs, `new Worker("/worker.mjs", { type: "module" })`.
// One trap: a *blob*-URL worker cannot resolve `import "@opal/parser"`, because the
// bare specifier has no module map to resolve against. Serve the worker from a URL.
const { value } = parse("class Greeter; end");
assert.equal(value.statements.body[0].type, "ClassNode");
```

The Opal repository runs its full Ruby spec suites against this same code in
headless Chrome and Firefox.

## What it is not

- **No encoding tables.** The source is a JS string, so a `# encoding: Shift_JIS`
  magic comment is *reported* (`envelope.encoding`) but the characters are never
  re-decoded, and raw non-UTF-8 bytes cannot be represented. An architectural
  boundary, not a missing feature.
- **No binary serialization.** There is no Prism `dump`/`load` / `serialize`
  format; the POJO envelope is the interchange (with `envelopeOffsetsToBytes`
  for the byte/bigint wire form).
- **Not a Ruby runtime.** It parses; it does not evaluate.

Against the official [`@ruby/prism`](https://www.npmjs.com/package/@ruby/prism):
that is the upstream WASM build (currently grammar 2.3.0) — pick it for out-of-box
byte offsets and the serialization format. Pick `@opal/parser` for zero-dependency
**in-process** JavaScript: no WASM fetch or decode step, direct POJOs, smaller
cold start — and the grammar of Ruby 4.1 (Prism 2.1). Differences today:
`version()` answers Opal's release here, Prism's grammar there; node ids and the
envelope details follow this port's documented model.

## Performance

`getLastParseMs()` reports the last parse pass in wall-clock milliseconds. The
port is a direct translation of the C parser — parse-only through one
~1.1 MB module, no WASM boundary per call. The repository measures it with
`npm run performance` (results under `tmp/performance`) and the numbers are
written up in [`docs/parser_performance.md`](https://github.com/opal/opal/blob/master/docs/parser_performance.md)
in the Opal checkout.

## Versioning, license, links

- **Version.** `version()` and the package version are **Opal's** version — the
  parser is built from the Opal checkout and has no release of its own. A
  development line (`4.1.0dev`) publishes as an npm pre-release (`4.1.0-dev`).
  The implemented **grammar** is Prism 2.1 (the vendored `prism-2.1.0.config.yml`);
  a grammar bump that moves node shapes arrives with an Opal release.
- **License.** MIT — the repository's [LICENSE](https://github.com/opal/opal/blob/master/LICENSE)
  (Copyright Adam Beynon and the Opal contributors), shipped in the package.
  The vendored grammar configuration carries its own MIT text
  (`prism-2.1.0-LICENSE.md`, also shipped).
- **Sources.** The parser lives in [`lib/opal/parser`](https://github.com/opal/opal/tree/master/lib/opal/parser)
  of [opal/opal](https://github.com/opal/opal); the design notes are
  [`docs/parser.md`](https://github.com/opal/opal/blob/master/docs/parser.md)
  and the ~8,500-case suite is [`spec/lib/parser`](https://github.com/opal/opal/tree/master/spec/lib/parser).
  Issues: [opal/opal/issues](https://github.com/opal/opal/issues).
