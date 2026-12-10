# VSFORMAT.md — formatting Ruby code in VS Code (working document)

Status: research findings, Dec 2026; **decided Dec 9: Option C now, Option D
after it** (see §5/§7). Branch `embrace_and_format` (based on
`embrace_and_debug` after VSDEBUG.md shipped). This is the formatter half of
the design doc promised by `VS CODE.md` §8 decision 4 (the debugger half is
`VSDEBUG.md`, shipped).

The decision, as given: build the built-in layouter (C) on this branch first;
then build the pretty-printer (D) rather than leave reflow to outside tools —
using **rubyfmt and RuboCop as reference implementations**, porting code
sections to JavaScript where that beats writing them fresh. Formatting the
**JavaScript inside x-strings** is a named follow-on that starts only after D
fully lands (§7 H).

Everything below marked **VERIFIED** was probed in this repository (Node.js
22, Opal tree at `fecb1298b`, CRuby 4.0.9 from rvm, `@ruby/prism` 2.1.0 WASM
devDependency); probe harnesses under `tmp/fmt/` are scratch and can be
regenerated (see Appendix A).

## 0. Goal

Format Ruby from the VS Code editing UI — Format Document, format-on-save —
for **Opal's Ruby**: the app-code grammar plus the Opal dialect the tree and
its users write (x-string bodies, magic comments, heredocs). The formatter
must never change program meaning, must be idempotent, and should need no
user setup beyond the extension.

## 1. Executive summary

* **The protocol seam already exists.** The language server answers
  `textDocument/formatting` by delegating to a configured external command
  (`features/formatting.mjs`, docs/LSP.md §9 P7), the capability appears
  only when a formatter is configured, and the extension plumbs
  `opal.server.formatter` → `initializationOptions.formatter` (**VERIFIED**,
  §3). A built-in formatter is one new value in that seam, not a new feature
  surface.
* **The Dec-2026 ecosystem has no pure-JavaScript Ruby formatter**
  (**VERIFIED** by research, §5): `@prettier/plugin-ruby` 4.x is a wrapper
  around the **Syntax Tree gem** keeping "a Ruby server running in the
  background" — it needs Ruby, so it is Option A with extra steps;
  `syntax_tree` is a Ruby gem built on Ripper; `rubyfmt` is a Rust binary
  (v0.14.1 May 2026, original author stepped back); Yuku, the toolchain
  behind Prettier 3.10's new plugin, is JavaScript/TypeScript only; and
  `@ruby/prism` (already a devDependency here) is a parser with no printer.
* **This repository already owns the hard prerequisite of a native
  formatter**: Opal's vendored Prism port exposes, through
  `parseWithMetadata(code, opts, wantTokens=true)`, an AST plus comments
  plus magic comments plus a complete token stream. **VERIFIED corpus
  probe**: across `opal/corelib` + `opal/runtime` + `opal` + `stdlib`
  (618 real files, 6.33 MB, 575,604 tokens) the token slices joined with
  their original inter-token bytes reconstruct every file **byte-exactly**
  — after sorting tokens by source offset (prism's lex order emits heredoc
  body tokens before tokens on the heredoc's invocation line; sorting is
  the whole fix).
* **The safety invariant of a whitespace-only formatter holds**
  (**VERIFIED**, probe 2): a naive token-model relayout (trailing-whitespace
  removal, blank-line cap, same-line separator collapse, heredoc spans and
  line continuations verbatim) rewrote 585/618 files and the re-parsed
  **token sequence (type + content) was identical for every file**, and the
  transform is **idempotent on all 618**. One probe artifact: an empty stub
  (`stdlib/iconv.rb`) gains a newline and its token sequence changes — the
  trailing-newline rule must skip empty documents.
* **The dialect is the reason external formatters are second-class**, not
  just uninstalled: a Ruby formatter passes an x-string body through as
  opaque text it does not understand, and the magic comments
  (`# encoding:` must stay on line 1, `# backtick_javascript: true`,
  `# await:`) are line-position-sensitive Opal semantics a comment-shuffling
  formatter can break. Our own parser is the one grammar that knows all of
  it (docs/LSP.md §2 gate 1: the whole server shares one grammar — Opal's).
* **Recommendation**: yes — put the formatter **in the language server**, as
  a built-in **token-model layouter** (edit only inter-token whitespace;
  tokens themselves are emitted verbatim), keeping the external-command
  delegation as the override value. Reject the full pretty-printer
  (line-reflow) as scope: that is the years-long part of syntax_tree/rubyfmt
  (§5 D), and the repo's own style authority stays RuboCop. Sizing: ~1-2
  weeks for the built-in (F1-F3, §7).

## 2. How VS Code formatting composes

* `textDocument/formatting` (whole document, server answers TextEdits) is
  what Format Document and `editor.formatOnSave` drive; the capability
  decides whether the commands exist for the language at all.
* `textDocument/onTypeFormatting` is already shipped in this server
  (`features/on_type_formatting.mjs`: `end` completion, auto-indent,
  comment continuation — line/regex logic plus `Document#locateNode` for
  the `end` indent). The layouter and this feature must not fight each
  other: the auto-indent policy and the formatter's indent policy should
  come from one place (F2).
* `textDocument/rangeFormatting` is NOT advertised; an external command
  cannot do it either. A token-model layouter could later support ranges
  cheaply (restrict the edit window), but that is not in the recommended
  scope.
* Client-side conflicts are the user's: VS Code picks the formatter via
  `editor.defaultFormatter`; Prettier-with-plugin-ruby users already have a
  Ruby formatter and will keep it. Our server simply advertises the
  capability; no client-side provider is needed in `vscode/`.

## 3. What Opal already provides (VERIFIED, in-tree)

* **Server seam**: `server.mjs:165-168` dispatches `textDocument/formatting`
  to `FormattingFeature.perform(document, state.formatter)`;
  `server.mjs:310-312` advertises `documentFormattingProvider` only when
  `state.formatter != null`; `indexer/global_state.mjs:31-34` reads
  `initializationOptions.formatter ?? OPAL_LSP_FORMATTER`.
* **The delegation body**: `features/formatting.mjs` — `spawnSync` of the
  command (10 s timeout, 32 MB cap), source on stdin, whole-document
  `TextEdit` from stdout, `null` (client keeps the buffer) on absence or
  failure. Pinned by `spec/lib/lsp/lsp_cli.test.mjs` (P7 formatter cases,
  ~line 1024).
* **Extension plumbing**: `opal.server.formatter` setting
  (`vscode/package.json:280`), passed as `initializationOptions.formatter`
  (`vscode/client/extension.js:81,198`) and restarting the server on change
  (`extension.js:1216`).
* **The parser envelope**: `parseWithMetadata(code, options, wantTokens)`
  (`lib/opal/parser/index.mjs:615+`) returns `{value, errors, warnings,
  comments, magic_comments, tokens, offsets, ...}`; token types are the
  `PM_TOKEN_*` names (`TOKEN_NAMES` map). A second token API with
  per-token `lex_state` exists for the Ripper-compat harness.
* **exe/lsp is one relocatable Node program** — a built-in formatter adds no
  new dependency to the VSIX payload (the parser is already inlined into it;
  only the token lexing runs, which the parse path already implements).

## 4. The grammar/dialect findings (probes)

* **`%x{}` brace counting** (**VERIFIED**): a body containing `"}"` and
  `/}x{/` leaves the x-string unterminated in OUR parser, in `@ruby/prism`
  semantics, and in **CRuby 4.0.9** (`ruby -c` answers the same three
  errors) — Ruby counts x-string delimiter nesting without honoring JS
  string/regexp context. No port drift; the AGENTS.md trap ("a colon-cut
  like `.replace(/^#<Class:/...)` ends the body at `{`") is the same
  grammar fact. Consequence: x-string bodies already keep balanced braces
  in valid code, so any Ruby parser survives the file — but only Opal's
  grammar can *know* the body must not be re-indented blindly
  (shell/JS text whose leading whitespace can matter).
* **Heredoc token order** (**VERIFIED**): the lex callback emits heredoc
  body tokens before the tokens that continue the invocation line (e.g. the
  `)` of `raise(ArgumentError, <<~HELP)`), so the stream is lex order, not
  source order; sorting tokens by `start` restores strict source order and
  byte-exact reconstruction. A formatter must never iterate the raw stream.
* **`__END__`/DATA** (**VERIFIED**): prism emits one `PM_TOKEN___END__`
  token spanning `__END__` through EOF, so a token-model formatter keeps a
  DATA section verbatim for free.
* **Empty documents**: a "ensure trailing newline" rule changes the token
  sequence of an empty file (it gains an `IGNORED_NEWLINE`); skip the rule
  when the document has no tokens (found through the corpus probe,
  `stdlib/iconv.rb`).
* **Cost** (**VERIFIED**): full parse+lex of the largest corelib file
  (`opal/corelib/string.rb`, 158 KB) is ~24 ms in-process; the whole 6.3 MB
  corpus parses+lexes in ~1 s. Formatting is on-demand, so this is
  comfortably interactive.

## 5. Options

| | Option | What it is | Cost | Verdict |
|---|---|---|---|---|
| A | **External command (status quo)** | user configures `st`/`rubyfmt`/`rubocop` in `opal.server.formatter` | zero | stays, as the override |
| B | `@prettier/plugin-ruby` | prettier plugin; 4.0.4 is a wrapper keeping **a Ruby syntax_tree server running** (README, VERIFIED Dec 2026); needs Ruby + gems + prettier | install burden, Ruby | strictly worse than A — the "JS bridge" still runs Ruby |
| C | **Built-in token-model layouter** (in the LSP) | edit only inter-token whitespace of the token stream; tokens verbatim; magic comments/heredocs/DATA verbatim by construction | ~1-2 weeks (F1-F3) | **recommended**; probes green (§1, §4) |
| D | Full pretty-printer (prettier-style reflow) | re-break long lines, normalize quotes/calls | months if fresh (syntax_tree ≈5 years, rubyfmt is a Rust rewrite; no published JS printer exists) — much less as a **port of rubyfmt / RuboCop `Layout`** (decided route, §7 G) | phase 2: after C lands |
| E | `@ruby/prism` WASM + printer | WASM parse, write a printer over it | WASM bundling + printer from scratch | rejected: the repo already ships the Prism *port* (pure JS, same grammar as the compiler); adding the WASM doubles the parser for zero gain |

What "layouter" covers: indentation, trailing whitespace, blank-line
policy, spacing between tokens (operators, punctuation, keyword spacing),
final newline. What it deliberately does NOT cover: line breaking/reflow,
quote normalization, hash-style rewriting, `if`-modifier folding — those
are pretty-printer/lint features (D, and RuboCop's real job).

## 6. Should this be part of the LSP? — Yes

Three independent reasons, all already true in the tree:

1. **The seam is LSP-shaped.** Capability gating
   (`server.mjs:310-312`), the init-option/env config
   (`global_state.mjs`), the extension setting and server-restart wiring
   all exist; "built-in" is a value of `opal.server.formatter`
   ("" = none, "builtin", or any command line = delegation), so none of
   that machinery changes kind, and the P7 test harness extends cleanly.
2. **One grammar, one story.** The server's first gate is "the whole
   server shares one grammar — Opal's" (docs/LSP.md §2); a formatter
   built on that same parser is the only kind that cannot disagree with
   the diagnostics the user already sees. A formatter that reformats a
   file the parse gate flagged would fight the server's own claims.
3. **Distribution.** exe/lsp rides in the VSIX payload as one relocatable
   Node program; a built-in formatter gives zero-setup formatting to every
   packaged target, while Option A needs Ruby on the user's machine — the
   same argument the whole extension makes for the LSP being Opal-native.

Counter-position, recorded honestly: the P7 rationale said "formatting is
whitespace, not a language claim, so an outside tool bends nothing". That
was true *because* delegation was the only zero-cost option; the token
model keeps the claim exactly as small ("whitespace only" enforced by
construction — the probes in §1 show how to pin it), and the outside tools
turn out to be Ruby-only, which is a bigger bend than advertised.

Also recorded: a CLI surface (`exe/lsp --format`, or drill/opal sharing the
module) is natural later — the layouter is a pure JS module in
`lib/opal/language-server/features/` like `xstring_lint.mjs`, no server
dependency — but it is not part of the recommended scope.

## 7. Roadmap (decided Dec 9): C first (F-stages), then D as a port (G-stages), then x-strings (H)

### Phase C — the built-in token-model layouter

* **F0 — probes: DONE** (this document; recreate harnesses per Appendix A).
  The two corpus invariants (byte-exact token reconstruction; token-sequence
  identity under layout edits) become spec pins in F1, run over the repo's
  own 618-file Ruby tree — the same "zero diagnostics over the repository's
  own corpus is the gate" pattern as the x-string lint (ACORN.md).
* **F1 — the layouter core: DONE** (`lib/opal/language-server/features/
  formatter.mjs`, `perform(document)` + `formatSource(source)`; wired into
  `features/formatting.mjs` through the `opal.server.formatter` value
  `"builtin"`). Pin specs in `spec/lib/lsp/formatter.test.mjs`: the unit
  semantics, the LSP edit shape, and the corpus gate (all four repo Ruby
  trees: formatting adds no parse errors, preserves the token sequence up
  to the blank-run policy, idempotent). Implementation choices as landed:
  blank-line runs (`PM_TOKEN_IGNORED_NEWLINE` tokens) collapse to max 1,
  leading/trailing runs drop entirely; line-leading indent kept verbatim
  (that is F2's); same-line whitespace runs collapse to one space; EOL
  whitespace stripped with the CRLF `\r` kept; final newline ensured except
  empty documents and after `__END__` (its token spans the DATA section);
  parse-error documents answer null (do not reflow what the parse gate
  flagged); heredoc/continuation/BOM gaps verbatim. One correction to §4's
  probe model: blank lines are IGNORED_NEWLINE **tokens**, not multi-newline
  gaps, so the blank-run rule is a token-run rewrite — the corpus token
  invariant must compress/apply the same run policy when comparing.
* **F2 — indent policy: DONE** (`computeIndents` in `features/formatter.mjs`).
  One pre-order AST walk asserts the statement-start lines and the closing/
  clause keywords (if/elsif/else, unless, while/until/for, case/when,
  case-match/in, def/class/module/sclass/begin, do- and brace-blocks,
  lambdas, rescue/else/ensure chains) at 2 spaces per level; top-level
  statements anchor at column 0. Only asserted lines are rewritten —
  continuation lines, heredoc bodies, x-string/regexp/percent interiors and
  `__END__` stay verbatim, first-assertion-wins. Whole-line comments adopt
  the next asserted line's indent (nothing unasserted between; `=begin`
  blocks verbatim). Constructs anchored on continuation lines anchor on a
  computed continuation indent (enclosing bracket / unfinished-operator
  line + 2), which keeps `foo(bar,\nbaz) do` chains idempotent — the
  aligned-RHS style of `x = if ... elsif` tails reflows to statement-aligned
  clauses (a deliberate style choice, not RuboCop-exact: 124 of the repo's
  own 619 Ruby files take indent edits this way and the corpus gate pins
  that it stays token-identical + idempotent). Trap list: `unless` is its
  own prism type (`UnlessNode`, `unless_keyword_loc`) — missing it silently
  dropped the whole subtree's assertions; zero-length line-head gaps need
  insertion ops (guard the same-line collapse against `gap === ""` or
  `x=1` gains spaces); blank-line (IGNORED_NEWLINE) tokens must be excluded
  from per-line token maps or comment alignment and continuation scans
  abort on blank lines; prism's delimiter token names are BRACE_LEFT/
  BRACE_RIGHT/BRACKET_LEFT_ARRAY/LAMBDA_BEGIN/EMBEXPR_BEGIN, and interpolation
  must be skipped for bracket stacking (x-string bodies are one
  STRING_CONTENT token — their JS braces are invisible anyway).
  Deviation from plan: the on-type auto-indent does NOT reuse the indent
  map yet — it fires on mid-typing buffers that usually do not parse, so
  its previous-line heuristic stays; revisit if an AST-free answer is ever
  needed there.
* **F3 — seam + settings + docs: DONE.** `opal.server.formatter` takes the
  value `builtin` (free-form string stays, so any command still works;
  default stays "" = none, nothing changes under existing users — the
  extension does NOT default new workspaces to builtin). The capability
  gate already keyed on the value being non-null, so `builtin` advertises
  it with no server change; `OPAL_LSP_FORMATTER=builtin` works for
  environment clients. Docs: docs/LSP.md §9 gains the P9 entry, docs/vscode.md
  fixed the stale `opal.format.command` mention (the real key is
  `opal.server.formatter`), `VS CODE.md` capability + limits rows updated,
  the extension's setting description documents the new value.
* **F-open questions** to settle during F2: whether `rangeFormatting` joins
  later (cheap in this model); whether format-on-save should skip files
  with parse errors (F1's `perform` already answers null on parse errors);
  whether the baked-index/idle machinery should pre-warm the token lex.

### Phase D — the pretty-printer, ported from rubyfmt + RuboCop

Reference sources, picked in the decision: **rubyfmt** (Rust, MIT — its
pretty-printing model is the Wadler-style group/fits algorithm over a token
stream with heredoc/comment verbatim zones, which matches this codebase's
token model directly) and **RuboCop** (Ruby, MIT — its `Layout` cops encode
the target semantics: line breaking for arguments/chains, trailing commas,
`Layout/LineLength` auto-correct, operator wrapping). Port code sections to
JS where the algorithm is the value (rubyfmt's `formatter/` group machinery,
RuboCop's per-node line-breaking rules); write fresh where the source is
Ruby-VM-bound (RuboCop's cop infrastructure, rubyfmt's ripper glue).

* **G0 — reference survey + fixture corpus: DONE.** Reference in hand:
  rubyfmt fables-tales fork 0.14.1 (Rust, `librubyfmt/` ≈ 10k lines:
  `format_prism.rs` walks the prism AST emitting abstract line tokens —
  concrete pieces, `CollapsingNewLine`/`SoftNewline`/`SoftIndent`, and
  `BreakableEntry` groups with per-kind delimiter pairs;
  `render_queue_writer.rs` collapses a breakable to one line unless it
  contains a hard element or would exceed `MAX_LINE_LENGTH = 120` — the
  whole fit policy in one sentence). RuboCop 1.93 installed as the
  `Layout` authority. The distilled corpus: `tasks/fmt/gen_rubyfmt_fixtures.mjs`
  (run against a built checkout in `tmp/fmt/rubyfmt-src`) wrote
  `spec/lib/fixtures/pretty_printer/rubyfmt.json` — 220 pairs whose
  expected output preserves the input's token sequence (166 of the 388
  pairs rewrite tokens — trailing-comma drops, block-pass rewrites — and
  sit outside the whitespace model by construction; rubyfmt is idempotent
  on 386/388, and its fixtures are MIT). `spec/lib/lsp/pretty_printer.test.mjs`
  gates the corpus token-safe/parse-clean/idempotent and pins the
  exact-match score at 168/220 for the current F1+F2 layouter; phase G
  only raises it. The corpus immediately earned its keep: it exposed two
  F-policy bugs (see AGENTS.md). (Later same day: the pair filter became
  types+TEXTS, not types alone — quote flips and comment-spacing fixes are
  token rewrites, outside the whitespace model — and the corpus tightened
  to 206 pairs; the ratchet now sits at 204/206, see G3.)
* **G1 — gap-spacing rules: DONE (2026-12-10).** `gapPolicies()` classifies
  each same-line gap as HUG (inside `(`/`[`, inside hash braces, before a
  comma) or PAD (after a comma, around `=` and AST-decided operators, the
  lambda `->`/`{`, inside brace blocks — `foo {}` → `foo { }`). Operators
  come from the AST only — a token-level `^`/`!` can be a symbol's name
  (`:^`), a `def`'s name, or an ambiguous splat — and symbol-literal
  interiors carry no policy; unary prefix ops hug, binary pad (the
  receiver's position decides), and a hug that would splice two tokens
  into a new one (`*` + `=` → `*=`, `-` + `2` → the `-2` UMINUS_NUM
  literal) is refused in favour of plain collapse. Score 168 → 197/206.
* **G2 — multi-line bracket regions: DONE (2026-12-10).** A bracket region
  whose opener and closer sit on different lines asserts its content lines
  at the bracket's base + 2 and a lone closer back at the base (rubyfmt's
  breakable-group rendering); multi-line hash literals get the same
  treatment from the AST. Comment attachment learned: a whole-line comment
  before a closing/clause keyword belongs to the body that ends there
  (+2), which fixes trailing comments before `end`/`rescue`/`}`/`)`/`]`.
  Score 197 → 201/206; the five remaining misses are true reflow cases
  (chain indentation, hanging block-param/`when` lists, string-concat
  splitting) for the stages below.
* **G3 — hanging indent policy: DONE (2026-12-10).** A line whose first
  code token is a leading dot (`.`/`&.`/`::`) continues the chain above
  it: inside a multi-line bracket region it hangs off the group at
  region base + 4 (content + 2), else off the closest asserted line
  above + 2 (the receiver's statement line, or the closer line of a
  multi-line receiver expression — what the `aref_in_call_chain` fixture
  needed). G2's region pass now skips DOT-leading lines (they are chains,
  not region content). A multi-line block-parameter list hangs at the
  block anchor + 4 with the lone closing `|` at +2 — the pojo BlockNode
  field is `parameters`, not prism-C's `block_parameters` (the first G3
  rule silently never fired). Score 201 → 204/206. The two remaining
  misses are outside the whitespace model: `string_concat` needs a
  newline INSERTED between adjacent string literals (reflow), and
  `multiline_when_with_comment` wants the when-condition list at +4 only
  when a comment forces the group — both need the G4 fit pass.
* **G4a — the 120-column fit rule: DONE (2026-12-10).** An over-long
  SINGLE-line bracket group breaks: newline after the opener, after every
  top-level comma, before the closer — content at base + 2, the lone
  closer at the base, exactly the shape G2 asserts once the region is
  multi-line, so pass 2 keeps it. Fit decisions run outermost first: an
  exploding ancestor moves a nested group's base down one level (2), and
  the width check measures at that adjusted base. Never broken: inside a
  string interpolation (EMBEXPR token stack), and any group holding a
  single-line string-family token — prism lexes the newline after a
  closed string as a NEWLINE separator even inside open brackets, so the
  break changes the token stream AND prism's own join rule re-fuses the
  line next pass (one pass of this silently mis-lexed whole files:
  `Regexp.new("...")` in runtime/regexp_anchors.rb). A parenthesized
  block-parameter list (`do |(a, b)|`) is the G3 rule's territory, never
  fit-broken (the two rules want different columns). Two pre-existing
  `contIndent` bugs surfaced the moment G4 created multi-line regions
  where the corpus had none: the scanner popped only same-line openers
  (a closed multi-line region stayed the anchor for every later
  unasserted line), and a line LED by closer tokens (`).collect{...}`)
  must re-anchor OUTSIDE the regions its leading closers end. The corpus
  gate in formatter.test.mjs was upgraded to match: the token compare
  filters NEWLINE-family tokens too (policies move line structure), with
  a statement-count backstop (the recursive StatementsNode total must be
  identical — a fused/split statement changes it). Score unchanged
  204/206 (the fixtures are short lines); G4 pins are unit-test territory.
* **G4b — when-list hang + message-chain breaking: DONE (2026-12-10).**
  `multiline_when_with_comment` matches now: a when-list hanging below
  the keyword asserts its pattern lines at keyword + 4 (rubyfmt renders
  a broken when-list that way and never rejoins it; conditions on the
  keyword line are a no-op). Chain breaking: a fully single-line
  message chain (2+ depth-0 `.`/`&.` dots on one line) wider than 120
  splits before every top-level dot, links at the statement's column +
  2 — but only when EVERY link carries a call (`(`/`[` arguments or a
  `{ }`/`do` block): one bare hop (`Bundler.settings`, an
  argument-free chain) blocks the rule and the group rule owns the
  line (probed: a 138-column `Bundler.settings.temporary(A) do` breaks
  its group only; a 124-column argument-free chain stays one line;
  `&.` calls chain normally). A single-dot line never splits (the
  group rule; the lone link would still overflow). Groups on a broken
  chain measure from the LAST dot before them at the link's column,
  so a too-long link argument explodes inside its link (the clh
  shape: chain + group both break). Making the block-on-a-link shape
  (`… .each do |file|`, body at link + 2) idempotent cost three
  ordering fixes: (i) a body/element assertion must skip the line
  holding its own construct's opener (`{ |p| call(…) }` — the call
  statement STARTS on the link line and was stealing the chain
  anchor), (ii) the G3 owner scan skips sibling dot-leading lines
  even AST-asserted ones (a `{ }` closer on a link line asserts it)
  plus every line of a bracket region that OPENED on a link line —
  otherwise each pass slides the chain two more columns, and (iii)
  formatSource/perform iterate the layout to a fixed point (a chain
  break moves the anchor line of the block under it, so one pass is
  not always a fixed point; the settled text is idempotent by
  construction — perform() answers one whole-document edit when the
  first pass was not settled). Score 205/206, ratchet raised; only
  `string_concat` remains, still outside the whitespace model.
* **G4 — group/doc IR over the token stream**: split the F formatter into
  "decompose into groups" + "fit groups to width"; verbatim zones
  (heredocs, x-strings, DATA, comments) ride through as atomic segments.
  Invariant upgrade: the token-sequence gate stays, so a reflow can still
  never change tokens — only newline/space insertion.
* **G4 — line breaking**: arguments, arrays/hashes, method chains,
  conditionals; the rubyfmt precedence (break outer vs inner) ported from
  its `formatter/*` cases.
* **G5 — settings + docs: DONE (2026-12-10).** The builtin formatter
  reads the request's `FormattingOptions`: `tabSize` is the indent step
  (every F2/G2/G3/G4 assertion asserts one step per level, hangs two
  steps — the fixed +2/+4 columns became step multiples) and
  `insertSpaces: false` renders asserted indents as one tab per step
  (spaces for a remainder), with a tab counting as `tabSize` columns in
  every width measure, so a tab document is a fixed point under the
  next pass. The line width is a non-standard `lineWidth`
  FormattingOptions property, overridable server-wide by
  `initializationOptions.formatterWidth` / `OPAL_LSP_FORMAT_WIDTH` and
  the extension's `opal.server.formatterWidth` (0 = default). The
  defaults (tabSize 2, spaces, 120) reproduce the pre-G5 bytes exactly:
  the scoreboard holds 205/206 and the corpus gate is untouched.
  Inter-token gaps stay one space — tabs are an indent device, not an
  alignment one. Opt-in quote style stays OUT of the whitespace model:
  flipping quotes changes tokens, which the token-safety invariant
  forbids. Docs: docs/LSP.md §9 (P9 G bullet) + docs/vscode.md.
* **G5 perf pass — fewer passes, same bytes (2026-12-10).** A layout
  pass is ~55% parse+lex and ~45% walks/scans, so the non-parse part
  got cut: one AST walk per layout serves BOTH policies (gapPolicies
  split into a token scan + the AST entries computeIndents' walk stamps
  into the same sets); the G4 group stack keeps `parent`/`depth` links
  instead of copying the ancestor stack per open bracket; the blank-run
  touching-start/end tests read precomputed first/last non-blank token
  bounds (per-run prefix copies were quadratic); perform() continues
  its fixed-point iteration from text1 instead of restarting
  formatSource. Corpus bench (`tmp/fmt/bench_passes.mjs`, 525 files):
  layout 591 -> 509 ms min (non-parse 334 -> 235). Safety: the whole
  suite plus a double-import byte-identity harness (layout op-lists
  AND formatSource text over the repository corpus x five option
  sets, `tmp/fmt/equiv_g5perf.mjs`).
* **H1 — x-string body alignment: DONE (2026-12-10).**
  `features/xstring_format.mjs` (`bodyAlignOps`, called from `layout()` and
  merged after Ruby ops, Ruby op wins any overlap). A multi-line body of a
  `# backtick_javascript: true` file shifts as WHOLE LINES so its base
  column equals the closer column + one indent step — the corpus convention
  (1157/1172 bodies already follow it; `opal/corelib/string.rb`'s
  `set_binary_encoding` body was the one real misalignment and is now the
  corpus gate's single intended body-change). NO absolute JS depth model:
  probed, a uniform brace-depth model disagrees with 6968/30790 corpus body
  lines (switch/case bodies carry their own step, closer lines return to
  their opener's level) — the relative interior style is the author's.
  Verbatim zones stay put: lines starting inside `#{}` (Ruby), inside an
  acorn token (template chunk / continued string — their leading spaces are
  CONTENT) or a comment; a body that does not tokenize is skipped; the
  closer line's own indent is Ruby-side territory (the body's trailing
  whitespace IS that indent — stop the line walk at the closer line); non-
  magic-comment files are shell commands, never touched. Newlines never
  move, so JS automatic semicolon insertion cannot change behavior. Cost:
  the acorn tokenizer runs only when a shift looks needed (the mask-only
  fast path from AST spans covers the 1157 aligned bodies; tokenizing every
  body every pass had doubled layout time). Corpus gate relaxed exactly as
  far as the model reaches: x-body STRING_CONTENT text compares by type
  only, and a new `bodyShape` check pins the body contract (per body:
  identical text once horizontal whitespace is dropped — at H1 that made
  it a whole-line shift and nothing else; H2 widened the contract, see
  below). Gaps
  between JS tokens (H2) and any JS line breaking stay out: breaking JS
  lines must respect ASI, and prettier-scale fitting stays out of the
  whitespace model.
* **H2 — x-string gap policy: DONE (2026-12-10).**
  Same module (`bodyFormatOps`), same op merge. G1's philosophy for
  JavaScript: HUG (delete the whitespace) before `, ; ) ]` and after
  `( [`; PAD (a zero gap gets one space) after `, ;` (not before
  `} ) ] , ; {`), around binary operators, before `else/catch/finally`
  after `) ] } ;`, after a control keyword before its `(`, and before a
  block-opening `{` after `)` `=>` `do` `try` `else` `finally`. Existing
  spacing that satisfies the rule is never restyled; brace interiors and
  colons stay out (object-vs-block, ternary-vs-label are ambiguous at
  token level); `obj.if(`/`.catch` are property access, not keyword
  calls. The policy keys on ACORN TOKEN TYPE LABELS, which group
  punctuation by kind (`</>/<=/>=`, `_=`, `+/-`) — exactly the
  granularity needed, and acorn punctuation tokens carry no per-operator
  value. Binary-vs-unary rides the tokenizer's own exprAllowed state: a
  regex is one `regexp` token, a template chunk is one `template` token
  (its content can never be gap-ed; the JS inside its `${ … }` can),
  and `+ - *` is binary only after an EXPR_END token. Corpus truth (the
  first "0 violations" probe had a gap-slicing bug — slice to b.start,
  not b.end — never trust it): 24k+ real violations — the generated
  encoding-table bodies and vendored bignumber.js write dense data JS
  and corelib hot loops use C-style density. H2 normalizes them like
  prettier does; the corpus footprint is 29 files, pinned in the
  equivalence harness (every diff token-safe + stable). The corpus
  bodyShape gate therefore pins the SAFETY contract instead of a no-op:
  with spaces/tabs stripped (newlines kept) each body's text is
  identical — horizontal whitespace only, ASI-safe. Prescan + cache
  keep the cost: a textual SUSPECT per content span (glue rules tuned:
  `++`/`--`, `!`/`~`-leading and unary-prone operator pairs excluded —
  misses only skip a fix, never misedit) gates tokenization to ~11% of
  bodies, and analyzeBody memoizes tokens/opaque/gap-decisions keyed on
  the masked body text + mask-position signature, exactly like the
  x-string lint memoizes verdicts. Corpus layout 509 → ~870 ms
  (one-pass bench; repeat passes and keystroke paths ride the cache).

### Phase H — x-string JavaScript (starts after D fully lands)

**Status: H1 (body alignment) + H2 (gap policy) DONE 2026-12-10 — see
the H entries above for the models and traps.** The rest of the sketch
stays
prospective; the probe work changed two of its premises: an absolute JS
indent model would fight the hand-written corpus (23% of body lines), and
any line-BREAKING pass must respect JavaScript automatic semicolon
insertion (the invariant so far: H1 never moves a newline). Vendoring
prettier was not needed for H1 and stays unpromised: acorn (already the
lint's parser, by path) gives the token/verbatim layer.

Format the JS *inside* `%x{}`/backtick bodies of `# backtick_javascript:
true` files — as JavaScript (prettier is already the ecosystem tool, and the
x-string lint feature already isolates and masks bodies, ACORN.md). Not in
either phase above: the Ruby layouter must and does keep JS bodies verbatim
(F1) until H gives them their own formatter; `--xstring-source-maps`
(VSDEBUG.md) means mirror files exist for a prettier pass to align with.
Design sketch for later: per-body prettier pass with the interpolation
masking from `xstring_lint.mjs` (bodies parsed in both shapes), emitting
Ruby-safe bodies (single-`}`/brace-balance constraints §4 are the hard
edge — a JS reflow must not introduce unbalanced braces into a `%x{}`;
switching the body's delimiter or escaping is a later question).

## Appendix A — probe harnesses (scratch, recreate as needed)

All under `tmp/fmt/` (throwaway per AGENTS.md):

* `roundtrip.mjs` — corpus token fidelity: parse+lex every `.rb` under
  `opal/corelib opal/runtime opal stdlib`, sort tokens by start, join
  slices with original gaps, require byte equality (619/619 ok; 6.33 MB,
  575,604 tokens, ~1 s);
* `relayout.mjs` — the token-sequence invariance + idempotence probe over
  the same corpus (585 changed, 0 divergences after the empty-file edge is
  understood);
* the `%x{}` brace probe lives in `tmp/fmt_probe_xstr.rb` (compare with
  `ruby -c tmp/fmt_probe_xstr.rb` — CRuby 4.0.9 answers the same three
  errors as the vendored parser).

## Appendix B — versions used

Node.js 22.23.4, CRuby 4.0.9 (rvm), `@ruby/prism` 2.1.0 (WASM, devDependency
reference), Opal `3.2.0dev` @ `fecb1298b` (parser = the vendored Prism 2.1
JS port).
