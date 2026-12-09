# VSFORMAT.md — formatting Ruby code in VS Code (working document)

Status: research findings, Dec 2026. Branch `embrace_and_format` (based on
`embrace_and_debug` after VSDEBUG.md shipped). This is the formatter half of
the design doc promised by `VS CODE.md` §8 decision 4 (the debugger half is
`VSDEBUG.md`, shipped).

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
| D | Full pretty-printer (prettier-style reflow) | re-break long lines, normalize quotes/calls | months (syntax_tree ≈5 years, rubyfmt is a Rust rewrite; no published JS printer exists) | rejected as scope |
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

## 7. Plan sketch (F-stages), sizing ~1-2 weeks total

* **F0 — probes: DONE** (this document; recreate harnesses per Appendix A).
  The two corpus invariants (byte-exact token reconstruction; token-sequence
  identity under layout edits) become spec pins in F1, run over the repo's
  own 618-file Ruby tree — the same "zero diagnostics over the repository's
  own corpus is the gate" pattern as the x-string lint (ACORN.md).
* **F1 — the layouter core** (~3-5 days): `features/formatter/` module —
  token stream → minimal TextEdits (never a full-document replace: the
  edits are per-gap, so cursors and undos stay precise). Separator model:
  gap verbatim inside heredoc/`__END__` spans and around line
  continuations; otherwise newline-preserving normalization + single-space
  collapse. Empty-document rule per §4. Specs: the two corpus invariants +
  idempotence + edit-shape (no whole-document edit).
* **F2 — indent policy** (~2-3 days): AST-driven nesting (the Document's
  parse is already in hand; `Document#locateNode`-style helpers exist),
  with the modifier forms (`x if y`, `end if`), case/when, `do` vs `{`,
  and `=>` one-line patterns treated as first-class; the on-type
  auto-indent reuses the same indent answer. RuboCop-ish defaults (2-space
  indent) so the repo's own `.rubocop.yml` style is representable — but
  RuboCop stays the contributor-flow authority; no promise to match it.
* **F3 — seam + settings + docs** (~1 day): `opal.server.formatter` gains
  the `builtin` value (default stays ""/none so nothing changes under
  existing users; the extension may default NEW workspaces to builtin —
  open question); capability advertised when `builtin` or a command is
  set; `docs/LSP.md` §9 gets the new P-line, `docs/vscode.md` the Format
  block, `VS CODE.md` §"formatting" rows updated.
* **F-open questions** to settle during F1: whether `rangeFormatting` joins
  later (cheap in this model); whether format-on-save should skip files
  with parse errors (probably yes — do not reflow what the gate flagged);
  whether the baked-index/idle machinery should pre-warm the token lex.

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
