# Ruby 4.1 for Opal

Working plan (scratch document at the root, like FOUR.md/COVERAGE.md — not
committed). Goal: move Opal's reported Ruby version to 4.1, activate the
Ruby 4.1-era specs, implement what is reasonably implementable, and filter
the rest with a rationale. Opal is not CRuby: unsupported features are
filtered, not implemented.

Branch: `for_four_one` (from `for_four` at `d69186c87`, the accepted Ruby
4.0 completion — see FOUR.md's FINAL STATE section).

---

## 1. Reference tooling and spec baseline

- Reference binary (behavior probe):
  `/usr/local/rvm/rubies/ruby-4.1.0-preview1/bin/ruby` —
  `ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) +PRISM`. Installed
  with rvm from master (`rvm get master` was run; 4.1.0-preview1 is the
  latest published 4.1 release as of today).
- The 4.0 reference stays: `/usr/local/rvm/rubies/ruby-4.0.9/bin/ruby`.
  Probe BOTH: a 4.1 change is only real where preview1's answer differs
  from 4.0.9's.
- ruby/spec submodule is pinned at `47b10f1d…` (2026-10-29, AFTER
  preview1). It already carries every 4.1 spec, guarded by
  `ruby_version_is "4.1"` — they simply do not register while
  `RUBY_VERSION` is 4.0.0. **No spec refresh is needed to start 4.1
  work.** That pin predates post-preview1 spec additions (checked: no
  `Array#index offset:` examples, no `String#bit_get` Range-region
  examples), which conveniently matches what preview1 actually
  implements.
- mspec pin `521207f3…` (ruby/mspec master) handles `ruby_version_is
  "4.1"` guards fine; no change.
- `spec/support/guard_platform.rb` stays as is (LP64 model unchanged).

## 2. Investigation report (probes on preview1 + ruby/ruby NEWS.md)

### 2.1 The language side

NEWS lists no new 4.1 *structures* beyond the **`&nil` block
parameter**, but prism 2.0's "Ruby 4.1 syntax" support (verified on
preview1) is a set of five: `&nil`, trailing commas in def signatures
(`def foo(a,)`), rejecting `END { break/next }`, thorough **void value
expression** errors, and dropping the `a /b/` warning (already gone at
our baseline). All of it is parser work — see §3 for the measured diff
against our Prism 1.9 port and the P-batch plan; the `&nil` compiler
side (call guard + `:noblock` metadata) reuses the `**nil` (kwnilarg)
machinery from the 4.0 keyword family.
- `for (i, j), k in …` destructuring (language/for_spec 4.1 block): a
  CRuby 4.0 bugfix area; the for-rewriter + masgn target handling
  probably already compiles it — verify at harvest, cheap either way.
- Compiler `pm_options_version_set(options, "4.0", 3)` → decide when to
  flip to 4.1 (the parser already supports the 4.1 mode string; flipping
  without the `&nil` patch answers nothing new, so flip WITH it).
- `Ruby::Prism` (the built-in interpreter parser, autoloaded) and
  `Method#syntax_tree` are out of scope (see Excluded).

### 2.2 New core methods to implement (probed present in preview1)

**Status after Phase 2: ALL rows implemented** — the batch records in §6
carry the per-row commits (B1 easy APIs, B3 pack, B4 String bits, B5,
B6 Dir, B7 refined, plus `0301e1f56` tr-Hash / `d18100e62` descendants /
`d924b10e2` integer_at+method_defined?). The closing docs audit found the
last two rows NOT done — fixed as batch B11 (nil-delete in
`stdlib/thread.rb`; the `_verify_count` conversion gate + the lazy
`require 'securerandom'` in `Random.urandom`; pins under spec/opal).

| Method | Notes for Opal |
|---|---|
| `Integer#bit_count` | popcount; Number path via BigInt/popcount of the double's integer value; negative → cruby raises? (spec pins it — `(-1).bit_count` ArgumentError per the spec) |
| `Range#clamp(range)` | returns a clamped Range; Comparable bounds; corelib/range.rb (the Range family close is fresh — reuse `Range#initialize` + `$$frozen` literal lessons) |
| `ENV.fetch_values` | mirrors Hash#fetch_values + Env#fetch, KeyError message |
| `MatchData#integer_at(idx/name)` | matched substring → Integer (`to_i` model, but Integer() conversion semantics — probe), corelib/regexp/match_data |
| `Module#descendants` | `Opal.all_modules` WeakRef registry already exists (ObjectSpace family); filter to receiver-descendants; watch the hidden-metas rules from each_object |
| `Module#method_defined?(name, inherit = true, privacy = true)` | third arg also matches private (preview1 probe: `C.method_defined?(:x, true, true)` → true for a private def); the visibility mark tables from the privacy family serve it |
| `Kernel#autoload_relative` / `Module#autoload_relative` | autoload resolved relative to the CALLING file (like require_relative); the autoload compile-time cref special form (call_specials) can carry the site file; runtime `handle_autoload` gains a base-path on the entry |
| `Proc#refined(mod, …)` | returns a proc with those refinements activated in its body; builds on the `using`/`Refinement` model + the `$$refinements`-at-call shape; medium |
| `String#tr(hash)` (multi-char replacement) | tr already handles ranges/escapes; a Hash layer walks keys with the longest-match model (probe exact CRuby semantics) |
| `Array#pack` + `String#unpack`: `R`/`r` (LEB128), `^` (current offset), `x!`/`@!` + `s!`-class ABI alignment | pack family (cursor model is fresh); LEB128 easy over BigInt/doubles; alignment sizes follow the LP64 model guard_platform already states (pointer_size 64) |
| `Dir.glob("***/…")` | `***` = recursive descent that follows directory symlinks (probe: `**/*.txt` skips a symlinked dir, `***/ *.txt`-without-space includes it), stopping at ancestor links; the glob walker's recursive branch needs a follow-symlinks mode + ancestor-cycle guard |
| `String#bit_get / bit_set? / bit_set / bit_clear / bit_flip / bit_count / bitwise_not / bitwise_and / bitwise_or / bitwise_xor` (NON-bang) | non-mutating (return new strings) — allowed; the `!` variants are NOT (see Excluded) |
| `Thread#thread_variable_set(name, nil)` deletes the variable | Thread stub is trivial |
| `Set#to_set` / `Range#to_set` / `Enumerable#to_set` no longer accept arguments | ArgumentError (arity) — trivial; also activates set shared specs (classify/divide/flatten/intersection/map 4.1 guards — inspect at harvest) |
| `Symbol#to_s` answers a frozen String | no-op in Opal (all Strings are effectively frozen) |
| `Random.urandom` huge-size `RangeError` (was ArgumentError) | edge message |

### 2.3 Behavior changes 4.0 → 4.1 (specs already in the pin, activate on bump)

**Status after Phase 2: every row below resolved** — the DONE/CLOSED
markers name where; anything without an inline marker was closed at the
B0 harvest (fixed or filter-lined, see the §6 batch records).

- **All `Regexp` instances are frozen** (not just literals); subclasses
  are NOT frozen (probe: `Regexp.new("x").frozen?` true,
  `MyRe.new("x").frozen?` false). Touches: the `$regexp`/`Opal.regexp`
  factories (stamp `$$frozen` unless the receiver class is a Regexp
  subclass), `Regexp.new`/`compile`/`union`, and Marshal (a load of an
  extended/ivar'd Regexp now raises FrozenError — two marshal specs).
  Watch interaction with our subclass support (Reflect.construct path).
- **`Struct#[]`/`[]=` out-of-range Integer answers IndexError**
  ("offset 5 too large for struct(size:1)"); an index past the int range
  STILL raises RangeError (2**63 probe) — Opal already answers IndexError
  for in-range ints (values_at cursor model); verify the `[]/[]=` pair.
  DONE — verified at the B0 harvest: the pinned `[]`/`[]=` IndexError
  examples run green on the cursor-model writers.
- **alias/`alias_method` in a module** deprecation warnings (two new):
  (1) original found only via the Object fallback, (2) original defined
  in a prepended module. Gated on `Warning[:deprecated]` (default false
  even in 4.1 preview — `Warning[:deprecated]` probe). The warnings
  family code (dedup, Warning.warn sink) is fresh — likely small deltas;
  alias's "discarding old" warning precedent is there. DONE — §6 B10
  (gate is `$VERBOSE != nil AND Warning[:deprecated]`, mspec turns the
  category on).
- **`ruby2_keywords` deprecations**: `Module#ruby2_keywords`,
  `Proc#ruby2_keywords`, `Hash.ruby2_keywords_hash(_?)` deprecated
  (removals land in 4.4/4.5; preview1 does NOT yet warn — check specs;
  may need nothing). CLOSED — probed: preview1 answers no warning for all
  three shapes and the pin has no deprecation example there; nothing to do.
- **`Module#clone`/`dup` no longer rewrite the lexical scope** of copied
  methods (constants resolve through the original class). Probe Opal's
  current clone behavior — compiled methods resolve constants through
  the defining cref captured at compile time, so Opal may ALREADY match;
  probe decides fix vs filter-vs-nothing. CLOSED at the harvest — no fix
  needed, Opal always resolved the defining cref and the pinned 4.1
  examples run green.
- `ObjectSpace._id2ref` **removed** in 4.1 (Feature #22135). Our 4.0
  implementation exists and works; its specs disappear from the 4.1
  suite. Decision for the plan: keep the runtime registry (ObjectSpace
  internals) but remove the public `_id2ref` method to stay aligned
  (drop any spec/opal pin of it, re-file the objectspace filter lines).
- `Thread::Backtrace::Location#source_range` → a `Ruby::SourceRange`
  (new core class under the `Ruby::` namespace) — needs end-line/column
  stamps Opal does not carry; filter the location/method/proc/UM
  source_range specs (model gap: def stamps are line-only, and under
  `--enable-source-location` only), and the `spec/ruby/core/ruby/`
  subdirectory is not in the matrix anyway.
- `Method/UnboundMethod#syntax_tree`, `Proc#syntax_tree` → need
  `Ruby::Prism`; filter (Excluded) — but see §3: the prism 2.0 API
  gained `Prism.find(Method/UM/Proc/Location)`, the very machinery
  these use; upgrading our parser to the 2.x node graph makes a
  future implementation possible.
- Marshal `load` FrozenError ×2 (above), `Class#allocate`/
  `Class#initialize` 4.1 guards — inspect at harvest.
- Shellwords.split line-continuation change (shellwords 0.3.0) — stdlib
  shellwords if we carry one (check `stdlib/shellwords.rb`); library
  specs are not in the selection anyway (check). CLOSED — we DO carry
  `stdlib/shellwords.rb` AND `ruby/library/shellwords` IS in
  `spec/selection/common`; the pinned split examples pass unfiltered, so
  the implementation already answers the continuation behavior.
- Net::HTTP no longer requires resolv — N/A (no resolv in Opal; check
  our net-http doesn't require it either). CLOSED — grepped, the port
  has no resolv require anywhere in `stdlib/net/http/`.
- Ractor isolation (class modification ownership, at_exit/END raising
  `Ractor::IsolationError` in non-main Ractors, `Ractor::Port`,
  `#monitor` arrays, `#alive?`) — N/A, no Ractor.
- **IO::Buffer**: Opal has one — `opal/io/buffer.rb` (743 lines of Ruby,
  Uint8Array-backed, `for`/`map`/`string`, get/put values, hexdump,
  `&`/`|`/`~`, `AccessError`/`LockedError`), and `corelib/io.rb`, `zlib`,
  `stringio`, `open-uri`, `net/http` build on it. ruby/spec covers the
  class ONLY in the `spec/ruby/core/io/buffer/` subdirectory (17
  per-method files, all 4.1-era rewrites included), which the
  non-recursive selection keeps out of the matrix; no selected io spec
  mentions IO::Buffer. 4.1 change (probed): `read`/`write`/`pread`/
  `pwrite` perform ONE IO operation using `(offset, length)` with
  `length` a maximum transfer size, short transfers returned directly.
  Action (user decision): the C-oriented ruby/spec files (real malloc/
  free, mmap, `Memory`) stay unselected by policy — they cannot run
  against a JS model — but Opal's IO::Buffer is real and used, so it
  needs **its own spec suite in opal spec space (`spec/opal/core/io/
  buffer/`)**: port the runnable semantics (get/put values, for/map/
  string, hexdump, bit ops, each/each_byte, resize/advance/clear/copy/
  transfer, and the 4.1 one-operation read/write/pread/pwrite contract),
  and audit `opal/io/buffer.rb` (read/write/pread/pwrite at lines
  577–601) against the 4.1 semantics while at it.
- GC.stat keys, bump-pointer GC, M:N scheduler, ZJIT/YJIT, C API,
  supported platforms — all N/A.

## 3. The parser — the first work item

### 3.1 What Ruby 4.1's parser actually is

- The interpreter parser (the new `Ruby::Prism`) in preview1 reports
  `Ruby::Prism::VERSION == "1.9.0"` — it is **ruby/ruby's vendored
  prism**, still on the 1.9 version stamp at preview1 (Oct 11), but
  containing the post-1.9.0 master work: it already parses `&nil`.
  The standalone prism gem series took the **2.0.0** (2026-10-21) and
  **2.1.0** (2026-10-28) releases for exactly this 4.1-syntax support;
  NEWS lists prism 2.1.0 promoted to a bundled gem for 4.1. So: the
  4.1 parser is **prism ≥ 2.0 semantics under a 1.9.x-dev copy at
  preview1**, and the final release will vendor a later 2.x (the
  "Unreleased" prism section — a large regexp-validation and error-
  level overhaul — will be in it). **Target prism 2.1.0/preview1
  now, and plan a re-diff when 4.1 is actually released.**
- 4.0 shipped prism 1.9.0 (our baseline; note even 4.0.9's *gem* copy
  is 1.8.2 — patch releases backport; the interpreter copy is the
  reference).

### 3.2 Measured diff: our vendored `prism-1.9.0.config.yml` → preview1's prism

Diffed against `/usr/local/rvm/src/ruby-4.1.0-preview1/prism/config.yml`
(the two ruby source trees are both on this box — the authoritative
4.0→4.1 parser diff, no GitHub compare needed):

**Node graph** (151 → 152 types):
- **Added `NoBlockParameterNode`** (`&nil`): `operator_loc`,
  `keyword_loc`; it fills the ParametersNode `block` slot.
- **Added `ErrorRecoveryNode`**, **removed `MissingNode`**: error-
  recovery is now ONE node type wrapping the unexpected node
  (`unexpected: node?`); our port creates MissingNode at **25 sites**
  in `lib/opal/parser/parts/` — all become ErrorRecoveryNode.
- **Field renames** (breaking for the converter and every reader):
  `InNode in_loc/then_loc → in_keyword_loc/then_keyword_loc`,
  `WhenNode keyword_loc → when_keyword_loc`,
  `UnlessNode keyword_loc → unless_keyword_loc`,
  `WhileNode/UntilNode keyword_loc → while_/until_keyword_loc` and
  `closing_loc → end_keyword_loc`,
  `MatchPredicateNode operator_loc → keyword_loc`,
  `SymbolNode value_loc → content_loc`.
  (`ForwardingSuperNode` gains `keyword_loc`.) Consumer audit: the
  compiler reads almost none of the renamed ones (only `RegexpNode
  .closing_loc`, unchanged, in `nodes/regexp.mjs`); **`stdlib/irb/color.rb`
  reads `node.value_loc` at 2 sites** — must follow the SymbolNode
  rename. prism's Ruby layer aliases the old names; our JS converter
  does not — rename cleanly in the generated converter and fix readers.
- **Diagnostics**: 2 removed (`ARGUMENT_BLOCK_FORWARDING`,
  `EXPECT_EXPRESSION_AFTER_QUESTION`), 4 added
  (`ARGUMENT_NO_FORWARDING_ELLIPSES_BLOCK`, `..._LAMBDA`,
  `DEF_ENDLESS_DO_BLOCK`, `REGEXP_INVALID_CHAR_PROPERTY`); no message-
  text churn at preview1. (Prism *main* later overhauls regexp errors
  and adds a `stack` error level — drift for the final release.)

**Version-gated grammar 4.0 → 4.1** (probed on both binaries; prism
gates on the version option, our `options.mjs` ALREADY has the
`CRUBY_4_1 = 4` enum and preview1's enum matches it):
- `&nil` parameter (probed: accepted at 4.1, error at version "4.0").
- **Trailing comma in def parameter lists**: `def foo(a,); end` —
  4.0.9 errors ("unexpected `,` in parameters"), preview1 parses.
- **`END { break }` / `END { next }` rejected** ("Invalid break";
  4.0.9 accepted them).
- **Thorough void value expression checks** — probed errors in
  preview1 for `[break]`, `x = break`, `[next]`, `x = (next; 1)`; our
  1.9 baseline parses those fine. A whole analysis pass in prism's
  parser (`pm_void_value_expression` family) — the biggest single
  porting chunk, and it only fires at version 4.1.
- `a /b/` ambiguous-`/` warning dropped — no-op: already warning-free
  at our 1.9 baseline.
- Identifier/constant classification follows the target's Unicode
  version (17.0.0 for 4.0/4.1) — check whether the vendored 1.9
  already gates it; likely nothing to do for 4.0, verify names.

**C churn scale** (4.0.9 tree → preview1 tree): `prism.c` ~11.8k changed
lines, `node.c` ~8.9k, `parser.h` ~1.2k — but most is arena/perf
refactoring and generated code; the *behavioral* deltas are the lists
above. Our port already regenerates the boilerplate:
`npm run parser-assemble` (parts → parser.mjs), `npm run
parser-gen-converter` (config → convert.mjs), `npm run
parser-gen-field-order` — re-vendoring the config covers the graph and
converters automatically.

### 3.3 Parser implementation plan (P-batches; each keeps `npm test` green)

- **P0 — re-vendor the config**: take prism 2.1.0's `config.yml`
  (verify equal to preview1's, save as
  `lib/opal/parser/prism-2.1.0.config.yml`, keep the 1.9 one until the
  port is done), run the three parser generators, and commit the
  regenerated `convert.mjs`/field-order with the renames (NoBlock/
  ErrorRecovery node types included in the converters). The build
  stays green because no part yet *emits* the new nodes.
- **P1 — error recovery** (DONE, §3.6): preview1's
  `pm_error_recovery_node_create_unexpected` + the nine wrapping sites
  are ported; the three fuzzer snippets turned out to be preview1
  *unreleased* recovery work (not 2.1.0 behavior) and stay pinned as
  `REFERENCE_SKEW`.
- **P2 — field renames**: follow P0's renames through the parser parts
  (the renames also exist in prism's parser.c locals), `stdlib/irb/
  color.rb`, any language-server readers; language-server semantic
  tokens tests are the net.
- **P3 — `&nil` (DONE, §3.7)**: NoBlockParameterNode parsed at version
  ≥ 4.1, carried through the compiler as `argType: "noblock"`, the
  "no block accepted" guard in `ArityCheckNode`, `[[:noblock]]`
  metadata, and the compiler's parse version flipped to `"4.1"`.
- **P4 — the smaller 4.1 gates (DONE, §3.7)**: trailing comma in def
  params; `END { break/next/redo }` now invalid.
- **P5 — void value expressions (DONE, §3.8)**: preview1's
  `pm_check_value_expression` delta ported (rescue/case arms + the
  4.1 statements scan + unconditional AND/OR dedup), fixtures split
  across `3.3-4.0/` and `4.1/`.
- **P6 — the Prism Ruby API question (DEFERRED by user decision)**:
  `stdlib/prism.rb` (IRB's parse layer) mirrors the **1.9 gem** API;
  option (b) shipped at P0 — the `$prism_api_renames` compat table maps
  2.1 pojos back, IRB 1.18 and the 1.9-generated fixtures stay green,
  and the parse layer works at 2.1. Option (a) (regenerate shim +
  fixtures from a prism **2.1** gem) is blocked on the machine:
  preview1's rvm gem dir is empty, its bundled bigdecimal/debug
  extensions are unbuilt and `gem "prism"` itself crashes the resolver
  — a manual native install would be needed. Revisit when vendoring
  irb 1.19 or wanting `Prism.find` (the `Method#syntax_tree`
  machinery, §2.3). Phase 1 is therefore DONE at P5.

**Regression gate for every P-batch** (stronger than timing): compile
`tmp/compiler_performance/corpus/*.rb` plus corelib at version **4.0**
and hash the emitted JS — the parser upgrade must keep 4.0-mode output
**byte-identical** (the node renames change generated JS nowhere, the
4.1 gates are version-false). Pair with `node --test
spec/lib/parser/*.test.mjs` and the compiler fixture suite
(`npm run compiler-gen-fixtures` diff review).

### 3.4 P0 status (done) and the traps it found

P0 shipped the config re-vendor **plus** the parts' field renames, the
`PM_NODE_TYPE_P`/`pm_error_recovery_node_create` renumbering sweep, and
the **regexp.c port** (preview1 moved regexp encoding validation out of
prism.c into `pm_regexp_parse`, which now walks the raw source once for
encoding state and the unescaped content once for names). Findings worth
keeping:

- `lib/opal/parser/regexp.mjs` is the port of preview1's `regexp.c`
  (790 → 1717 C lines). UNI-BUILD simplifications documented in the
  file: `encoding_changed` is never set here, so the invalid-multibyte
  machinery and the comment-scan slow path are dead and dropped; hex
  escapes are always validated with UTF-8 byte widths (C validates
  against the modifier encoding — model gap for `/e`, `/s`); the
  diagnostics quote the *declared* source encoding name
  (`parser.encoding_comment_name`), not the emulated entry's `"UTF-16"`.
- `PM_NODE_FLAG_P` moved from `parser_part2.mjs` to `ast.mjs` (exported):
  `regexp.mjs` is an imported module, not part of the concatenated scope.
- Two diagnostic ids died upstream (`PM_ERR_ARGUMENT_BLOCK_FORWARDING`,
  `PM_ERR_EXPECT_EXPRESSION_AFTER_QUESTION`); their slots stay in
  `diagnostic.mjs` so the table keeps its numbering, and preview1's three
  additions extend past 323.
- The new validator is **stricter than 1.9's and matches CRuby 4.1**: a
  UTF-8-source pattern may not contain `\x80`-class hex escapes without
  `/n`. `stdlib/rubygems/package/tar_header.rb` had upstream's `/n`
  stripped (Opal drops `n` with a warning), so it now reads
  `/\A[\u0080\u00ff]/` — same characters under Opal's one-char-per-byte
  binary strings. `tmp/regexpscan.mjs` is the whole-tree probe (525 files,
  0 diagnostics after the fix).
- `spec/lib/parser/support/ref-envelope.mjs` needed a third flag-name
  fixup (`isUtf8` → `utf_8`); the fixture corpus has no `/u` literal, so
  the harness never hit it before.
- Gate results at P0: parser suite 8470/0 (the `seattlerb/
  regexp_escape_extended.txt` exemption removed — it passes now),
  compiler+drill green, lint green, and the 4.0-mode corpus+corelib hash
  comparison against a `HEAD` worktree is byte-identical over 27 files.
  The full `npm test` matrix is 12/12, and the browser legs
  (`mspec_opal mspec_ruby -R chrome` / `-R firefox`) were judged by
  failure-NAME-set diff against a same-machine run of the *HEAD worktree*
  (the stored {ch,ff}15 baselines predate the current spec pin and are
  stale against HEAD itself): chrome differs by exactly one known
  shuffle-sensitive name (`Module#include shadows constants from
  ancestors`, failing at HEAD, passing at P0), firefox is identical.
  (The comparison worktree needs `git submodule update --init
  spec/mspec spec/ruby` first — a worktree does not check submodules out,
  and the mspec legs then die in the build with MissingRequire "mspec".)

### 3.5 Version labeling of preview1's prism, and the stdlib/prism.rb compat layer

preview1's vendored parser is *labeled* 1.9.0 (`prism/version.h`, gemspec
`spec.version = "1.9.0"`) while its content is the 2.x line — Error-
RecoveryNode, the renamed fields, the arena API, the new `regexp.c`.
The published `@ruby/prism` 2.1.0 WASM is close but not identical: for
`/(abc/ =~ s` its C reports `end pattern with unmatched parenthesis`
**once**, preview1's C reports it **twice** (source pass + named-capture
pass of the single `pm_regexp_parse` the `=~` handler makes — verified by
linking the preview1 `.o` files into a probe harness:
`gcc ptest.c shims.c $(ls prism/*.o | grep -v extension.o\|api_node.o)`,
with malloc shims for `ruby_x*`). The port follows preview1; the fixture
corpus has no such shape, and the skew is documented in `ref-envelope.mjs`.

Because IRB 1.18 (vendored, and shipped alongside this prism even in
preview1, where its `nesting_parser.rb` still calls `keyword_loc`/
`closing_loc`) and the `spec/opal/stdlib/prism` fixtures are pinned to the
1.9 API, `stdlib/prism.rb` gained a compat layer: `$prism_api_renames`
maps the 2.1 pojo shapes back (ErrorRecoveryNode→MissingNode type, the
seven field renames) inside `Node.wrap_node`, so IRB and the fixtures
answer the 1.9 names; `NODE_TYPES` keeps `missing_node` and adds
`no_block_parameter_node`. Dropping the layer = regenerate shim + fixtures
together from a 2.1 prism gem (P6).

### 3.6 P1 status (done) and the reference boundary it established

- P1 ported preview1's `pm_error_recovery_node_create_unexpected`
  (wrapper sharing the child's location + `unexpected` child) and the
  nine sites that wrap an unexpected node: `parse_write_target`'s
  back/numbered-ref arm, the three parameter-collision posts appends
  (`&b, &c`, `**a, **b`, `..., **a`), the pattern CALL-node arm, the
  `class`/`module` name arms, both `alias` arms, and
  `pm_interpolated_string_node_append`'s xstring/symbol arm (which now
  appends the WRAPPED part and early-returns, plus a new
  `PM_ERROR_RECOVERY_NODE` case clearing flags). That append function
  gained a `parser` parameter (the 1.9 port's copy lacked it - a
  ReferenceError the error fixtures caught).
- **Boundary finding**: the `unexpected` wrapping is *released* prism -
  it is the 2.0.0 CHANGELOG change ("`ErrorRecoveryNode` wraps
  unexpected nodes") - so the published 2.1.0 WASM has it and the port
  now matches the reference envelope everywhere (8470/0). The three
  fuzzer-snippet mismatches are NOT port gaps: they are preview1's
  **unreleased** prism work past the 2.1.0 tag (`for` recovery appends
  extra ErrorRecoveryNodes; the void-value pass adds a
  `possibly useless use of a literal in void context` warning - probe
  records). They are pinned in `fuzzer.test.mjs` as `REFERENCE_SKEW`,
  mirroring the `regexp_parse_error` double-report skew note.
- New probe recipe (no ruby/ffi needed): link preview1's `.o` files and
  call `pm_prettyprint(pm_buffer_new(), &parser, node)` (buffer struct
  is internal in 2.x; `pm_buffer_new` + no free) - a full inspect-style
  AST dump to compare preview1 vs the WASM reference for any snippet
  (`gcc ptest_pp.c shims.c -I<RUBY> -I<RUBY>/prism …`, include
  `prism/prettyprint.h` + `prism/internal/buffer.h`).
- Recovery probes verified equal to the 2.1.0 WASM: `module foo`,
  `class 1`, `x = $1 = 2`, `def m(&b, &c)`, `def m(**a, **b)`,
  `def m(..., **a)`, `case/in 1 + 2`, `alias $1 @x`. Byte-identity of
  the 4.0-mode corpus+corelib compile vs the P0 tree holds (valid
  programs are untouched).

### 3.7 P3 + P4 status (done): `&nil`, and the parser now runs at 4.1

- Parser (`parser_part5.mjs`): the `&`/`&` param arm gained the
  version-gated `accept1(KEYWORD_NIL)` branch creating
  `pm_no_block_parameter_node_create` (new in part2, mirrors
  NoKeywordsParameterNode) — below 4.1 `&nil` still parses as the
  forwarding BlockParameterNode, which is what the 4.0 WASM does too
  (probe-matched at both versions). Only the `parse_parameters` `&`
  arm takes it — pattern `**` rest keeps NoKeywordsParameterNode.
- Parser P4: `def foo(a,)`/`def foo(*a,)` are accepted at ≥ 4.1
  (the block form `|a,|`/`|*a,|` semantics unchanged);
  `def foo(...,)` stays an error — the port gates the acceptance on
  `order !== PM_PARAMETERS_ORDER_NOTHING_AFTER`, which matches the
  2.1.0 WASM for `&nil,` too (C's text checks the forwarding node
  directly; behavior agrees). `END { break/next/redo }` became
  invalid in 4.1 (bugs.ruby-lang.org #20409): POSTEXE left
  `PARSE_BLOCK_EXIT_CONTEXTS_GOOD` and the walker returns early with
  a version test below 4.1.
- Fixture moved to `spec/lib/fixtures/parser_errors/3.3-4.0/`
  (`do_not_allow_trailing_commas_in_method_parameters.txt` — a
  pre-4.1 error now).
- Compiler: `argList` maps NoBlockParameterNode to a new
  `argType: "noblock"` (no name, skipped by finish/forwarding);
  `parametersCode` emits `['noblock']` (Method/UnboundMethod/Proc
  metadata, -A only); `Arguments.noblock`; `noblock` defs skip the
  body SHORTCUTS like `kwnilarg`.
- The guard lives in `ArityCheckNode.compile` and its ORDER matters
  (CRuby probes pinned it): keyword guard, then consume the function's
  `$$p` slot into `$nb$` (consume BEFORE the `$ac` raise - an
  un-consumed slot contaminates the next call: the `a(1, &p)` then
  `a` probe pair shows it), then the arity check, then the
  `no block accepted` raise. `m(&nil)` passes (a nil slot is no
  block). For noblock scopes `Scope#prepareBlock` binds the block
  temp straight to nil - the extraction `var $yield = $$fn.$$p` lives
  in the var line and would STEAL the slot from the guard statement.
- `compiler.mjs` now parses at `"4.1"` (the only version pin; the
  parser CLI's `--version` still overrides). Valid-program codegen is
  byte-identical to the P0 tree over the corpus+corelib set.
- Trap: in mspec-opal a `def` written directly inside a `describe`
  block lands on the per-example receiver's SINGLETON (callable, but
  `self.class.instance_method` NameErrors and `instance_methods(false)`
  misses it). Specs that reflect (`instance_method`, `parameters`)
  need an explicit class - `spec/opal/core/no_block_parameter_spec.rb`
  uses `NoBlockParameterSpecs`.
- Gates: parser 8470/0, compiler+drill specs green, the new
  spec/opal file 9/0 under PATTERN, byte-identical corpus compile.

### 3.8 P5 status (done): void value expressions (bug 21669)

- The whole `pm_check_value_expression` + `pm_void_statement_check`
  machinery already existed from the 1.9 port; P5 is only preview1's
  diff to the checker, all applied to `parser_part1.mjs`:
  - BEGIN/rescue arm: the `statements` check is skipped at ≥ 4.1 when
    an `else` clause exists; a rescue body that is *not* a value
    aborts the whole check with `return NULL` at 4.1 (below: the old
    `void_node = null; break`); with an else clause the else clause is
    additionally checked once eagerly (return the hit) before the loop
    descends into it.
  - New `CASE_NODE` / `CASE_MATCH_NODE` arms, 4.1-only (below:
    `return NULL`): every `when`/`in` body must be a value, the else
    clause then continues the walk.
  - `STATEMENTS_NODE`: at 4.1 any non-tail statement that is itself a
    void value (`return`/`break`/`next`/`redo`/`retry`/`->`) is the
    reported node (`x = (return; 1)` is the flagship delta; 4.0.9
    accepts it, preview1 rejects it).
  - `AND_NODE`/`OR_NODE` no longer descend into `left` — **not
    version-gated** in C (the left operand was already checked at node
    creation; the old descent double-reported the same void value and
    was quadratic on `a && a && ...` chains). prism 2.1.0's WASM
    agrees at all versions, so the old two-void-value fixture text was
    already stale for 2.1.0 at 4.0 — the 4.0 pin was regenerated too.
- Fixture moves: `void_value_expression_in_begin_statement`,
  `singleton_method_for_literals` (4.1 now reports the void value
  *plus* the singleton error for `def ((return; 1)).bar`) and
  `destroy_call_operator_write_arguments` exist in `3.3-4.0/` (old
  text, except the AND/OR dedup file, regenerated at 4.0) and `4.1/`
  (regenerated via `errorsFormat` from the uni envelope — the
  renderer round-trip makes regeneration a one-liner).
- Ground truth oddity found with the C probe: **preview1's prism
  segfaults** on `t next&&do end&=` and heap-corrupts on
  `x = begin return; rescue; return; else return end` — unreleased
  prism bugs. The released 2.1.0 WASM handles both; the port matches
  the WASM. Another release-vs-preview1 data point for the pinning
  rule.
- CRuby probes (preview1 vs 4.0.9) pinned: `x = (return; 1)` rejects
  at 4.1 only; `x = begin 1 rescue return end`,
  `x = case ... when true then return else 2 end`,
  `x = (if true then return end) && 1` accepted by both;
  `def ((return; 1)).bar` reports void-value + singleton-literals at
  both. All match the port at the corresponding version.
- Gates: parser 8473/0, compiler+drill specs, byte-identical
  4.0-mode corpus compile. Browser legs: firefox name sets identical
  to P1; chrome mspec_ruby identical; chrome mspec_opal gained three
  names (`Kernel#raise` ×2, `Kernel#throw`) all carrying
  `NotImplementedError: Zlib needs a zlib module` — the same leaked
  `$!` from the (browser-infeasible) Zlib specs the P1 baseline
  already carries (identical 4 Zlib names); the shuffle just let it
  reach the Kernel neighbors this time. All three pass isolated
  (`PATTERN='spec/opal/core/kernel/*_spec.rb' -R chrome`). Not a
  regression — no new filter lines (a platform filter for
  `spec/opal/stdlib/zlib` is the real fix if it ever bites).

### 3.9 P7 gap discovered during B1 (not yet done): paren grouping tokens

- preview1's prism (and the released 2.1.0 WASM, which parses
  `for (i, j), k in [[...]]` cleanly) classifies `(` at lex time into
  three tokens: `PARENTHESIS_LEFT`, `PARENTHESIS_LEFT_GROUPING` (a `(`
  scanned in BEG state — it groups, and in target position becomes a
  `MultiTargetNode` with lparen/rparen locs) and
  `PARENTHESIS_LEFT_PARENTHESES` (space + arg state, command call).
  The port's lexicon has only the plain token; `parse_targets` matches
  `PARENTHESIS_LEFT` where preview1 matches `..._GROUPING`, and the
  prefix handler only folds a multi-statement paren into a
  MultiTargetNode at `PM_BINDING_POWER_STATEMENT`.
- Symptom found: `for (i, j), k in [[[1,2],3]]` (the ruby/spec
  language/for 4.1 example) answers `unexpected write target` at the
  subtarget; plain masgn heads `(a, b), c = ...` already work (the
  statement-binding path). WASM itself still reports one error for the
  one-line `for ... end` spelling — pin multi-line shapes when fixing.
- Filtered meanwhile: `spec/filters/bugs/language.rb` (one line). A P7
  batch (lex classification + prefix/target folds + ValuesNode parity
  probes against the WASM) is the real fix; nothing else in the B-batch
  harvest touched this area.

## 4. Spec-matrix effect of the version bump (measured on the current tree)

Bumping `RUBY_VERSION` to 4.1.0 activates **43 of the 86** 4.1-guarded
spec files that the matrix selects (the other 43 are IO::Buffer/Ractor/
fiber/`Ruby::SourceRange`/subdirs outside the selection). Activated files:
class/allocate, class/initialize, env/fetch_values, integer/bit_count,
kernel+module/autoload_relative, marshal/load, matchdata/integer_at,
method/parameters, method+proc+unboundmethod source_range and
syntax_tree, module/descendants, module/method_defined, proc/parameters,
proc/refined, range/clamp, range/to_set, regexp/initialize, set/
{classify,divide,flatten,intersection,map}, string/bit_* (9 files),
string/bitwise_* (4), string/tr, string/unpack1, string/unpack,
language/{block,for,method}.
Plus 4.1-guarded EXAMPLES inside already-selected files (regexp
shared/new, dir shared/glob, marshal, keyword `&nil` in
method/proc parameters, …) — the harvest counts exactly.
Selection additions needed: `ruby/core/array/pack/r_spec` (LEB128) and
`ruby/core/array/pack/x_spec` (alignment) — the selection lists pack
specs individually and these two 4.1 files are new.

## 5. Excluded — deliberately NOT to be done

- **Mutable String methods stay out forever** (user decision): the bang
  pair, `[]=`, `slice!`, `setbyte`, `insert`, `prepend`, `replace`, and
  the whole NEW 4.1 bang family — `String#bit_set!`, `bit_clear!`,
  `bit_flip!`, `bitwise_not!`, `bitwise_and!`, `bitwise_or!`,
  `bitwise_xor!` — stay `NotImplementedError` stubs; their specs get
  filter lines citing the mutation model gap. The `<<`/concat/clear box
  layer is NOT widened. Only the NON-bang 4.1 String bit methods are in
  scope (they return new strings).
- `Ruby::Prism` + `Method#syntax_tree` family: the built-in parser API
  (new `Ruby::` namespace); Opal keeps `stdlib/prism.rb` (the prism-gem
  API over the JS parser) as-is. Filter the syntax_tree specs.
- `Thread::Backtrace::Location#source_range` / `Ruby::SourceRange`:
  Opal stamps def lines only (no end-line/col) — filter.
- Ractor, Fiber scheduler hooks, GC/ZJIT/YJIT knobs, `Process.warmup`:
  no model; the specs stay out of the selection. (IO::Buffer is NOT in
  this list — it exists in Opal and gets its own suite, §2.3/B9.)
- The `spec/ruby/core/io/buffer/` subdirectory (C-oriented coverage:
  mmap, `Memory`, page locking, real free) stays unselected; Opal's
  own suite covers the portable semantics.
- Symbol ≡ String, whole-valued Float/Integer pair pins (the "1.0 IS 1"
  class), 2**53 spec-literal rounding, no method-visibility dispatch
  enforcement, no Thread, Binding-eval new-local cluster, proc/block
  capture-self unstamped, Integer#/ raw JS division — all unchanged
  model walls; anything they hit in 4.1 specs gets filtered with the
  existing rationale.

## 6. Implementation plan (parser first, per user decision; each batch =
harvest → fix/re-file → `npm run format-filters` → baked-index LAST if
corelib/stdlib touched → targeted suite → commit `subsystem: summary`)

**Phase 1 — the parser (§3.3, batches P0–P6). DONE**: P0–P5 shipped
(`9a38e504b`, `81b9c6a83`, `54b21aa13`, `28c19e6e6`), P6 deferred (§3.3).
Do this before the version bump: the whole 4.1 spec surface needs
`&nil`, ErrorRecovery and the void-value gates, and the parser suites
are the cheapest place to pin them. The byte-identical-at-4.0 corpus
hash (§3.3) was the gate for every P-batch.

**Phase 2 — corelib/stdlib (batches B0–B10).**

- **B0 Stamp** (mirrors the 4.0 stamp commit `0668e297c`):
  `opal/corelib/constants.rb` `RUBY_VERSION = '4.1.0'` (+
  `RUBY_RELEASE_DATE`), `lib/opal/compiler/builder/gem_paths.mjs`
  `GEM_VERSION = "4.1.0"`, `spec/opal/gems/bundler_spec.rb` mirror,
  add the two pack selection lines (`ruby/core/array/pack/r_spec`,
  `.../x_spec`). Then HARVEST the full mspec_ruby matrix at
  `RANDOM_SEED=67537` and triage the activated failures (§4) into the
  batches below. (Expect ~150-250 failing examples at first; the
  `&nil` language specs should already pass from phase 1.)
- **B1 Easy new APIs** (§2.2 rows that are one-liners): Integer#bit_count,
  Range#clamp, ENV.fetch_values, MatchData#integer_at, Module#descendants,
  method_defined? third arg, Thread#thread_variable_set-nil delete,
  to_set arity, Random.urandom message, Struct []/[]= verify.
- **B0+B1+B2 status (DONE and committed)** — chain
  `2b09843f6..d924b10e2` (stamp / easy APIs / String#tr Hash /
  descendants+Class.allocate / Regexp freeze+dup/clone+integer_at /
  AGENTS notes / pending-filter refile):
  - B0 stamp lines landed; harvest = 319 unique names (regenerate with
    the §4 recipe at `RANDOM_SEED=67537`).
  - Implemented: Integer#bit_count; Range#clamp rewritten to the
    spec-master flag model (preview1's answer differs — the comment in
    range.rb records the rule); Enumerable#to_set(&block); Set
    classify/divide/flatten/collect! carry compare_by_identity;
    ENV.fetch_values; MatchData#integer_at; String#tr Hash-pattern
    form (key-tag specs filtered: the Hash key model strips boxed
    string keys); `Module#descendants` (reverse edges `$$includers`
    recorded by `Opal.record_includer` at append/prepend_features,
    walked with the subclass tree; singleton/refinement/dummy entries
    get no edge); `Class.allocate` TypeError — it refuses in
    **Module.allocate** (the Module singleton is what `Class.allocate`
    reaches through the singleton chain; `Class.new` comes via the
    per-class singleton new, so Module.new machinery stays);
    method_defined? accepts the 3rd arg (filtered, visibility gap);
    Module#prepend alias pins filtered.
  - B2 Regexp freeze DONE: `Opal.freeze_regexp` (flag + `$$g`, NOT a
    JS seal — the gsub family drives lastIndex on the pattern),
    literals freeze through annotate_regexp/empty_regexp, Regexp.new/
    compile freeze only for `$$class === Regexp` (subclass exemption),
    marshal load FrozenError arms come free from the frozen guards
    (marshal family 358/0, regexp 175/0, matchdata 169/0); removed the
    stale `compiled regexp literals are not frozen` filter line and
    rewrote spec/opal/core/marshal/dump_spec.rb's extended-Regexp
    example for the freeze.
  - B2 follow-up (found via the opal dump_spec dup line): `Regexp#dup`
    had ALWAYS been broken — Kernel#dup allocates an EMPTY engine (the
    pattern slots are JS construction-time internals), so dup answered
    `/(?:)/`. Fixed: `Opal.regexp_copy` (runtime/regexp.rb) rebuilds the
    engine in the receiver's class; Regexp#dup/#clone in corelib rebuild
    + copy ivars/singleton methods, dup never frozen, clone carries
    frozen and supports `freeze: false` (CRuby 4.0.9 probes pinned).
    New spec/opal/core/regexp/dup_clone_spec.rb; the dup fix made the
    marshal filters' "loads an extended Regexp" and unsupported "dumps
    an extended Regexp" lines stale (removed); the subclass-dump line
    stays with the w_encoding IVAR/E gap comment. TRAP that cost the
    hunt: the debug probe file `spec/opal/core/marshal/dump_spec.rb`
    has `# encoding: binary` on line 1 — inserting
    `# backtick_javascript: true` ABOVE it moves the encoding directive
    off line 1 and retags every byte-escape literal in the file; and
    x-string backticks without the magic comment run through **sh**
    (the AGENTS warning) which is why probe output looked like
    order-dependent flakiness — plus one genuine `~/.cache/opal-js`
    stale-corelib ghost (wipe it when in doubt).
  - Post-fix matrix inventory: 212 unique mspec_ruby names, every one
    filter-lined with a batch tag (B3 pack R/r + `@!` alignment,
    B3 negative unpack offset, B4 String#bit_*/bitwise_*,
    B5 autoload_relative, B6 Dir.glob/scan, B7 Proc#refined, prepend
    alias pins, method_defined? hidden flag, P7 for-destructure) plus
    the 59 source_range/syntax_tree lines in unsupported/{method,proc,
    unboundmethod}.rb.
- **B2 Regexp frozen** + the marshal load FrozenError arms; subclass
  exemption; re-run the regexp + marshal families. (DONE — covered by
  the B0+B1+B2 status block above.)
- **B3 pack/unpack formats — DONE (`fea75749c`)**: LEB128 `R`/`r`
  (BigInt digit walks; two pack lines stay filtered as the 2**53
  parse-rounding class), the `^` unpack directive (answers the read
  offset), the 4.1 `!` alignment on `x`/`@` (`x!i`, `@!8`; CRuby's
  missing/invalid/unknown-alignment messages), negative unpack offsets,
  and the Z cursor fix (counted Zn walks its full width; Z* stops after
  the first NUL — only `^` could see the old bug). pack `buffer:` now
  rewrites the buffer String in place through the `$$chars`/
  `set_string_data` seam. Format-parser callbacks gained an
  `alignWidths`/currentAlign slot. TRAP: the alignment digit scan must
  not `i--` after the digits (the outer loop re-reads format[i]).
- **B4 String bit operations — DONE (`3db476b38`)**: bit_get/bit_set?/
  bit_count read (lsb_first true/false with CRuby's ArgumentError,
  Range or offset+length regions, to_int'd ends, clamping counts);
  bit_set/bit_clear/bit_flip + bitwise_and!/or!/xor!/not! rewrite the
  receiver through the box layer and answer self; bitwise_and/or/xor/
  not answer a new BINARY String with the same-length ArgumentError.
  Frozen guard goes through `frozen?` — a primitive receiver always
  arrives auto-boxed (typeof/deny_frozen_access cannot see the frozen
  literal through it), so the ".freeze raises" pair stays filtered as
  the frozen-literal model gap (mspec's +@-box contexts still answer
  FrozenError: the box carries $$frozen). TRAP: two bodies in one
  %x{} scope share a var namespace (unpack `pos` no-redeclare lint).
- **B5 autoload_relative — DONE (`30c523a82`)**: Module#autoload_relative
  + Kernel bridge + kernel_fun entry. The compiler stamps the compiled
  file (Builder/loader absolute_path, requirable name otherwise, the
  "(eval..." name of a file-less string compile → CRuby's LoadError
  'cannot infer basepath (autoload_relative called without file
  context)') as a 3rd positional arg; corelib joins+cleans in pure JS
  for rooted contexts (File.expand_path answers a relative base through
  the autoloaded Dir constant, and defining Dir on a frozen Object
  dies in raw JS, not FrozenError — the frozen guard therefore runs
  before resolving), Dir.pwd-fold only for relative contexts (a JS
  body-local cannot be named inside #{} — reads as a Ruby call).
  Registration delegates to Module#autoload with the resolved absolute
  path, so the entry/autoload? semantics stay one model. PATTERN-leg
  traps: the interop example needs Pathname (loaded by other selected
  files, passes in the matrix, fails in a one-file PATTERN leg), and
  the "registers...first time" example is order-dependent upstream
  (a shuffled earlier example loads the fixture defining the same
  constant; CRuby's autoload also no-ops on a defined constant) — both
  pass in the pinned matrix order.
- **B6 Dir.glob/Dir.scan — DONE (`027f989aa`)**: `***/` recursive
  symlink-following mode (`glob_recursive_length`: `**/`=3, `***/`=4;
  adjacent recursive components fold into one RECURSIVE entry with
  followSymlinks, so `**/***/**/` == `***`), the ancestor dev/ino
  linked list `glob_helper` carries once `***/` joins (a symlinked
  dir descends only under follow_symlinks and never when already on
  the walked path — `glob_directory_seen`; a cyclic link matches
  itself when the pattern ends MATCH_DIR but never descends), and
  `Dir.scan`/`Dir#scan` (lstat+ftype pairs, block yields (name,type)
  and answers nil, Dir.new's encoding model). `stdlib/tmpdir.rb`
  passes `remove_entry path, true` (the 4.1 mock pin). All 37
  `# B6 pending` filter lines removed; 5 dir lines stay (non-B6
  rationale). Browser name-sets clean (only the shuffling
  "An exception occurred during: loading" contamination moved).
  TRAP: a `***/`-fold must run per-component before pattern build,
  and the node seam's ftype comes from `Stat#ftype` — Dir entries
  never stat until scan asks.
- **B7 Proc#refined — DONE (`d667dfb55`)**: runtime refinement
  activation as a dynamic `Opal.refinement_stack` (opal/runtime/send.rb) —
  the Proc#refined wrapper pushes one group per call; method_missing
  consults `Opal.refinement_lookup` (the refined_send ancestor/group walk,
  lookup only: innermost group first, last-given module wins) before
  NoMethodError. Model gap: a refinement of a slot the receiver ALREADY
  has never fires (Opal compiles those calls direct), so the
  `refined_basic_operations` fixture example stays filtered. `using`
  inside an iter compiled in a refined proc raises RuntimeError (the
  call.mjs special-form guard reads the stack at run time; an ordinary
  block never holds one — CRuby probes: `using` in a plain block or a
  NON-refined proc is fine). define_method/define_singleton_method
  refuse a Proc with refinements; Symbol#to_proc/Method#to_proc carry
  `$$refine_forbidden`; chained refined() folds modules into ONE
  wrapper (applied-last precedence); Proc#== answers false vs the
  source and the copy is a stable Hash key (deliberately NO
  `$$original_proc`); the wrapper forwards `$$p` through an accessor
  and copies arity/parameters/source_location/brk/ret, and re-proto's
  for Proc subclasses. TRAP: `instance_eval(&lambda0)` dies on arity in
  Opal pre-B7 (specs use `proc { }`); a JS backtick body at file top
  level of a probe is a shell command — use `%x{}` in corelib context
  or an `Opal.` reader at Ruby level.
- **B8 ObjectSpace._id2ref removal — DONE (`6c2f21a9f`)**: 4.1 removed the
  method (4.0 deprecated it; the pinned specs guard every example with
  `ruby_version_is "4.0"..."4.1"` / `""..."4.0"`, so none register under
  the 4.1 model). Removed the whole id -> object back-ref layer:
  `Opal.id_register`/`Opal.id_ref_get` + the nil boot registration
  (boot.js), the object_id/`Opal.id` registration calls, and number.rb's
  `number_id_back` map. `__id__`/object_id keep their identity numbering;
  each_object keeps `$$live`/`all_modules`. No filter lines existed for
  it — nothing to re-file. TRAP: boot.js itself registered nil
  (`Opal.id_register(nil, nil_id)`) — a pure grep over corelib missed it.
- then the alias/`ruby2_keywords` **deprecation
  warnings** (warnings-family plumbing is fresh).
- **B8 ObjectSpace._id2ref removal** + objectspace filter re-file.
- **B9 IO::Buffer — DONE (`60233706a`)**: `opal/io/buffer.rb` rewritten to
  4.1's Storage/Slice split over CRuby's **geometric** model — a view is a
  range `(src, vbase, vsize)` resolved through the source chain on every
  access (`try_get_bytes` = `io_buffer_try_get_bytes`), so a storage's
  resize/free/transfer/re-init invalidates exactly the views whose range no
  longer fits, and **shrinking a view back into range makes it valid again**.
  (Model correction, twice: the first cut here carried a generation counter +
  `view_gen`/`root_extent` bookkeeping — probed against preview1 and
  `io_buffer.c`, that shape is wrong: an invalidated slice keeps its old
  size, answers `NULL SLICE INVALID` + address 0, and re-validates by
  shrinking; a slice's resize bound is the source's CURRENT vsize.)
  `::new` answers a Storage; `::for` answers an EXTERNAL READONLY **Storage**
  (non-owning, `source` the String, advance works, the block form frees it
  after the block — io_buffer.c:683); only `#slice` answers a Slice, whose
  flags are 0 (READONLY comes from the `readonly_p` chain walk, SLICE from
  `src != nil`). Header labels in `io_buffer_flag_label` order;
  `initialize` re-derives flags per `io_buffer_flags_for_new` (its four
  refusal messages); `advance` refuses an owning buffer (frozen → own →
  valid → negative → amount order); `free`/`transfer` storage_zero, transfer
  keeps flags+src (an external copy stays EXTERNAL READONLY and advanceable);
  `initialize_copy` deep-copies a Storage into INTERNAL/MAPPED by size.
  `read`/`write`/`pread`/`pwrite` are ONE operation with CRuby's bounds
  messages and the `as_io` refusal ('no implicit conversion of StringIO into
  IO'); hexdump is byte-exact vs preview1; constants 128/64/8/1/4/2 +
  VERSION 4, `LOCKED` gone, `InvalidatedError < RuntimeError`.
  Plumbing the split exposed: the allocation moved to `$$data_view` and the
  plain `data_view` property became an accessor answering the **resolved**
  window (the corelib `Encoding#decode!/decode`, `corelib/io.rb` and
  `stringio.rb` all read that property and a Slice has none — the source-less
  fast path keeps the hot paths allocation-free); `stdlib/stringio.rb`'s
  `string=` now builds a writable Storage + `set_string` (the old
  `Buffer.for` + `readonly = false` hack is gone); `stdlib/net/http/
  response.rb` had been doing `Buffer.new(nil, EXTERNAL)` + a `data_view =`
  poke → new internal `IO::Buffer.for_dataview`; `get_raw_string` answers a
  **boxed** `$str('', encoding)` for the empty case (a primitive made
  stringio's `commit_string` die in `Opal.set_encoding` — FrozenError on the
  `'w'`-mode truncate path; caught by mspec_opal's Zlib/Gem::Util/
  pretty_inspect names).
  Suite: `test/opal/test_io_buffer.rb` rewritten as 111 minitest examples
  pinning the 4.1 contract (kept as minitest, not `spec/opal/core/io/buffer`
  as §6 first planned — it is the class's existing suite, already in
  `OPAL_FILES`, and it carries the non-node Tempfile guards);
  `test/opal/unsupported_and_bugs.rb` retires the old TestIOBuffer
  unsupported names (only mmap stays out; the 64-bit RANGES lines stay).
  **No filter line mentions IO::Buffer** and `spec/ruby/core/io/buffer/`
  stays out of the selection (§5), so nothing to re-file. Node matrix green;
  chrome/firefox name-sets vs the B8 baselines move only the shuffling
  `An exception occurred during: loading ruby/core/module/*` name (the
  `fixtures/autoload_empty` LoadError gap) — same cardinality, no regression.
  TRAP that cost a long cycle: every shared JS helper of this file must live
  in ONE class-body `%x{}` — a class-body x-string reaches only that class's
  own x-strings, so helpers put in `class Buffer` are invisible to the
  `Storage`/`Slice` method bodies (splice at `class ::IO` and qualify the
  constants in the function bodies: `#{Buffer::READONLY}`); and a helper
  named in `# helpers:` must be bound before use — `$str` needed adding to
  that line (`Opal.str` exists by then, runtime/string loads early).
- **B10 alias deprecation warnings — DONE (`c1c43af19`)**: the two 4.1
  `rb_add_alias`
  deprecations live in `Opal.alias` (opal/runtime/method.rb), which both
  the `alias` keyword (AliasMethodNode → `$alias`) and `Module#alias_method`
  reach. (1) *fallback to Object*: fires in the module branch when the
  chain walk misses and `Opal.Object` answers — message `the fallback to
  Object for alias of 'NAME' in module 'MOD' is deprecated and will be
  removed in Ruby 4.3` (the fallback also covers BasicObject methods like
  `!` reached through Object — probed). (2) *prepended module*: message
  `aliasing TARGET#NAME defined in a prepended module OWNER is deprecated...`;
  the faithful geometry is **own prepend segment only** — walk the JS proto
  chain from `obj.$$prototype` (only when it is a `$$dummy` — a non-dummy
  prototype has no own prepend entries) and stop at `$$define_methods_on`
  (the target's own methods): a module prepended to an ANCESTOR is SILENT
  (probed; CRuby scans RCLASS_SUPER(target) up to the definition window),
  and `$$included` iclasses are silent. Gate = `deprecation_warning_enabled()`
  = `$VERBOSE != nil && Warning[:deprecated]` — NOT `$VERBOSE == true`: the
  `rb_warn_scheduled_deprecation(4.2, 4.3, ...)` macro takes the
  `rb_warn_deprecated_to_remove` arm below 4.2, which checks the CATEGORY;
  mspec's `mspec/utils/warnings.rb` sets `Warning[:deprecated] = true` at
  startup and the complain matcher only sets `$VERBOSE = false` (not nil),
  so both pinned prepend_spec complain examples fire. Kernel#warn keeps the
  VERBOSE-nil half of that gate, so the runtime helper checks only
  `Opal.Warning['$[]']('deprecated') === true` and calls
  `Opal.Kernel.$warn('warning: ...')` (Kernel#warn adds no prefix without
  uplevel:). preview1 does NOT yet warn for the `ruby2_keywords` family and
  the pin has no such example — nothing to do (the §2.3 line closes).
  Filter re-file: the two `Module#prepend ...alias_method` lines went from
  `spec/filters/bugs/module.rb`. New spec `spec/opal/core/language/
  alias_deprecation_spec.rb` (6 examples: the fallback message, the silent
  self/original cases, the direct-prepend message, the ancestor-prepend
  and include silences). Node matrix green; chrome/firefox name-sets at
  RANDOM_SEED=67537 IDENTICAL to the B9 baselines (the two re-registered
  complain examples pass on both runners; 275/296 failures unchanged).
- **B10 Sweep — DONE**: browser legs re-run at `RANDOM_SEED=67537`; the
  name-set baselines re-recorded as `b10b_{ch,ff}_names.txt` (the two
  re-registered prepend complain examples raised the example counts to
  19306/19303 with the failure NAME sets byte-identical to the B9
  baselines — 275 chrome / 296 firefox filtered-contamination names, all
  the known platform gaps + the shuffling `autoload_empty` loading
  name). Final full node matrix (`b10_matrix.log`): every leg ok —
  parser 3.3s, compiler 13.6s, drill 13.7s, ruby 37.4s, irb 13.8s,
  lsp 24.6s, gems 76.5s, up 31.4s, mspec_opal 1762 examples 0 failures,
  mspec_ruby 23216 examples 0 failures, minitest_cruby 36.6s,
  minitest_node 1.6s.
- **Phase 2 batch chain (4.1 corelib/stdlib)**: B0 stamp `2b09843f6`,
  B1 easy APIs `166aaddf8`/`0301e1f56`/`d18100e62`/`8d30e6e8e`/
  `1fdb7ee62`/`d924b10e2`, B3 pack `fea75749c`, B4 String bits
  `3db476b38`, B5 autoload_relative `30c523a82` (+browser filters
  `d92bbc4a3`), B6 Dir glob/scan `027f989aa`, B7 Proc#refined
  `d667dfb55`, B8 `_id2ref` removal `6c2f21a9f`, B9 IO::Buffer
  `60233706a`, B10 alias deprecations + sweep `c1c43af19`, B11
  docs-audit fixes `21c6b49d3`.
  The §2.3 loose ends all closed in-line: Net::HTTP carries no resolv
  require; the pinned shellwords specs (selected at
  `ruby/library/shellwords`) already answer the 0.3.0 continuation
  behavior; the Module#clone/dup lexical-scope change needed no fix
  (Opal compiled methods always resolved the defining cref).

- **B11 docs-audit fixes — DONE (`21c6b49d3`)**: the closing audit of this file's own
  §2.2 table found two rows shipped unmarked AND unimplemented. (1)
  `Thread#thread_variable_set(name, nil)` must REMOVE the key (Ruby 4.1;
  the pinned base example `thread_variable?(:a) == false` predates 4.1
  too) — the Thread family isn't in the matrix selection, so no gate ever
  saw it; fixed in `stdlib/thread.rb`, pinned by
  `spec/opal/core/thread/thread_variable_spec.rb`. (2) `Random.urandom`'s
  huge-size `RangeError`: CRuby converts the count through NUM2LONG, so
  outside ±2**63 (the LP64 model) the conversion answers
  `bignum too big to convert into 'long'` BEFORE the allocation guard's
  ArgumentError — probed pair: `-2**64` RangeError, `-2**63`
  ArgumentError. The shared seam is `Random._verify_count`
  (corelib/random.rb — urandom, SecureRandom.bytes and the formatters
  all pass through it); ours returned the raw JS
  "Invalid typed array length" Exception (escapes every Ruby rescue). The
  audit ALSO exposed that a bare `Random.urandom` died with NameError:
  uninitialized constant SecureRandom (CRuby's is core). Fix: lazy
  `require 'securerandom' unless defined?(::SecureRandom)` — the
  corelib-requires-stdlib pattern (precedent: the Base64 bullet in
  AGENTS.md). Pins: `spec/opal/core/random/urandom_spec.rb` (5 examples).
  Ruby/spec's own random (82) and library/securerandom (39) families
  unaffected. Node matrix green (one minitest_cruby gems-leg flake: the
  local fixture ECONNRESETs a redirect-loop request; rerun green);
  chrome/firefox name-sets IDENTICAL to the B10 baselines.

**Phase 2 — DONE.** Ruby 4.1 (preview1, spec pin 2026-10-29) is the
model this branch runs: the node matrix is green with the 4.1 stamp,
the browser legs judge clean against `b10b_*` name baselines, and
`spec/filters` carries the model-gap rationale (Symbol≡String, the
whole-valued Number pair pins, 2**53 literals, visibility dispatch,
mutation/frozen String, source_range/syntax_tree, the
`spec/ruby/core/io/buffer/` exclusion by policy). Still open by
choice, not debt: parser **P7** (paren grouping tokens, §3.9),
`stdlib/prism.rb` staying on the 1.9-API shim (P6 deferred, §3.5),
and any re-probe once a preview2 / the 4.1 release + spec-pin bump
lands (§7).

**Final round when the 4.1 release (or preview2) lands** — resume here:
1. Bump the `spec/ruby` submodule to the release pin; check whether the
   vendored `prism-*.config.yml` needs the same bump (re-run
   `npm run build-parser` and the P0 byte-identity corpus hash, §3.3).
2. Re-diff preview1 → release on the hot seams we modeled: `vm_method.c`
   (alias deprecations — do they still warn, or does 4.3's removal
   approach), `io_buffer.c` (Storage/Slice geometry + messages),
   `random.c` (`_verify_count`'s NUM2LONG pair), `error.c`
   (`rb_warn_scheduled_deprecation` arms), plus the `ruby_version_is
   ''...'4.1'` guards that flip and any new `4.1...` guards.
3. HARVEST the full mspec_ruby matrix at `RANDOM_SEED=67537` and
   triage the name diff (§4 recipe); re-file filters with rationale,
   `npm run format-filters`; inverted-run stale-filter sweep.
4. Baked-index re-run LAST, `npm run lint`, full node matrix, then the
   chrome/firefox legs judged by NAME-set diff (re-record the `*_names`
   baselines after the pin bump — the counts WILL move).
5. Optional while there: P7 (start at §3.9: lex classification of `(`,
   `parse_targets` GROUPING match, ValuesNode parity vs the WASM 2.1.x
   reference; the one `language.rb` filter line retires with it).

## 7. Open questions (ask before/at batch boundaries)

- Keep or remove `ObjectSpace._id2ref`? (Plan says remove to match 4.1.)
- Post-preview1 features already in master NEWS (`Array#index offset:`,
  `String#bit_get` Range regions, `Ractor::Port`, …): implement anyway
  (specs not in the pin) or wait for a 4.1 release / spec-pin bump?
  Plan says: don't implement; note them here.
- Parser: target prism **2.1.0/preview1** now and re-diff for the 4.1
  release (prism main then carries the big regexp-error overhaul)?
  Plan says yes (§3.1).
- stdlib/prism.rb: 1.9-API compat shim now (cheap, keeps IRB 1.18) vs
  regenerating its fixtures from the prism 2.1 gem — decide at P2/§3.3.
- If a 4.1.0-preview2 lands mid-work: re-probe, possibly bump the spec
  pin; all decisions above are keyed to preview1 + the 2026-10-29 pin.
