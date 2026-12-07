# TODO

A list of the TODOs found in the Opal codebase (generated 2026-10-10,
refreshed 2026-10-14, 2026-12-04).
Upstream-inherited markers (ported irb/bundler/rubygems internals) are
listed at the end.

## The parser

Live TODO markers (also carried in the assembled `lib/opal/parser/parser.mjs`,
regenerated with `node tasks/parser/assemble.mjs`):

- `lib/opal/parser/parts/parser_part3.mjs:2452` — if the character is invalid
  in the given encoding, we'll just push one byte into the buffer; this
  should actually be an error.
- `lib/opal/parser/regexp.mjs:1007` — add an appropriate error when
  `pm_encoding_utf_8_char_width` returns 0.

Refresh note (2026-12-04): the five nirvdrum-2024 regexp-source-validation
TODOs in `parser_part2.mjs` (hex-vs-Unicode escape knowledge,
modifier-encoding validation, invalid-Unicode-range error shape) no longer
carry markers — the prism 2.1.0 re-vendor (batch P1+) rebuilt that area
around the `explicit_encoding` UNI-BUILD family sentinel. The underlying
validation gaps may remain; re-probe against the WASM reference before
re-listing them.

## corelib

- `opal/corelib/kernel/format.rb:778` — rational support in the printf
  family (`%d`-style against Rational).
- `opal/corelib/process.rb:11` and `:479` — remove the `Number()` seams
  once BigInt support lands (elias bigint, see Planned work).

## stdlib

- `stdlib/thread.rb:147` — `Thread::Backtrace::Location#absolute_path`:
  make it somehow provide the absolute path (currently an alias of `path`).

Refresh note: the `stdlib/open-uri.rb:584` base_uri TODO is DONE —
`Meta#base_uri` now builds the URI object (open-uri.rb:183).

## Ruby 4.1

Done through preview1 on branch `for_four_one` (parser P0–P5, corelib/
stdlib B0–B11; the full record and the release-round checklist live in
FOUR_ONE.md). Left for the final round when 4.1 releases (or preview2):

- P7 parser gap: lex-time paren grouping tokens (`PARENTHESIS_LEFT_
  GROUPING`), so `for (i, j), k in …` targets parse like prism 2.1
  (FOUR_ONE §3.9; retires one `spec/filters/bugs/language.rb` line).
- Re-diff the modeled C seams (`vm_method.c`, `io_buffer.c`, `random.c`,
  `error.c`) and the vendored prism config against the release; bump the
  `spec/ruby` pin, harvest at `RANDOM_SEED=67537`, re-file filters,
  re-record the browser name baselines.
- `stdlib/prism.rb` stays on the 1.9-API shim until the fixtures are
  regenerated from a release prism gem (P6 decision, FOUR_ONE §3.5).

## Planned work

- ~~x-string JS lint for the LSP~~ **SHIPPED 2026-12-05** (M1 `8c83bc819`,
  M2+M3 this branch): the language server parses every `%x{}`/backtick body
  of a `# backtick_javascript: true` file with acorn and publishes
  position-mapped diagnostics on the keystroke, on save/pull, and
  headlessly through `exe/lsp --check` — the source-level sibling of the
  eslint-over-compiled-bundles lint in `npm run lint`. Feature
  `lib/opal/language-server/features/xstring_lint.mjs`, specs
  `spec/lib/lsp/xstring_lint.test.mjs` (+ the parity and `--check` cases in
  `lsp_cli.test.mjs`); ACORN.md keeps the design, the acorn-vs-terser
  evaluation (terser's parser accepts invalid regex literals and is 3-4x
  slower per body), the union-of-shapes rule and the measured costs. If the
  pass ever grows into real lint *rules*, espree (acorn + ESLint's AST
  layer) is the upgrade path.
- RUBY_ENGINE / OPAL_PLATFORM -> compiler --target option
- Remove OPAL_ROOT (still live: `lib/opal/compiler/paths.mjs` + the
  builder cache walks)
- vscode extension
- rack handler for asset delivery
- when --compile-to-exe, offer to download official node distro
- some rubocop style lint
- vendor llm gems
- gem push
- license audit
- reduce commits
- commits should use proper name
- great symbolization
- elias bigint (would also retire the two process.rb `Number()` seams)

## Upstream-inherited markers (maintain on re-vendor, not ours to fix)

stdlib/irb: `command/cd.rb:34` (workspace command design),
`context.rb:289,295` and `irb.rb:99` (v2.0 refactors).
stdlib/bundler: `ci_detector.rb:7`, `lockfile_parser.rb:268`,
`settings.rb:897,898`, `uri_normalizer.rb:10`.
stdlib/rubygems: `basic_specification.rb:136,228,318`,
`commands/unpack_command.rb:68,126`, `dependency.rb:298,310`,
`dependency_list.rb:18`, `errors.rb:98`, `installer.rb:200`,
`source.rb:224`, `specification_policy.rb:429`, `uninstaller.rb:353`.
