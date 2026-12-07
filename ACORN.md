# ACORN.md — x-string JS lint for the language server (implementation plan)

Working doc, uncommitted. Status: **planned, not started**. Evaluation done
2026-12-05 (harness in `tmp/xslint/`, throwaway: `extract.mjs`, `bench.mjs`,
`messages.mjs`, `features.mjs`, `link_probe2.mjs`).

## 0. Goal

When a Ruby file open in the editor contains `%x{}`/backtick JavaScript
(x-strings), the language server parses that JavaScript with **acorn** and
publishes syntax diagnostics at exact positions in the Ruby file — before
compilation, at keystroke speed. Today broken x-string JS surfaces only via
`npm run lint` (eslint over the *compiled* corelib/stdlib bundles) or as a
runtime failure; `spec/lib/fixtures/compiler_rewrites.json`-level traps like
the AGENTS.md `return throw "x"` miscompile, `Uncaught token` splices and
invalid regex literals have no editor-time signal.

## 1. Parser choice (settled by the evaluation — do not re-open)

**acorn** (`node_modules/acorn`, 8.16). Measured over the real corpus —
4245 x-string bodies (1.47 MB JS) from 146 files in `opal/ stdlib/ lib/opal`:

| candidate | verdict |
|---|---|
| **acorn** | fastest (29 ms / 1039-body corpus, 4.3 µs tiny body, 0.3 ms import); validates regex literals (`/x(/` → `Invalid regular expression: Unterminated group`); error carries `e.loc` + `e.pos`; links cleanly through js_linker (below) |
| espree | identical verdicts, 20% slower, 16 ms import; only worth it if real ESLint **rules** (not just syntax) are wanted later — it is acorn + ESLint's AST layer |
| terser | rejected: 3–4x slower (25 µs tiny body), its parser is an old acorn fork that **accepts invalid regex literals** (`/x(/`, `/x/q`), terser is not in `exe/lsp` at runtime anyway (`tasks/lsp/bundle.mjs` uses it as the build tool; the compiler core never imports `cli/minify.mjs`), and its `createRequire`-of-`lib/opal/dependencies` load is the pattern a SEA cannot resolve |

Feature coverage was a three-way tie on the ES2024 target (all accept
`?.`/`??=`/class+private fields/static blocks/RegExp `v`/`using`; all reject
`do` expressions) — see `tmp/xslint/features.mjs`. The decision rests on
speed + regex validation + linkability.

## 2. The core design (as built in M1): per-body, two shapes, union rule

**Superseded:** the "one whitespace-masked JS view per file" idea. It is a
cute trick (all 146 repo files do parse as one synthesized program, 49 ms
for 5.66 MB) but it can only test **one** shape, and one shape is not
sound - see §3. What ships instead is one acorn parse per body:

1. From the document's Prism AST (`document.parse().ast`, already cached
   per edit), collect every `XStringNode` / `InterpolatedXStringNode`.
2. Extract its JavaScript text with `xstringBody(node, source)`:
   - static segments spliced **raw by slice** from `part.content_loc`
     (never `unescaped` - the source text is what the compiler splices,
     and it keeps the offset identity);
   - `EmbeddedStatementsNode` / `EmbeddedVariableNode` masked with a
     **same-length run of `_`**: one identifier token, so every surrounding
     JS token keeps its file offset and the span is valid in both
     expression and statement position. Whitespace padding is wrong (it
     strands `+ 1` from `#{x} + 1`);
   - `{ start, text }`, where `start` is the UTF-16 offset of `text[0]`,
     so a body-relative error offset maps to a file offset by addition,
     then through `parseResult.position()` (the envelope line table).
     Both sides UTF-16 already - no conversion anywhere.
3. Parse the body in **both** shapes, and report only if **both** fail:
   ```js
   { head: "(async function $l(){\n",   tail: "\n})" },      // statements
   { head: "(async function $l(){ __e = (\n", tail: "\n); })" }, // one expression
   ```
   with `{ ecmaVersion: "latest", sourceType: "script",
   allowReturnOutsideFunction: true }`.
   - the wrapper is **async** because Opal's `# await:` poison rewrites
     call sites into `await ...` inside a plain def body (stdlib/await.rb
     is that shape) - legal JavaScript only in an async function. That
     body was the only flag the corpus produced until the wrapper changed;
   - `allowReturnOutsideFunction` because a tail-position splice is
     `return <body>` (the compiler's own prepend);
   - when both shapes fail, report the error that parsed **furthest into**
     the body: the shallowest error of a shape that gave up early points
     at noise.
4. A body whose error offset lands past its own text (an
   `unexpected end of input` at the synthetic closing token) is clamped to
   the body's last character, so a diagnostic never points into Ruby.

Measured on this repository (4245 bodies, 1498 KB of JS, 146 files):
**0 diagnostics** (no false positive) - and the mutation test in
`tmp/xslint/mutate.mjs` shows the rule still **catches** broken
JavaScript: 3029/3095 mutations flagged, and all 66 "misses" were
mutations inserted inside a comment or string literal, i.e. mutations that
never changed the token stream. The per-file cost of the gate itself (the
prism parse is already cached) is 1.5-4 ms on ordinary files and 11.1 ms
on the worst (`opal/corelib/string.rb`, 157 KB, 230 bodies); the whole
repo costs 99 ms.

## 3. Why the position of a body is NOT inferred (the plan's §3 design, dropped)

The first design was: parse in statement shape, and when that fails,
parenthesize the bodies that are in a *tail* position of a def/block/begin
body (because the compiler prepends `return ` there, making
`{status: 1}` legal). The corpus proved that rule unsound and unnecessary:

- Position is decided inside `lib/opal/compiler/nodes/x_string.mjs` by
  `this.returning` (the prepend), `this.isRecv()` (the `(...)` wrap),
  `isSingleLine` (a multiline tail body splices verbatim, its value
  dropped) and `JS_STATEMENT_HEAD` - all of which need the compiler's
  level/context, not a Prism parent test.
- A tail test would have missed the real case: `Binding.new %x{ function(js)
  {...} }` in `opal/corelib/binding.rb` is an **argument**, not a tail -
  valid as an expression, invalid as a statement. Its body starts with
  `function`, so even a `{`/`(` prefix heuristic misses it.
- And inference is simply not needed: parsing both shapes and reporting only
  the intersection of failures answers every one of those cases, at the
  cost of one extra parse for the ~18 bodies per 4200 that fail the
  statement shape.

Consequence for the editor: no code action for these diagnostics. A body
that is valid only in expression position produces no diagnostic at all,
so there is nothing to suggest a rewrite for. (`features/code_actions.mjs`
is therefore untouched by this feature.)

## 4. Magic-comment gate

Lint a file only when its source carries `# backtick_javascript: true`
(probed: 145 of the 146 x-string files do). Read it off the envelope's
`magic_comments` (`parseResult.envelope.magic_comments`, built at
`lib/opal/parser/index.mjs:652-684`; `ParseResult` grows a one-line getter
beside `comments`), not a substring scan. The single outlier,
`stdlib/irb/command/irb_info.rb`, is **correct as is**: its backtick body
is `` `chcp` ``, an intentional shell command — the gate stays silent
there and the file becomes the fixture pinning that side (§11.3).

## 5. Wiring into the server (BUILT at M2)

Feature `lib/opal/language-server/features/xstring_lint.mjs` exports
`xstringDiagnostics(document)`, mirroring the `opal_gate.mjs` shape (a
Document in, Diagnostic POJOs out, `source: "opal"`):

- Import acorn into the static ESM graph by path (four levels up from
  `features/`):
  ```js
  import { parse as jsParse } from "../../../../node_modules/acorn/dist/acorn.mjs";
  ```
  (the plan's first draft said `../../../` - that lands in `lib/`.)
- `server.mjs` `publishParseGate()` → appended (keystroke path, like the
  API gate).
- `server.mjs` `gateDiagnostics()` → included (save + pull
  `textDocument/diagnostic`; `gateDiagnostics` is now the four-gate
  composition: parse + API + x-string always, the Compiler pass only over
  parsing source).
- The feature already returns `[]` when `document.syntaxError` (one place,
  so a call site cannot get it wrong) and when the file has no
  `backtick_javascript` magic comment.
- Diagnostic fields: `severity: 1` (a JS body that does not parse never
  boots), `source: "opal"`, `code: "xstring-syntax"` — or
  `code: "xstring-regexp"` when the message matches
  `/^Invalid regular expression\b/` (§11.2) — message
  `<acorn message minus its own (line:col)> (in x-string JavaScript)`,
  range: the mapped point plus one character (acorn reports a point, not a
  span). acorn's trailing `(line:col)` is **stripped**: it names a position
  in the synthetic wrapper, which matches nothing on screen (pinned).
- **One diagnostic per broken body** (the plan's "one per document" cap was
  written for the unified view, where acorn really does stop at the first
  error). Per-body parsing costs nothing extra and localizes every break.
- **The memo the plan asked for, in a different key.** A
  `{sourceIdentity, diagnostics}` memo would only help the save/pull reuse:
  every keystroke makes a new ParseResult, so the whole file would be
  re-checked anyway. What pays is a memo of the *verdicts* keyed on body
  text, held per Document in a WeakMap: `checkBody` is a pure function of
  that text, and an edit changes one of `opal/corelib/string.rb`'s 230
  bodies while the other 229 keep their text. `MAX_VERDICTS` (4096) bounds a
  long session editing one body. Measured effect in §7.

## 6. Bundling (`exe/lsp`, `exe/lsp.exe`)

Import acorn into the static ESM graph by relative path from the feature:

```js
import { parse as jsParse } from "../../../node_modules/acorn/dist/acorn.mjs";
```

Probed through the exact `tasks/lsp/bundle.mjs` pipeline (`link()` + mangle-only
terser) **from the feature's own import depth**: acorn inlines fine, the
language-server half of the graph plus acorn links to 242 kB raw / **123 kB
mangled**, and the linked blob runs standalone (a broken body flags at the
right position, an object-literal tail and a shell-mode file stay silent).
The exe stays one relocatable file, no new runtime dependency, SEA-safe (no
`require`, no dynamic specifiers — js_linker resolved everything at build).

As built (M2): `exe/lsp` 9,673,484 → **9,798,086 bytes** (+124,602, +1.29%),
which is the probe's +123 kB mangled prediction to the byte-scale. No `require(`
of a userland path and no absolute checkout path appears in the bundle, so it
stays relocatable and SEA-safe; acorn appears only as inlined code.
Before M2 wires the feature into `server.mjs`, the module is not in the graph
at all and the bundles are unchanged.

Notes to record in the file header comment:
- js_linker resolves relative paths only — that's why the import is a path
  into `node_modules`, not the bare `"acorn"`. The lsp build already needs
  node_modules (terser); this adds no new build requirement.
- If offline/no-node_modules builds ever matter, the fallback is committing
  acorn's `dist/acorn.mjs` as a vendored single file under
  `lib/opal/language-server/` (same graph semantics, same probe proves it).
- Keep acorn **out** of every other exe: it enters only the language-server
  graph. `drillSources()` never sees it (it walks `opal/`+`stdlib/`, not
  `node_modules`). Do NOT place it under `stdlib/dependencies/` — that tree
  is embedded into drill/ruby/gem payloads.

## 7. Performance budget (measured against the built module)

The gate's own cost, with the prism parse already cached as the server
caches it (`tmp/xslint/cost.mjs`, min of 5):

| file | size | gate |
|---|---|---|
| `opal/corelib/string.rb` | 157 KB, 230 bodies | **11.1 ms** (repo worst) |
| `opal/corelib/array.rb` | 68 KB | 6.3 ms |
| `stdlib/date.rb` | 57 KB | 3.8 ms |
| `stdlib/stringio.rb` | 48 KB | 1.6 ms |
| `opal/corelib/hash.rb` | 25 KB | 2.1 ms |

Whole repo: 99 ms for all 4245 bodies. Acorn's import cost (~0.3 ms) is
irrelevant in the exe, where it is inlined into the bundle.

**End to end (`benchmark/parser/bench_lsp.mjs`, the built bundles).** Against
the *standard* corpus the gate is free: none of those files carries
`# backtick_javascript: true`, so the magic-comment test short-circuits
(open 133.8 → 138.7 ms, keystroke 63.2 → 59.9 ms: noise on both sides). The
number that matters is a heavy x-string file, measured on copies of
`opal/corelib/{string,hash,process}.rb` (`tmp/lspbench/xcorpus`), comparing
the M2 bundle with a bundle of HEAD built before the wiring:

| file | parse | keystroke, no gate | keystroke, gate cold | keystroke, gate memorized |
|---|---:|---:|---:|---:|
| string.rb (160 KB, 230 bodies) | 4.2 | 6.7 | 14.1 | **7.4-7.8** |
| hash.rb (25 KB) | 1.9 | 4.6 | 9.3 | 7.1-7.8 |
| process.rb (26 KB) | 2.4 | 3.4 | 5.7 | 4.9-5.3 |

The split (`tmp/lspbench/probe.mjs`, min of 4, `string.rb`): walking the AST
and extracting the 230 bodies costs 0.27 ms, acorn over them 6.8 ms for one
shape and 11.4 ms for both - so acorn *is* the whole cost, and the memo
recovers all but ~1 ms of it per keystroke. `didOpen` stays cold (25-30 ms
vs 16-33): one pass per file open, not per keystroke, and the same order as
the 44 ms/97 ms a 640 KB file already costs without any x-string. Verdict:
keep it on the keystroke path, with the memo.

Without the memo the gate costs +7.4 ms per keystroke on the repo's worst
file (+2.3-4.7 ms on the mid-size ones); the plan's escape hatch (move to
save-only) is unnecessary and was not taken.

## 8. Tests

1. **Unit suite - BUILT**: `spec/lib/lsp/xstring_lint.test.mjs` (plain
   `node --test`; the `lsp` job runs it via its `spec/lib/lsp/*.test.mjs`
   glob). 24 subtests over: the magic-comment gate both ways (the silent
   side pinned with the `chcp` shell shape); every splice shape the union
   rule exists for (bare `return`, statement splices, the
   `JS_STATEMENT_HEAD` tail, an object literal in tail position, an
   anonymous function in **argument** position, a bare `await` under the
   `# await:` poison); the ES2024 target constructs (with a doubled-
   backslash regex pinned as a *true* positive); masking (expression and
   statement interpolation, position identity through a known column, the
   length-not-equality invariant, and the **non-ASCII trap**: assembling by
   `charCodeAt` splices `→` as its digits `8594`, which next to an
   interpolation mask makes acorn answer "Numeric separator must be exactly
   one underscore" - 100 files of false positives, now pinned); diagnostics
   (one per broken body, position always inside the body span, the
   end-of-body clamp, the `xstring-regexp` code with V8's message, the
   backtick-heredoc form, a broken body among valid ones).
   - **zero-false-positive corpus gate** in the same file: every
     `backtick_javascript` file under `opal/`, `stdlib/` and `lib/opal/`
     answers no diagnostic (~0.7 s). This is the net that caught the
     `charCodeAt` bug.
2. **stdio parity - BUILT**: three cases in `spec/lib/lsp/lsp_cli.test.mjs`
   against the built `exe/lsp`: didOpen of an x-string file publishes
   exactly the expected diagnostic (whole POJO compared: range, severity,
   source, code and the message with acorn's wrapper position stripped); a
   didChange that repairs the body clears it (keystroke re-check proven); a
   no-magic-comment file and a valid-JS body answer nothing on the pull
   path. Plus the `--check` case: a tree with a broken body exits 1 listing
   `file:line:col: error: ... [xstring-syntax]` while the clean and shell
   files stay silent. Byte-exact transport untouched (nothing here touches
   transport.mjs). **Trap**: `TextDocumentContentChangeEvent` carries the
   new text under `text`, not `newText` - a change built with `newText`
   reads as `{text: undefined}` and *deletes* the range. That silently
   turned the parity edit into "delete the body", which passes the
   no-xstring assertion for the wrong reason (the file stops parsing and the
   parse gate owns it). `Document#pushEdits` follows the LSP spelling.
3. `--check DIR` headless gate - **BUILT**: `check.mjs` runs the parse gate
   *and* the x-string gate over every `.rb` of the tree (it now builds a
   `Document` per file so one parse feeds both), so
   `exe/lsp --check opal stdlib` is a source-level JavaScript lint of every
   x-string in the runtime - 111 + 407 files, 0 errors. This is the sibling
   of the eslint-over-compiled-bundles lint, and it runs on source.
4. Benchmarks - **BUILT**: `tmp/lspbench/xcorpus` leg of
   `benchmark/parser/bench_lsp.mjs` (see §7 for the numbers). The standard
   corpus cannot see this gate (no backtick files in it), so the x-string
   corpus has to stay a separate leg.

Docs: LSP.md no longer exists in the tree (removed in 2df68e512), so
ACORN.md is the plan of record for this feature and AGENTS.md carries the
one shipped bullet (acorn-in-lsp link shape + the union-of-shapes rule), per
the condensing rule.

## 9. Files touched (expected diff shape)

| file | change |
|---|---|
| `lib/opal/language-server/features/xstring_lint.mjs` | **BUILT (M1)**: `xstringBody` extraction + masking, the two-shape union check, diagnostics |
| `lib/opal/language-server/server.mjs` | M2: 2 call sites (publishParseGate, gateDiagnostics) |
| `lib/opal/language-server/document.mjs` | M2 (optional): per-document memo for the save/pull reuse |
| `lib/opal/language-server/parse_result.mjs` | M2 (optional): a `magicComments` getter beside `comments` — M1 reads `envelope.magic_comments` directly, no change needed |
| `lib/opal/language-server/check.mjs` | M3: include the gate headless |
| `spec/lib/lsp/xstring_lint.test.mjs` | **BUILT (M1)**: 24 subtests + the repo-wide corpus gate |
| `spec/lib/lsp/lsp_cli.test.mjs` | M2: parity case |
| `LSP.md`, `AGENTS.md`, `TODO.md` | M3: doc updates |

No compiler, parser, corelib, stdlib or transport changes. No baked-index
re-run needed (language-server tree is not part of the bake inputs — verify:
`tasks/language-server/update_baked_index.mjs` reads corelib/stdlib sources +
`indexer/`; the LSP staleness gate covers those).

## 10. Milestones

- **M1 — DONE** (`8c83bc819`): `lib/opal/language-server/features/xstring_lint.mjs`
  and `spec/lib/lsp/xstring_lint.test.mjs`. Nothing wired into the server,
  so the feature was dormant and the exe bundles unchanged (acorn enters the
  graph only once `server.mjs` imports the feature - which is also the
  moment the +120 kB lands, §6).
- **M2 — DONE**: `server.mjs` imports `xstringDiagnostics` and appends it in
  `publishParseGate()` (didOpen + didChange) and `gateDiagnostics()` (save +
  pull); the verdict memo per Document (§5); the parity cases and the
  `--check` case; `exe/lsp` rebuilt, real delta +124,602 bytes (§6). Gate:
  `node tasks/test.mjs lsp` green (48 parity + 26 unit cases + the bake and
  staleness suites), and the browser-leg rule does not apply (the lsp suite
  is Node-only per AGENTS.md).
- **M3 — DONE**: `check.mjs` runs the gate headlessly, the x-string bench
  leg measured (§7), the AGENTS.md bullet, and the TODO.md entry retired.

## 11. Open questions — all settled (2026-12-05 probes)

1. **Pull-mode caching: no `resultId`.** The current
   `textDocument/diagnostic` handler answers `{kind:"full", items:
   gateDiagnostics(document)}` with no resultId/previousResultId dance
   (server.mjs:208-219), and both push gates republish fresh arrays every
   edit. Spec makes resultId optional. The x-string gate joins
   `gateDiagnostics` like the others; if resultId caching is ever added it
   is one change across all four gates, not this feature's concern.
2. **Distinct code: yes, `xstring-regexp`, and it is stable.** Probed the
   message families on acorn 8.16 (the version `node_modules` pins and
   `exe/lsp` inlines): every invalid regex body surfaces either
   `Invalid regular expression: <literal>: <V8 message>` (unterminated
   group, range out of order, invalid group/property name, quantifier
   order) or the two flag errors (`Invalid regular expression flag`,
   `Duplicate regular expression flag`). The prefix
   `/^Invalid regular expression\b/` selects them; the inner text is the
   V8 RegExp constructor's own message (identical in espree — both
   engines embed it), so the sniff is stable for the pinned acorn and
   re-checked by a fixture. Everything else keeps `xstring-syntax`.
   (Aside the probe surfaced: `/*/u` in a JS body is `Unterminated
   comment`, not a regex error — correct JS semantics, no special case.)
3. **No shell-mode warning — and the "fix the outlier file" task was
   wrong.** The one x-string file without the magic comment is
   `stdlib/irb/command/irb_info.rb`, whose backtick body is `` `chcp` ``
   — an intentional shell command (Windows codepage query), exactly the
   shape the AGENTS.md warning exists for. Adding the comment there would
   be a bug. The gate is therefore: lint only magic-comment files, stay
   silent otherwise; `irb_info.rb` becomes the fixture pinning the silent
   side of the gate. Vendored irb is upstream code anyway — not ours to
   edit. (Also probed: all other 145 x-string files carry the comment.)
4. **Single-error cap stands; no recovery in acorn.** Grepped acorn 8.16:
   `raise()` throws directly, no `onError`/recovery hook in the options
   table. Error-tolerant parsing would mean `acorn-loose` — which *swallows*
   errors into a forgiving AST rather than reporting them, wrong tool for
   diagnostics. One diagnostic per file (acorn's first error) is the
   shipped behavior; revisit only with real annoyance, and then via a
   per-body split fallback (parse bodies individually to localize the
   break), not a recovery parser.
   *(Superseded by M1: bodies are parsed individually from the start, so
   the answer is one diagnostic **per broken body**, and a file with two
   broken bodies answers two. The no-recovery conclusion stands.)*

**M1 findings (2026-12-05, during implementation) — recorded because each
cost a probe or a bug:**

5. **The shape wrappers must be `async`.** `stdlib/await.rb`'s body
   (`result = await block.apply(...)`) is the only body in the repo that a
   plain `function(){}` wrapper rejects: Opal's `# await:` poison makes the
   enclosing def an async function, so a bare `await` there is legal
   JavaScript. An async wrapper accepts it without hiding anything real.
6. **Mask interpolations with same-length `_`, never spaces.** Whitespace
   strands the operands around a value interpolation (`#{x} + 1` -> `+ 1`),
   which is a false positive in every shape. `_` repeated is one identifier
   token of the exact length, valid in expression and statement position.
   The known imprecision: an interpolation touching identifier characters
   merges with them (`a#{b}c` -> `a____c`), which can hide an error in that
   one token but cannot invent one.
7. **Assemble the body by `slice`, never by `charCodeAt`.** Filling an array
   with numbers and joining re-encoded every non-ASCII character as its
   decimal code point - the Japanese comments in corelib became digits, and
   a digit run next to an interpolation mask made acorn answer "Numeric
   separator must be exactly one underscore" across ~100 files. Pinned by a
   fixture with `範囲 → 次`.
8. **The binding.rb "residual" was never a residual.** §3's first draft
   called its `function(js){...}` body a known false positive of a
   statement-shape parse. It is valid JavaScript in the argument position
   the compiler puts it in; the union rule accepts it. The lesson generalizes:
   a body that "fails" one shape is evidence about the harness, not the repo.
9. **The per-document memo is a reuse optimization, not a correctness
   need** - each body's verdict depends only on its own text, so the corpus
   gate and the unit suite never have to reason about staleness.

Additional settled detail: `ParseResult` has no magic-comments getter —
read `parseResult.envelope.magic_comments` (built at
`lib/opal/parser/index.mjs:652-684`) or add the one-line getter to
parse_result.mjs beside `comments`. (Shipped as-is: no getter added.)

**M2 findings (2026-12-05, during the wiring) — each cost a cycle:**

10. **`TextDocumentContentChangeEvent.text`, not `newText`.** Building a
    didChange fixture with `newText` (the `WorkspaceEdit` spelling) hands
    `Document#pushEdits` `{text: undefined ?? ""}`: the range is *deleted*.
    It made a "repair the body, expect no diagnostic" case pass while the
    file had stopped parsing at all — the parse gate, not the x-string gate,
    answered the empty set. A gate-absent assertion needs a sibling
    assertion that the file still parses.
11. **The gate's whole cost is acorn, and it is per body.** `string.rb`:
    walk + extract 0.27 ms, acorn 11.4 ms (two shapes, 230 bodies). So the
    keystroke tax is acorn re-parsing 229 bodies the keystroke did not
    touch, and memoizing the *verdict by body text* (not by source, not by
    parse result) recovers almost all of it: 14.1 ms -> 7.4 ms keystroke on
    that file, against 6.7 ms with the gate absent. A memo keyed on the
    ParseResult helps nothing on the keystroke path (a new parse result per
    edit) — only the save/pull reuse.
12. **The standard bench corpus cannot see this gate.** All
    `benchmark/parser/corpus` files lack the magic comment, so before/after
    there is pure noise (open +3.7%, keystroke -5% for a feature that does
    nothing there). An inert-corpus "no regression" is not evidence: the
    heavy x-string leg (`tmp/lspbench/xcorpus`) is the one that moves.
13. **Strip acorn's `(line:col)` from the message.** The number addresses
    the synthetic wrapper, so shipping it shows the user a position that
    exists nowhere; the range carries the real one.
14. **Building the "before" bundle: do it from a clean tree, once, into
    `OUT=`.** Reaching for `git checkout HEAD -- <the files just edited>`
    to get the baseline destroys the uncommitted work (AGENTS.md already
    says so; this session did it anyway and re-typed the wiring). Build
    `OUT=tmp/lspbench/lsp_before` while HEAD is still checked out, *then*
    edit — no swap, no risk.
