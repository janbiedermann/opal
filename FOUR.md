# Ruby 4.0 for Opal

Working plan (like COVERAGE.md: a scratch document at the root, not
committed). Goal: move Opal's reported Ruby version to 4.0, activate the
Ruby 3.4/4.0-era specs from an updated ruby/spec, and fix what is
reasonably fixable. Opal is not CRuby: unsupported features are filtered,
not implemented.

Branch: `for_four` (from `under_cover`, coverage work complete).

---

## 1. State of the tree today (investigation report)

### 1.1 The language side is already Ruby 4.0

- The parser is a JS port of **Prism 1.9.0 — "the version that ships with
  Ruby 4.0"** (`docs/parser.md:6-7`; vendored config
  `lib/opal/parser/prism-1.9.0.config.yml`, 151 node types,
  `PRISM_VERSION = "1.9.0"` in `lib/opal/parser/parts/parser_part1.mjs`).
- The compiler pins the grammar to 4.0:
  `pm_options_version_set(options, "4.0", 3)` at
  `lib/opal/compiler/compiler.mjs:295`. `lib/opal/parser/options.mjs`
  supports 3.3/3.4/4.0/4.1 modes; the parser test suite already asserts
  version-gated behavior ("Ruby 4.0 features allowed" blocks).
- Syntax probes (compiled through `Compiler`) all pass: hash value
  omission `{x:}`, `it` (param + implicit), endless + forwarding
  `def m(...) = n(...)`, anonymous `*`/`**`/`&` forwarding, find pattern
  `a in [*, 1]`, label omission `m(x:)`, `x => y` one-line patterns,
  line-leading `&&`/`||` continuation (a 4.0 parse change), `*nil`/`**nil`
  call splats (parse level), `module Ruby` (Ruby::Box *syntax* parses; the
  feature itself is out of scope).
- `docs/getting_started.md:3` already advertises "advanced syntax up to
  Ruby 4.0" — today the parser is ahead of the version *constants* and
  the spec suite.

Known parser-era deltas to keep in mind (Prism-parity, not bugs):
`{@x:}` instance-var shorthand is a Prism parse error; pattern-matching
`{x:}` rewrites to `{x => x}`; `p(1) it` is an ambiguous-argument error in
4.0 mode (4.1 re-allows).

### 1.2 Version constants — one flip site

`opal/corelib/constants.rb` is the single definition point:

```ruby
::RUBY_PLATFORM       = `Opal.platform.ruby_platform`   # node -> "x86_64-linux" (platforms/nodejs.rb), browser spellings in unknown.rb/chrome.rb
::RUBY_ENGINE         = 'opal'
::RUBY_VERSION        = '3.2.0'      # <-- the flip site
::RUBY_ENGINE_VERSION = `Opal.esm["corelib/version"].OPAL_VERSION`  # "3.2.0dev" from opal/corelib/version.mjs
::RUBY_RELEASE_DATE   = '2026-10-23'
::RUBY_PATCHLEVEL     = 0
::RUBY_REVISION       = '0'
::RUBY_COPYRIGHT      = '...'
::RUBY_DESCRIPTION    = "opal #{::RUBY_ENGINE_VERSION} (#{::RUBY_RELEASE_DATE} revision #{::RUBY_REVISION})"
```

No compiler/builder substitutes these anywhere else. `RUBY_ENGINE ==
"opal"` is the discriminator used by the exe runtime loader
(`lib/opal/exe/runtime_loader.rb`) and mspec glue. `OPAL_VERSION`
(`opal/corelib/version.mjs:4`, "3.2.0dev") has no other consumer in
`lib/` or `tasks/`, but it is baked into the exe payload digests
(`OPAL_COMPILER_KEY`/drill unpack keys) — bumping it is cheap but
rebuilds caches. Note OPAL_VERSION currently *mirrors* the supported Ruby
version (3.2.0dev ↔ 3.2.0); the parallel bump to 4.0.0dev/4.0.0 keeps
that convention.

### 1.3 The spec submodules are 2023-09 — three years of ruby/spec missing

- `spec/ruby` pinned at `ee83ee683` (2023-09-08); upstream master is
  `47b10f1d7b1c29bda01d6903cceddd5b0b4c857d`. ruby/spec has **no tags
  after `v1.x`** (`7a17b2c98`, 2023-04) — pin the SHA, not a tag.
- `spec/mspec` pinned at `b23f052` (2023-09-11); upstream master is
  `521207f313abfaffd56dca274475c56012f90221`; latest tag v1.8.0.
- The vendored copy has **zero** `ruby_version_is '3.4'`/`'4.0'` gates.
  Today: 61 files / 80 blocks are `'3.3'`-gated (currently *skipped* at
  3.2.0) and ~260 `'x...y'` range blocks below 3.2 stay skipped (they are
  history specs: `'...3.0'`, `''...'3.1'` — correctly skipped at 4.0).
- Updated-upstream churn to expect (from ruby/spec master history, to be
  re-derived at bump time):
  - Set moved `library/set` → `core/set` (Set is a core class in 3.2+;
    spec/ruby reorganized in 4.0 era).
  - Pathname is a scheduled/default gem (4.0 promotion to "core"-ish
    status); expect `library/pathname` dir churn or moves.
  - `library/cgi` gutted in 4.0 (CGI reduced to `cgi/escape`); most CGI
    specs deleted upstream → our `spec/selection/common:171` entry
    (`ruby/library/cgi`) will MissingRequire.
  - New `core/ractor/*` specs incl. the removed-API specs
    (`core/ractor/yield_spec.rb` etc. deleted with the API).
  - `Process::Status#&`/`#>>` specs deleted (methods removed in 4.0 —
    Opal never had them: grep confirms no `def &`/`def >>` in
    `opal/corelib/process.rb`).
  - `IO#open`/`Kernel#open("|cmd")` removal specs, `ObjectSpace._id2ref`
    deprecation specs, Fiber scheduler specs, `Thread.new(name:)`.
  - Ruby 4.0 changed exception/backtrace *message* formats (receiver-
    qualified WNA/NoMethodError, no "internal" frames) — message-based
    specs churn heavily; Opal's messages already differ → filter work.

### 1.4 How selection and filters work (the activation valves)

- `spec/selection/common` (251 lines, 217 entries, 77 `!` exclusions) +
  per-platform files (`spec/selection/{node,chrome,firefox,mswin,macos}`):
  an allowlist of files *or directories* (dirs expand recursively —
  `ruby/library/cgi` matches its whole subtree). **New spec files in an
  updated submodule never run until listed.** Deleted upstream files that
  are still listed die at build with MissingRequire (no graceful skip).
- `spec/filters/**` are plain Ruby loaded by `spec/mspec-opal/formatters.rb`
  (which also provides `opal_unsupported_filter` — a *grouping label*,
  reported as "Unsupported examples by filters", not run).
  `ruby_bug` (mspec) **never matches on Opal** (engine is not CRuby), so
  MRI-workaround example bodies always run — version flips neither gain
  nor lose those.
- Stale-filter workflow: `SUITE=ruby INVERT_RUNNING_MODE=true
  node tasks/test.mjs mspec_ruby` → the "Expected N examples to fail"
  list → `npm run remove-filters` (stdin), `npm run format-filters`.
  `spec/filters/unsupported/ruby40.rb` already exists (7 examples under
  `opal_unsupported_filter "Ruby 4.0 syntax"`).
- `HACKING.md:86` still names `spec/ruby_specs` — stale (it is
  `spec/selection/common`); worth fixing in passing.
- Current baseline on this branch: mspec_ruby ≈ 18,500 examples, 0
  failures (≈14,000 filtered as unsupported/bugged); `library/coverage`
  20/0 in its dedicated job.

### 1.5 Concrete gaps already found

1. **PatternMatching NameError in drill programs**: the `case/in` runtime
   sends `::PatternMatching` (no-match `NoMatchingPatternError` path), but
   the autoload is only in `opal/opal/full.rb:11`; drill/`exe/ruby` boot
   plain `opal` (`lib/opal/compiler/cli/program.mjs:57` → `Opal.load("opal")`).
   `case 1; in 2; end` in any drill-run program raises NameError.
   (exe/opal boots `opal/full`, which is why `--compile-to-exe node`
   worked.) Fix: move/add the autoload in `opal/opal.rb` (Set/Struct
   already autoload there — same pattern).
2. **`*nil` splat** (4.0 removes NilClass#to_a from the splat protocol):
   `opal/corelib/nil.rb:55` keeps `NilClass#to_a` → `[]` and the compiler
   routes `*nil` through it (probe: stubbed `to_a` returning `[1,2]`
   changed `m(*nil)` to `[[1,2], {}]`). 4.0 semantics need `*nil` to
   *expand to nothing* at the codegen level while a user-defined
   `NilClass#to_a` stays callable normally. `**nil` already behaves
   correctly (kwargs merge skips it).
3. Missing methods (grep-confirmed): `Array#rfind`/`Array#find` (4.0),
   `Math.log1p`/`Math.expm1` (4.0), `Binding#implicit_parameter_foreign`
   family (3.4), `IO::TimeoutError` (3.4), `Fiber.blocking` (3.4 — check),
   `Enumerator.produce(size:)` (3.3 arg), `String#strip(*selectors)` args
   (3.5), `Enumerable#accumulate` (4.0 — heavy, likely filter),
   `Thread.new(name:)`, `Ruby::Box`, `Ractor` + `Ractor::Port`,
   `Fiber#raise`/scheduler (check current state).
   Already present: `Process.warmup`, `Integer#==` etc.

---

## 2. Strategy

Two coupled knobs: the **submodule pins** (decide *which specs exist*) and
**RUBY_VERSION** (decide *which version-gated examples run*). The safe
order is: bump submodules while still at 3.2.0 (surfaces only file-level
churn), then flip the version (surfaces behavior churn), then run the
fix/filter loop. Every step keeps `npm test` green, so each commit is a
clean, reviewable slice.

Filtering policy: filter anything requiring runtime features Opal does not
model (Ractor, Ruby::Box, Fiber scheduler, IO timeouts, vm internals,
backtrace-format assertions). Fix everything that is plain corelib/stdlib
or compiler codegen. New corelib methods **must ship with specs under
`spec/opal`** or they drag the `npm run coverage` corelib-pp gate down
(the gate fails on any corelib/stdlib pp drop).

Spec-deletion policy: when ruby/spec **deletes or moves the specs of a
stdlib we still ship** (4.0 promoted several stdlib libs to bundled-gems
and gutted others), we do not simply prune the selection entry and lose
the tests — on a case-by-case basis we *vendor the specs from the
library's own upstream project* (e.g. ruby/pathname, ruby/cgi, ruby/matrix)
under `spec/opal/stdlib/<lib>/` (the `mspec_opal` leg picks `spec/opal` up
automatically). The decision per library: vendored when the library is a
real Opal stdlib surface we maintain; pruned-without-vendoring when the
library is legacy we do not promise. Every such decision goes on the
tracking list in §4, kept current during implementation.

---

## 3. Phases

### P0 — Submodule bump + version flip (merged: P0 and P1)

Upstream ruby/spec master *aborts the runner* below Ruby 3.3
(`spec/ruby/spec_helper.rb:31-33`: "This version of ruby/spec requires
Ruby 3.3+"), so the submodule bump and the `RUBY_VERSION` flip land
together; staying at 3.2.0 with the new submodule cannot run at all.

- Point `spec/ruby` at ruby/spec master `47b10f1d…` and `spec/mspec` at
  mspec master `521207f3…` (verify `npm run git-submodule-fast-install`
  still fetches them; they are archives, no pins in CI/package.json —
  gitlinks are the pin mechanism).
- Fix fallout before touching RUBY_VERSION:
  - mspec glue: `spec/mspec-opal/{runner,formatters,mspec_filters}.rb`
    against mspec 3yr-newer API (`MSpec#expectation_failed?` is already
    the newer spelling; audit `runner.rb`'s `OSpecFilter`, formatters,
    `Kernel#platform_is` overrides).
  - selection: prune entries for upstream-deleted files (`ruby/library/cgi`
    and friends), rename moved dirs (`ruby/library/set` → `ruby/core/set`,
    `ruby/library/pathname` churn), and *add* the new 3.x/4.0-era core dirs
    as candidates (keep them `!`-excluded if not yet green, or run them
    and filter — the plan's P5 decides per family). For each *deleted*
    entry, ask whether Opal still ships that stdlib (P4 list): if yes,
    log it on the §4 tracking list for vendoring its upstream specs —
    do not silently drop the coverage.
  - Re-run the full matrix; the 3.3-gated blocks stay *skipped* at 3.2.0,
    so failures here are only structural (mspec API, selection, new specs
    that run unconditionally at 3.2).
- Acceptance: `npm test` green at 3.2.0 with the new submodules.

### P1 — Flip the version constants

- `opal/corelib/constants.rb`: `RUBY_VERSION = '4.0.0'`; refresh
  `RUBY_RELEASE_DATE`; bump `OPAL_VERSION` to `4.0.0dev` in
  `opal/corelib/version.mjs` (keeps the mirror convention; note exe
  cache-key churn). Keep `RUBY_PATCHLEVEL`/`RUBY_REVISION` as-is.
- The 80 vendored 3.3-gated blocks activate immediately; new-submodule
  3.4/4.0-gated blocks activate too. Run the matrix, harvest failures:
  obvious corelib fixes now, the rest filtered into
  `spec/filters/{bugs,unsupported}/*` (create `ruby40.rb` groups as
  needed; `npm run remove-filters` clears filters that the version bump
  made *pass* — expect a sizeable stale-filter cleanup in both
  directions).
- Acceptance: `npm test` green (new filters documented per group),
  `npm run lint`, browsers legs (`-R chrome -R firefox`) clean.

### P2 — Compiler/runtime language fixes (fix-don't-filter set)

- `case/in` no-match: add the `PatternMatching` autoload to `opal/opal.rb`
  (next to `autoload :Set, 'set'`); regression spec under
  `spec/opal/core/pattern_matching/`.
- `*nil` splat: compile `*nil` (and `*(nil-literal)`) to no expansion at
  the codegen layer (`call_specials.mjs`/`Opal.splice` path — probe
  `tmp/fourprobe/splat.rb` again after), *keeping* `NilClass#to_a` for
  explicit calls; decide whether `*x` with runtime-nil follows CRuby
  (CRuby checks at call time: in 4.0 `*nil_var` also expands to nothing —
  check ruby/spec `core/nil` + language splat specs for the exact rule
  and match it, including the 4.0 TypeError for non-nil non-array).
- `Proc#parameters` / anon rest/forward shape for 3.4/4.0 (`[...]` shapes
  changed), `Binding#implicit_parameter_local`/`_foreign`/`_declared`
  (3.4, small corelib additions; numbered params exist in the compiler).
- Data class parity probe (`Data.define` is 3.2 — verify it exists and is
  spec-selected).
- Exception message review vs 4.0's receiver-qualified format: decide per
  family (adopt where Opal is close, filter where the format is MRI-
  specific). Expect the biggest churn here; keep changes conservative —
  ruby/spec messages changed wholesale in 4.0 and matching them exactly
  is optional.

### P3 — Additive corelib (new methods, each with a spec/opal test)

- `Array#rfind`/`Array#find` (Enumerable-backed; `opal/corelib/array.rb`).
- `Math.log1p`/`Math.expm1` (`opal/corelib/math.rb` — JS `Math.log1p`/
  `Math.expm1` exist; watch the `#{::Math}` x-string trap from
  AGENTS.md).
- `String#strip/lstrip/rstrip(*selectors)` keyword-less selector list
  (3.5 feature — confirm gate; likely `'4.0'`-gated specs in ruby/spec).
- `IO::TimeoutError` constant (corelib/io.rb; class only — the timeout
  *behavior* stays unsupported/filtered).
- `Thread.new(name:)` keyword accept-and-store (corelib/thread.rb) if the
  selected specs exercise it; `Fiber.blocking` if cheap.
- NOT planned (filter instead): `Ruby::Box`, `Ractor`/`Ractor::Port` (add
  `spec/filters/unsupported/ractor.rb` and do not select `core/ractor`
  dirs), `Enumerable#accumulate` (O(n²) merge semantics — evaluate once,
  likely `opal_unsupported_filter`), Fiber scheduler, `ObjectSpace`
  additions, `ZJIT`/vm internals, `Thread#raise` timing specs.
- Coverage note: every added method line gets executed by its new spec
  (matrix `spec/opal` leg) or the `npm run coverage` corelib-pp gate
  drifts; re-run `npm run coverage -- HEAD^` before pushing the phase.

### P4 — Stdlib moves/removals (and vendoring their specs)

For every stdlib we ship whose ruby/spec coverage disappears in the 4.0
era, decide per case: **vendor the upstream project's specs** under
`spec/opal/stdlib/<lib>/` (adapt their helper/require lines to the Opal
mspec-opal runner; keep the upstream file names so re-vendoring later is
a diff), or prune without vendoring (legacy, not promised). Record every
decision on the §4 tracking list as it is made.

- `stdlib/cgi.rb`: keep (rubygems-era code may use `CGI.escapeHTML`);
  the surviving `cgi/escape` specs in ruby/spec run; the deleted
  `library/cgi` coverage (filter/escapeHTML/cookie classes…) is decided
  case-by-case — if kept as an Opal surface, vendor from ruby/cgi.
- Pathname: our `stdlib/pathname.rb` stays stdlib; select whatever
  pathname dir ruby/spec master keeps (`library/pathname` or
  `core/pathname`); if ruby/spec drops it (pathname is a bundled gem in
  4.0), vendor from ruby/pathname.
- Matrix: `stdlib/matrix.rb` — matrix moved out of stdlib in the 4.0
  era; if ruby/spec deletes `library/matrix`, vendor from ruby/matrix.
- `Kernel#open("|cmd")`/`IO.open` removal: Opal's `open` is File-only —
  already 4.0-shaped; add the deletion-era specs and confirm.
- `stdlib/sorted_set`, other 4.0-gone libs: check references and drop from
  selection only if their spec dirs vanish (we do not ship sorted_set —
  no vendoring needed).
- Any other selection entry that dies with MissingRequire in P0 gets the
  same case-by-case routing (it is the discovery mechanism for the list).

### P5 — Suite activation loop (the "most important" part)

Iterate family by family (biggest spec deltas first), each as its own
commit:

1. `core/set` (moved + new: `Set#reset`, `#compare_by_identity`, core-Set
   identity specs — Opal's Set is autoloaded core-ish already),
2. `core/array` (rfind/find + sorted/`#pack` bits),
3. `core/math` (log1p/expm1),
4. `core/string` (strip selectors, frozen-literal specs),
5. `core/hash`, `core/integer`/`core/float` deltas,
6. `core/io` + `core/dir` (`empty?:` already done per selection comment
   history),
7. `core/binding`/`core/proc` (implicit-parameter specs — do NOT select
   until P2 lands; the AGENTS lesson from Time#_dump: never select specs
   that poison the suite by loading half-features),
8. library survivors (`library/cgi/escape`…) and the vendored upstream
   suites from the §4 tracking list (pathname/matrix/…), added as their
   own commits once the ruby/spec side of each family is settled.

Per family: add selection entry → run → `npm run remove-filters`-assisted
fix loop → filter the unfixable with a reason in the filter line comment
(the established convention: each `fails` line names the mismatch).
Also refresh the *stale* side: `INVERT_RUNNING_MODE` runs before/after
each phase and diff (the AGENTS recipe with
`grep -oP '^\s*\d+\) "\K[^"]+' | sort -u`).

### P6 — Docs and version hygiene

- `docs/index.md`/`docs/compatibility*`: state Ruby 4.0 language +
  corelib-target, list known deviations (Set core-identity, Ractor/Box
  absent, backtrace format).
- `docs/unsupported_features.md`: add the Ractor/Box/Fiber-scheduler/
  IO-timeout section so the filters' claims are user-visible.
- Fix `HACKING.md:86`'s stale `spec/ruby_specs` name while in there.
- Version constants table in docs (RUBY_ENGINE_VERSION = Opal version,
  RUBY_VERSION = Ruby target) if it exists.

### P7 — Gates and sign-off

- `npm test` (all legs), `npm run lint`, `npm run coverage -- HEAD~N`
  (corelib/runtime/stdlib pp must not drop), `npm run performance` /
  `npm run codesize` (expect the new corelib methods to add ~kB, well
  inside the 1%/5% gate), browser legs with the new submodules.
- Rebuild all exes touched by corelib changes (`npm run build`) — the
  baked-index gate (`npm run lsp-gen-index-sources` + the lsp staleness
  test) must be re-run after corelib/stdlib edits.

---

## 3.5 Debug traps found running the suite (P0)

- `exe/drill` with the `nodejs` runner (the default) runs the program in a
 *spawned child* (`systemRunner`: `node --require <shim> <tmp>/index.js`,
 spawnSync in the parent). gdb/strace/top on the *parent* drill show
 `SyncProcessRunner::Spawn` waiting in epoll/futex at 0% CPU - that is the
 runner waiting, not the program. The spinning/looping program is the
 child process; attach there.
- A JS infinite loop shows 0% in `top -b -n1` (its first iteration reports
 the lifetime average) and a *stale* `wchan`. Compare utime+stime deltas
 from `/proc/PID/stat`, or `top -b -n2 -d1`, to tell a spin from a block.
- `m::N::Back = m` (a self-referencing constant) cycles `$$name`/
 `$$base_module`; `Module#name` now carries a visited guard (a hang costs
 hours of the suite otherwise - the catastrophic-example class).
- `IO#pread` with a non-numeric offset stringifies and its loop compares
 against NaN forever; offsets/lengths are now `to_int`-coerced first.
- New mspec shuffles the examples *within* a file too
 (`context.rb:199 MSpec.shuffle @examples`), so upstream specs that load a
 fixture from one example and use it in another (name_spec + fixtures/
 name.rb) are seed-order dependent.
- Probes with `%x{}` need `# backtick_javascript: true` or the x-string
 runs through sh at run time (again).
- `Range#step` with an endless numeric range fell into the succ-walk and
 ran forever - the suite OOM (`result << x` accumulated past V8's 4GB
 heap); `Range#reverse_each` (Enumerable's `to_a.reverse`) on an endless
 range is the same OOM class. Both now have dedicated Range
 implementations (3.4 semantics: negative steps, `+`-iteration for
 String/object steps, beginless ArgumentError, lazy enumerator sizes).
- Opal primitives collapse Float and Integer (both JS numbers): `2.is_a?
 (Float)` is true and `(2.0).class` answers Number. Specs demanding a
 Float/Integer difference (e.g. `("A".."G").step(2.0)` raising TypeError)
 are fundamentally unfixable - filter them, never try to detect it.
- Opal corelib's `Time#succ` was removed: modern CRuby has no
 `Time#succ`, which is why Time ranges raise "can't iterate from Time".
- Filters run BEFORE the example body (`MSpec.register :exclude`), so a
 catastrophic example is suite-safe once filtered - but unfiltered it
 hangs the whole run (e.g. `('A'..).step(2.0) { }` with the empty block).

## 4. Vendored stdlib specs — tracking list

Grows during implementation: one row per stdlib whose ruby/spec coverage
was deleted/moved upstream. "Vendor" = copy the upstream project's specs
into `spec/opal/stdlib/<lib>/` (run by the `mspec_opal` leg).

| stdlib (our file)        | ruby/spec master status (to confirm in P0) | upstream specs home | decision | vendored path / status |
|----------------------------------------------------------|---------------------|----------|------------------------|
| `stdlib/pathname.rb`     | pathname is a bundled gem in 4.0; `library/pathname` specs moved/deleted | ruby/pathname (`spec/…`) | vendor (case: we ship and maintain it) | — (P4) |
| `stdlib/cgi.rb` + `stdlib/cgi/{escape,util}.rb` | CGI gutted to `cgi/escape`; rest of `library/cgi` deleted | ruby/cgi | case-by-case: escape specs survive upstream; decide the deleted half (likely vendor `util`-level escapeHTML/escape subset — rubygems uses it) | — (P4) |
| `stdlib/matrix.rb`       | matrix demoted out of stdlib in the 4.0 era; `library/matrix` deleted upstream | ruby/matrix | vendor (we ship it; no upstream coverage otherwise) | — (P4) |
| (others found by MissingRequire during P0) | — | — | case-by-case | — |

Also keep a running note of the *adaptation* each vendored suite needed
(their `require 'spec_helper'`, guard methods, platform gates) — that is
what makes the next re-vendor cheap.

## 5. Risk register

- **mspec major drift** (biggest schedule risk): 3 years of runner API
  changes vs `spec/mspec-opal`. Mitigation: P0 isolates this while the
  version stays 3.2.0; if v1.8.0 tag ≠ master drift, prefer tag v1.8.0
  + audit (mspec's own history shows formatters/reflection churn).
- **Selection MissingRequire**: one deleted upstream file in
  `spec/selection/common` aborts the whole build (no graceful skip) —
  P0's structural pass must prune every dead entry before P1 starts.
- **Filter churn scale**: 3 years × version-gated specs ≈ the 14k filtered
  example inventory shifts materially; the randomized order makes raw
  diffs useless — use the sorted-set diff recipe.
- **Async poison interactions**: none expected (no await changes), but
  `Thread`/`Fiber` 4.0 specs touch stdlib/await.rb — keep those filtered.
- **Coverage gate**: new corelib lines ship with specs or the pp gate
  fails the PR (learned in P6-coverage; same trap here).
- **Ruby 4.0 backtrace/message format specs**: filter, don't chase.

## 6. Out of scope (accepted incompatibilities)

Ruby::Box, ZJIT, Ractor (+Port), Fiber scheduler, `IO#wait`/timeout
mechanics, vm/`ObjectSpace` introspection, `frozen_string_literal`-related
mutation semantics (Opal strings are immutable — already filtered),
`Marshal` parity gaps, `Process` fork/wait semantics, backtrace format.

## 7. Progress log (live, not committed)

Reference binary for semantics probes: `/usr/local/rvm/rubies/ruby-4.0.9/bin/ruby`
(rvm-installed; prefer it over system CRuby 3.3 for probes).

Failure inventory (full `mspec_ruby`, RANDOM_SEED=67537, name-set diff):

| run | failures | note |
|-----|----------|------|
| full5_clean (baseline, pre-pack work) | 2033 | `tmp/fourprobe/full5_clean.log` |
| full6 | 1591 | pack/unpack families rewritten + filtered |
| full7 | 1561 | integer shift fix, lutime nils, 0 new names vs full6 |
| full8 | 1543 | (mid-batch: assorted fixes), 0 new vs full7 |
| full9 | 1538 | baseline before the naming + numeric batches, 0 new vs full8 |
| full10 | 1442 | Module naming model + Struct#inspect + Kernel.Complex/Rational + String#to_c/#to_r; 96 names fixed, **0 new** vs full9 (`tmp/fourprobe/full10_all.txt`) |
| full11 | 1367 | sentinel-shell spawn/wait/kill + Dir.chdir chain/instance fixes; 105 names fixed (14 process, ~65 `Mock.verify_count` + before/after-`:each` cascade deaths from the broken `Dir.chdir`), 32 "new" are all order-shuffle visibility swaps of pre-existing families (Marshal dump↔load half-load dance, Proc `**nil` pair swap, one cause leak) — **0 true regressions** vs full10 (`tmp/fourprobe/full11_all.txt`) |
| full12 | 1363 | Dir#chdir family closed (4 names), **0 new** vs full11 (`tmp/fourprobe/full12_all.txt`); all other suites green |
| full13 | 1203 | sprintf/printf family + Process::Constants + type_error nil/true/false naming; 160 names fixed (13 constants, ~145 printf family incl. a bonus `IO.read` TypeError-message fix), 2 kill-handler names now filtered — **0 new** vs full12 (`tmp/fourprobe/full13_all.txt`) |
| full14 | 1221 / 1158 names | StringScanner family closed (`247e85d6f`): the port lands (49 names fixed vs full13, incl. 3 load deaths), `spec/filters/bugs/stringscanner.rb` deleted whole; the 4 "new" names were filter-removal relics, not order-shuffle: `size` was a real bug (CRuby counts the whole-match group), fixed in `c8d8d8e7c`; the 3 others are unfixable classes (Symbol≡String for the two TypeErrors, EUC-JP characters for getch) and now filtered in `unsupported/strscan.rb` |
| full15 | 1160 | String#encode family harvest (`18a1b7bdc`): encode rewritten over the tag model, 57 names fixed vs full14; the 99 stale `String#encode` filter lines re-filed by current fate (82 unique); the 57 "new" lines are all order-shuffle noise of pre-existing families (28 Mock.verify_count + 38 before/after-`:each` cascades, File.open 'a'-mode String#<< mock ×3 — the spec has three same-named `it`s, DateTime#minute Rational ×2) — **0 true regressions** (`tmp/fourprobe/full15_all.txt`) |
| full16 | 1100 | MatchData family closed (`4c5e301b8`): group positions through the JS `d` flag, byte offsets, values_at, deconstruct_keys — 60 names fixed vs full15, **0 new** (`tmp/fourprobe/full16_all.txt`); family 164 examples/0 failures; all other suites green |
| full17 | 1058 | copy_stream + Tempfile families closed (`86e9fdeeb`, `14fc72a6c`): IO.copy_stream converts length/offset through to_int (validating the result — the coerce_to fast path doesn't), keeps IO-like objects as IOs before consulting to_path, opens named destinations CREAT\|TRUNC, finds the emulated IO.pipe ends through `platform.pipes` for the ESPIPE guard; IO#read of length>0 that reads 0 bytes answers nil (real-pipe copy loops hung on the truthy `""`); Tempfile rebased on a real File (tempfile gem 0.3.1 shape, at_exit Reaper for the missing finalizers, Kernel-owned output methods re-delegated by hand). 42 names fixed vs full16, **0 new** (`tmp/fourprobe/full17_all.txt`); copy_stream 109/0, tempfile 40/0 (5 filtered: protected, Symbol≡String ×2, IBM037 ×2), tmpdir 9/0; all other suites green |
| full18 | 1018 | Binding#implicit_parameters/implicit_parameter_get/implicit_parameter_defined? closed (`c271af9ff`): the binding special carries the scope's own it/_1.._9 list (the merged scopeLocals chain leaks the parents'), get/defined? read the compiled slot, CRuby-style name validation also gives local_variable_* their TypeError. 40 names fixed vs full17, **0 new** (`tmp/fourprobe/full18_all.txt`); all other suites green |
| full19 | 1003 | CGI URIComponent harvest started: `stdlib/cgi/util.rb` escape/unescapeURIComponent rewritten per cgi/escape, `opal/corelib/array.rb` join keeps a shared element tag. 19 fixed vs full18 (all URIComponent), 4 "new" = `CGI.escapeElement`/`unescapeElement` — not regressions: HEAD's filters hid them (full18 ran 0 of those examples) and HEAD's other 30 cgi filter lines guarded `ruby_version_is ""..."4.0"` specs that no longer register (`tmp/fourprobe/full19_all.txt`) |
| full20 | 999 | CGI family closed (`b4fa92f6c`, `1415a1a95`): escapeElement/unescapeElement added as Ruby 4.0's pure-Ruby cgi/escape.rb writes them (40-case probe parity with CRuby 4.0.9), the version-guarded filter block replaced by six rationale'd lines. 4 fixed vs full19, **0 new** (`tmp/fourprobe/full20_all.txt`); library/cgi 37/0 (6 filtered); all other suites green |
| full21 | 951 | StringIO family closed (`8d7f6a0b3`): VERSION becomes the 3.2.0 CRuby 4.0 ships; gets/readline/readlines/each_line get the CRuby limit model (separator search inside the window, truncated separator, character-boundary limit cut via an encoding-aware byte scanner that never splits or extends over foreign bytes) and paragraph mode (records end at a run of 2+ separators, leading terminators skipped); read/sysread answer bytes (length reads decode-through-ext then binary-tag, whole-stream reads raw), sysread(0) empty at EOF, CRuby's `negative length N given`; readpartial gets closed/negative/zero/EOFError, read_nonblock exists; ungetc implemented (overwrite-or-prepend splice, NUL padding); set_encoding_by_bom answers nil whatever the mode, FrozenError only for a frozen io; initialize truncates for w/TRUNC keeping the source encoding, frozen strings go read-only; new-with-block warns. 48 names gone vs full20, **0 new** (`tmp/fourprobe/full21_all.txt`); library/stringio 629/0 (5 out_string-buffer filtered: Opal Strings are immutable); 30 filter lines aged out; all other suites green |
| full22 | 951 | StringIO UTF-8 follow-up (`88dac9460`): `getc` consumed `c.bytesize` of a *decoded* prefix, so an invalid byte advanced pos by 2 (its tag-decoded width) instead of 1 — a strscan-lesson recheck found it, the astral cases were already right. Rewritten to consume exactly the external encoding's next character (strict decode of a maximal sequence), falling back to one raw tagged byte like CRuby's invalid-sequence reader; feeds `each_char`/`each_codepoint`, the zlib/`Gem::Util.gunzip` consumers, and IRB's StringIO sessions. 5 pinned examples in `spec/opal/stdlib/stringio/getc_spec.rb`. 0 names moved, **0 new** (`tmp/fourprobe/full22_all.txt`); all other suites green |
| full23 | 932 | Math family closed (`3b6f49bcc`): `log1p`/`expm1` land on the JS builtins; CRuby 4.0's pinned messages forced three shapes the existing Math helpers get wrong — the string TypeError is Kernel.Float's "can't convert String into Float" (not the implicit-conversion one), `log1p`'s DomainError names the method *unquoted* (so it cannot share `checked()`), and the "no second argument" example needs a manual `arguments.length` guard (Opal does not arity-check by default; under the mspec `-A` flag the runtime check fired with its own `[Math.log1p]` prefix — that prefix is gone now, `ac`/`block_ac` answer CRuby's plain message). 17 names fixed + 2 arity-prefixed strays (Enumerator `#<<`, `it`), **0 new** (`tmp/fourprobe/full23_all.txt`) |
| full24 | 916 | Set family closed (`1507162a9`): `opal/set.rb` rebased on the setlib 1.1.0 shape CRuby 4.0's C Set implements (reference fetched from ruby/set v1.1.0): `to_s`/`inspect` render `Set[a, b]` with `Set[...]` for a cycle, the `===`/`eql?`/`intersection`/`inspect` aliases land (alias identity specs pass — Ruby `alias` gives `instance_method(:===) == instance_method(:include?)`), `|`/`-`/`^`/`dup`/`flatten!` retain compare_by_identity, `replace` transfers the flag both directions from a Set arg, add/merge/replace raise "can't add a new item into set during iteration" under a live `each` (delete is allowed), initialize/merge duck-type `each_entry`-else-each (the `Enumerable ===` raise was the wrong gate), merge splats multiple arguments and fast-paths same-class Sets through `Hash#update`, `divide` classifies by the block value or runs the arity-2 relation through `Set::Graph` + TSort SCC (4.0 skips self-pairs), `<=>`, `join` (via a new corelib `Enumerable#join`), `pretty_print_cycle`, and a content `hash` = `@hash.hash` (order-independent, cycle-guarded) make nested Sets compare/hash by value. `exe/ruby` accepts (and ignores) `--disable-gems`/`--enable-gems` — the "Set is available without explicit requiring" spec spawns it that way. Filter file aged 55 lines -> 5 (the residuals are the JS-number model, 1 ≡ 1.0 as a Hash key, and compare_by_identity on primitive strings/numbers). 16 names fixed, **0 new** (`tmp/fourprobe/full24_all.txt`); core/set 167/0; all other suites green |
| full25 | 890 | Data + Marshal harvest. `opal/corelib/data.rb` lands (`autoload :Data`): CRuby 3.2+'s immutable value class — define/new/deconstruct_keys/to_h(&block)/with/== with cycle guard/#<data ...> rendering — core/data 89/0 (1 filtered: Symbol≡String keyword-name spelling). Marshal dump/load moved to CRuby 4.0 stream shapes: anon-class/singleton TypeErrors, canonical class names ignoring `def self.name`, symbol-link table for structural names, compare_by_identity `C:\tHash` marker, u:/U: object-link order, prepended-class `e:` ArgumentError, boxed String for extended primitives, Rational/Complex marshal_dump pairs. One boot.js regression caught (set_temporary_name re-naming) and fixed; 4 "new" names = 3 shuffle spellings of existing families (the selection gained `ruby/core/data`, which shifts the pinned shuffle) + that regression (`tmp/fourprobe/full25_all.txt`) |
| full26 | 889 | Data (`ea5fa6d2e`) + Marshal (`e714cf154`) + naming rule (`f07c8c116`) closed: 30 names gone vs full24 (the whole Marshal family incl. the Data dump names it hid), 3 "new" all pass in isolated PATTERN runs — String#<< mspec-format cascade, refinement-include leak (`Module#include` lacks CRuby's "Cannot include refinement" TypeError), mock no-behavior artifact — **0 true regressions** (`tmp/fourprobe/full26_all.txt`); core/marshal 345/0 (112 filtered lines, rationale-grouped), core/data 89/0, naming pins in `spec/opal/core/module/naming_spec.rb` (7 shapes CRuby-probed); all other suites green |

Landed (branch `for_four`, on top of `0da12034c`):

- P0+P1: submodules at ruby/spec `47b10f1d` / mspec `521207f3`,
  `RUBY_VERSION = '4.0.0'`, mspec glue + selection pruned (17 commits,
  zero example-level regressions against each prior full run).
- `spec/support/guard_platform.rb` POINTER_SIZE = 64 (LP64): activates
  the `platform_is pointer_size: 64` blocks; the new failures it surfaced
  were all triaged (fixed or filtered). Recipe + traps in AGENTS.md.
- pack/unpack (array/pack/*, string/unpack/*, unpack1): fully green.
  Format scanner, x/X/@ cursors, buffer: kwarg, encoding tagging,
  U-extended UTF-8, m0 strict, unpack1 = first value of the full unpack
  (its old fast path dropped modifiers — `l>` read little-endian).
  204 filter entries (all the 2**53-literal and P/p-pointer class).
- `Integer#<<`/`#>>` rewritten to the spec contract (12 stale filters
  removed, 28 rounding entries added); fixes the `-(1 << 31)` poisoning
  of String#[]/byteslice guards.
- `File.lutime` nil times; far-future utime specs filtered (JS Date range).
- Module naming model (`Module#name` rewrite + `Module#set_temporary_name`,
  boot.js `const_set` rename rule, `#`-name guard in `Struct#inspect`):
  permanent-path / temporary-name / cleared-name / `#<Module:0x…>::N`
  spellings all match CRuby 4.0.9 probes, frozen-module writes guarded
  (commit `66f312b05`).
- Kernel.Complex / Kernel.Rational rewritten to CRuby's
  `ruby_complex_new`/`ruby_rational_new` (exception: kwarg, strict
  parse_numeric strings, to_c/to_r/to_int fallback protocol with
  NoMethodError→TypeError wrapping); shared parser in corelib/numeric
  (`Opal.kernel_parse_complex`/`kernel_parse_rational`/`kernel_to_r`,
  `$$kernel_zde` sentinel); String#to_c/#to_r are the lenient prefix
  shape, String#to_r answers exact decimals (commits `762e2867b`,
  `73d6f0461`). `core/kernel/{Complex,Rational}_spec`,
  `core/string/{to_c,to_r}_spec` fully green (16 filter lines pruned,
  6 new: all Symbol-vs-String or private-visibility class).
- CRuby spawn/wait/kill semantics via a **sentinel shell** (commit
  `ed2912dfe`): async `Process.spawn` runs `/bin/sh <script> <line>`; the
  script's EXIT trap writes the child status to a file, TERM-family traps
  forward kills (exit 143), env/chdir are script lines; a 300 ms peek-probe
  detects exec failures (raise `Errno::ENOENT/EACCES/ENOTDIR` with CRuby's
  bare-subject message, `$?` left exit 127, CRuby reaps the failed child so a
  later wait is ECHILD) and re-keys the managed entry from sentinel pid to the
  real command pid (pidfile) so `pgrep -P <spawn_pid>` is empty and
  `Process.kill` targets the command. `wait2` sets `$?` (`waitpid2` aliased),
  signal death classifies as WIFSIGNALED (status>128 → termsig), `kill(0,pid)`
  liveness raises ESRCH. Worker+SharedArrayBuffer was prototyped and
  REJECTED: node 22 has no waitpid seam at all. `wait_spec`/`wait2_spec`/
  `waitall_spec` un-excluded; residuals filtered (fake-fork WNOHANG, pgroup,
  Fiber scheduler, kill signal handlers x2). Also: misc.rb `args.map!` no
  longer `#inspect`-quotes spawn args (upstream `161050904`; root cause of
  wait2's `exit 99` answering 1).
- `Dir.chdir(String)` was broken since `13ece20dd` (the coercion chain fed
  node `''`): its repair closed ~65 harness-death names (`Mock.verify_count`
  x35, before/after-`:each` x30) across the suite; `Dir#chdir` (instance)
  gained the block form + 0 return (`40da4cfc0`); the unlinked-dir fchdir
  restore spec is filtered (node path-chdir cannot do it).
- `Process::RLIMIT_{CPU..AS}`/`RLIM_INFINITY`/`RLIM_SAVED_{MAX,CUR}` fed from
  the node + browser platform drivers (Linux sys/resource.h values,
  RLIM_INFINITY as `2 ** 64 - 1` for eslint's no-loss-of-precision);
  `PRIO_PROCESS/PGRP/USER` were swapped (CRuby: 0/1/2). 13 names, verified
  under `-R chrome` too.
- The sprintf/printf family (`af2eef016`): one shared engine in
  `corelib/kernel/format.rb` serves `Kernel#sprintf/printf`, `String#%`,
  `StringIO#printf`, `IO/File#printf` — bare `%.<int>` keeps precision 0
  (get_num's nil clobbered it: 16 names per format family member), `%{name}`/
  `%<name>s` consult Hash#default/default_proc (KeyError `key{a}`/`key<a> not
  found` only when that answers nil), `one hash required` for non-hashes,
  trailing-% / unknown-conversion messages, too-many-args raise on $DEBUG +
  warn on $VERBOSE (unnumbered mode, lone-Hash exception), the Qundef marker
  for nextvalue becomes a flag (nil-valued named refs re-read args without
  it), and `Kernel.sprintf/printf` gain public singletons via module_function.
  `Kernel#Float` takes the 3.4 trailing-dot form. `Opal.type_error` names
  nil/true/false by value ("no implicit conversion of nil into Integer") —
  this pruned 8 stale filters across kernel/io/string/stringio/file.
  Residuals filtered: the 2**53-literal class (bignum rounding at parse,
  AGENTS) and `%c` to_str-returning-Symbol (Symbol is String here).
  sprintf+printf 485/0, modulo 260/0, io+stringio printf 0 failures.
- StringScanner (`247e85d6f`) rewritten onto CRuby strscan 3.1.6: the scan
  pointer is byte based (@pos char index + @mid byte offset inside that
  char + @pos_bytes authoritative byte offset) while regex work runs on
  the primitive string (@s — boxed `Class.new(String)` instances raise
  NotImplementedError from `Regexp#exec` and lack JS methods, but
  `string` must still answer the original object). The Version constant
  revives 3 mspec files and activates the `version_is` 3.1.1+/3.1.3+
  blocks; charpos, pointer aliases, scan_byte/peek_byte, scan_integer
  (base: only, `Unsupported integer base:` message, base-16 pattern
  backtracking answers 0 for "0x"), Encoding::CompatibilityError guard,
  fixed_anchor: true = sticky match at the pointer on the WHOLE string
  (Opal's compiled `(?:^|(?<=\n)(?!$))` then does the right thing),
  match?/exist? set the match state, []/captures/values_at/named_captures
  with CRuby's IndexError rules (nameless records → IndexError),
  inspect = INSPECT_LENGTH(5) byte window cut byte-wise (may split a
  multi-byte char) + dump-style escapes (uppercase \xHH), failed ops
  clear the unscan record (4.0's do). Whole filter file deleted; the
  initialize privacy example stays filtered in unsupported/privacy.rb.
- StringScanner astral fix (`c8d8d8e7c`): the pointer model above indexed
  characters with JavaScript UTF-16 unit offsets (`` `#{@s}.length` ``,
  engine `slice`/`lastIndex` vs `@s[i]` code-point indexing) — the two
  spaces disagree for any 4-byte (astral) character, so charpos/pos=/
  peek/rest/engine-resume were all wrong (`charpos` answered 2 after
  `scan(/𠀀/)`, `peek(4)` crashed on a lone surrogate). The pointer now
  carries three coordinates: @pos code points, @u UTF-16 units (what the
  engine slices/anchors/indexOfs on) and @pos_bytes bytes, with @mid the
  in-character byte offset; `charpos` answers code points + in-char byte
  offset like CRuby's, `pos=`/`charpos=`/`peek` walk code points via
  `codePointAt`, every remaining JS `.length` is engine-space and
  consistent; Ruby `#length`/`#bytesize` are cached (@s_length/
  @s_bytesize) for the eos?/rest?/rest_size/terminate/charpos= hot
  paths. Found while pinning against CRuby: `size` must include the
  whole-match group (MatchData semantics). `spec/opal/stdlib/strscan/
  astral_spec.rb` (12 examples, red on the old code, CRuby 4.0.9 values
  pinned) + the whole probe `tmp/fourprobe/astral_pinned.rb` answers
  byte-identical to CRuby now.
- Filters: the 4 full14 "new" names triaged — `size` fixed as above, and
  `unsupported/strscan.rb` added for the 2 Symbol≡String TypeError
  examples and the EUC-JP `getch` example (classes AGENTS lists as
  filter-class).
- String#encode (`18a1b7bdc`): the stub retagged only; the rewrite adds
  newline normalization (`:universal_newline`/`:crlf_newline`/`:cr_newline`),
  xml `:text`/`:attr` escapes, and the undefined-character chain when the
  destination codec has a ceiling (US-ASCII 0x7F; ASCII-8BIT/ISO-8859-1/
  Windows-1252 0xFF, keyed by `to.name` — the registered dummy model).
  CRuby precedence pinned by probe: a *bare* `replace:` enables the
  replacement for both categories, but naming `invalid:`/`undef:` restricts
  it to that category (invalid: :replace + replace: "" still raises for
  U+0100); `undef: :replace` alone answers `?`; then xml, then fallback
  (Hash or Proc; too-big fallback is ArgumentError), else
  UndefinedConversionError `U+0100 from UTF-8 to WINDOWS-1252` (upper-case
  message, the specs do not match it). `Encoding::ConverterNotFoundError`
  added as an `EncodingError` subclass (`opal/corelib/string/encoding.rb`);
  `Encoding.find` failures on to/from answer `code converter not found
  (UTF-8 to xyz)`. Filters re-filed 99 lines -> 82: encode! names ->
  `unsupported/string.rb` (mutation-stub class), codec transcodes
  (EUC-JP/ISO-2022-JP/UTF-16/Emacs-Mule), equal?-on-copy (primitive
  immutable strings) and invalid-byte-sequence -> `bugs/encoding.rb`;
  the xml + newline examples now pass unfiltered. Family: 152 examples,
  70 run, 0 failures. lsp parity pin (`def gsub` line) shifted with the
  file.
- MatchData (`4c5e301b8`): `begin/end/offset` answered only group 0
  (ArgumentError otherwise), `bytebegin/byteend/byteoffset` were missing.
  Group spans come from the JS `d` flag (hasIndices): added at every
  regexp *factory* (`global_regexp`, `Opal.regexp`, `empty_regexp`, both
  `Regexp.new` shapes, `regexp_for_pattern`), never on compiled
  literals — the `$$options` annotation hides `d` from inspect/options,
  and inspect also strips a bare `d`. A MatchData built from a literal
  exec (no `indices`) re-execs the pattern **sticky+dy at
  `match_groups.index`**: at the point a global scan reached, a sticky
  attempt there is exactly its leftmost match, so the indices agree
  (proven, and it's the fallback when `d` is absent). char/byte
  positions convert UTF-16 units through code-point walks (`char_pos`,
  `byte_pos` UTF-8 weights). `group_number` resolves to_int Integers
  (IndexError "index N out of matches" — MatchData never counts from
  the end, so negatives raise) and names (IndexError "undefined group
  name reference: z"; a repeated name answers the group that captured,
  last when several did). `values_at` gained names, Range
  padding-with-nils and RangeError "-6..3 out of range" for a still-
  negative bound after wrapping. `deconstruct_keys` (nil → all named
  captures incl. non-participating nils; Array stops at the first
  unknown name; `keys.length > names.size → {}`), arity enforced
  **manually**: Opal does not enforce one required parameter — a
  missing arg flows in as JS undefined and the body crashed raw
  (arguments.length guard). `named_captures(symbolize_names:)` is a
  no-op (Symbol ≡ String); the Regexp name scanner now accepts
  code points > 0x7f (the `(?<æ>…)` specs). Trap: `Class#new`
  dispatches through the singleton `allocate`, so `MatchData.allocate`
  cannot be denied — that spec is filter-class. `regexp_for_pattern`
  and `global_regexp` now carry the `$$source/$$options` annotation on
  their cached copies so `MatchData#regexp` compares/inspects like the
  written pattern (the gsub(String) spec). 65 old filter lines deleted,
  5 rationale'd lines in `unsupported/matchdata.rb` (EUC-JP,
  Symbol≡String ×2 — the "String#<<" there is mspec message-comparison
  noise, not a real `<<` call — gsub! stub, allocate).
- **`=~` return class settled**: CRuby 4.0.9 `re =~ str` AND `str =~ re`
  both answer the Integer position (only `$~` carries the MatchData) —
  Opal already matches, no change. The regexp bench's md group had been
  built with `subject =~ re`, which cannot yield a MatchData in any
  engine; `298a645e9` builds it with `match` (and repairs the
  committed pattern's lost backslashes, `(w+)` → `(\w+)`, the reason
  every md case answered n/a).
- **Ruby 4.0.9 regex finding (not modeled)**: any named group in a
  pattern makes ALL anonymous `(...)` groups non-capturing:
  `/(?<a>x)(y)/.match("xy").to_a == ["xy","x"]` (size 2), `/(x)(?<a>y)/`
  → group 1 is "y". Not in the 4.0.0 NEWS nor the 4.1 NEWS; probes in
  `/tmp/opencode/md5.rb`. No matchdata-family spec distinguishes the
  numbering (mixed-pattern specs only index by name), so Opal keeping
  JS group numbering costs nothing today; revisit if a later family
  hits it (would be a `regexp_transpiler` rewrite — strip unnamed
  parens when the pattern has names).
- **Set (Ruby 4.0 shape, `1507162a9`)**: `opal/set.rb` follows setlib 1.1.0
  (fetched as reference; CRuby 4.0's Set is C but implements that shape —
  probes against CRuby 4.0.9 pinned every message). Traps: in the compiled
  file scope plain `$raise` is undefined (set.rb only uses qualified
  Kernel.raise) — an x-string guard must call `Opal.Kernel.$raise`; the
  file-level `%x{}` block that defines shared helpers (`check_iterating`,
  `$set_to_s`, `is_set`, `all_included`, `delete_keys`) is what makes those
  functions visible to other x-strings in the same file; a Ruby ivar
  `@hash` and the JS property `self.hash` coexist with a Ruby `def hash`
  (x-strings read `self.hash` = the ivar, the def answers `@hash.hash` —
  content-based, order-independent, cycle-safe through `Opal.hash_ids`);
  `merge(self)` must keep working, so the same-class fast path is
  `@hash.update(other's @hash)` *behind* the iterating guard; `divide`'s
  arity-2 form excludes self-pairs in 4.0 (`Set[1,2].divide { |x,y| }`
  yields just the two ordered pairs). Enumerable has no `join` in corelib —
  added (`to_a.join(sep)`), CRuby's Set inherits it. Unfixable and filtered
  (5 lines): `Set[1,2,3] != Set[1.0,2,3]` (JS numbers: 1 and 1.0 are one
  Hash key) and compare_by_identity on primitive strings/numbers (identity
  cannot distinguish equal primitives). `Set.allocate.hash` (nil.hash for an
  uninitialized Set) and the SetLike `==` examples sit below 4.0 gates and
  do not register.
- **Tempfile port + Delegator trap**:
 the port is the tempfile gem
  0.3.1 (CRuby 3.4-era pure-Ruby) shape over this corelib. The cost
  cycle: Opal makes Kernel's methods public, so `print/puts/readline/
  readlines/gets/putc` sit in `Delegator.public_api`, DelegateClass(File)
  subtracts them from the delegation list, and the calls landed in
  `Kernel#readline` (STDIN!) instead of the File. Tempfile re-defines
  those delegations by hand. `Dir::Tmpname.create` needs
  `require 'corelib/string/unpack'` now (its `unpack1("L")` naming),
  and that pulled unpack's code into more lint bundles, where the
  unpack `x` handler's `var pos` redeclared the `X` handler's (lint
  no-redeclare) — renamed `xskip`. mspec's raise_error matcher itself
  dies on `String#<<` while formatting, so a "NotImplementedError:
  String#<<" failure line can mask the real mismatch (both create
  conversion examples: Symbol≡String, CRuby's TypeError cannot fire).
- **IO#read EOF**: `read(length)` with length > 0 that reads 0 bytes
  answers nil (the empty string is only the length-0 answer); files
  and the emulated pipes take the eof guard before it, so this branch
  is real OS pipes/ttys — the truthy `""` made `copy_stream(STDIN,
  STDOUT)` spin. The IO-suite Fiber-scheduler names that appear in a
  PATTERN run are pre-existing `uninitialized constant Fiber`
  cascades (PATTERN bypasses the selection's `!` exclusions).
- **CGI URIComponent + escapeElement semantics**: escapeURIComponent
  is byte-based uppercase %XX over RFC 3986 unreserved chars (NOT
  `encodeURIComponent`, which keeps `/#&?`); unescapeURIComponent is
  CRuby's `unescape_uri` **character-based** scan — only %XX triplets
  are interpreted, each other character travels untouched, and when
  the octets the result spells (chars ≤ U+00FF stand for that octet)
  are valid UTF-8 they fold to characters (`%CE%B2` → β); the target
  is CGI's `@@accept_charset` (UTF-8 default). Its two
  invalid-octet-in-target specs are unfixable: Opal cannot hold raw
  invalid octets in a legacy-encoded String (`"\xFF".force_encoding
  ("SHIFT_JIS")` is already EF BF BD bytes, and SJIS `valid_encoding?`
  answers true for FF). The four `should_not.equal?` copy specs are
  filter-class: `String#equal?` is `alias equal? ===`, so same-value
  strings are identical (mspec's EqualMatcher calls Ruby `equal?`).
  escapeElement/unescapeElement (Ruby 4.0 cgi/escape.rb is pure Ruby
  — read it at `/usr/local/rvm/rubies/ruby-4.0.9/lib/ruby/4.0.0/
  cgi/escape.rb`): per-element tag gsub `</?(?:el)\b[^<>]*+>?`
  through escapeHTML; the `\b` is what keeps `<ARTICLE>` out of an
  "A" request. Upstream's unescape atomic group `(?>...)` must be
  opened to `(?:...)`: the alternatives are first-char exclusive and
  the tail optional, so nothing backtracks anyway, and Node 22's V8
  rejects `(?>` (possessive `*+` is fine there). Array#join keeps the
  encoding tag all boxed elements share (CRuby does;
  `(0x80..0xFF).map(&:chr).join` must stay BINARY).
- StringIO (stringio 3.2.0, what CRuby 4.0 ships — `VERSION = "3.2.0"`
  flips the shared specs' `version_is` guards): a limited gets/readline/
  readlines never returns more bytes than the limit — the separator must
  *start* below the ceiling (one running past it is truncated at the
  limit), and a read cut by the limit ends at the first character boundary
  at-or-above it, scanned as CRuby's Onigmo does: continuation and invalid
  bytes are units of one, so a position mid-character never reaches back.
  The boundary extension is taken only by a LIMIT cut, never by a separator
  cut. Paragraph mode (sep "") ends a record at a run of 2+ separators and
  skips leading ones. Length reads decode through the external encoding
  then answer binary-tagged (Opal compares strings by character while
  stringio's specs are written against byte-equality), whole reads stay raw
  bytes tagged ext. `ungetc` overwrites `[pos-nbytes, pos)` (prepending the
  excess), pos moves back by the byte size, NUL-padding when pos is past
  the end. `set_encoding_by_bom` raises only for a frozen io (nil for any
  mode/conversion). A pure-"r" StringIO keeps `@ext_enc` nil — read helpers
  must guard that (Opal nil is JS-truthy). `getc` counts BYTES of one
  character: it strict-decodes the maximal sequence at pos (astral-safe) and
  on failure consumes one raw tagged byte — CRuby's invalid-sequence
  reading — never the bytesize of a decoded/tagged stand-in.
- Data (`ea5fa6d2e`): `opal/corelib/data.rb`, `autoload :Data` in opal.rb.
  `Data.define(:a, :b)` builds an immutable value class: member-name
  validation, `.new` converts positionals to keywords BEFORE `initialize`
  (an overridden `#initialize` sees keywords), initialize validates
  unknown/missing keywords then freezes; `deconstruct_keys` stops at the
  first non-member key, `to_h(&block)` validates the pair shape through
  to_ary, `==`/`eql?` require the exact same class and carry a recursion
  pair stack for the cyclic specs, `hash` is `[class, *members].hash`,
  `with` copies via allocate + initialize, `to_s`/`inspect` render
  `#<data Name m=v>` (cycle answers `:...`; a `#<Class:…>::N` path counts
  as anonymous), Marshal uses Struct's `S` form with the PERMANENT class
  name. core/data 89/0, 1 filter (Symbol≡String: "unknown keyword:
  :system" vs the `"system"` spelling the spec probes).
- Module naming rule follow-up (`f07c8c116`): the boot.js `$const_set`
  rename rule — rename a non-permanent module when the cref is permanent
  (`A::Y = m2::M` names AND re-roots `$$base_module` to the permanent
  path) or when its discoverable name is currently nil (unnamed, or
  `set_temporary_name(nil)`-cleared); an already-named module keeps its
  first path under an anonymous cref. 7 shapes pinned in
  `spec/opal/core/module/naming_spec.rb` (probe: `tmp/fourprobe/namepins.rb`).
- Marshal (`e714cf154`): dump side — anonymous class/module/extension
  refuse with CRuby's `can't dump anonymous class #<Class:0x…>` messages
  (`Opal.has_permanent_name` model), singleton methods/ivars refuse with
  `singleton can't be dumped` (an `extend`ed object stays dumpable:
  modules in the singleton's ancestors are not singleton *methods*),
  structural names (class/ivar/member symbols) intern into the symbol
  link table (`;` + index; data Symbols go through `write` and never
  reach it — Symbol≡String), compare_by_identity Hashes write the
  `C:\tHash` marker (and the loader re-applies it), `u:` registers the
  object AFTER the payload string's ivars, `U:` BEFORE the payload
  (payload values link back), canonical class names come through
  `Module.instance_method(:name).bind_call` (a `def self.name` override
  never steers the stream). Rational/Complex got CRuby's
  `marshal_dump`/`marshal_load` (`U:` payloads `[num,den]`/`[real,imag]`,
  probed — not the ivar `o:` form). Load side — `e:` naming a Class is
  the prepended-class form: ArgumentError "prepended class X differs
  from class Y" unless it matches the object; extended primitive Strings
  box (`Opal.str`) before the extend, and the ivars pass must not
  re-box an already-boxed one (it loses the singleton). TRAP: the marshal
  buffer is CHAR-indexed end-to-end — `write_string` by bytesize breaks
  round trips (reverted). Family 349 run / 0 unfiltered / 109 filter
  lines; the one spec/opal link-table expectation now holds CRuby's
  byte-exact `o;\x00` symbol-link output (CRuby writes fixnum 0 as a
  bare `\x00` byte).
- Time family (this commit): `opal/corelib/time.rb` rewritten to CRuby
  4.0.9 semantics (probed against `/usr/local/rvm/rubies/ruby-4.0.9`;
  battery `tmp/fourprobe/opaltime.rb`, 7 residual diffs all documented
  classes — Symbol≡String naming, JS-Date host-year range, ms clock,
  FrozenError JS-toString message, parse-text wording). Model: JS Date
  ms epoch + tag properties as `$$`-prefixed JS props (`$$timezone`
  offset SECONDS / JS null = host local, `$$utc_flag`, `$$zone`,
  `$$subsec` exact Rational beyond ms, `$$exact`) so `each_ivar` never
  sees them; `time_tag`/`time_copy_tag`/`time_retag` (bridged subclasses
  relink prototypes that don't chain from Date.prototype). CRuby 4.0
  class semantics: `+`/`-`/`round`/`ceil`/`floor` answer plain Time,
  `getlocal`/`getgm`/Marshal/`dup` keep the subclass. Zone protocol reads
  asymmetric: `local_to_utc` result Time → true instant (`timeish_epoch`),
  `utc_to_local` result Time → wall epoch (`timeish_wall`), non-Time →
  `to_i`. String-form parse: CRuby grammar, day/hour roll-overs kept by
  re-asserting `set(UTC)FullYear` with the constructed date's OWN month/
  date getters (passing the pre-rollover args back clobbers them — the
  24:00/60s class, `DateTime#hour adds 1 to day`); two-digit-year guard
  0..99 only. Date constructors need number seconds: a boxed Rational
  (`Rational` is a JS object) poisons them with NaN — `Time.new` splits
  whole seconds first (DateTime's `new_datetime(second: Rational)` path;
  3 shapes pinned in `spec/opal/core/time_spec.rb`). Marshal Time:
  `_dump`/`_load` (plain defs — `private def` needs Module#private from
  late-loading unsupported.rb; the 2 visibility specs filtered) write
  CRuby's 8-byte body by hand (`put_u32le` helpers: year-mode
  `0x80000000|utc<<30|…` for 1900..2923 else `[epoch,usec]`, byte-equal
  vs CRuby) plus Opal's `[name][epoch s32][offset s32]` tail when zoned
  or offset; zone-ivar payload and the Time-ivar round trip are the
  primitive-String-ivar class (filtered). `stdlib/date/date_time.rb`
  `new_offset` writes `$$timezone` directly (String spellings through
  `Time.at(0).utc.getlocal(off).utc_offset`). `corelib/number.rb`:
  `& | ^ ~` fast-path int32, else `Number(BigInt(a) op BigInt(b))`
  (byte-equal battery `tmp/fourprobe/bits_probe5.rb`);
  allbits/anybits/nobits go through Ruby `&`. `random/formatter.rb`:
  `random_float` masks the top bit (`(num & 0x7fffffff) / 0x80000000`) —
  unmasked it answered 1.0/2.0 ~half the time once seedrandom made
  `bytes` real CSPRNG output (seeded 20k-case probe; spec pins the
  all-ones-bytes case). Filters: `bugs/time.rb` 12 lines (visibility,
  Symbol≡String ×5, node-ICU zone names, ms clock ×2, 2**53 Rational
  literal, live-TZ %z), `bugs/integer.rb` +4 (2**64+170 ≡ 2**64+130 on
  one double — same class as the pre-existing `Integer#| fixnum` line),
  `bugs/language.rb` +4 (the `**nil` proc examples: Opal lacks keyword
  rejection AND mspec's raise_error matcher formats via `#<<` =
  Module#include here, so the example dies masked; the name registers as
  "A Proc evaluates" or "A Proc for definition" by SpecEvaluate.desc
  order — both spellings filtered). `!ruby/core/time/{_dump,_load}_spec`
  dropped from `spec/selection/common`. Families: core/time 513/0,
  core/marshal 349/0, core/integer 422/0, library/{date,datetime} no new
  names, library/securerandom 39/0, language/proc_spec filtered. Two
  `Time#iso8601` names stay registered-but-order-flaky in the matrix
  (they pass standalone and at baseline alike).

Green patterns so far: `core/array/pack/*`, `core/string/unpack/*`,
`unpack1`, `core/integer/*`, `core/time/*`, `core/marshal/*`,
`library/securerandom/*`, `core/string/slice`, `file/{utime,lutime}_spec`,
`core/kernel/{Complex,Rational}_spec`, `core/string/{to_c,to_r}_spec`,
`core/process/{spawn,wait,wait2,waitall,status,detach,constants}_spec`
(residuals filtered), `core/io/popen_spec`, `core/dir/chdir_spec`,
`core/kernel/{sprintf,printf}_spec`, `core/string/modulo_spec`,
`library/stringio/printf_spec`, `core/io/printf_spec`,
`library/stringscanner/*`, `core/string/encode_spec` (encode! + codec
half filtered), `core/matchdata/*` (5 unfixable filtered in
`unsupported/matchdata.rb`), `core/io/copy_stream_spec` (3 filtered in
`bugs/io.rb`), `library/tempfile/*` (5 filtered in `bugs/tempfile.rb`),
`library/cgi/*` top level (6 filtered in `bugs/cgi.rb`: copy-identity
×4, raw-octet retag ×2), `library/stringio/*` (629 examples, 5 filtered
in `bugs/stringio.rb`: out_string buffer writes — Opal Strings immutable),
`core/data/*` (89 examples, 1 filtered in `bugs/data.rb`: Symbol≡String
keyword spelling), `core/marshal/*` (349 examples run, 109 filtered lines
in `bugs/marshal.rb`: proc/freeze: unimplemented, JS Number model,
Symbol≡String payload symbols, Encoding-tag form, CRuby's zone-ivar Time
payload vs Opal's name/offset tail, primitive Strings cannot carry ivars),
`core/time/*` (513 examples, 12 filtered lines in `bugs/time.rb`: method
visibility tracking, Symbol≡String naming, node-ICU zone spellings, the
millisecond JS clock, one Rational literal past 2**53, one live-TZ %z
read). The rewritten corelib Time follows CRuby 4.0: JS Date ms epoch plus
`$$timezone`/`$$utc_flag`/`$$zone`/`$$subsec`/`$$exact` tags, exact
Rational subseconds, CRuby's String-form parse grammar, the zone-object
protocol (local_to_utc/utc_to_local asymmetric reads), Marshal _dump/
_load carrying the CRuby 8-byte body plus Opal's name/offset tail, and
subclass retagging only where CRuby keeps the class; Integer's `& | ^ ~`
widen through BigInt past int32 (allbits/anybits/nobits dispatch through
Ruby `&`; 4 new `bugs/integer.rb` lines for the 2**64-collapse specs);
SecureRandom.random_float masks its top bit (it answered 1.0 or 2.0 half
the time once seedrandom made the bytes real).

- Date/DateTime#deconstruct_keys (`fb7c91649`): Date answers CRuby's five
  keys (year/month/day/yday/wday — nothing else, `:start` too is ignored in
  4.0.9); DateTime adds hour/min/sec/sec_fraction(Rational)/zone, and the
  new `DateTime#zone` is the offset spelled `+HH:MM` (never a name). The
  TypeError names Integer/Float explicitly (Opal's `.class` answers
  "Number"). Two filter lines per family for the Symbol≡String seams
  (String keys match a Symbol key; a Symbol argument names String — the
  `:x` case dies in mspec's raise_error formatting, `#<<` =
  Module#include). Families: library/date 252/16, library/datetime 151/9
  (baseline subsets); the 14 decon names close (a 15th Time#deconstruct_keys
  name went with the Time work). Zero-argument arity: Opal's plain drill
  does NOT enforce it (the body sees `undefined`) but the mspec harness
  compiles with arity checks on, so the "requires one argument" specs pass
  there — probe arity in drill with care.

- Kernel#raise (`e85c01fd3`, follow-up `e5918b870`): `opal/corelib/kernel.rb`
  raise rewritten per CRuby's raise.c — `cause` attaches at RAISE, never in
  `Exception.new`; the `cause:` kwarg is extracted from the trailing hash
  (Opal can't tell a positional Hash from keywords, so the positional
  `raise("msg", {cause: e})` example stays FILTERED); the implicit `$!`
  attach only when the exception carries no cause yet, never nil, never
  onto `$!` itself, and a would-be cycle is skipped silently — only an
  explicit `cause:` overwrites or answers 'circular causes' (ruby-spec's
  "previously rescued exception" block pins all of it); the `#exception`
  protocol takes all remaining args with a hand-made arity answer through
  `$send`'s BARE name (jsid turns '$exception' into '$$exception' and
  method_missing then recurses); a cleared backtrace is refilled from the
  raise site, gated on the backtrace SLOT only — reading the `.stack`
  accessor formats the whole V8 trace through the node runner's
  source-map-support shim, which dies on the source-map footer an embedded
  opal-parser puts in program text (that crash was the drill `--coverage`
  case). A bare re-raise throws `$!` as-is with no `Opal.exceptions` push:
  each compiled rescue pops one entry per catch, paired with Kernel#raise's
  push, and a re-raise that also pushed kept leaked `$!` values alive
  forever (9293 leaked-$! mspec protects vs the pre-existing 2108 — the
  permanent leak poisoned later examples' cause attach and shared a mutated
  backtrace_locations across examples). `Exception#exception` is `*args`
  (CRuby's C one is variadic); NameError/NoMethodError/KeyError/FrozenError/
  LocalJumpError initializes take an optional message (mspec's `-A` made
  `raise Klass` hit them); `set_backtrace` accepts Thread::Backtrace::
  Location arrays (the `$$is_location` marker lands in stdlib/thread.rb).
  New `spec/opal/core/kernel/raise_spec.rb` (8 examples); 6 stale filter
  lines removed from bugs/kernel.rb, 2 added there with rationale, 1 in
  bugs/exception.rb. Name inventory at seed 67537: 790 vs the 868 baseline,
  0 new, 78 gone — the 17 raise names all closed except "Kernel.raise is a
  public method" (rides the Module#module_function family). ("Process.wait2
  returns the pid and status of child process" surfaced in two matrix legs
  and passes standalone — the spawn sentinel's 300 ms peek probe under
  matrix load, a flake to watch, not a regression.)

- String#bytesplice / String#append_as_bytes (`dd39f9c71`): implemented in
  `opal/corelib/string.rb` as copy-and-return over a byte-offset model —
  file-scope JS helpers (opal_enc_kind/walk_byte_index/byte_region/
  region_bytes/range_region) count UTF-8 per code point, UTF-16/32 per
  their width, everything else one byte per JS unit — and both names left
  `corelib/unsupported.rb`. CRuby's full error table is pinned: the
  original-index IndexError ("index -6 out of string"), "negative length",
  RangeError spelled by Range#inspect, "offset N does not land on
  character boundary" (begin first, clamped end after), the 4-argument
  "expected 2, 3, or 5" arity message, TypeError "(expected Range)" for a
  non-Integer first argument, `other` converted implicitly (no #to_str),
  CompatibilityError "BINARY (ASCII-8BIT) and UTF-8" when both sides hold
  non-ASCII bytes; the result tag follows the receiver unless only the
  inserted piece brings non-ASCII bytes. `append_as_bytes` answers the
  appended copy with the receiver tag never changing; integers contribute
  their least-significant byte with wraparound. The splice result is built
  from decoded pieces, never re-rendered from raw bytes: Opal `==`
  compares characters, and `force_encoding` decodes raw-backed content,
  so Opal can never hold a *broken* UTF-8 string built that way (the two
  "broken strings" examples are filtered for it). 12 filter lines in
  bugs/string.rb (mutation/identity + frozen-literal classes: in Opal
  `"hello".freeze` IS the primitive literal, so literal-receiver
  FrozenError specs are unreachable — a frozen `+"hello"` boxed receiver
  does answer it, pinned new with the value/error/tag semantics in
  `spec/opal/core/string/bytesplice_append_as_bytes_spec.rb`, 19
  examples).

- Kernel#eval (`a866b9b21`): the family's root cause was in the compiler —
  `usingEval()` (`nodes/call.mjs`) treated *any* call whose name is one of
  the caller's scope locals as a variable read, receiver or not, so
  `pid = eval("Process.pid")` compiled to `return pid` (nil) and both
  shebang examples answered nil. It now requires `isVariableLike()` like
  `usingIrb()` next to it. CRuby names a file-less eval `(eval at FILE:LINE)`
  after the call site and *nests* the name (`(eval at (eval at f.rb:3):1)`):
  the eval special form and the string `instance_eval`/`module_eval`/
  `class_eval` forms build it at compile time, and the opal-parser bridge
  derives it from the binding's `source_location` (Binding ivars compile to
  plain JS property names — `binding.source_location`, not
  `$$source_location`); the corelib send-shape bridges (`basic_object.rb`,
  `module.rb`) keep the `'(eval)'` fallback since they cannot see the call
  site. An empty or comment-only eval answers nil: `top.mjs` must not use
  the `Opal.return_val(Opal.nil)` shape for `eval:` programs (the JS `eval`
  never unwraps that marker, so the spec saw `#<Proc:0x6>`); only
  `isRequirable`/`isEsm` keep it, which re-tuned one compiler fixture. The
  definee example ("through `Method#call`") needed CRuby's optional
  `inherit` flag on `Module#method_defined?` (mspec's matcher passes it):
  the lookup walks the JS prototype chain with `Object.getPrototypeOf` and
  checks `Object.prototype` last, which also answers CRuby's "a module does
  not search Object or Kernel"; the name goes through the file's
  `ensure_symbol_or_string`. `unsupported.rb` lost its `false` stub for
  `private_method_defined?` and the `protected_`/`public_` aliases; all
  spellings share one lookup because Opal has no visibility model (`private
  def` compiles to a plain prototype method), which is the rationale now on
  the 9 kept `bugs/module.rb` lines (5 closed lines dropped: the two
  to_str/TypeError name-coercion ones and the three "TypeError if passed an
  Integer" ones, which answer TypeError through the shared coercion). The 5
  parameter-forwarding examples (`eval "foo(*)"`, `foo(**)`, `foo(&)`,
  `foo(...)`, `eval "super"` inside a forwarding def) are FILTERED with
  rationale: CRuby's eval inherits the parent method's hidden forwarding
  state, while Opal compiles the string standalone — plain `def bar(*);
  foo(*); end` works fine. New specs: `spec/opal/core/kernel/eval_spec.rb`
  (5 examples: nil-for-empty, the receiver-shadow fix, both naming shapes,
  the Method#call definee) and `spec/opal/core/module/method_defined_spec.rb`
  (2). Name inventory at seed 67537: 743 vs the 868 baseline, 0 new, 125
  gone — 8 eval names closed plus the 5 forwarding ones filtered, and the
  sibling "caller location as default" names in
  `BasicObject#instance_eval`, `Module#module_eval` and `Binding#eval` plus
  the language "`__FILE__` pseudo-variable … inside an eval" came with the
  naming fix. "Kernel.eval is a public method" (Ruby 4.0 made Kernel's
  singleton conversion functions public — `Kernel.public_methods(false)`
  must list `:Array`) stays for the Kernel-singleton/module_function family.

- Small harvest (`4944953c6`, `91dc2b727`): `Array#fetch_values` was missing
  entirely — it maps each index through `Array#fetch`, so the `to_int`
  coercion, the IndexError message, the block-as-default and the Range
  TypeError all come from there, and it takes no default-value argument
  (CRuby 4.0 leaves `default:` a plain positional `ifnone` for
  `Array#fetch`). `Comparable#clamp` keyed its Range branch on `max.nil?`,
  so `clamp(min, nil)` answered "wrong argument type NilClass (expected
  Range)" — the branch now keys on the one-argument call (an `undefined`
  default, since a `nil` default in an x-string body is `Opal.nil`). 14
  names closed, no filter line and no new spec needed (ruby/spec covers
  both). Inventory 727 vs the 868 baseline, 0 new, 141 gone.

- Kernel#Integer (`4ced21b2b`): the conversion protocol now follows
  CRuby's `Integer()`: `to_int` → `to_str` → `to_i` (the old order skipped
  `to_str` entirely, so "returns a result of to_str" died), a `to_str`
  result goes through the string path (the base-less *and* the explicit-
  base calls), an explicit base requires a String/`to_str` receiver
  ("base specified for non string value"), and `exception:` must be
  exactly true/false — `expected true or false as exception: <inspect>`
  for anything else (the old `$truthy` accepted nil/0/strings). The
  TypeError parenthetical is CRuby's `(Klass#to_i gives X)` only when
  `to_i` was actually attempted (an object with a non-String `to_str`
  gets no `to_i` call and answers the to_str-shape message instead), and
  `nil` is spelled `nil`, not `NilClass` — mspec's
  `raise_consistent_error` DOES check messages for non-"ruby" engines,
  so the wording is load-bearing. Inside the `%x{}` body the boxed value
  name comes from the file's `#{value.class}` interpolation but a JS
  local (`bad`) must be read through a nested backtick:
  `` #{`bad`} ``. No filter line; ruby/spec's 243 examples pass except
  "Kernel.Integer is a public method", which stays with the Kernel-
  singleton family (same as "Kernel.eval is a public method"). Known
  residual (not covered by any spec): the `exception:` error message
  renders `:foo` as `"foo"` because Opal's Symbol≡String makes
  `Symbol#inspect` quote — that lands with the Symbol-inspect family.

- NoMethodError#message (`67770f5c7`): the class now carries CRuby's lazy
  message model — `method_missing` (basic_object.rb) and `Opal.find_super`
  (runtime/method.rb) raise it with a NIL message plus `receiver:`/
  `super_method:` kwargs, and `NoMethodError#message` formats the text
  from `@name`/`@receiver` on demand, never sending `#inspect` to the
  receiver itself (the "does not call #inspect" pin; the old eager
  `Opal.inspect(self)` made it pass only accidentally). The receiver
  table matches CRuby: `nil`/`true`/`false` literals, `class <name>` /
  `module <name>` via `Module#name` (anonymous ones keep their default
  representation), `an instance of <Class>`, a singleton-class receiver
  as `class #<Class:#<Object:0x…>>` (via `$$is_singleton`/
  `$$singleton_of`), and an object WITH singleton methods as
  `#<RealClass:0x…>` (Opal's `#<#<Class:0x10>:0x14>` repr rewritten to
  the real class). `#receiver` answers ArgumentError 'no receiver is
  available' when the slot was never filled. `find_super`'s super path
  answers CRuby's `super: no superclass method \`zap' for an instance of
  SupB` — that wording lives in the `message` formatter (the
  `super_method` kwarg, tested `=== true` since the ivar default is Opal
  nil). Two runtime seams the family exposed: `Opal.raise`
  (runtime/exception.rb) passed an `undefined` message through for a
  one-arg `$raise(exc)`, and `Kernel#raise`'s `#exception` protocol then
  CLONED the exception with a nil message — the prepared text was gone
  before any rescue ran; and the same protocol is why the constructor
  args must ride `$raise` in its 3+ args shape. Deleted the stale
  language.rb filter line ("calls receiver.inspect only…", a dead rename
  of the exception-spec example); the two privacy-filtered
  private/protected-message examples stay filtered in
  unsupported/privacy.rb. All 18 exception/no_method_error examples and
  the 125 basicobject ones pass; the 10th inventory name, "uses a literal
  name when receiver is false", keeps failing in the full-suite process
  only, and for the pre-existing reason "No behavior expectation was
  found" (another spec leaks `foo` onto FalseClass — same at HEAD), so it
  belongs to the contamination triage. Inventory 712 vs the 868 baseline,
  0 new, 156 gone.

- Kernel#caller (`24adabef8`): the argument shapes now follow CRuby —
  `start`/`length` are coerced with `to_int` (so `caller(1.1, 1.1)` is
  `caller(1, 1)`), a negative one raises ArgumentError with CRuby's exact
  "negative level (-1)" / "negative size (-1)", and a Range argument
  resolves its endpoints against the visible list like `Array#[]` does —
  beginless/endless open ends, `exclude_end?`, negative ends counted from
  the end. Two structural fixes carried the rest: the offset counts over
  the `runtime/`-filtered list instead of indexing the raw stack (that is
  what makes the `1..-1`/no-argument and negative-end examples agree), and
  a start past the end answers `nil` (exactly at it `[]`). That nil is a
  contract, not a curiosity: `Kernel#warn(uplevel:)` must then prepend
  nothing (`caller(...)&.first`), `caller_locations` forwards it instead of
  `nil.map`, and `stdlib/coverage`'s eval-frame read needs `&.first`.
  Six filter lines replaced the eight stale ones (the endless/beginless
  Range examples now pass — their lines named the pre-fix failures — and
  "using a range" no longer registers): what stays hangs on the frame
  format, not on the argument handling — Opal frames carry a column and
  name the compiled dispatch frame (`send2`), where CRuby 4 writes
  `in 'Kernel#tap'` and elides its internals. New
  `spec/opal/core/kernel/caller_spec.rb` pins the Opal seams (no runtime
  frame ever answered, nil-past-the-end, Range slices the plain answer);
  ruby/spec's own file covers the argument table. Inventory 703 vs the
  868 baseline, 0 new — the one name that moved since the previous run,
  "Process.wait2 returns the pid and status of child process", is the
  known async-spawn flake (run33/run34 carried it too; the file passes
  standalone).

- Method#original_name / UnboundMethod#original_name (`ee586d1c5`): the
  definition-site name model. `$$original_name` stamps only the wrapper
  functions — `Opal.alias` stamps its wrapper with the source slot's own
  stamp (falling back to the old name, so foo/alias bar/alias baz/alias
  qux all answer foo), and `define_method(name, Method/UnboundMethod)`
  now routes the Method case through `unbind` into the UnboundMethod
  wrapper, which inherits `$$original_name` (or the source slot name).
  A plain slot — def, attr, define_method-with-block, define_method with
  a Proc — carries no stamp and `original_name` falls back to the slot
  name, matching CRuby's table (probed: one Proc defined as :x and :y
  reports :x then :y; attr reports the attribute name). The pair
  `Kernel#is_a?`/`Kernel#kind_of?` is where Opal's alias model and
  CRuby's disagree: CRuby has two C definitions sharing one function, so
  the UnboundMethods compare EQUAL yet each keeps its own name — the
  alias keeps Opal's `==` true through `$$alias_of`, and a fourth
  argument to `Opal.alias` stamps the name half. The same family carried
  CRuby 4's inspect format: `#name(original_name)` annotated in
  `Method#inspect`/`UnboundMethod#inspect` only when the two differ (the
  "does not annotate a directly looked-up Kernel method" example is what
  forces kind_of? to own its name), and `to_s` now aliases `inspect` on
  both classes — that closed the "Method/UnboundMethod#inspect is an
  alias of #to_s" names too. Deleted the six stale filter lines (the
  renamed pre-fix examples); all 16 aliased_inspect + original_name
  examples run unfiltered. 18 inventory names closed, 0 new. One trap:
  the UnboundMethod wrapper backtick in define_method must stay single
  line — a multiline body splices as a statement and `block` silently
  becomes undefined ("Cannot set properties of undefined").

- Hash#inspect (`c687456ed`): one character closes three examples —
  CRuby 3.4+ puts spaces around the arrow (`{0 => {...}}`, `{true =>
  false}`, `{key => val}` for mock-inspected keys), and the recursive
  `{...}` guard held through the change. The family's other four names
  are the Symbol≡String residue, now filtered with that rationale:
  CRuby 3.4 also switched symbol keys to the `key: value` spelling, but
  in Opal `:a.equal?("a")` is true — no runtime marker distinguishes a
  symbol key from a string key (probed), so `{a: 1}` and `{"a" => 1}`
  are one and the same hash and no output choice is right for both. The
  filter file already carried the eight mock-based inspect/to_s names
  for the same gap. Two couplings to remember: `stdlib/pp.rb`'s pp_hash
  carries the arrow itself and ruby/spec compares it against
  `hash.inspect` *dynamically* (the "correctly prints a Hash" example
  builds its expectation from inspect — flip one and you must flip the
  other); and the arrow shape leaks into other failure MESSAGES
  (`{"foo"=>42}` in ARGF/Enumerator kwargs names): those names are real
  behavior gaps, not inspect ones, but their reasons shift now.

- Enumerator.produce (`4ad0c9b6f`): the whole five-name failing set plus
  the four filtered "creates an infinite enumerator"-style names now run
  and pass — 9 examples, 0 failures, unfiltered. Built on
  `Enumerator.new`'s generator form (so a non-callable `size:` takes the
  constructor's `to_int` coercion, and `size: :nope` TypeErrors at
  construction exactly like CRuby's construct-time error); the default
  size is a callable `proc { Float::INFINITY }` because Infinity is not
  an Integer and to_int would reject it. The block's StopIteration is
  rescued into a `break`, ending the enumeration. The signature is
  `(*args, **kwargs, &block)` with the "no block given" and "unknown
  keywords: :a, :b" ArgumentErrors raised by hand, so the messages are
  exact whatever `-A` does, and `kwargs.key?(:size)` tells `size:`
  presence from `size: nil` (CRuby: `size: nil` answers `nil` for
  #size, an omitted size answers Infinity). Probe table in `tmp/fourprobe/
  prod_probe2.rb` matches CRuby 4.0.9 line for line.

- Kernel#singleton_method (`7304e634d`): the method was simply missing.
  It reads `self.$$meta` directly — a miss must not materialize a
  singleton class, and CRuby answers NameError for primitives too
  (`1.singleton_method(:abs)` raises despite Integer being 1's
  "singleton class"). A found body counts as a singleton method only
  when its `$$owner` sits strictly before the boundary in
  `Opal.ancestors($$meta)`: the object's class, or that class's first
  own `$$own_prepended_modules` entry — the same boundary the
  `singleton_methods` walk uses. Singleton-class prepends and
  extend-modules answer; class-level prepends and plain class methods
  raise NameError. The probe table (`tmp/fourprobe/sm_probe.rb`) matches
  CRuby on all lookup classes and NameError cases. The four filter lines
  in kernel.rb were stale from a ruby/spec rename ("find" → "finds"),
  so four names were failing unfiltered and the four old lines matched
  nothing: all eight close together, 4 inventory names closed, 0 new.
  One trap: inside the `%x{}` the Method.new call must quote its JS
  locals as nested backticks (`` `owner` ``, `` `meth` ``) — bare
  identifiers in `#{}` parse as Ruby method calls.

- Matrix library family (`7ed90fffb`): all 17 names closed in one pass.
  `Matrix#each` captured CRuby's implicit block with bare `Proc.new`,
  which Opal rejects ("tried to create a Proc object without a block")
  even when a block was passed — the explicit `&block` parameter closes
  each (3)/zero? (3)/real? (4). `** 0` must answer the identity BEFORE
  touching `inverse` (CRuby: singular square answers identity,
  rectangular ErrDimensionMismatch) — closes 1. `unitary?`'s sum is
  `rows[k][i].conj * rows[k][j]` (conj of the COLUMN — A^dagger A);
  conj-ing the row was port drift and answers false for the Complex
  negative-imag unitary — closes 1. Seven residual names filtered with
  per-line rationale in the new `spec/filters/bugs/matrix.rb`: three
  `unrecognized argument` names are Symbol-is-String (the `"all"`
  spelling matches the `:all` branch — no String can be told from a
  Symbol), two `Matrix#/` names follow corelib's `Integer#/`-answers-
  Float model, `eql?` follows the JS-number Hash-key identity (1.eql?
  (1.0) true), and `Matrix.new is private` sits with the ~50-name
  privacy family. Probe tables in `tmp/fourprobe/matrix_probe*.rb`
  match CRuby 4.0.9 (including the Rational inverse-matrix inspect).

- String#tr/tr_s family (`47df3f1a9`): 7 names, 6 fixed + 1 filtered.
  Patterns now parse `\X` escapes into [char, escaped] tokens before the
  range pass: `\-` is a literal dash (no range), `\^` not a negation,
  `\\` one backslash, C escapes their control chars. Receiver/pattern/
  replacement encodings are checked CRuby-style (invalid byte sequence →
  ArgumentError even with an empty pattern; incompatible pair →
  CompatibilityError with both names — messages byte-match CRuby), and
  results keep the receiver's encoding. Boot traps cost two cycles:
  encoding.rb's own register boot CALLS tr, and before that file finishes
  the `encoding` property on strings resolves to the attr-reader function
  (truthy, method_missing_stub on use) — the gate calls `$encoding()`
  (answers undefined during boot) and skips while the machinery is
  absent; `?`-named methods need `['$compatible?'](...)` bracket calls in
  x-strings. The `broken encoding` name is filtered: CRuby 4.0 tags the
  "\xFF" LITERAL invalid UTF-8 while Opal compiles \xNN decoded (valid
  BINARY) — the ArgumentError is unreachable from a literal; a real
  BINARY receiver vs a UTF-8 pattern answers CompatibilityError in both
  (probed, and Opal's valid_encoding?/compatible? gates give it).

- String#to_f (`ffc589ea6`): 4 names closed, no filters involved (they
  were unfiltered failures). The old body was
  `parseFloat(s.replaceAll('_', ''))` — wrong on every underscore rule.
  The rewrite scans a strtod-shaped prefix and builds the cleaned number:
  `_` joins digit pairs only and ENDS the number anywhere else
  (`1__2`→1.0, `+_1`→0.0, `1.2_e3`→1.2, `1._2`→1.0), a bare `.` counts
  only with fraction digits, or synthesizes ".0" when an exponent
  follows — CRuby's quirk `1.e2`→100.0 and `1.e-2`→0.01 (the
  `ruby_bug "#20705" ""..."3.4"`-guarded example; it REGISTERS under the
  full matrix, so the PATTERN run alone could not prove it), while
  `1..e3`→1 and `1.e_x3`→1. Non-ASCII-compatible receivers raise
  CompatibilityError "ASCII incompatible encoding: X" — the old failure
  there was the harness dying on the `String#<<` NotImplementedError
  stub while formatting, and the whole 21-example family now runs
  unfiltered. Probe table `tmp/fourprobe/tof_probe3.rb` matches CRuby
  4.0.9 line for line (`12e`→12, `.5`→0.5, `5.`→5, `_5`→0, whitespace,
  `-0`.to_f keeps the sign through 1.0/(-0.0)→-Infinity).

- Rational#** (`8f86533f2`): 4 unfiltered names closed. Exponents at or
  beyond 2**63 (CRuby's "Bignum") now raise ArgumentError "exponent is
  too large" unless the base is 0/±1 — CRuby 3.4+ behavior, pinned by
  the `ruby_version_is "3.4"`-guarded examples (the pre-3.4
  Infinity/0.0+warning examples sit under `""..."3.4"` and don't
  register under 4.0, so their four filter lines in
  `unsupported/bignum.rb` were stale and are dropped). Left through the
  arithmetic path, `@num**other` poisoned huge results through the
  Integer→Rational conversion into infinite recursion (the old filter
  reasons read "Maximum call stack size exceeded"). The
  ZeroDivisionError names for `Rational(0)` with a negative exponent
  stay filtered in BOTH filter files (bignum.rb + float.rb): Opal's
  numbers are JS doubles, `-1.0 IS -1` and `Integer === -1.0` answers
  true, and the spec pins `** -1.0` to Infinity while CRuby's Integer
  form raises — unresolvable without a Float/Integer tag. Same for the
  `Rational(-1)` odd-parity name: `bignum_value(1)` = 2**63+1 rounds to
  the even double 2**63, so the parity answer can't be right. Probe
  table `tmp/fourprobe/rat5.rb` vs `bignum_value`/`fixnum_max` matches
  CRuby 4.0.9 line for line.

- File.path family (`54e3ee70e`): 6 names closed, no filters needed. The
  two validations CRuby's rb_get_path performs — NUL-free
  ('path name contains null byte', also for the `#to_path` result) and
  ASCII-compatible encoding ('path name must be ASCII-compatible
  (UTF-32BE): "abc"', naming the encoding and inspecting the path) —
  went into `coerce_to_path` (corelib/file.rb), the single seam every
  File/Dir path coercion runs through. That closed the 4 File.path names
  plus "File.basename/dirname reject strings encoded with non
  ASCII-compatible encodings" for free. File.join opts out of the
  encoding check (CRuby's join checks mutual not ascii compatibility —
  it joins EUC-JP-class paths fine) and passes its own NUL wording
  'string contains null byte' (the join_spec pins the message, and a
  first attempt without that carve-out was its regression). Probes
  `tmp/fourprobe/fpath.rb` vs CRuby byte-exact on all messages.

- Kernel#sleep family (`92a8d25ef`): 6 names closed (2 fixed, 1 Rational
  unfiltered + filter refiled). The body follows CRuby's rb_time_interval:
  Numbers/Rationals convert directly (Rational→to_f), any other object goes
  through `divmod(1)` and sleeps quotient+remainder (`[0, 0.001]` sleeps
  0.001, `[1, 0.5]` sleeps 1.5 — probe-verified), a bad divmod answer is the
  CRuby TypeError "can't convert X into time interval", and the negative
  message reads 'time interval must not be negative' (old wording was
  'time interval must be positive'). `sleep_atomics` dropped its
  `Math.round`: fractional ms resolve to microseconds, so `sleep(0.0001)`
  actually sleeps — that closed "sleeps with nanosecond precision" (100×0.1 ms
  ≈ 15.7 ms). nil/bare sleep must NOT sleep forever: first attempt did, and it
  HUNG the mspec_ruby leg — Opal's Process.fork runs fork blocks in-process
  and `spec/ruby/core/process/{wait,status/wait}_spec` blocks contain a bare
  `sleep`; an endless Atomics.wait stalls the whole matrix (tool timeout hit
  at 1 h). Reverted to the TypeError with a comment; the forever-pinning specs
  all gate on Thread and die at Thread creation first (their filter line moved
  to unsupported/kernel.rb with that rationale). The 3 Fiber-scheduler names
  are filtered: Opal has no Fiber class at all (`NameError: uninitialized
  constant Fiber` at spec-file require). Dead filter lines dropped: the
  Rational one (fixed) and a typo'd 'reponds' one that matched no spec.
  "Kernel.sleep is a public method" stays failing — module_function family.

- Kernel#inspect family (`30e3bd208`): 4 names closed, no filter changes.
  The body now follows CRuby 4.0's rb_obj_inspect: ivars render as
  `@name=value.inspect` joined with ", " (older CRuby used single spaces),
  and the optional `instance_variables_to_inspect` hook answers the filter —
  an Array of ivar names (display keeps the object's own ivar insertion
  order, not the hook's: probe `%i[@z @a @m]` on a `@z @a @m` object shows
  them in object order; re-setting an existing ivar keeps its slot, removing
  and re-adding moves it to the end), nil shows all, anything else raises
  TypeError 'Expected #instance_variables_to_inspect to return an Array or
  nil, but it returned Hash'. Neither the class label nor the hook lookup
  sends #class/#respond_to? to the receiver (a BasicObject answers both
  NameError): the label reads `self.$$class.$to_s()` and the hook comes off
  the JS prototype chain (`self['$instance_variables_to_inspect']` guarded
  `!hook.$$stub` — BasicObject's stubs are functions too), so the
  "object without #class method" name and the BasicObject bind path work.
  Probe `tmp/fourprobe/insp_probe.rb`/`insp_cyc.rb` byte-match CRuby on
  every shape including the self-referencing-ivar cycle (`...>>`). Trap:
  in an x-string the inspect helper is `Opal.$inspect` — `Opal.inspect`
  compiles to a Ruby send on ::Opal and answered "not a function" (cost a
  cycle); and a mid-edit duplicated `inspect_stack.push` double-pushed the
  id and leaked the cycle guard.

- Regexp.new/compile substrate (`717b5307b`): 10 names closed (Regexp.new 3,
  Regexp.compile 4, Regexp.try_convert, "Regexp#initialize raises a TypeError
  on an initialized non-literal Regexp subclass", "Regexp.union return
  US-ASCII if all patterns are ASCII-only"); filters net −49 lines. The
  factories (corelib `Regexp.new`/`compile` and `Opal.regexp` for interpolated
  literals) run patterns through the transpiler's new `validateRegexp` —
  Onigmo's messages ('unmatched close parenthesis', 'end pattern with
  unmatched parenthesis', 'premature end of char-class', 'invalid hex escape',
  'invalid Unicode escape/list/range', 'too short escape sequence', 'target of
  repeat operator is not specified') — and build the engine through
  `Opal.build_engine`, which retries without `u` for Onigmo spellings JS-u
  rejects and answers RegexpError 'invalid pattern: /…/' otherwise (plus
  'never ending recursion' when `\g<` survives `expandSubexpressions`).
  `fixLetterEscapes` maps `\N`-style letter escapes to the plain letter
  (`\\a` gained an equivalent). The options model matches CRuby: nil/false →
  none, Integer bits, String i/m/x letters (ArgumentError 'unknown regexp
  option: …'), true/object → ignorecase with the verbose warning 'expected
  true or false as ignorecase: <inspect>' (no #to_int call), Regexp source +
  flags → warning 'flags ignored'. Subclasses work: `Reflect.construct(RegExp,
  …, self.$$constructor)` + the `$$initializing`/`$initialize` chain flow
  (FrozenError on a frozen receiver, TypeError 'already initialized regexp'
  on re-send). `Regexp#encoding` and the source/US-ASCII-UTF-8 tagging landed
  (lazy — the factory runs at boot from `regexp_anchors.rb` before Encoding
  exists). try_convert's message follows ruby/spec's "into Regexp" wording
  (CRuby 4.0.9 says "to"; mspec checks the message on non-CRuby only —
  documented exception). Deferred and refiled: Regexp.linear_time? 6
  (Onigmo-specific), the n/e/s/u modifier encoding model behind
  `#encoding`/`#fixed_encoding?`/NOENCODING/FIXEDENCODING, the union
  ASCII-incompatible ArgumentError family, Regexp.quote encoding,
  `#hash`/`#to_s` options notation, "Literal Regexps is frozen".

- Method/Proc#parameters family (`ec7213df0`): 10 names closed + "The `it`
  parameter affects block parameters" (11 inventory names). `parametersCode`
  maps the compiler's internal `$fwd_rest`/`$fwd_kwrest`/`$fwd_block` names
  of anonymous `*`/`**`/`&` to CRuby's `:*`/`:**`/`:&` (Symbol≡String: the
  values are '*', '**', '&'), `def m(...)` answers the implicit keyrest
  entry too (fwdAll flag on the synthetic restarg — the forwarding args
  carry no kwrestarg node), the implicit `it` (ItParametersNode) reports
  WITHOUT a name (4.0 shape: proc [[:opt]], lambda [[:req]]) while explicit
  `|it|` and numbered `:_1` keep theirs, and `Proc#parameters` converts a
  nameless ['req'] to a nameless ['opt'] (destructured procs: CRuby 4.0
  `[[:opt]]`, not `[[:opt, nil]]`) and treats an explicit `lambda: nil` as
  absent — Opal nil is JS-truthy so `lambda == null` was the wrong guard.
  Housekeeping: the two `adds * rest arg for "star" argument` lines (closed
  by the same mapping) came out of ruby-32.rb; trap: appending restored
  filter lines with `>>` lands them after the block's `end` and the filter
  file dies at load — insert inside the block. Pre-existing gap noted:
  `$$parameters` is emitted only under `-A`, so `Proc#parameters` answers
  [] (and `Method#parameters` crashes) in plain drills — mspec always
  compiles with -A, so the matrix never sees it.

- Exception#full_message family (`3d5d00fcf`): 5 names closed (the
  detailed_message-contract ones: non-String answer `String()`-converted,
  nil answer and undefined-method fallback to the default detailed_message
  via `Exception.instance_method(:detailed_message).bind_call`, the
  :bottom-order trailing-newline fix, and detailed_message's own
  'expected true or false as highlight:' ArgumentError). The 3 remaining
  full_message names (multi-line first line, no-backtrace caller) refiled
  in exception.rb as backtrace frame-format cases — they ride that family.

- UnboundMethod/Method/Proc equality family (`aec1d9877`): 8 inventory
  names closed (UnboundMethod#== subclass/module-extension/module-inclusion
  ×3 + its eql?-alias pin, the Method/Proc/UnboundMethod eql?-alias pins,
  and "Enumerator#with_object is an alias of Enumerator#each_with_object" —
  that alias pin is literally an UnboundMethod `==` example); filters net
  −26 lines (the whole old ==/eql?/hash filter blocks in unboundmethod.rb,
  method.rb, proc.rb, minus 3 survivors). `resolve_method_body` unwraps
  `$$alias_of` and compares JS function identity: CRuby's equality is on
  the definition site, so owner/source left the comparison (the same parent
  method reached through two subclasses or inclusion/extension is ONE
  method, an alias's wrapper equals its original, and two identical
  separate definitions stay unequal). `eql?` is `alias eql? ==` on Method,
  UnboundMethod and Proc (aliasing an inherited == works). `#hash` keys on
  the body's `__id__` — Method folds in `@receiver.__id__` as a 2-element
  Array hash because CRuby answers false for
  `obj.method(:foo).hash == Foo.instance_method(:foo).hash` (probe
  tmp/fourprobe/m_hash.rb/um_hash.rb byte-match CRuby). Survivors kept as
  filters: `Method#== missing methods returns true for the same method
  missing` (method_missing model), `Proc#== is a public method` and
  `Proc#== returns true if other is a dup of the original` (the inherited
  BasicObject#== identity — a real Proc#== belongs to the Proc clone/dup
  family). Refiling trap: substring name matching also hit the `Proc#===`
  lines and silently dropped needed filters — restore by exact name.
  The Method#hash lines closed too (they were filtered at HEAD).

- URI::RFC2396_Parser harness death (`7f94e5c5c`): 1 inventory name closed
  ("An exception occurred during: URI::Parser#parse") plus the filtered
  `URI#select conforms to the MatzRuby tests` line (it failed through the
  same contamination) and the dead `URI::Parser#parse raises errors on
  malformed URIs` line (that example never registers anymore). CRuby 4.0.9
  still ships the obsolete `URI::RFC2396_Parser`/`RFC2396_PARSER`
  constants; library/uri/parser/parse_spec.rb guards example registration
  with `URI::DEFAULT_PARSER == URI::RFC2396_Parser` at describe-run time —
  the port had dropped the constant, so a NameError killed the whole file
  mid-describe and leaked mspec mocks/hooks into the LATER files of the
  same process (a standing source of the `Mock.verify_count`/`before
  :each`/`after :each` exception names; the survivors now are the
  language-splat ones, see candidates). stdlib/uri/common.rb now names
  those constants for the ported 3986 parser. Probes: both guards answer
  false in CRuby 4.0.9 (instance == class through BasicObject#==), so
  NEITHER the malformed-URIs example nor the underscore one registers —
  exactly matched. The RFC2396 parser itself stays unported (uri.rb
  header).

- Proc/Method object family (`43f114735`): 10 inventory names closed
  (Method/UM clone/dup "copies instance variables" ×4, Proc#dup/clone's
  initialize_clone/initialize_dup hooks, subclass copies, singleton-class
  copy, frozen-status ×3, Proc#inspect-alias) + ~60 previously-filtered
  names un-filtered as now-passing (Proc.new-subclass ×5, Proc.allocate,
  the Proc#==/#eql? pairs, the Proc#to_s/#inspect format ×20, Method ==
  /eql?/hash — some already closed by the earlier equality/
  original_name commits, refiled here); 6 "copies the finalizer" names
  newly FILTERED (ObjectSpace.define_finalizer + GC-at-exit finalization
  not ported — the spec shells out through ruby_exe); filters net −75
  lines. Proc is a JS function, so: subclass .new builds a wrapper over
  the block stamped `$$class` + `Object.setPrototypeOf(copy,
  klass.$$prototype)` (subclass methods are off a function literal's
  chain otherwise — that's how the initialize_dup-hook specs see the
  hook), binds the block at .new (JRUBY-5261: an initialize without
  'super' still answers a callable), and `Opal.send(proc, "initialize",
  args, block)` runs the user init; `Proc.allocate` raises the CRuby
  TypeError. dup/clone share a `$proc_copy` helper carrying
  lambda/arity/parameters/$s/$brk/$ret and the body's `length` — the
  own function `length` is NOT writable (strict assignment threw;
  Object.defineProperty; curry reads self.length). Proc#==/eql? =
  original-body identity through `$$original_proc` (dup == original).
  Proc#to_s/#inspect = '#<Proc:0x<hex> file:line (lambda)>' BINARY-tagged
  (.b), Symbol procs glue '(&:name)' after the hex (stamp `$$desc` in
  String#to_proc); Method#to_proc's proc has no $$source_location so the
  file part drops — matches CRuby 4.0.9 (probe). freeze had TWO function
  bugs: Kernel#freeze skipped typeof 'function' (frozen? answered false
  after freeze — the spec pin), and Opal.freeze's Object.seal made
  later `self.$$p = block` in Proc#call a strict TypeError — pre-declare
  the $$p slot. Opal ivars are plain property names ('alpha' not
  '@alpha'): Method/UnboundMethod#instance_variables filter the
  internals out. Refiling trap repeat: `Proc#==` name-substring matching
  also eats the `Proc#===` lines — match exactly. spec/opal/core/
  language/string_spec.rb's interpolation pin updated to the CRuby
  to_s shape (its old regex pinned Opal's former format).

- super_method family (`0c9402878`): the 10 filtered Method/UM
  super_method names closed (inventory-neutral: they were filtered out of
  the 550). The walk starts strictly after the *definition's position* in
  the chain; for an alias entry CRuby shares the original definition, so
  the start is the aliased body's home under the original slot name
  (fixture: C's `alias_method :meow, :derp` over private B/A `derp` →
  owner A — the A-not-B subtlety), which required stamping
  `$$source_name` on the wrapper in Opal.alias; `undef`'d parents answer
  nil through the `$$stub` skip. Trap cost two cycles: a JS array can't
  be `[]`-indexed inside `#{}` and body-local JS names inside `#{}`
  parse as Ruby sends — construct with `Opal.Method.$new(...)` in JS.

- source_location family (`3ce561fdb`): closed 7 filtered names (Method/UM
  eval-with-line ×2, `respond_to_missing?`-generated → nil, Proc
  returns-an-Array / sets-the-last / same-line / multiline / detached /
  proc-ified-core / same-value / to_s file-and-line ×4 stayed or became
  green; filters net −7 lines). The 3 "sets the first value" names stay
  FILTERED with rationale: they expect `File.realpath` of a
  require_relative'd fixture — CRuby's load name for that file IS its
  absolute path and the stamp is the load name; Opal normalizes every load
  name to the requirable name, so stamping realpath would split it from
  `__FILE__` and break Proc#to_s/proc-same-line pins (their regexes absorb
  only the address token — an absolute path cannot match). Probes: blocks
  DO get `$$source_location` — def.mjs's iter path stamps blockopts under
  `--enable-source-location`; `__OPAL_COMPILER_CONFIG__` now carries
  `enable_source_location` (eval'd defs get stamped); Kernel#eval pads the
  string with `"\n" * (line - 1)` since the compiler takes no line offset;
  Method/UM `source_location` lost the `['(eval)', 0]` fallback (→ nil);
  `Method#to_proc` copies the method's stamp but skips the
  `<internal:`/`<js:` tag (CRuby's C builtins answer nil there — closes
  "returns nil for a core method that has been proc-ified" with no filter).
  Re-file trap hit again: a dir run with only SOME lines stripped cannot
  classify the still-filtered lines — the first rebuild wrongly dropped 62
  lines; the correct move was HEAD-minus-source_location-lines + the 3
  realpath lines back with new rationale.

- Binding family (`e48c672bd`): inventory 550 → 545, 0 new. Closed
  clone/dup "copies instance variables" ×2 (Binding#instance_variables
  filters the six internal ivars — @jseval/@scope_variables/@receiver/
  @source_location/@implicit_parameters/@irb_vars — the `binding_ivars`
  class-body helper mirroring `method_ivars`; CRuby keeps these as
  C-struct slots) and the eval'd-line `Binding#source_location` line was
  closed by the padding fix from the previous entry (stale filter line
  removed). 4 lines added: the finalizer ×2 (the unported GC-at-exit
  family again) + dup "list is distinct" (same model gap as the already-
  filtered new-variable cluster — binding-eval declares new locals inside
  the evaluated program; `local_variable_set` of an unknown name leaks a
  GLOBAL via sloppy direct eval, making the whole cluster order-dependent:
  bind-runs with different filter sets show different survivors — judge
  these names in the matrix order only). "local_variable_get gets a local
  variable defined using eval()" flipped pass/fail between the two
  PATTERN orders; line restored with the model-gap rationale.

- Struct family (`df5271f5b`): 545 → 533, 0 new. Twelve names closed
  (frozen writers/[]=, deconstruct_keys ×3, initialize empty-kwargs, to_h
  block pair, Struct.new no-args, subclass-constant namespace, subclass
  empty-kwargs, members/keyword_init? respond_to? pair) plus the whole
  stale filter body refiled: spec/filters/bugs/struct.rb 22 → 2 lines
  (only the Chromium fails_badly hash pair kept), one line closed in
  bugs/ruby-32.rb ("on subclasses accepts keyword arguments"), the
  unsupported/struct.rb pair stays (Symbol≡String: :Foo-symbol vs
  "Foo"-string indistinguishable). Key moves: members/keyword_init? onto
  the product singleton (JS field $$struct_members copied in inherited —
  the old @members aliased the parent array); Struct#deconstruct_keys
  moved from pattern_matching/base.rb (its approximation loaded AFTER
  struct.rb and silently overwrote any fix — the debug-marker trick
  caught it: DBG never printed while base.rb's method ran) with CRuby's
  walk + key-length precheck; initialize(*args, **kwargs) with the CRuby
  3.4+ name-init for kwargs-only calls, decided by key shape because
  Opal's argument mechanism delivers a positional trailing Hash through
  the same kwargs slot (the dig fixture `@klass.new(@klass.new({b: ..}))`
  pins the positional spelling); Struct.new(**rest) pushes leftover
  kwargs to the members; duplicate-member ArgumentError; to_h blocks
  called with two args (|*args| blocks must see [k, v] — yield1 always
  passes one value, so call the proc directly); values_at rewritten to
  CRuby's cursor (IndexError vs Range-nil-padding vs RangeError naming
  the range); dig by index. Traps re-hit: interpolations naming xstring
  body-local JS vars need backticks (`#{`elem`}`), and a multiline %x{}
  cannot be an if/elsif branch value (restructured dig).

- Enumerator/Enumerable/Lazy family (`53a6a623b`, `5ac08dbc4`,
  `1d9e637a7`, `1538c7baf`): 533 → 493, 41 names fixed, 0 true new
  (the one "new" name, `Process.wait2 returns...`, is the sentinel-shell
  timing flake — see the candidates note). Enumerable's consumers pack
  each source yield as ONE entry through `Opal.enum_entry` (CRuby's
  rb_enum_values_pack at its single-VALUE iterators): zero yields → nil,
  one → itself, several → Array copy; the raw-yield exceptions follow
  CRuby's block-binding consumers (map/collect, collect_concat,
  count-with-block, take_while/drop_while tests). grep/grep_v split from
  ===: a Regexp pattern matches through `exec` directly and only the
  block walk records `$~` (match or nil — nil for failures AND for
  non-string elements), the no-block walk leaves `$~` alone; Regexp#===
  itself keeps CRuby's recording — `case arch when /re/` bodies read
  `$1`, and rubygems/platform boots on exactly that (a non-recording
  === crashes exe/ruby/exe/gem at boot, invisible to drill probes since
  only the bundles boot corelib compiled-in). Enumerator: the Ruby 4.0
  block-only constructor, the size coercion model (callables and
  Infinity pass, to_int over the rest), `Enumerator::Product` as new
  corelib/enumerator/product.rb, `#each` answers self with unpacked
  block-arity values, `#each_with_index` answers the walk's result,
  uninitialized Enumerator/Chain inspects, Yielder#yield never answers
  JS undefined. Lazy reworked onto the same packing at the stage yield
  (`lazy_pack_values`), with per-walk state on the stage
  (`$$reset_walk`/`$$flush_w` — a buffered chunk group flushes only when
  the source ends on its own, a take/first StopLazyError stop drops it),
  take stopping after handing the last value over, `take(0)` wrapping an
  empty Enumerator, a `Dispatcher` behind `to_enum` over lazy chains
  (CRuby's to_enum(:map) identity / to_enum(:select) all /
  to_enum(:take,1) empty), and peek_values over `take(cursor+1).force`.
  Enumerable#chain, the #cycle size model, chunk/chain walks, and the
  Range Integer→Float/Infinity-end walk ride along; Array#zip names the
  type it cannot walk. Scores: enumerator/lazy 200/0, enumerator 147/0,
  enumerable 525/0, regexp 171/0, method 175/0, delegate 55/0. Filter
  files: bugs/enumerator.rb 161 → 8 lines (six feed — no
  Fiber-suspended walk — plus two ArithmeticSequence new/allocate —
  Opal classes always carry them), bugs/enumerable.rb 33 → 8; the
  SimpleDelegator marshal line moves to bugs/delegate.rb beside its two
  sibling `Delegator#==/!=` overflows with the root cause:
  `String#equal?` is the aliased === (primitive Strings have no object
  identity), so Delegator#=='s `obj.equal?(self)` takes String#=='s
  to_str back-comparison through the delegator and the pair recurses.
  That dead end costs a cycle to retrace: replacing the alias with a
  JS-identity `equal?` fixes delegate+marshal but fails the two Method
  names whose `receiver.equal?` compares boxed String literals — the
  same identity gap, filtered, not fixed.

- Backtrace frame-format family (`3c367b75c`, `3de530183`): 493 → 490,
  3 unfiltered names fixed (`Exception#backtrace contains lines of the
  same format`, both `Exception#set_backtrace ...backtrace locations...`
  — the third delta is the Process.wait2 flake cycling green), 0 new;
  25 filter lines dropped (Exception#== ×5, the Exception#backtrace
  capture/include/nil names, backtrace_locations ×2, `#exception` into
  $!, full_message frame-format ×3, SystemCallError#backtrace nil, the
  two dup-backtrace names, Kernel#caller nil-length + String-instances,
  Kernel#warn uplevel prepends ×2, Predefined $@ locations). Frames are
  now `path:line:in 'label'` (column dropped, single quotes):
  `correct_backtrace` parses Chromium/V8 `at` lines AND source-map-
  support's pre-rendered `from file:line:col:in \`name'` form (drill
  installs prepareStackTrace, so `.stack` reads arrive source-mapped —
  pass-through made the formatter unreachable and left old-shape frames),
  drops the runtime machinery + Kernel#raise/fail/caller defs, and
  qualifies corelib method names via a file→class map (`Kernel#tap`).
  CRuby's nil-until-raised model: Kernel#raise stamps `$$bt_live`
  (copied on dup/clone), `backtrace`/`backtrace_locations` fill lazily
  from the raise's captured stack, and the two slots follow CRuby's
  split (String set_backtrace leaves Locations nil; a Locations argument
  fills both, as a COPY — the specs keep reading the array they passed);
  resets use `delete` because Exception ivars reach Marshal.dump.
  `Exception#==` = class+message+backtrace. `caller` cuts its own def
  frame plus the splat-dispatch helper frame from the RAW stack lines —
  under drill that helper mis-maps to `kernel.rb:<def line>:in 'send2'`,
  invisible to name-based hiding — and start/length count over the
  visible list, which fixed caller's beginless/endless Range examples
  mid-flight (they regressed when the list shape changed; watch for the
  pair failing together). Fatal trap found here (pre-existing since
  e5918b870): a bare `raise` outside a rescue re-threw `$!` even as
  popped-empty JS undefined — every `begin; raise; rescue; end` drill
  died as `Cannot read properties of undefined (reading 'toString')`
  through $uncaught_exception; hidden entirely by source-map-support's
  printer, diagnosed with a temporary stderr write in $uncaught_exception.
  Residue kept filtered/known: dispatch/block labels (`yieldX`, `send2`,
  `Opal.modules.x`) where CRuby shows `Array#each`/`block in ...` —
  compiled-function naming would close the two language `does not
  introduce extra backtrace entries` names, caller's offset/at_exit and
  public_send names; Symbol≡String keeps the set_backtrace TypeError
  pair; the unqualified user-method label keeps `Kernel#raise re-raises
  ... cleaned backtrace`.

- Date/DateTime family closed (`e2b1b5804`, `ae82bb14c`, `95d63b0e3`):
  490 → 462, 28 names fixed (the whole library/{date,datetime} family
  bar 5 filtered lines, 3 IO-pipe names, 1 cross-file artifact), **0
  new** (`tmp/fourprobe/full74_all.log`); date 330/0 (3 filtered),
  datetime 194/0 (2 filtered); mspec_opal 1658/0 with 13 new pins in
  `spec/opal/stdlib/date_strptime_spec.rb`; TZ-variant legs
  (America/Los_Angeles, Pacific/Chatham) 0-failure; lint + baked-index
  green. `stdlib/date.rb` gained the JD core as class-body x-string
  `Opal.dateJd`: a faithful port of ext/date's `date_strptime.c` scanner
  (probe8: 63 strptime cases matching CRuby 4.0.9 apart from the
  `#inspect` shape), CRuby's `rt_complete_frags` 11-group completion
  table and the `%U`/`%W` weeknum arms; `Date._parse_rules` answers a
  Ruby fragment Hash that `_frag_to_jd` validates, so invalid civil
  parts raise `Date::Error` where the old JS `new Date()` consumer
  rolled over (that fixed the `_iso8601`/`commercial`/`valid_*` side of
  the family for free). `DateTime.parse` = fragment pipeline +
  ISO-datetime regex + clock/zone regexes + head-split retry +
  `rfc2822` fallback (`_rfc2822` now answers the zone *offset* in the
  fragments, named zones through the RFC table). `_dt_new` ports
  CRuby's argc-aware `num2int_with_frac`: Rational slot args split
  Ruby-side (exact `[num,den]` at the slot's SECOND scale —
  `%N/%9N/%12N` keep ns), day/month-scale slots keep their Double
  fraction for the invalid-fraction guard, Float fractions sum at
  whole-µs resolution. ajd differences decompose through
  `_ajd_day`/`_ajd_secs_of_day`/`_ajd_usecs` (corelib's Integer+Rational
  past 2**53 answers double-rationalized garbage). Fractional `Date.jd`
  rides a `df` field: `jd` answers the day number, `<=>`/`-`/`ajd` the
  fraction. Also `corelib/io`: CRuby 4 removed the `'|'` pipe-open
  prefix — the guards in `common_read`/`common_write` are gone, which
  fixed the three pipe names AND the escaping NotImplementedError that
  had been contaminating a neighbouring Exception spec.
  Residue kept filtered (5 lines): the Symbol≡String
  `deconstruct_keys` pair per class, and the MONTHNAMES-freeze probe
  dying in String#<< before it can raise FrozenError.
- ARGF family closed (`e8a98a9ff`): initialize wraps $stdin only when
  `args.length` is empty (the respond_to?-alone gate hijacked the mock
  specs), each_line/readlines pass the argument verbatim through to
  $stdin, `to_a` is a real alias of readlines, and read_nonblock
  answers '' once at a mid-stream EOF before advancing (CRuby's ARGFio
  split) plus the CRuby ArgumentError for a non-true/false `exception:`.
  `IO#read_nonblock` gained the shared `_check_exception_kwarg`. Filter
  file refiled 31 -> 20 lines; PATTERN leg 147/0. Six inventory names
  gone.
- Dir family closed (`b1662dd86`): each/each_child rewind (repeated
  calls answer the same list); fileno says IOError 'closed directory';
  close on a shared/already-closed DIR* raises Errno::EBADF('closedir')
  — `Dir.for_fd` now shares the seam `dirp` through the new
  `platform.dir_dup` (position AND close are one object, like CRuby's
  dup'd fd). `platform.dir_path` resolves real fds through fstatSync +
  /proc/self/fd with CRuby's EBADF/ENOTDIR('fchdir') answers, and
  Dir.fchdir is path-based through platform.chdir (block form restores
  the cwd and answers the block's value). Dir.glob/Dir.[] tag entries
  with the pattern's encoding. Leg 325/0; 5 rationale'd filter lines
  (chdir-through-unlinked is node's path-chdir limit, the two
  CompatibilityError names the encoding model gap). 10 inventory names
  gone.
- String family closed (`1b8ffe3e6`): boxed mutable strings land —
  `<<`/`concat`/`clear` (the `Opal.string_append` guard body: frozen
  guards, codepoint Integer args, to_str coercion,
  Encoding.compatible?), carried by an own `$$chars` character slot
  that the overridden valueOf/toString read (natives captured first;
  valueOf must answer a PRIMITIVE — the compiler's
  `switch (x.valueOf())` for case/when compares with ===, and the
  boxed answer silently missed every when and killed mspec's boot).
  Also: the signed-long RangeError for String#[]/byteslice index/length
  ('bignum too big to convert into long', Infinity exempt because
  String#index slices with [offset, Infinity]), paragraph-mode chomp:
  drops the whole separator group, String#dedup a real alias of -@,
  and the unsupported.rb next!/succ! stub pair a real alias. 21
  inventory names gone and the String#<< stub had gated 219 matrix
  failure messages overall (the IO#puts ScratchPad cluster among them);
  leg 1617/0, filter file 212 -> 186 lines with per-line rationale (the
  dummy UTF-16/7 sextet, the CompatibilityError trio and the +@
  literal-marker name join as encoding/frozen model gaps).
- IO family closed (commit `1c1fc6bff`): the buffered-write emulation lands.
  `IO#write` queues strings on the `write_pending` ivar without moving
  `pos`; CRuby's stdio flush boundaries deliver them — the read family
  (do_sysread/plain read/gets/getbyte/getc), `pread`, the `pos` reader
  itself (CRuby's io_flush_sync — why `pos` reads 15 after a buffered
  write + copy_stream), `pos=`, seek/sysseek, rewind, `sync=`, `fsync`,
  close, the queue tail (boot.js `io_flush_at_queue_tail`),
  run_end_procs_and_exit (misc.rb) and await.rb's async `Kernel#exit`
  (the exe/up path — its `--help` banner vanished until it flushed too).
  CRuby's stdio flushes when the buffer FILLS: auto-flush past 64KB
  (`pending_bytes`) — before it the infinitely-looping popen child
  buffered in-process and OOM-died at 76 s instead of maxBuffer-dying.
  syswrite only WARNS — it neither flushes nor clears the pending
  buffer (the buffer lands after the syswrite bytes: "BBBAAAe CONTENT");
  only a failed direct write clears (purge_failed). copy_stream flushes
  the destination IO's buffer before its unbuffered chunks. Single-arg
  `write` skips the mode check (`f.write("")` answers 0 on read-only AND
  closed streams); 2+ args check up front. Emulated pipes mirror the OS
  (capacity 65536, EPIPE once the peer closes, O_NONBLOCK short writes,
  blocking-full EAGAIN); `IO.pipe` ends default sync+nonblock — gated on
  `fd > 2`, since `io_open` marks a non-tty std stream "pipe" too. The
  fatal trap: the `flush_pending` re-entry guard (syswrite's sync tail
  -> fsync -> flush) must read `io.flushing === true` — the finally
  clears the marker to Opal nil, TRUTHY in JS, and the plain guard
  silently no-oped every flush after the first: output gone from
  statement 2 on, exit code 0. Also: ioctl raises ENOTTY off-tty,
  reopen goes through `to_io`/`to_path`, write_nonblock/read_nonblock
  are native corelib (io/nonblock.rb keeps the accessors), the popen
  argv0-rename form execs through `exec -a`, mode-'r' spawnSyncs under
  the 15 s guard and a killed child's null status must reach `$?`
  (Status with nil exitstatus). exe/up's log file gets `sync = true`
  like CRuby's LogDevice. Errno classes are now one-per-number: the
  `error/errno.rb` table memoizes by errno, so `EWOULDBLOCK` is the same
  class object as `EAGAIN` (and `ENOTSUP`/`EOPNOTSUPP` likewise); the
  `IO::WaitReadable`/`WaitWritable` markers move off `Errno::EAGAIN` onto
  the per-errno uclasses `IO::EAGAINWaitReadable`/`WaitWritable` (the
  EWOULDBLOCK spellings name the same objects), which is what a
  would-block read/write raises across io.rb, the node Pipe/SpawnPipe
  seams and net/http/server's hijack reads. IO leg 1377/0; filter file
  247 -> 72 lines (69 with per-line rationale). full81: 338 examples /
  335 names, **0 new** vs full78 (`tmp/fourprobe/full81_names.txt`), the
  11 names full78 introduced all retired: 6 Errno/IO::Wait* uclass names
  fixed, `Kernel#p flushes output if receiver is a File` fixed (rb_p
  flushes a File stdout), the two `Process.daemon raises ArgumentError`
  guards implemented ahead of the fork stub, and the Fiber-scheduler
  `Kernel#system` name plus the lazy-spawn `Process.wait2 WNOHANG` name
  filtered with rationale (exception.rb drops its two stale ENOTSUP
  lines). up suite 9/0 after the await.rb + logger-sync fixes; minitest
  green; all other suites green.
- File family closed (commit `bf53a1279`): the encoding-preservation sextet
  is fixed by tagging in `opal/corelib/file.rb` — `extname` keeps the
  basename's tag through the slice, `join` accumulates a plain JS string
  and tags once at the return (`+=` on a boxed string drops the tag),
  `split` tags both components, and realpath/realdirpath read the
  pathname's encoding *before* join boxes it away: realpath FORCES that
  tag on the answer even when the resolved bytes are not characters in
  it, while realdirpath keeps it only while the resolved bytes are ASCII
  (the "retains the encoding of the resolved path" spec). `File.new`
  with a block warns `File::new() does not take block; use
  File::open() instead` (file.rb needed the `gvars` helper for the
  io.rb-style $stderr write); `Stat#birthtime` raises NotImplementedError
  'birthtime is unimplemented on this filesystem' where node's
  birthtimeMs answers 0 (/proc). ARGF#readchar/#readbyte now roll to the
  next named file on EOF like getc/gets do (CRuby raises only at the end
  of the whole stream), which retired the getc/readchar shared-example
  name. File leg 754/0, FileTest leg 101/0, argf leg 153/0;
  spec/filters/bugs/argf.rb 19 -> 13 lines (the two `read_nonblock with
  STDIN` names now pass on the IO family's Wait* uclasses, plus getc and
  to_i), spec/filters/bugs/file.rb keeps its 33 old lines + the new
  socket? line: a harvest shows 12 of them pass locally but they are
  Windows/macOS CI entries (their comments quote C:/ paths) and stay.
  FileTest.socket? is filtered — stdlib/socket.rb is a stub, UNIXServer
  belongs to the socket family. full82: 329 examples / 326 names,
  **0 new** vs full81 (`tmp/fourprobe/full82_names.txt`), 9 names
  retired — the 7 live File names fixed, `FileTest.socket?` filtered,
  and the argf harvest's 6 lines all name examples that were already
  filtered in full81 (the leg went 147/0 -> 153/0 as a bonus lift).
- ObjectSpace family closed (commit `aaf44ee33`): `opal/corelib/object_space.rb`
  rewritten. WeakMap keeps its own insertion-ordered entry list (JS WeakMaps
  are opaque): object keys and values ride in WeakRefs with per-side storage
  slots - an object key with a primitive value (`m[obj] = 1`) crashed the
  first attempt with 'WeakRef: invalid target' - and each walk sweeps
  entries whose key or value died. The alias pairs (length/size,
  each_pair/each, member?/key?/include?) are real `alias`es so Method#==
  holds; no-block each answers self when empty and raises LocalJumpError
  'no block given' (CRuby's message, not "(yield)"); 4.0's #inspect prints
  the live pairs through the JS inspect (entries may be BasicObjects, which
  have no #inspect). each_object walks runtime registries: boot.js keeps
  `Opal.all_modules` (a WeakRef per allocated class/module/singleton) and
  Class#allocate keeps per-class `$$live` WeakRef lists; a singleton-class
  argument walks the Opal.is_a chain (its attached class, descendants, and
  instance singletons - the model CRuby's rb_objspace walks). Two traps:
  every walk must snapshot the registry length, because an `is_a?` inside
  the walk's own block materializes virtual metaclasses into all_modules,
  and those virtual metas - plus the metas boot.js eagerly inherits onto
  subclasses of meta-carrying classes - are marked `$$hidden_meta` (the
  is_a-depth flag around get_singleton_class in runtime/class.rb) and
  skipped by every walk; unmarked they break "does not walk hidden
  metaclasses" (an anonymous meta-of-meta's inspect nests the attached
  singleton's). Finalizers follow CRuby's table, not FinalizationRegistry
  (whose callback may never run): entries hold targets strongly until
  exit, dedupe callables by == and answer the stored [0, callable], and
  `Opal.run_finalizers` sweeps after the at_exit blocks in BOTH exit paths
  (misc.rb's run_end_procs_and_exit and await.rb's Kernel#exit); the sweep
  drains the list so finalizers defined by a running finalizer also run,
  reports a dying finalizer's exception - even the SystemExit of an exit
  called inside one - as 'warning: Exception in finalizer' on
  process.stderr (Kernel#warn's buffer is not flushed at exit) and
  carries on; undefine_finalizer raises FrozenError on frozen objects and
  keeps their finalizers. _id2ref keeps an id -> WeakRef back-ref table
  (boot.js id_register from Opal.id/basic_object __id__, number_id_back for
  big Integers, nil registered at boot, ids: booleans 0/2, nil 4, small
  Integers 2n+1, objects even from 6) and warns CRuby 4.0's deprecation
  text. Stays filtered (5 lines): the two proc/block finalizer-reference
  warnings (JS closures cannot be walked - the bound-Method receiver check
  passes), :blah as finalizer target (Symbol==String), Proc#binding eval
  and the thread-local each_object. Leg 47/0 + weakmap leg 24/0; filter
  file 67 -> 5 fail lines. full83: 317 examples / 314 names, **0 new** vs
  full82 (`tmp/fourprobe/full82_names.txt`), 12 names retired - all live
  ObjectSpace/WeakMap failures the old 67-line filter block left unfiltered
  (the three #delete lines, the two alias-identity pairs, the frozen-
  undefine pair, the dedup/returns lines and the deprecated _id2ref
  warning).
- Reserved-word keyword arguments in Binding (commit `762ed4fe2`): the 14
"Ruby's reserved keywords keyword 'X' can be used a keyword parameter
name" names (break/case/class/do/else/false/for/if/in/return/super/true/
while/yield - exactly the Ruby keywords that are JS reserved words; the
other keywords passed already). The def parses and compiles fine - the
slot is renamed (`def m(if:)` -> `if$` via finish()/fixVarName) - the
gap was `binding.local_variable_get(:if)`: Binding#local_variable_get
js_evals the bare name, and eval("if") is a JS SyntaxError the rescue
reported as NameError. Fix: the compiler now records a Ruby-name ->
JS-slot map on the def scope (ScopeNode.kwargRenames, set by
ExtractKwarg/ExtractKwoptarg when name != argName), the `binding`
special form emits it as Binding.$new's 6th positional arg (merged up
the iter chain through kwargRenamesChain, so a block inside the def
works), and corelib/binding.rb passes local_variable_get/
local_variable_set through the $kwarg_slot helper. Eval'd code still
cannot see any kwarg (kwargs are never in scope_variables - the
general eval gap, left alone). Dedup parity checked: `def m(a, a: 1)`
is a SyntaxError in CRuby 4.0.9 too. reserved_keywords leg 287/0;
binding core leg 80/0; compiler suite green. full84: 303 failures / 300
names, **0 new** vs full83 (`tmp/fourprobe/full83_names.txt`), exactly the
14 names retired.
- SystemCallError/Errno + SyntaxError#path (commit `99d76b2f0`):
`opal/corelib/error/errno.rb` rebuilt to CRuby's model. The table is now
CRuby 4.0.9's full Linux Errno set (158 constants, 132 numbers, the
strerror strings taken from CRuby probes; BSD/Mach names answer 0 here)
with one class per NUMBER - the first name defines the class, aliases
become constants for it - and each class keeps its number as the
`Errno` constant (Errno::EINVAL::Errno == 22, which the specs read).
`Opal.errno_classes`/`Opal.errno_msgs` feed the constructor: messages
compose at construction ("<strerror> @ <loc> - <mesg>", "Unknown error
N", nil errno -> "unknown error"), SystemCallError.new redirects to the
Errno class its errno names, a lone Integer argument is the errno only
on the base class (on an Errno class the 2nd arg is the location), and
coercion follows CRuby's NUM2INT/to_str shapes (Float truncates, a
zero-imagined Complex reduces, the RangeError/TypeError/ArgumentError
messages match). Trap family: methods reading an ivar get
`$proto.<ivar> = nil` from the compiler, so a raw-JS read of self.errno
answers Opal nil never undefined (track presence in a local); class-
level plain properties do not ride class objects' JS prototype chain,
so a subclass's errno number needs a $$super walk ($sce_class_errno);
primitives carry $$stub functions on their prototypes for methods they
lack (5["$to_str"] is truthy and calling it raises NoMethodError -
guard !v["$to_str"].$$stub); and construction must dispatch through
the object's own $initialize for the "can be subclassed" specs.
SyntaxError#path: attr_reader on ::SyntaxError, set from the JS
compiler error's .file in stdlib/opal-parser.rb's compile catch (the
ivar is the plain JS property `path`). The fixture-path example stays
filtered: the mspec runner's -s pre-skip of
ruby/core/exception/fixtures/syntax_error turns its require_relative
into a no-op answering true. exception leg 211/3 (the two pre-existing
frozen names); io leg 1377/0. Filters: exception.rb -15 lines (one
re-added with the Symbol==String rationale). full85: 21664 examples /
297 failures / 294 names, **0 new** vs full84
(`tmp/fourprobe/full84_names.txt`), exactly the 6 names retired.
- Hash compare_by_identity/constructor family (commit `872ebef7c`): 25
inventory names, 23 fixed, 2 filtered as model gaps.
`opal/corelib/hash.rb` + `opal/runtime/hash.rb`: the compare_by_identity
flag follows CRuby's carry rules - `Opal.hash_clone` (dup/clone/to_h/
merge/ruby2_keywords_hash copies) carries it, compact carries it plus
the default value/proc, select/reject/slice/transform_values/except
carry the flag only, transform_keys does NOT carry it (CRuby's split),
and `replace` transfers the argument's flag (dropping self's) before
the puts. `==`/eql? answer false on a flag mismatch only for non-empty
hashes (two empty hashes are equal regardless of the flag).
`Hash.[]` element errors use CRuby's messages ("wrong element type X at
N (expected array)", "invalid number of elements (N for 1..2)").
`Hash.new` takes the capacity: keyword (ignored; the argument default
stays `undefined`-free via a capacity-key scan of the trailing hash) -
trailing kwargs and a positional Hash literal reach Opal's initialize
identically, so CRuby's unknown-keyword raise is unmatchable and the
example is filtered (the "not arrays" `Hash.[]` name joins as the
Symbol==String residue: "String" where CRuby says "Symbol").
`Opal.hash_rehash` rebuilt to CRuby's model: entries walk in insertion
order, a collided group keeps the FIRST key object and the LAST value
(the survivor keeps its Map slot and position) - Opal used to keep the
newest key. `to_h` with a block calls it with (k, v) as two arguments
(Hash#each's wrapped pair shows up as [[k, v]] to |*args|), then the
collected array runs Array#to_h's element checks. hash leg 528/0;
enumerable 525/0, set 162/0, struct 163/0. full86: 21662 examples /
272 failures / 269 names, **0 new** vs full85
(`tmp/fourprobe/full85_names.txt`), exactly the 25 family names retired.
- Array#join encoding + $, warning family (commit `7aa8ecc79`): 4 inventory
names, all fixed. `opal/corelib/array.rb`: join now folds the parts'
encodings the way CRuby's append-chain does (Encoding.compatible?
rules): the first tagged part starts the accumulator's tag, an
ASCII-only part never changes it (two 7-bit parts keep the first's -
the asymmetric US-ASCII-vs-UTF-8 answer the "first encoding" example
pins), a non-ASCII part takes over its tag, and two non-ASCII parts in
different encodings raise Encoding::CompatibilityError (CRuby names
BINARY as "BINARY (ASCII-8BIT)", Opal as "ASCII-8BIT" - the spec only pins
EncodingError); the separator
joins the fold only between elements; numbers never move it; the empty
Array answers a US-ASCII-tagged string (lazily fetched, boot-safe, as
every Encoding touch in corelib must be); the fold's tag is applied
with Opal.str unless it is UTF-8. Join with $, set (zero-arg and join(nil))
warns 'warning: $, is set to non-nil value' through Kernel#warn
(gated only by $VERBOSE-nil, like the io/file "does not take block"
warnings - CRuby gates it on the :deprecated category, which only
mspec's -w-enabled process enables), and the nested to_ary recursion
gets the resolved separator (CRuby's C join_wsep passes it through:
one lookup, one warning) 1189/16 (all 16 leg names pre-existing
in the inventory: the #hash small-array-limit family x12, assoc/rassoc
to_ary x2, cycle size, index alias - future candidates). full87: 21662 examples / 269 failures / 266 names, **0 real new** vs
full86 (`tmp/fourprobe/full86_names.txt`) - the single new name,
"Process.wait2 returns the pid and status of child process", passes
isolated (the spawn sentinel's 300 ms peek probe flakes under matrix
load) - and exactly the 4 join names retired.
- Array small-array set-operations family (commit `0a7405dc6`): 16
inventory names (12 hash-limit + assoc/rassoc to_ary + cycle size +
index alias), all fixed, closing the Array family (leg 1189/0). CRuby
only hashes the set operations past size thresholds, pinned by probes:
union/`|` hash when the COMBINED length of all arrays (self included)
exceeds 16 - not per-array; `&`/intersection hash unless BOTH arrays
are within 16; `-`/difference hash only when BOTH exceed 16. Below
the threshold a linear scan never sends #hash: identity first, then
#eql? (the shared `ary_eql_scan` helper). The linear intersection
must mirror the hash path's hash-delete semantics: each element of
other matches at most one element of self AND the result dedups -
consumption alone answers [1,1] for `[1,1]&[1,1]`, dedup alone breaks
the eql?-stubbed [obj1,obj1,obj2,obj2]&[obj2]==[obj1] example.
union's small path walks all arrays (`self.uniq` would call #hash
under the limit). assoc/rassoc probe non-Array elements through
#to_ary ($coerce_to_or_nil - nil means not a candidate, a non-Array
answer is the TypeError) and return the converted array; real Arrays
never get to_ary sent. Array#index is now `alias index find_index`
(CRuby's Array owns find_index; the Method#== spec pins the shared
body - the enum_for label follows the called name). cycle's size
lambda answers 0 for an empty receiver with no count.
leg 1189/0; enumerable 525/0, enumerator 147/0, set 162/0, hash
528/0, struct 163/0. full88: 21662 examples / 252 failures / 249
names, **0 new** vs full87, exactly the 16 names retired (the full87
"Process.wait2" flake did not repeat).
- Kernel#__callee__/__method__ frame-model family (commit `8cb23a0df`):
12 inventory names, all fixed; the 6 remaining spellings ("is a private
method" x3, "is a public method" x3 for __callee__/__method__/__dir__)
sit in the Kernel-visibility family. Opal had compile-time literals
(scope.mid); CRuby reads the running method frame. The port now keeps
`Opal.current_method`: a def whose subtree reads the frame (bare
`__callee__` through blocks, a receiver-qualified call, or a send/eval
naming either reflection in a String/Symbol argument) is marked
reflective (def.mjs `subtreeNeedsFrame`; bare `__method__` marks
nothing - it stays the compile-time definition-site literal) and gets
a prologue/finally that stamps the slot with its own name (consuming
`Opal.pending_method` when an alias wrapper handed the call-site name
over: Opal.alias stamps `$$reflective_stamp` on the wrapper of a
reflective body, wrap_method_body publishes it per call) and restores
it on exit. Module#define_method's Proxy wrapper stamps the slot with
the define_method name (the block IS the method frame; blocks inside
it read the same stamp). Kernel gains the real readers (CRuby's are
private methods; send "__method__" dispatches to them - they read the
slot without restamping). The scope walk for `__method__` stops at
class/sclass/top boundaries where CRuby answers nil. Trap: CallNode
`arguments` is an ArgumentsNode object, not an array - a for-of over
it dies "object is not iterable".
kernel leg 1670/72 (all names pre-existing except the readline mock-
verify report variant - the mock failure itself is the full88-carried
"Kernel#readline calls ARGF.readline" name); method 175/0, unbound-
method 104/0, proc 215/2, module 677/19, eval 28/1 all pre-existing.
full89: 21662 examples / 240 failures / 237 names, **0 new** vs
full88, exactly the 12 frame-reflection names retired.

- Kernel#at_exit / process shutdown family (commits `adaecc023`, docs
`d91e8a0eb`): 8 inventory names closed (4 Kernel#at_exit, 1 END, the
full91 run surfaced 1 END-warn and 2 exit! fiber/thread names that were
re-filtered with fresh rationale). `opal/runtime/misc.rb`'s
`Opal.run_end_procs_and_exit(system_exit, uncaught)` now follows
CRuby's shutdown: handlers run with `$!` set to the uncaught exception
(x-string `%x{ $gvars['!'] = ... }` - `$!` is compiler read-only), the
walk precedes the report, a dying handler reports immediately and
leaves its exception in `$!` for later handlers (the `$gvars['!']`
assignment must land AFTER the begin/rescue: Opal's rescue epilogue
restores `$!` in its finally), a handler raise forces status 1, an
`exit N` overrides it, and `Opal.recorded_exit_status` carries the
uncaught 1 over the exes' trailing second `Kernel#exit` walk.
boot.js's `$uncaught_exception` reaches the same walk (report-once flag
`$$at_exit_reported`); `Opal.io_flush_at_queue_tail` and the walk now
flush $stderr as well as $stdout (Warning.warn writes through
`$gvars.stderr` - the buffered loss made the END probe's stderr answer
""). Two side fixes: IO.popen `err: [:child, :out]` merges at the fd
level (`/bin/sh -c "exec 2>&1"` in the SpawnPipe constructor - mspec's
`ruby_exe(..., args: "2>&1")` turns into exactly that option, and
spawnSync's Buffer join loses write order), and exe/ruby's compile
cache carries parser warnings through a `<entry>.warn` sidecar
captured by a temporary `Warning.warn` singleton swap (a cached
program never parses, so the END-in-method warning went silent on warm
entries; the options-merge shape cannot work because stdlib/opal-parser's
Opal::Compiler wrapper overwrites any caller `warning:` option).
exe/ruby's parse failure now names the exception class like CRuby's
report line. `$@` needed no work (already a `$gvars` accessor).
kernel leg 1671/68 (all names pre-existing visibility ones), process
115/0, exception 210/2 (pre-existing), io 1377/0 (popen err specs
pass), END 14/0. full91 surfaced the END-warn name (compile-cache
warning loss); full92: 21677 examples / 235 failures / 232 names,
**0 new** vs full91, exactly that name retired.

The Kernel functional-odds family (c43707592): removed the Kernel#=~
stub (CRuby 4 has no Object#=~ - respond_to?(:=~) false, the send raises
NoMethodError; NilClass got its own =~ answering nil; Kernel#!~ stays and
raises through the missing =~), so pathname.rb's `undef =~` went too
(CRuby 4's pathname has none). Kernel#proc stopped forcing
$$is_lambda=false, so proc(&lam) answers the very lambda. lambda(&obj)
became a compiler special form (call.mjs addSpecial fires on a bare
lambda with an *expression* BlockArgumentNode) calling Opal.lambda_amp:
the very proc for a lambda, to_proc conversion otherwise, CRuby's
"the lambda method requires a literal block" ArgumentError for plain
Procs; a bare `lambda` gets CRuby's ArgumentError from the method body
(the special form only rewrites the &-shape). Opal's Enumerable#to_proc
(Numeric reaches it through IO) answers self, so lambda_amp rejects
conversions that don't produce a callable, and the Integer/Float TypeError
message can only name Number (no printable Numeric split) - filtered.
Float gained hexadecimal floats (0xHEX[.HEX][pDEC-exp, Math.pow
overflow) and strict exception:/system's exception: bool validation;
Float's nil case differs from the spawn options: nil gets the
expected-true-or-false ArgumentError. global_variables names its answers
with the leading $ (the gvars table keeps it off the keys);
readline/readlines send ARGF; warn's category: goes through #to_sym.
Kernel#loop returns StopIteration#result: the Generator records the body
finished value (gen_end, breaker value too) and Enumerator#peek_values
raises the end-of-walk StopIteration through a Ruby-level helper
attaching @result (a generator's walk answers the generator itself, so
the end value rides the $$prototype-marked gen_end; a source-method walk
answers its each value). Module#include now mirrors onto the module
object's singleton (Opal.$append_features, only for non-class module
objects whose singleton lacks the module): CRuby's singleton inherits the
module, so `extend self` + later `include` reaches a.foo. Traps: the
# helpers: raise binding in a runtime-mode file reads the undefined
Opal.raise slot at boot - call Opal.$raise (the method slot) instead;
this.helper("x") only declares $x, the code must spell it; an inner
`#{x.$name()}` in an x-string parses $name as a global - backtick-wrap
the whole call; the $raise/$inspect helpers are simply NOT bound in
corelib/kernel.rb x-strings (add-stubs doesn't cover x-string bodies).
kernel leg 1672/55, nil 27/1 (pre-existing ^-alias name), proc 215/2,
enumerator 147/0, matchdata 164/0, lsp+gems green after the rebake +
exe rebuilds. full93: 21678 examples / 222 failures / 220 names, **0
true new** vs full92 (Process.wait2 = the known sentinel-shell flake),
13 names retired; the stale Kernel.global_variables filter line left and
the local_variables Symbol==String residue line went in.

The two functional Kernel.autoload names (97769760a): CRuby's
Kernel#autoload runs against the cref (Object at top level), so
Module#autoload/autoload? redirect self===Kernel to Object;
const_defined?(name, false) already answers pending autoload entries.
The satisfied-by-require example is UNFIXABLE - its Marshal-load line is
`Thread.new { ... }.value` - and carries a filter line now. mspec_opal
has its own order-dependent flake: spec/opal/core/kernel/puts_spec.rb
opens fd 123 and another shuffled-first file sometimes holds that fd
(EINVAL cluster, ~1 in 4 seeds; quiet at the pinned 67537). full94: 21677
examples / 219 failures / 217 names, **0 new** vs full93, the 2 autoload
names retired (and the wait2 flake absent this seed).

The assignment evaluation-order family (be89d9bf3): CRuby evaluates the
receiver, every argument expression and a constant path's parent exactly
once, left to right, *before* the RHS. The operator_assignment transform
grew cacheArgs (index/send targets; a splat ALWAYS caches and builds its
Array once - #to_a runs once, call sites re-splat the temp - KeywordHash
and ForwardingArguments excluded) and caches any non-pure receiver
(variables/literals/constant reads are "pure"); the const-path target
caches the parent (guard: ConstantPathNode parent can be nil for `::C`).
masgn hoists every target's receiver/index-args/path-parent into a
prelude emitted before the RHS temp assignment. `*a = *nil` compiles to
`[]` with NO method call (CRuby 4.0; the RHS arrives as ArrayNode
[SingleSplat(nil)] - check the element, not just a bare SplatNode), and
Opal.const_set (boot.js) raises Ruby TypeError '... is not a class/
module' for a non-module path base (a primitive cref otherwise crashed
JS-side after the value evaluated; the read-side guards already had this
shape). Single (non-masgn) `recv[...] =` assigns were already in order.
Six compiler_rewrites.json pairs whose naive desugaring re-evaluated
targets were dropped; two `already initialized constant` warning names
(compounded constants with &&= / op=) stay filtered - Opal warns nowhere
on constant re-assignment. full95: 21677 examples / 193 failures / 192
names, **0 new** vs full94, 25 names retired (4 more stale language.rb
filter lines removed after re-harvesting with the block emptied).

The `it`/Numbered-parameters Binding cluster (182ef14c1): CRuby keeps
implicit parameters in the frame but OFF the local-variable table -
binding.local_variables hides them, local_variable_get/set/defined?
raise NameError "numbered parameter '_1' is not a local variable" for
_N (get/defined? treat :it as undefined: raise/false, set(:it) is
accepted and must not rebind the it-param). The compiler flags the
it/_N descriptors implicitParam; trap: the inline-args node builder
(args.mjs `node()`) REBUILDS each descriptor ({name, argName} only) and
dropped the flag silently until it carried it. Binding.$new got a 7th
positional hidden-locals chain (inner scopes hide the enclosing block's
implicit params - CRuby probe). The eval() name is filtered: its
NameError comes from a compiled eval and the matrix runs without
opal-parser. full96: 21679 examples / 184 failures / 183 names,
**0 new** vs full95, 9 names retired.

The defined?-with-receiver cluster (624e280bf): when the method slot is
missing, defined?(recv.name) must run the respond_to?(:respond_to_missing?,
true) -> respond_to_missing?(name, false) protocol (CRuby eval.c
check_method_entry); Opal.defined_respond_to_p (opal/runtime/method.rb)
keeps the dispatch arity-faithful (the deprecated 1-param respond_to?
signature gets ONE argument plus the :deprecated-category warning, which
is off by default in CRuby 4.0.9 and Opal alike). defined.mjs traps: the
protocol runs ONLY when the slot is absent (the old `||` chain poisoned
the AND-chain), args need $truthy (JS 0 &&), CallWriteNode/IndexWriteNode
compile as name=/[]= sends, and the returned call code is the extracted
slot - called bare it lost the receiver under "use strict", which had
silently killed every evaluated defined? receiver-call AND had kept the
protected-method spec passing by accident (its true gap is the missing
visibility model, now filtered like the private line). full97: 21678
examples / 180 failures / 179 names, **0 new** vs full96, 4 names retired.

The BigDecimal family (542796ae4 + b13e798ef): the stdlib wrapper over
bignumber.js 2.1.4 got CRuby 4's to_s format parser ([sign][grouping]
[form] — engineering "0.DDDeNN" and fixed notation with ".0", digit
grouping left/right), precision_scale, sign in CRuby's ±1/±2/±3/0 range
with signed zero, to_i/to_int (FloatDomainError messages), to_r,
clone/eql?/to_int aliases, singleton `undef_method :new` (CRuby 4 killed
BigDecimal.new), Float ==/<=> through the shortest decimal TRUNCATED at
16 significant digits, negative-zero preservation in the constructor,
CRuby's Integer#coerce BigDecimal arm (both sides to Float), and a
BigMath.log via the atanh series with sqrt argument reduction under a
raised DECIMAL_PLACES (v2.1.4 has no ln; the core_spec pin tolerates
both ...856/...853 roundings — ours lands on ...853). x-string traps:
`new #{CONST}(x)` compiles to `new $$('CONST')(x)` — JS consumes the
interpolation's parens as the new-arguments and calls the class as a
function; bind a local first. bignumber.js keeps base-1e14 chunks in c
(digits come from toFixed()/sd()). rational.rb: the Complex coerce arm
(zero imag to_r, true Complex complexifies both), the TypeError else
(replacing the nil fall-through), and Rational#magnitude must alias
Rational#abs, not Numeric's (rational leg now clean). Two core_spec
names are model gaps, filtered with rationale: Opal float primitives
report class Number and whole floats report Integer, so the coerce
class pins fail, and Rational#coerce cannot tell 1.0 from 1. The
bigdecimal filter file refiled 203 -> 161 lines (42 stale retired via
the empty-block harvest). full98: 21695 examples / 164 failures / 164
names, **0 new** vs full97, 16 names retired; the one "new" name
("An exception occurred during: Mock.verify_count") is the full97/96
"unpacking splat does not call #to_a on nil" failure re-wrapped by the
harness under a different shuffle — isolated runs confirm identical
reasons on both trees.

The splat-vs-to_a pair and the NilClass#^ alias closed right after
(85c01befc + 9e0d1f225): Opal.to_a gained CRuby's vm_splat nil arm (nil
splats to the empty array with no #to_a dispatch, so a stubbed
NilClass#to_a is never asked - that retires the raw splat name and the
"Mock.verify_count" wrapper spelling together), and NilClass#^ became a
real alias of #| (the stub-pair shape again). full99: 21695 examples /
161 failures / 161 names, **0 new** vs full98, 3 names retired.

The class-definition TypeError family closed next: `class X`/`module X`
over a wrong-kind constant, a non-Module cref base, and the singleton
guards. The runtime now carries CRuby's definition stamps: the compiler
emits one file-level temp `$lf$` with the compiler's file name
(base.mjs `fileLocVar`) and passes it plus the literal line to
`$klass_def`/`$module_def`/`$const_set`, which record `['file', line]`
in `Opal.const_locations` keyed by qualified name (boot.js), so the
"X is not a class/module" TypeErrors gained the
"\npath:line: previous definition of X was here" line the specs pin.
`Opal.klass`/`Opal.module` also refuse a non-class/module cref base with
CRuby's inspect-labelled message instead of silently re-scoping to the
object's class, `Opal.klass` refuses
subclassing a singleton class ("can't make subclass of singleton class")
and names a non-Class superclass by class ("superclass must be an
instance of Class (given an instance of String)"); the extra String arm
in `get_singleton_class` was wrong - CRuby allows `class << "str"`
(non-frozen) - and is gone. spec/opal's bridged_classes_spec message
updated to CRuby's wording. Three language.rb filter lines retired as
stale. full100: 21698 examples / 156 failures / 156 names, **0 new**
vs full99, 5 names retired. Codegen cost: +42.5 kB on the corelib
corpus (+0.74%, inside the 1% codesize gate; per-site `['file', line]`
literals had cost +1.35%, the file-level temp pays for itself).

The keyword-argument family closed next (**nil rejection + nil-splat
expansion + the kwsplat-copy pins). The call sites now distinguish
keyword form from a positional Hash, which CRuby knows and Opal's
trailing-Hash model could not: KeywordHashNode arguments compile
through flagged factories `Opal.hash_new_kw`/`hash_new2_kw`, and a
`**h` kwsplat goes through `Opal.mark_kwargs` (which duplicates before
flagging, so a user Hash is never mistaken for keywords later). A def
or block declaring `**nil` gets a prologue guard (ArityCheckNode,
emitted even without -A, and the body shortcuts are skipped for it)
that raises ArgumentError 'no keywords accepted' before the arity
check. `Opal.kwsplat` gives Ruby 3.4's nil expansion: any nil value
under ** (literal or dynamic) expands to nothing in hash literals and
call arguments, before the to_hash conversion. Literal `**{}` is now
dropped from the argument list (CRuby counts no argument).
mark_kwargs's copy also retired the two "makes a copy" pins.
Five stale language.rb filter lines retired (the proc {|**nil|} quartet
and the def m(a, **nil) line). full102: 149 names, **0 new** vs
full101, 7 names retired; full103: 147 names, 0 new, 2 more nil-splat
names retired. New spec/opal/core/no_keywords_spec.rb pins the model.
Codesize: +4.8 kB (+0.08%).

The alias-pin family closed next (10 names): CRuby defines each pair from
ONE C function and the specs compare resolved UnboundMethod/Method
bodies, so only real aliases (shared through $$alias_of) pass. Float got
`alias === ==`, `inspect to_s`, `quo fdiv` plus a carried `to_i` and
`alias to_int to_i` (the bridged native Number prototype is off Float's
ancestor chain - which is also why Float.instance_method(:to_i) answered
NameError before). FalseClass#^ IS FalseClass#| in CRuby (true_xor is a
separate function) but primitive Method lookups resolve slots off
Boolean.prototype, where the TrueClass/FalseClass branch never sits, so
Boolean#^ keeps its receiver-aware body and its slot carries
$$alias_of = the | body, the way Opal.alias records one. Digest::Instance
#<< became `alias << update` (one C function in CRuby). full104: 137
names, **0 new** vs full103, exactly the 10 pins retired; the harvest
legs (core/float, core/false, core/true, core/integer, core/numeric,
library/digest incl. subdirs) show no collateral; the Integer alias
names stay filtered (same fix shape, different chain: Integer#next,
#=== and #inspect/#to_s resolve through Kernel/Comparable facades).

The for-expression family (5 names) closed with two compiler fixes. The
for-rewriter hoisted locals through BlockNode boundaries, so a variable
first assigned inside a proc/lambda inside a for body leaked into the
enclosing local_variables - CRuby's for leaks chain through nested for
bodies only, blocks start new scopes; the boundary set must include
LambdaNode (`-> { }` is a LambdaNode, not a BlockNode). And usingEval()
was gated on scope.isTop(), so bare caller-local names inside any block
of an eval'd program compiled to method calls - the rewrite's each-block
is exactly that position, which is what made `for ofor&.target in m`
(both safe-navigation specs) die inside eval. eval closes over the
caller's frame at every depth; the isVariableLike receiver gate already
protects Process.pid-style sends. New compiler.test.mjs specs pin both.
full105: 133 names, 5 for names retired; the single new name
`Process.wait2 returns the pid and status of child process` is the
documented sentinel-shell flake (3/3 isolated green, mspec_ruby that
run took 214s - load).

The block-autosplat-with-keywords family (12 filter lines + 2 unfiltered
block_spec names) closed on the "positional slots only" arity model. A
block whose params include keywords must NOT autosplat a yielded Array
across them, must never convert a positional tail Hash into keywords,
and its positional arity ignores the keyword parameters entirely. The
compiler stamps `$$expand_pos` (the positional slot count) into the
iter's blockopts so yield1_expanding/yieldX expand on positional slots,
not JS `length`; the trailing KeywordHashNode of a `yield k: 1` gets the
same `$$is_kwargs` kwmark the call path stamps (yield compiles through
callArguments, not expandArguments); blocks get the flag-aware soft
extract/ensure helpers (extract_kwargs_soft / ensure_kwargs_soft), so a
positional Hash landing in a kwargs slot is simply ignored instead of
raising CRuby's "expected kwargs"; and OpalCheckRequiredKwargs answers
CRuby's one-ArgumentError-naming-all-missing keywords in def order
("missing keywords: :b, :c"). The old hard ensure had been MASKING
positional arity errors: `lambda { |**| }` must raise on `.call(1)` and
the hard raise answered it by accident, so the arity checks had to move
first (maxArity = positional slots; a tail Hash is subtracted from
$arity when flagged - lambdas only count the flagged keyword form,
plain defs also accept an unflagged Hash tail because corelib's own JS
bridges hand their **opts tails over positionally - the
ruby2_keywords model gap). The END_spec family's 14 examples were the
collateral alarm: File.new(path, mode, perm, opts) is one of those
bridges and the flagged-tail subtraction was keyed on $$is_hash there,
turning the unflagged opts Hash into "expected -2 args". 12 filter lines
retired, the 2 "empty kwargs treated as if not passed" lines stay
(kwsplat-empty-tail gap), spec/opal/core/block_kwargs_spec.rb pins the
new semantics. full106: 130 names, **0 new** vs full105, 3 names off
(the 2 unfiltered block_spec targets; the wait2 flake stayed off this
sample); harvest legs (language/*, core/proc, core/method,
core/enumerator, core/hash) show no collateral, and the END/frozen
names that first appeared came from that arity regression, not the
matrix.

Two families closed in one harvest pass (full107: 120 names, **0 new** vs
full106; 10 inventory names retired plus 16 filter lines).

The `Ruby` module (10 names, `spec/ruby/core/builtin_constants`) is a
Ruby 4.0 feature Opal simply lacked: a top-level `Ruby` Module whose
VERSION/PATCHLEVEL/COPYRIGHT/DESCRIPTION/ENGINE/ENGINE_VERSION/PLATFORM/
RELEASE_DATE/REVISION constants are the very objects the `RUBY_*` globals
hold (`Ruby::VERSION.equal?(RUBY_VERSION)` is a ruby/spec pin, so assign
the same objects). It lands in `opal/corelib/constants.rb` right after
the globals. `Ruby::Box`, CRuby's tenth constant, has no spec in the
matrix selection (no spec/ruby/core/box in this revision) and is left
unimplemented.

The Module#attr + frozen-primitives family (16 filter lines): `attr`,
`attr_reader` and `attr_writer` answer CRuby's array of the names they
defined (attr_accessor interleaves reader,writer per name), and every
name now goes through module.rb's existing `ensure_symbol_or_string`
helper, which already carried CRuby's two TypeError messages - the
`attr_*` bodies were calling `$jsid(name)` raw, so a `to_str`-able object
defined a junk-named method and an uncoercible one raised nothing. That
helper needed a `typeof name === 'string'` fast path: a string primitive
has no `$$is_string` until corelib/string installs the bridge, so
without it corelib's own boot-time `attr_reader` asked for the String
constant and died in const_missing - and the boot failure presented as
`$uncaught_exception`'s own "Right-hand side of 'instanceof' is not an
object" (sed the built bundle's `if (error instanceof Opal.SystemExit)`
line to print the raw error to see what actually broke; a builder-built
`opal` bundle run under plain node reproduces it in seconds). The
message's missing closing ")" was a pre-existing typo, now fixed to
CRuby's "can't convert X to String (X#to_str gives Y)" - the class name
says Number for a primitive, the bridging model gap.
`Opal.deny_frozen_access` (opal/runtime/freeze.rb) now also treats JS
primitives as the always-frozen values CRuby says they are
(`typeof obj === 'boolean' || typeof obj === 'number'`, class named
through `Number.isInteger` for Integer/Float, nil rendered as "nil"): a
primitive carries no `$$frozen` flag, so `true.instance_variable_set`
and an attr writer defined on TrueClass died with a raw JS TypeError that
escapes every Ruby rescue. Strings stay out of that guard - Symbol is
String, so `:sym.instance_variable_set` cannot raise while the
mutable-string ivar specs stay filtered. The four
"applies current visibility to methods created" names stay (no
visibility model) and "Module#attr_accessor on immediates can read
through the accessor" stays (attr methods defined on `class Integer` do
not reach JS-number primitives, which dispatch through the bridged
Number prototype). spec/opal/core/frozen_primitives_spec.rb pins the
messages. Adding that file also surfaced a latent flake: mspec_opal's
`IO#puts` spec opened a bare `IO.new(123, 'w')` and assumed fd 123 was
free - another spec's pipe landing there answers EINVAL through io_open's
mode check, and ANY new spec/opal file reshuffles it. It now takes its
own `IO.pipe` pair (mspec_opal green on two seeds).

The Refinement API family (5 matrix names + 2 filter lines, full108: 116
names, **0 real new** vs full107 - the lone new name is the documented
`Process.wait2` sentinel-shell flake, 3/3 green isolated): CRuby refuses
a refinement *before* the feature hooks run - Module#include → TypeError
"Cannot include refinement", #prepend → "Cannot prepend refinement",
Object#extend → "Cannot extend object with refinement". Opal let all
three through, so a refinement joined a real class' ancestor chain: the
include_spec example poisoned `ModuleSpecs::Basic` for the whole run and
the refinement surfaced in `ModuleSpecs::Basic.included_modules` - one of
the "contamination" names FOUR.md had been carrying. Refinement instances
carry a `$$is_refinement` marker (on `$$prototype`, so it is `$$`-filtered
out of ivar and method walks) read by the three guards. Ruby 4.0 also
removed the Refinement#include / Refinement#prepend entry points
(TypeError "Refinement#include has been removed") and renamed
`refined_class` to `target` (the old reader is gone; the internal property
keeps the old spelling). The 14 `Refinement#import_methods` lines stay
filtered: those specs call the imported methods *inside* the refine block,
where CRuby activates the refinement lexically - Opal's refinement
machinery only activates through `using`, so `"x".foo` inside
`refine String do def foo; end; ... end` answers NoMethodError today. An
activation feature (compiler-side: the refine block's scope activates its
own refinement) is the gate on those 14 names plus the remaining
`Refinement#using`/`used_refinements` clusters.

Harvest note for the next pass: emptying `spec/filters/bugs/module.rb`
+ `refinement.rb` + `unsupported/module.rb` (214 lines) turns the leg
into 194 failure names, triaged as Module#const_source_location 35
(autoload source locations), the refinement model ~50
(Module#refine 17, Refinement#import_methods 14, Module#using 8,
Module.used_refinements 4, Module#refinements 3, Refinement#include/
prepend/target/refined_class), visibility-blocked ~20 (module_function 7,
private/protected toggles, private_method_defined & friends), attr/
define_method/undef_method/remove_const odds and ends ~20 (of which the
16 above retired), and the rest one-offs (Module#name memoization,
Module#to_s, undefined_instance_methods, method_defined, deprecate_constant
warnings).

Next harvest candidates (from the full108 inventory, 116 failure names,
biggest families):
Kernel visibility ~49 ("Kernel#X is a public method" names + respond_to?
and privacy names - needs a real visibility model; `private`/`protected`
are no-op stubs in unsupported.rb by design of this port),
Module#module_function 7 (the refinement-include leak that used to poison
`ModuleSpecs::Basic` is now closed, so the `Module#included_modules` name
is gone from the inventory),
the "warning about not used block argument" cluster 5,
the socket family (stdlib/socket.rb is a stub; behind it sit the
FileTest.socket? line just added and the File.socket?/Stat#ftype
socket lines in the platform filters).

Kernel#__callee__/__method__ needs more
than a model tweak: the compiler special-form must fall back to a
runtime read for define_method bodies (the name is not static), and
__callee__ must answer the *call-site* name through the alias wrapper
(the wrapper would have to hand its slot name to the shared body). The
residual Hash#inspect symbol-key names stay filtered: Symbol is String,
so no implementation can tell :a from "a". One leftover in the
NoMethodError family:
"uses a literal name when receiver is false" fails with "No behavior
expectation was found" only in the full-suite process (another spec file
leaks a `foo` onto FalseClass; identical reason at HEAD), so it belongs
to the cross-spec-contamination triage, not to this fix.
Unimplementable model gaps carry the remaining filter lines: the six
Enumerator#feed lines (no Fiber-suspended walk to feed), the two
Enumerator::ArithmeticSequence new/allocate lines (Opal classes always
carry them), the Delegator `equal?/==` recursion trio (String primitives
have no object identity — see the family bullet), and the enumerable
warning-text/1≡1.0/Symbol≡String eight. `Process.wait2 returns the pid
and status of child process` is a sentinel-shell timing flake, not a
family: 5/5 isolated passes, and it surfaces in ~8 of the historical
full runs under load (the 300 ms peek races); treat "new" names from
full-matrix runs through an isolated rerun before calling them
regressions.

## full111: 108 → 87 names — corelib odds-and-ends #2

Closed the "corelib odds-and-ends #2" family (21 names in/out, 0 new in
the full111 matrix): `Pathname#ascend` answers nil; `stdlib/time.rb` no
longer re-defines `Time#iso8601`/`xmlschema` over the correct corelib
formatters (the stdlib copies predate the corelib port and clobbered
them — 2 names); `Encoding#inspect` carries the alias in parentheses
(`#<Encoding:BINARY (ASCII-8BIT)>`), `Encoding.find` refuses
ASCII-incompatible names with CRuby's 'invalid encoding name (non
ASCII)', and `Encoding.locale_charmap` reads the boot locale once and
memoizes it (CRuby answers `nl_langinfo(CODESET)` captured at boot —
later `ENV['LC_ALL']=` assignments do not move it — 3 names fixed, 2
stale filter lines retired); `Kernel#respond_to?` answers false when the
`respond_to_missing?` hook itself is missing or a stub (4 names);
`FrozenError` names the receiver through `#inspect` with CRuby's `...`
fallback, and `Opal.defs` refuses singleton methods on a frozen receiver
*except* nil/true/false — CRuby answers `def nil.foo` the method (only
Integer/Symbol reach "can't define singleton"); `ENV.replace` sets the
pairs left-to-right and only drops the other names after every pair
succeeded (CRuby keeps the prefix applied before an error); and `&obj`
now compiles through a real `to_proc` send validated by
`Opal.to_proc_check`, so a refinement's `to_proc` is reached and CRuby's
two TypeErrors ("no implicit conversion of X into Proc" for the missing
or self-returning conversion, "can't convert X into Proc (X#to_proc
gives Y)") are raised — 2 names fixed, `map(&:sym)` untouched.

Remaining filter lines added for the model gaps this family surfaced:
the two respond_to? private/protected pins (no visibility model), the
three byte-model names (Symbol literal / Module#alias_method
EncodingError — force_encoding only retags characters), the two pattern
matching names (Symbol≡String message, whole-valued-Number `in Float`),
the Proc#call frozen_string_literal pin, the ENV byte-key pin, and the
"#inspect is redefined" FrozenError pin (def-body ivar writes are plain
property writes under -A).

## full115: 87 → 80 names — Module#module_function + visibility reporting

The `Module#module_function` family closed: 7 unfiltered names fixed and 16
`spec/filters/bugs/module.rb` lines retired (module_function toggle/eval
scoping, Class TypeError, to_str conversion, `private`/`protected` with
arguments, and the `private_method_defined?`/`protected_method_defined?`
trio each). Opal now *reports* method visibility:

- `Opal.defn` carries the visibility state: a module in the bare
  `module_function` state gets both the module copy and a private instance
  copy; the bare `private`/`protected` states mark the name; an alias under
  the module_function state gets only the private instance copy (CRuby's
  "alias is not a definition"); `initialize` is implicitly private. The
  state fields (`$$private_toggle`, `$$protected_toggle`,
  `$$module_function`) are body-scope: `klass_def`/`module_def` reset them
  for every class/module body and restore after, and class.rb `undef
  module_function` plus `undef_method :append_features, :extend_object,
  :prepend_features` on Class and Refinement match CRuby's undefined
  entries, which the new lists drop.
- `Module#private/#public/#protected` are real: the bare forms answer nil and
  arm the state, the named forms accept one Array, NameError on a missing
  name ("undefined method 'x' for class 'C'"), convert through
  `ensure_symbol_or_string`, and change the visibility of the OWNING entry
  (`visibility_owner` walks the ancestors with own-property checks — no
  clone into the includer, the set_visibility pins).
- `private_instance_methods`/`protected_instance_methods` walk the ancestors
  collecting the per-module `$$private_names`/`$$protected_names`; a stub
  entry at the receiver hides an ancestor name (Class's undef entries drop
  module_function/append_features/... from Class's lists).
- `Module#module_function` refuses classes ("must be called for modules"),
  converts names and NameErrors on missing ones, and marks the instance
  side private. `private_method_defined?`/`protected_method_defined?`
  consult the lists; dispatch and `respond_to?` stay permissive (the
  ~50-name Kernel "is a private method" family stays filtered — Opal has
  no visibility enforcement model, and the lists are reporting-only).
- The compiler's inline `eval`/`module_eval`/`class_eval`/`instance_eval`
  special forms carry the same scoping: eval inherits the caller's toggles
  but restores them (a `module_function` inside eval never escapes, one set
  before it reaches the eval'd def); the module_eval/class_eval wrappers
  start fresh and restore. corelib `module_eval`/`module_exec` wrap
  `block.apply` the same way.

One trap: `stdlib/fileutils`' OPT_TABLE walk (`private_instance_methods &
methods(false)` then `instance_method(name).parameters`) died at exe boot
— `Method#parameters` read `$$parameters`, which the compiler only emits
under `-A`, so a bundle compiled without it got `undefined.map!`; both
Method and UnboundMethod now answer `$$parameters || []`.

The `Process.wait2 returns the pid and status` name that appeared once is
the sentinel-spawn timing flake (isolated leg and a re-run both pass).

## full116-117: 80 → 30 names — Kernel singleton visibility + the kernel_function forwarder

The ~50 "Kernel#x is a private method" / "Kernel.x is a public method"
names needed the visibility model to speak about Kernel's functional API,
which Opal installs through `Opal.kernel_function` rather than plain defs:

- named `public/private/protected :name` on R now follows CRuby's
  rb_mod_visibility: the method is found through `Opal.resolve_visibility`
  (walk `ancestors()`, first table with a mark list wins, else the first
  own non-stub proto entry; a stub entry stops the walk), the mark flips
  in place at R's own table, and the method is cloned into R's table only
  when the visibility actually changes (public clones recorded in
  `$$public_names` so `public_methods(false)` lists them) — the
  "does not clone method from the ancestor" pins hold with that.
- `Opal.defn` un-marks the defining module's priv/prot/pub tables when a
  method is redefined, and re-applies Kernel's `$$pin_names` (recorded by
  `Opal.kernel_function`) after the reset, so corelib's many re-openers
  of `module Kernel` never silently publicize `raise`/`exit`/... .
- the compiler wraps singleton-class bodies in a save/reset/restore of
  the three visibility toggles (`SingletonClassNode`) — `class << self;
  private def x` used to leak the toggle into the enclosing body;
- `instance_methods`/`own_instance_methods` hide private-resolving names
  and `public_instance_methods` is a real method now (its unsupported.rb
  alias removed); the Kernel autoload pair (`Kernel` at boot,
  its singleton methods on demand) and `Binding#local_variables`
  completion round out the reporting.
- `Opal.kernel_function` defines each `Kernel.<name>` as a call-time
  forwarder onto `Kernel.$$prototype[name]` — a snapshot copy hijacked the
  shutdown chain because stdlib/await.rb replaces `Kernel#exit` after
  corelib boot and the CLI boots a trailing `::Kernel.exit` (the minitest
  legs died silently). The forwarder transfers `$$p`, mirrors
  `$$parameters`/`$$arity`/`$$original_name`/`$$source_name`, and for an
  aliased instance slot installs a `$$alias_of` getter, so
  `Kernel.method(:fail) == Kernel.method(:raise)` and the
  `Kernel.method(:warn).arity < 0` pins hold.

Retired: all ~50 visibility-report names, plus
`Kernel#methods lists methods available on an object` (full117).

The Kernel filter file refile was the biggest harvest of the campaign:
222 → 129 lines. 99 filter names were stale, left over from families
closed earlier without re-harvesting this file — `Kernel.Float` hex
literals (24), `Kernel#sprintf`/`#printf` (22), the
`__method__`/`__callee__` family (12), `system`/`spawn` (8),
`lambda`/`proc`/`loop` (7), `exit!`/`fork`/thread names (4, the
at_exit-shutdown family), `Kernel#open` pipes (3, landed with the
IO.popen work), `rand`/`srand` (2) and the rest. Kept: the two model-gap
visibility names (`__dir__` has no slot at all; `block_given?` is a
compiler special form) and everything the runner re-proposed.
`spec/opal/core/kernel/methods_spec.rb` was updated to the CRuby answer
(`puts` is private on Object, not listed).

## full118-119: the warnings cluster (4 names)

The flip-flop literal side was a real miscompile: Prism keeps the
`IntegerNode` side in the `FlipFlopNode`, and Opal compiled its plain
truthiness, so `$.=x; ... if 4..5` inside a loop was permanently ON.
CRuby's no-argument form is `$. == lit` on both sides (pinned: `$.=5`
with `4..5` never fires; jumping `$.` from 2 to 4 fires at 4, and the
inclusive end turns the flop off at the end line). `FlipFlopNode.compile`
now emits `function() { return $gvars["."] == LIT }` for numeric-literal
sides; the expression sides keep plain truthiness.

The `case`/`when` duplicate-clause name needed only plumbing: the
parser already emits `duplicated_when_clause` at the envelope's
`level: "verbose"`, and `compiler.mjs` forwarded `level === "default"`
only. The new `verbose_warnings` compiler option forwards verbose
diagnostics **whitelisted by type** — Prism's verbose set is wider than
CRuby's -w set, and forwarding everything made `eval "a.map { |a| a = 3 }"`
warn "assigned but unused variable" (a CRuby -W2-only warning) and
regressed "Local variable shadowing does not warn in verbose mode".
opal-parser wires `verbose_warnings` from the live `$VERBOSE`, so
mspec's `complain(verbose: true)` gates it exactly like CRuby.

`Module#alias_method` answers the verbose "method redefined; discarding
old NAME" warning. CRuby's rule is body identity through ALIASES: the
warning fires iff the discarded own method's ORIGINAL definition name
differs from the aliased method's, so `Opal.alias`'s `$$original_name`
stamp is the discriminator (two spec pins exercise the alias chain; an
inherited method shadowed by the new alias never warns; the prepend
two-definitions-of-one-name case warns in CRuby and stays silent in
Opal).

`Module#deprecate_constant` (was an unsupported.rb stub) marks the
owner's `$$deprecated_constants` map; all three lookup paths in
runtime/const.rb (`const_get_name`, the nesting walk, the ancestors
walk) and `const_remove` (CRuby bug #20900: removing a deprecated
constant warns like an access does) answer
"warning: constant OWNER::NAME is deprecated" through
`Opal.warn_deprecated_constant`, gated on the :deprecated category.
The deprecate_constant NameError for an undefined name walks
`Opal.const_defined_no_miss` — defined without firing the autoload or
const_missing. Trap: runtime-mode files have no `$dstr`, so the message
builds in a single-line JS IIFE backtick; and a `category:` kwarg call
from runtime mode died "$hash_new_kw is not a function" — read the
category gate in JS (`Opal.Warning['$[]']('deprecated')`) instead.

Retired: "The 'case'-construct warns if there are identical when
clauses", "The if expression ... ('flip-flop' operator) warns when
Integer literals are used instead of predicates", "Module#alias_method
warns when overwriting an unrelated existing method",
"Module#deprecate_constant when removing the deprecated module warns
with a message" (full119). The module filter file gave 4 stale lines
back; the "passes the accessing" example stays filtered for the
private_constant gap (its second half needs private-constant
enforcement).

## full120: the unused-block warning cluster (5 names)

`:strict_unused_block` (Ruby 3.4+): a call that passes a block to a
method that cannot use it warns once per definition:
"FILE:LINE: warning: the block passed to 'LABEL' defined at FILE:LINE
may be ignored". The CRuby 4.0.9 gate probes were a trap: the category
READOUT answers false unless explicitly set true (even under
$VERBOSE=true), and `Warning[:strict_unused_block] = false` disables
NOTHING - with verbose on the warning still fires. The gate is simply
"verbose OR category true", and the "can be disabled with
:strict_unused_block" spec example actually passes on CRuby's per
(caller-site, definition) dedup table: its first assertion already
consumed the pair. (CRuby's Method#call dispatch keeps a different
table key than plain sends - it warns even after a plain-site warning;
Opal dedups per definition body and stays quiet there, unpinned.)

Compiler seam (gated on the -A/arity-check option like `$$parameters`,
since mspec is the only -A consumer): DefNode stamps `$$ub: [name,
file, line]` on defs that declare no block parameter, never yield and
never reach super (the subtree scan skips nested def/class/module
bodies - blocks and lambdas share the enclosing def's block - and
`initialize` is exempt; CRuby's "does not warn when called #initialize"
pin). Bare `super` is a ForwardingSuperNode in this Prism - missing it
from the scan made the child def warn through the parent's marked
body. IterNode stamps `$$cl: [file, line]` in the blockopts at each
block-literal call site.

Runtime seam: Opal.send (not send2 - super dispatch never warns, like
CRuby) calls `Opal.unused_block_warning(body, blockopts)`, which builds
the message and gates on `Opal.unused_block_warn_p` (corelib/warning.rb
over the category table: `$categories['strict_unused_block'] === true
|| $gvars.VERBOSE === true`). Label from `body.$$owner`: an object's
singleton class answers the bare name (mspec's def-in-example shape),
a class's singleton "K.m", a class "K#m". Runtime-mode traps hit
again: `::Kernel.warn` inside a %x{} body is a JS syntax error, and a
multiline %x{} cannot be an assignment RHS - the message builds in one
single-line backtick IIFE.

Retired: the five "warning about not used block argument" names
(full120).

## full121 - the ruby2_keywords family

The keyword-forwarding marker is Opal's own kwargs flag: `$$is_kwargs`
on the trailing Hash doubles as "this Hash is a keywords Hash", so
`Hash.ruby2_keywords_hash?` answers it directly and
`Hash.ruby2_keywords_hash` (and every `**kwsplat` site, which already
copies through `Opal.mark_kwargs`) rides on `Opal.ruby2_keywords_copy`
- a class-preserving dup that carries the ivars, the default value/proc
and the compare_by_identity flag.

The one new runtime seam is the splat call: `SplatNode` compiles
through `Opal.to_a_r2k`, which copies-and-unflags a flagged trailing
Hash as it leaves one call. CRuby's pins forced the seam onto the call
site, not the callee binding: `single(marked)` passes the flagged Hash
through untouched (no copy at all), while `x.single(*args)` hands the
callee an unflagged copy. A `yield *args` crosses no method boundary -
blocks bind kwargs off the surviving flag (the soft-extraction model),
so yield.mjs emits `OpalYieldSplat` with the plain `Opal.to_a`;
stripping the flag at yield made test/opal/test_keyword.rb's
TestKeywordArguments#test_block answer the kwarg default.

`Module#ruby2_keywords`/`Proc#ruby2_keywords` validate the shape from
the -A `$$parameters` metadata with CRuby's warning text. Opal spells
post-required parameters `req`/`opt` after the rest (there is no `post`
type), so the guard checks "any binding after the splat". The
`$$is_ruby2_keywords` marker itself is documentation: Opal deliberately
does not carry CRuby's re-mark-on-marked-splat delegation, which is
what the kept "Keyword arguments delegation ... missing ruby2_keywords
in between" filter line is about (CRuby also answers a flagged EMPTY
hash as zero keywords - it vanishes at an unmarked delegation).

Pulled in along the way: `Kernel#private_methods`/`#protected_methods`
were unsupported.rb stubs answering []; they became the mark-table walk
`Opal.receiver_visibility_methods` (singleton chain, resolve_visibility
filter, all=false = singleton own + receiver class own). main's
`public`/`private` singletons were no-ops; they now redirect to
::Object, and main's `ruby2_keywords` def is marked private as CRuby's
is. That retired six main-family filter lines too.

Retired: the four unfiltered ruby2_keywords names (full121), plus the
module/proc/hash/main filter lines harvested stale.

## full122 - Module iclass include/prepend propagation + operator fast paths

Four unfiltered names retired (full122 matrix: 21828 examples, 17 -> 13
failures, 0 new names): "Module#ancestors returns a module that is
included later into a nested module as well", "Module#include update a
module when a nested module is updated and includes a module on its
own", "Module#prepend updates the optimized method when a prepended
module is updated", "Module#prepend when module already exists in
ancestor chain modifies the ancestor chain", plus the
"prepends a module if it is included in a super class" filter line.

The model: a module carries its embedded copies in `$$iclasses`
(create_iclass records them for modules only - classes never appear as
copies, so a class-level prepend propagates through subclass prototype
inheritance instead). append_features/prepend_features snapshot the
copies before splicing and call Opal.propagate_included /
Opal.propagate_prepended afterwards: include rebuilds the segment below
each copy of the includer with the includer's (grown) below-segment,
prepend inserts a fresh copy of the prepended module's chain ABOVE each
copy of the prepended-to module. `$$chain_parent` back-pointers (kept
in sync at every $set_proto site) make the insertion point reachable;
replaced orphan segments get `$$dead` and propagation skips them.

CRuby's include is a full no-op when the module is already in the
receiver's ancestors - the old "already included, rebuild the segment"
branch is gone (propagation does that job at the right moment). The
Opal-only "Prepending a module multiple times is not supported"
RuntimeError is replaced by CRuby's shape: direct re-prepend (mod in
`$$own_prepended_modules`) is silent, and a mod that only reaches the
chain through an embedded module gets inserted at the front again
(`[m, c, m, ...]`).

`Opal.ancestors` became a hybrid walk: class entries from the `$$super`
chain, include/prepend segments from the JS prototype chain below each
entry (that is what makes propagation visible). Reading `$$class` off
chain prototypes is a trap - TrueClass/FalseClass share
`Boolean.prototype`, whose `$$class` GETTER answers FalseClass when
read with this=Boolean.prototype (`this == false` stringifies to
"false" == false -> true), which injected FalseClass into
TrueClass.ancestors and made `TrueClass === false` true (mspec_opal
boolean_spec caught it). A dummied (prepended) head contributes
nothing; its iclass copy in the segment carries the entry - that is
also what puts a prepended module in front of the parent in a SUBclass
chain.

The operator pin: rb_plus/rb_lt... fast paths must fall through to the
prototype-chain method when it is no longer the boot one - `num_fast`
compares the found function to a lazily-recorded pristine and calls it
otherwise. And because Integer/Float share the native Number table,
prepend_features splices the dummy/chain THERE (prep_proto redirect +
flush_methods_in_proto + create_dummy_iclass from_proto), with
Opal.effective_proto giving find_super the same redirection so `super`
from a prepended numeric module resolves.

## full123 - unix sockets for the File.socket? family

One unfiltered name retired (full123 matrix: 21832 examples, 13 -> 12
failures, 0 new names): "File::Stat#socket? returns true if the file is
a socket". It was the one name of the family that never got a filter
line - the other four (File.socket?, File.ftype 'socket',
File::Stat#ftype 'socket', FileTest.socket?) sat in
spec/filters/platform/node/{linux,macos,freebsd}/file.rb (which load on
every node runner) and spec/filters/bugs/file.rb.

stdlib/socket.rb's "# stub" became the smallest honest layer: BasicSocket
+ Socket's constants + UNIXServer over node `net`. The key fact is that
node's Server.listen(path) binds synchronously (uv_pipe_bind inline), so
mspec's `UNIXServer.new(name)` followed immediately by
`File.socket?(name)` sees the socket file. Bind ERRORS are the mirror
image - EADDRINUSE comes async on an 'error' event - so the handler
rethrows instead of pretending. connect/accept (UNIXSocket) are async
and out of scope: library/socket specs are not in the selection, so the
layer is sized exactly to the File family. All ten filter lines retired;
the three PATTERN legs (file, file/stat, filetest) answer 0 failures
unfiltered.

## full124 - interpolation coerces through a real to_s send

One unfiltered name retired (full124 matrix: 21832 examples, 12 -> 11
failures, 0 new names): "Ruby character strings raise NoMethodError when
#to_s is not defined for the object".

`Opal.to_s` (the $dstr coercion behind "x#{obj}") ended in a JS
`obj.toString()`, so a BasicObject-style receiver with no to_s slot
interpolated "[object Object]". CRuby's rb_obj_as_string *sends* to_s,
and the missing send reaches method_missing - which for BasicObject
answers the pinned NoMethodError ("undefined method 'to_s' for an
instance of BasicObject"), while a method_missing answering a non-String
lands on CRuby's internal representation ("#<Foo:0x...>", the same shape
the stubbed-to_s-returns-42 example pins). Opal's branch now dispatches
through Opal.send when no live slot exists, and keeps the fallback for a
non-String answer; answering "#<Foo:0x...>" instead of the Symbol a
method_missing hands back stays out of reach - Symbol is String, so no
probe can see the difference.

## full125 - throw is a jump, not an exception

Two unfiltered names retired plus four filter lines (full125 matrix:
21834 examples, 11 -> 9 failures, 0 new names): "An ensure block inside
a begin block / inside 'do end' block is executed even when a symbol is
thrown in its corresponding begin block" and the filtered "An ensure
block inside a class is executed even when a symbol is thrown" and "The
defined? keyword when called with a method name having a throw in the
receiver escapes defined?...". The last two had sat behind stale
filter lines ("it's" spellings no spec name carries anymore), and the
defined? one needed the compiler fix below.

CRuby's throw is control flow: with a matching catch active, no rescue
clause at any depth and of any class sees it, ensure blocks still run,
and only the enclosing catch takes it. Probes pinned the other
directions: with no matching catch the throw IS an ordinary
UncaughtThrowError ("uncaught throw :a", rescuable everywhere), and
`catch(:a) { raise UncaughtThrowError.new(:a, 1) }` escapes the catch
entirely. So the flag cannot live on the class: Kernel#throw marks the
error (Opal.rescue then refuses every candidate for it) only while
Kernel#catch's tag stack (Opal.catch_tags, pushed per frame and popped
in a finally so an unwinding jump leaves it right) holds a matching tag
- and catch's own handler became a raw JS catch taking only flagged
errors for its own tag, because a Ruby rescue clause could not both
skip the jump and keep its own match. stdlib/irb.rb's port workaround
(a rescue UncaughtThrowError re-raiser in eval_input) went back to
upstream's shape with this.

The defined? part: `defined?(recv.call.other)` gave the *receiver* call
defined?-existence semantics too, so it ran the call with no arguments
and mistook the ArgumentError for "not defined". CRuby gives only the
outermost send the defined? treatment: the receiver is evaluated as an
ordinary call (its real arguments, its side effects - the ScratchPad
pins) inside the try/catch that answers nil when the receiver raises.
With Opal.rescue refusing the flagged jump, that try/catch is now
transparent to a throw, which is how the spec's
"escapes defined? and performs the throw semantics as normal" passes.

## full126 - Module#const_source_location

One unfiltered name retired plus 15 filter lines (full126 matrix: 21849
examples, 9 -> 8 failures, 0 new names): "Module#const_source_location
autoload returns the real constant location as soon as it is defined"
(the #20188-era example the ruby_bug guard still registers under Opal's
RUBY_VERSION). The whole family now answers; 20 examples stay filtered
with their real reasons.

CRuby records the definition site on each constant entry. Opal already
stamped every class/module/constant write for the "previous definition"
registry, but keyed it by qualified name, which an anonymous module has
no key under - so $const_set now also keeps a per-module $$const_locs
map. Module#autoload keeps the compiler-stamped call site on its entry
so an unresolved autoload answers the autoload location, and
Module#const_source_location reads the entry found by the const_get
chain (never firing an unresolved autoload, inherit false restricting
to the receiver, Symbol-'::' forms unreachable under Symbol==String).
Opal's corelib is CRuby's C-core analogue: constants defined under
corelib/ keep no stamp and answer [] - the same rule Method#to_proc's
nil source_location uses. (The predicate must not match "opal/": spec/
opal files load as "opal/core/..." and would silently lose their own
stamps.) The compiler appends the call-site stamp as trailing optional
args on plain 2-positional const_set/autoload calls - and the autoload
special has to be registered AFTER call_specials' dependency tracker
(earlier registrations run first), or trackRequire misses the 2-arg
form and the bundle loses the autoload target: boot died with "file
'corelib/error/errno' cannot be loaded". What stays filtered: the
fixture constants keep their requirable-name file ("ruby/fixtures/
constants.rb") while the spec compares File.expand_path realpaths (the
source_location load-name precedent), the resolved-autoload fixture lost
the leading "/" of its absolute file (normalize), and Opal warns
nowhere on constant re-assignment ("already initialized constant").

## full127 - break through super, and two triage lines

Three names off the unfiltered list (full127b matrix: 21847 examples,
8 -> 5 failures, 0 new names): the break/super LocalJumpError name fixed,
the NoMethodError false-receiver name and the Refinement#import_methods
owner name filtered with their reasons.

The fix: a plain call whose block contains a break compiles through
CallNode.defaultCompile, which wraps the send in the pushClosure(SEND)
marker - the closure boundary an escaped Proc consults when a late break
finds its method frame gone (CRuby's "break from proc-closure"). The
super path (BaseSuperNode.compileUsingSend) compiles $send2 directly and
never pushed the closure, so Opal let super { break 1 }.call return 1
instead of raising LocalJumpError. Same dance, one place.

Triage: "NoMethodError#message uses a literal name when receiver is
false" passes in the isolated exception-family leg (209 examples, 0
failures); under the matrix shuffle an earlier file's residue lets
false.foo answer, the rescue never runs, and mspec reports "no behavior
expectation" - filtered as contamination, not a bug. "Refinement#
import_methods correctly sets owner as the refinement module" is two
model gaps deep: import_methods is unimplemented, and Opal's using never
splices a refinement into the refined class' ancestors, so the spec's
String.instance_method(:indent) lookup cannot see refinement methods even
with the import (the same activation gap that gates the 14 other
import_methods lines). The Process.wait2 name that showed up in the
first full127 run did not reproduce (it passes isolated; load-induced
status flake in the spawn seam).

Remaining unfiltered names (5): the Ripper endless-method pair (no
Ripper), the two "does not introduce extra backtrace entries" labels
(compiled-function naming: in 'undefined' / in 'instance_exec' instead
of in 'foo' / in 'block'), and the ENV threads name (no Thread).

## full128 - the unfiltered list is empty

Five triage lines (full128 matrix: 21842 examples, 5 -> 0 failures):
the last unfiltered names are now filtered with their real reasons -
the Ripper endless-method pair (the ripper library is not ported),
ENV.[]='s threads example (no Thread creation on this runtime), and
the two ruby_version_is "3.4" backtrace-shaping names (ensure/rescue
"does not introduce extra backtrace entries"). Those last two are the
compiled-function naming gap: CRuby names block frames "block (N levels)
in X"; Opal's compiled functions answer $$1/yield1/undefined and
source-map-support's drill rendering loses the name entirely, and the
ensure return-thrower IIFE adds a frame of its own. Closing them is a
codegen naming project, not a family. The mspec_ruby matrix now reports
0 unfiltered failures: the harvest moves to retiring stale filter lines.

## full131 - the Range family closed, plus two toolchain fixes

`spec/ruby/core/range` went from 67 harvested names to 0 unfiltered
(599 examples, 6 left, all filtered as the integral-valued-Float model
gap: `(0..1).eql?(0..1.0)`, the `(...1.0)`/`(1.0...)` to_s pins, the
String `step(2.0)` TypeError, and the two bsearch "boundary element"
names where `(1.0..3.0)` looks like an Integer pair to JS and takes the
integer grid instead of the double grid).

What the family needed: `Range#initialize`/freeze per range_init (and the
`$range` literal fast path stamping `$$frozen`), min/max/minmax over
range.c's decision table, `first`/`last` coercion, `to_a`'s endless
RangeError, `inspect`, `#step` counting via ruby_float_step_size with
fresh `i*step+beg` products, `ArithmeticSequence#size`, a full
`#bsearch` port (integer grids, the double-as-int64 grid, Ruby-operator
walks, exponential probing for endless/beginless), and `String#next`/
`#upto` ported from `str_succ`/`rb_str_upto_each` (they serve Range's
String walks). `Enumerable#min`/`#max` now send `#>(0)` then `#<(0)` on a
non-numeric block answer like CRuby's `sort_cmp_i`.

Two toolchain fixes found on the way (each pinned by a spec):

- runtime: an uncaught raw JavaScript throw of a non-Error value died
  inside the error handler; `$uncaught_exception` now wraps it in a
  RuntimeError, and the node loader raises LoadError (not a bare Error)
  for a source it cannot compile (`spec/lib/drill/uncaught_exception.test.mjs`).
- compiler: a one-content-line `%x{}` in a tail position prepended a JS
  `return` to a statement body (`return throw "x";`) and made the whole
  program a load-time SyntaxError; statement-headed bodies now splice as
  statements (`spec/lib/compiler/compiler.test.mjs`).

The matrix (full131) is green end to end: parser, compiler, drill, ruby,
irb, lsp, gems, up, mspec_opal (1686 examples, 0 failures), mspec_ruby
(21918 examples, 0 failures), minitest_cruby, minitest_node.

## Filter retirement pass (after the Range close)

The inverted scan (`SUITE=ruby INVERT_RUNNING_MODE=true`, pinned seed)
listed 91 filtered examples that now pass; 86 of them are genuinely
retired and the matrix runs them unfiltered (22003 examples, 0
failures). 91 -> 86: five lines went back, because they pass in the
inverted selection but fail in the matrix order -

- Binding#local_variable_get gets a local variable defined using eval()
  (an earlier file's JavaScript-global leak makes the later lookup pass)
- Enumerator::ArithmeticSequence.new is not defined (Class#new always
  exists; the NoMethodError is unraisable)
- Module#const_source_location raises a NameError if a Symbol is a
  scoped constant name (Symbol is String)
- String#byteindex / #byterindex "raises a TypeError if passed a
  Symbol" (same gap: the Symbol pattern is a plain String)

Retired families include the Refinement include/prepend/extend
refusals (ruby-32.rb), the boxed-String mutation work (String#<<,
#concat, ascii_only?, File#to_path, Hash#[] default copies), the
BigInt-era Integer bitwise/ceil/floor cases, the ruby2_keywords and
block-autosplat splits, Module#alias_method body sharing (which also
covers "instance_method raises a NameError if the method has been
undefined"), the exception receiver/dup family, Process.ppid /
getpriority / last_status, magic comments through the exe loaders, and
Array/Hash.try_convert message parity.

## The two shuffle-dependent names, fixed

With seed 99991 two unfiltered names failed with the *pre-refile* filter set
as with the new one, and both passed in isolation
(`PATTERN=.../dir/fchdir_spec.rb`, `PATTERN=.../objectspace/each_object_spec.rb`).
Both were real gaps, now closed:

- `Dir.fchdir raises a SystemCallError if the file descriptor given is not
  for a directory` (and the rest of that file - 11 names in that shuffle) -
  the node seam numbered its emulated Dir fds from a private counter, so the
  first Dir in the process sat at `$stdout.fileno`'s number and `Dir.fchdir`
  found *that* table entry and answered 0; whether the slot was still held
  depended on which spec file had opened an unclosed Dir first. `dir_open`
  now allocates a placeholder real fd (the `Pipe.get_fd()` trick) so Dir and
  File/stdio fds can never overlap; `dir_dup` answers the same fd CRuby's
  `dir_fd` keeps, and `dir_path` raises EBADF for an entry a twin already
  closed. Commit `5061d1aeb`, pinned by `spec/opal/core/dir_fileno_spec.rb`.
- `ObjectSpace.each_object on singleton classes does not walk hidden
  metaclasses` - two model gaps met in that example: `Class#to_s` rendered
  every anonymous singleton as a bare `#<Class:>` (so the example's
  `inspect.include?` probe matched an unrelated one), and
  `get_singleton_class` marked *every* metaclass it built `$$hidden_meta`,
  hiding the singleton a caller had asked for while chain metas built outside
  the `is_a` window could stay visible. Now only machinery is hidden (metas
  built inside an is_a walk, the super-meta chain of one, and boot's
  inherited ones), and a singleton class is named by nesting the attached
  object's own rendering, as CRuby names it. Commit `8fe6a99c2`, pinned by
  `spec/opal/core/class/singleton_class_spec.rb`.

Seed 99991 runs clean end to end (`tmp/fourprobe/full132.log`), as do the
pinned 67537 (`full133.log`) and 77213. Seed 31337 once reported a third
name, `Process.wait2 returns the pid and status of child process` (the status
answered nil exitstatus), and passed on the rerun: `Process.wait2` with no
argument reaps whichever child is ready, so an earlier file's still-running
child can answer it - a timing flake of the kind that spec's own
"misbehaving spec somewhere else" kludge fights, left unfiltered.

## The StringIO family (closed 2026-11-27)

- `RUBYSPECS=true PATTERN='spec/ruby/library/stringio/*_spec.rb'` with the
  filter emptied harvested 73 names (703 examples). stdlib/stringio.rb was
  rebuilt around an eager `commit_string`: the bytes live in the IO::Buffer
  and are committed back to the backend String *in place*, so `io.string`
  stays the given object and that object sees writes, `truncate`, and
  reopen's truncate-in-place (CRuby's stringio shares the string's memory).
  A frozen/primitive backend takes CRuby's mode rules (EACCES for an
  explicit write-mode, FrozenError for TRUNC+read, a read-only downgrade
  with no mode); primitives box into mutable copies. The out_string buffer
  forms of read/sysread/readpartial/read_nonblock/pread work
  (check_read_buffer/fill_read_buffer mirror corelib/io.rb); write_nonblock
  is syswrite; ungetbyte takes Strings and constrains numerics;
  set_encoding retags the backend and external_encoding keeps tracking a
  string it defaulted from; io/console adds StringIO#getch/#getpass.
  64 filter lines gone, 9 kept (3 printf 2**53, 1 Symbol≡String,
  5 Thread-less "concurrent writes"). Commit, specs:
  `spec/opal/stdlib/stringio/backend_spec.rb`.
- The in-place commit exposed a corelib landmine: a boxed mutated String
  keeps JS-native `length`/index views stale, and a dozen String readers
  guarded on the native `self.length` - `chomp` returned self unchanged,
  which silenced exe/irb's result echo (the port buffers results through
  `StringIO.new(+'')` + ColorPrinter). The audit rule: on a boxed String
  only *property reads* are stale - `slice`/`split`/`charCodeAt` and
  friends ToPrimitive through the overridden `toString` and are safe.
  Fixed in corelib (hash/+/bytesize/[]/capitalize/chomp/chr/delete_*/
  each_line/next/split + starts_with/ends_with), commit with
  `spec/opal/core/string/boxed_mutation_readers_spec.rb`. UTF-16-style
  `Encoding#bytes`/`#byte_at` still read the native views, so
  commit_string keeps handing those streams a fresh string object instead
  of a rewritten box.

Full matrix green at seed 67537 (`tmp/fourprobe/sio/matrix2.log`): all 12
suites, 22067 mspec_ruby examples, 0 unfiltered failures.

## The Float family (closed 2026-11-27)

- `PATTERN='spec/ruby/core/float/*_spec.rb'` with both float filter files
  emptied harvested 26 names (260 examples); the close fixed 14 and the
  family now runs 240 examples with 0 unfiltered failures. `Float#to_s`
  reimplements numeric.c `flo_to_s` over JS's shortest digits (fixed vs e
  selection, the `.0` mantissa tail, the `e%+03d` exponent, a US-ASCII tag);
  the whole-valued pins stay filtered as the Integer==Float primitive gap -
  11 of those names moved to `spec/filters/unsupported/float.rb`, whose 3
  stale `Float#<=>`-infinity lines the harvest proved fixed and dropped.
  `spec/filters/bugs/float.rb` is deleted: every remaining gap (Bignum-less
  `Float::MAX.to_i*2` in `<=>`, whole-valued rendering, 4 missing
  MAX_EXP-style constants) is model, not bug.
- `Float#rationalize` (default eps) is rb_flt_rationalize's simplest-
  rational-in-window search by continued fraction run in **BigInt**: the
  double endpoints collapse (`a == b`) once the coefficient passes 2**53,
  and the old exact-Rational window OOMed in Kernel.Rational's reduction -
  verified digit-for-digit against CRuby 4.0.9 for the pin values. The eps
  path reuses `Rational#rationalize`, whose continued-fraction break had to
  become `c < b` strict (CRuby `f_lt_p`). `Rational#*` now answers the Float
  product when it leaves the doubles instead of recursing forever on an
  Infinity ratio.
- Traps: JS `Math` has no frexp/ldexp and the bare `Math` in compiled code
  is the `::Math` constant slot (empty POJO to JS eyes) - Ruby-level
  `#{::Math.frexp(`f`)}` it is; `Number(den)` inside `#{}` parsed as Ruby
  calling method `den`; `truncate`'s `parseInt` read "-1.12e-45" as -1; the
  effective `to_i` slot is the **::Number** body one (Float's prototype is
  the bridged native Number).

Full matrix green at seed 67537 (`tmp/fourprobe/float/matrix2.log`): all 12
suites, 22081 mspec_ruby examples, 0 unfiltered failures (the count rose as
the 14 fixed filter lines left the skip list). One regression caught only by
mspec_opal: `spec/opal/core/number/to_i_spec.rb` pinned the legacy "to_i
does not change NaN/Infinity" answers; updated to CRuby's FloatDomainError.
Commits: corelib Float family, filter refile, AGENTS.md bullet.

## The Integer family (closed 2026-11-28)

- `Integer#[]` rewritten to numeric.c `int_aref1`/`int_aref2` + bignum.c
  `big_shift2` guards (probe-verified against CRuby 4.0.9 over the whole
  p14 case table): raw ±Infinity/NaN bound answers FloatDomainError naming
  the sign, huge *finite* right-shift counts answer 0/-1 without shifting,
  a left count ≥ 2**64 raises RangeError 'shift width too big', a bignum
  result past 2**53 raises NoMemoryError (CRuby OOMs too); negative len is
  the -1 mask, the beginless range arm follows `int_aref2(self, 0, m)`
  and raises 'The beginless range for Integer#[] results in infinity'
  through `!= 0`, `(nil..nil)` answers 'comparison of NilClass with 0
  failed' and NaN bounds 'bad value for range'. Only bignum-bit reading
  (`(-1)[0..64]`) stays filtered as precision.
- The floor-`/` experiment was landed, probed and **reverted**: whole-
  valued Float primitives are the same Double, so `Integer#/`'s floor
  division + ZeroDivisionError arm is unreachable without breaking
  Float's plain division (11 `/` pins moved to the whole-valued filter
  class). `div`, `divmod`, `%`, `remainder`, `fdiv` stay CRuby-faithful:
  `Numeric#div` = num_div with the rb_equal(0,y) raise first and
  fix_divide's rb_num_coerce_bin arm (other receives #coerce, the coerced
  left receives #div); `Numeric#remainder` = num_remainder with the
  one-do_coerce protocol and the message-send sign probes the mocks pin;
  `fdiv` stays Double division and joins a boxed self through to_f.
- `Integer#coerce` follows rb_int_coerce ([other, self] for numbers,
  Kernel.Float(other) otherwise); `Rational#to_f` is fdiv, not `/`
  (floor division answered 0 for Rational(1,4)); `Rational#**`'s
  fractional arm takes `other.to_f` so Float#** doesn't recurse back;
  `**`'s intpow_checked is gated on INTEGER BASES (a Float base with an
  Integer exponent is flo_pow - the BigInt path died on 278202.292871
  and killed Numeric#abs2).
- `__coerced__` splits CRuby do_coerce's err flag: a NIL #coerce answer
  aborts to nil for the comparison family only; any other misshapen
  answer raises 'coerce must return [x, y]' for both (the Float
  TypeError-misbehaves pin answers Symbol junk; an over-broad nil branch
  regressed it).
- Filter refile: `spec/filters/bugs/integer.rb` carries the bignum-
  precision, bignum-size-limit, whole-valued-primitive and chr-encoding
  classes with per-line rationale (83 names); `unsupported/integer.rb`
  keeps the two model-gap names (JS-int32 `&`, the mock-counted `==`
  sequence). The 5 `Numeric#remainder` lines died with the rewrite;
  `Numeric#quo`'s ZDE-vs-Infinity pair pin moved to the whole-valued
  class. One complex filter line added (its spec file is `!`-excluded
  from the matrix selection; a PATTERN leg runs it).

Full matrix green at seed 67537 (`tmp/fourprobe/integer/matrix3.log`):
mspec_ruby 22156 examples (the 78 retired filter lines returned ~75
examples to the run), mspec_opal 1718, 0 unfiltered failures. Commits:
corelib Integer family, filter refile, AGENTS.md bullet.

## The privacy/visibility family (closed 2026-11-28)

Harvest 84 -> 18 names over five fix rounds (logs
`/tmp/fourprobe/next/harvest_privacy*.log`). Scope call: NO general
dispatch enforcement (the deliberate Opal gap); reporting + narrow
enforcement only, and the 18 survivors all need the missing gate or the
missing constant-re-assignment warning.

- Toplevel def visibility at the def site (`Opal.defs`, `obj ===
  Opal.top` -> mark private unless `Object.$$private_toggle === false`),
  and `Opal.load_normalized` save/reset/restores Object's three toggles
  around every file body - `language/fixtures/def.rb`'s file-level
  `private` had poisoned later files' define_method visibility
  (order-dependent `main#define_method` failures).
- Named visibility commands: `Opal.resolve_visibility(mod, jsid,
  start_at_mod=true)` (rb_export_method searches from RCLASS_ORIGIN - a
  prepended module must NOT shadow the class' own def; the prepended-
  super pin), Module receiver falls back to Object. The clone is a
  ZSUPER analog: live trampoline with `$$alias_of` + `$$vis_clone`,
  `Opal.visibility_clone_body` re-resolution (ChildPrivateMethodMadePublic
  answers the redefined body), super_method skip-by-definition-identity
  (InheritedMethods answers the grandparent), `$$source_location`
  mirrored onto the clone.
- private_constant/public_constant: per-module `$$private_constants` +
  cache bump; qualified-read gates only - `const_get_qualified`
  skip_private param, the never-cached `Opal.const_priv_hit` marker,
  compiler-emitted `qualified` flag on `$klass_def`/`$module_def`
  (ConstantPathNode shape; bare names and `::X` shortpath handled
  separately); NameError message/receiver/name keyed to the marked
  entry's OWNER (the PrivConstClassChild pin); constants() excludes
  marked names; defined?(A::B) answers nil.
- Protocol reachability: respond_to?/send paths use include_all=true
  where CRuby's conversion protocols reach private entries (#to_ary in
  Array(), #coerce in the numeric ops, marshal_dump in Marshal).
- Filter refile: `unsupported/privacy.rb` 252 -> 18 lines (dispatch-
  enforcement class + one warning-gap line). AGENTS.md bullet added.

Full matrix green at seed 67537 (`/tmp/fourprobe/next/matrix4.log`):
22394 mspec_ruby examples (the retired lines returned ~230 examples),
mspec_opal 1718, 0 unfiltered failures. Commits: compiler qualified
flag (49fb8ca45), corelib family (c32566c83), filter refile (6ae2a7856),
docs (399f701e2).

## Language family: predefined globals, stdio emitters, top-level return (2026-11-29)

Harvest: emptied `spec/filters/bugs/language.rb` (237 filter lines), ran
`PATTERN='spec/ruby/language/*_spec.rb'` -> 162 failing names; the gvar
cluster (predefined_spec + English) drove most of it. All fixed or judged:

- compiler/closure.mjs: a block return at file top lands on the TOP
  catcher (ends the file), a class/module body catcher raises
  LocalJumpError 'unexpected return', an eval'd program's block return
  rides `Opal.t_eval_return`, and `return <value>` at top level warns
  "argument of top-level return is ignored".
- corelib/variables.rb: the full $gvars accessor layer - $/$-0 one slot,
  String guards + frozen storage + non-nil deprecations ($/, $-0, $\, $,,
  $;), $. via to_int, $= warn-on-both-sides, $~ MatchData-only, $0/
  $PROGRAM_NAME, $:/$LOAD_PATH/$-I and $"/$LOADED_FEATURES aliases,
  read-only guards with getters that never answer nullish ($X compiles to
  `$gvars.X ??= nil` - a nullish read ran the setter!), and the
  Opal-exposed corelib write seams ($?, $<, $FILENAME) since `# helpers:`
  binds before later files' expose lines. $stdin= accepts ANY object
  (CRuby probe), $stdout=/$stderr= gate on #write.
- warning.rb: :deprecated category fixed from the BOOT verbose level
  (probes A-F: runtime $VERBOSE never moves it); the CLI flags stamp it
  (exe/ruby -w/-W<n> in order, drill --verbose via buildStr).
- Kernel#p/print/putc/puts + IO#puts/print: CRuby rb_f_* emitter model -
  print never dispatches; puts/putc split on identity recv === $stdout;
  rb_io_writev arity-1 send split + "outdated interface" warning gated on
  runtime $VERBOSE AND category AND stream !== $stderr; $, as its own
  write send with the deprecation; puts' newline is "\n" not $/.
- $0 = script name everywhere: exe/ruby sets it, drill's node runner
  passes OPAL_PROGRAM_NAME through ENV (a prepended prepare line shifted
  every source-map position - backtraces broke as 'null'/undefined frames).
- Opal.load re-reads/re-executes like CRuby; node load_file decides
  staleness (same-source skip, mtime < BOOT_TIME for baked modules,
  directories answer LoadError, require-recursion skips require_table).

Refile: bugs/language.rb 237 -> 164 lines (76 retired: gvar pins, 16
defined? names, break/lambda-at-toplevel trio, evaluation-order pair,
alias-global quartet, block_given? pair, rescue do/end, top-level return
lines, anonymous-module name, precedence, resolve_feature_path nil). 3
off-glob entries re-added with fresh rationale (thread/fiber ruby_exe
fixtures need Thread creation; Interrupt signaled status). The 8
"new" harvest names were artifacts: execution_spec/safe_spec are
`!`-excluded, two multi-line names split, \g name escaping, and the
super_spec one passes isolated.

Full matrix green at seed 67537 (`/tmp/fourprobe/next/matrix10.log`):
mspec_ruby 22445 examples (the retired lines returned 69), mspec_opal
1732, 0 unfiltered failures. Commits: compiler return catchers
(ef1e1cd45), corelib gvar/emitter family (1f4dc5008), filter refile +
emitter spec + exe warning-category pins (177cc1442), docs (8f92c7131).

## The Kernel family (closed 2026-11-30)

Harvest: emptied `spec/filters/bugs/kernel.rb` (127 filter lines, 123
names), ran the full mspec_ruby leg at seed 67537 -> 66 failing lines /
65 unique names; 61 formerly-filtered names passed, 3 are new (the
autoload "included module" trio). Fixed or judged:

- compiler: `autoload`/`autoload?` bare+self+Kernel forms compile against
  the cref (`$nesting[0] ?? definition-time fallback`: def body -> enclosing
  body self or `self.$$s ?? ...`, bare block -> `self.$$s ?? Object`;
  `$$owner` rides the function, not the def's self - cost a cycle);
  receiver-less `eval` compiles `nesting_inherit: true` (no `$nesting`
  temp - the program reads the caller's cref through the JS eval closure),
  instance/module/class_eval keep receiver-as-cref; an orphan eval return
  (`thrower("eval_return")` = "orphan") compiles `eval_return_orphan: true`
  and raises LocalJumpError in the program; `__dir__` compiles
  `Opal.dir_of_file(file, loaded)` (CRuby reads the real file at run time);
  `defined?(@@cv)` guards a missing `$$cvars` table (toplevel answers nil,
  not a JS TypeError).
- autoload runtime model (runtime/const.rb `handle_autoload` after
  variable.c + boot.js `$const_set`): defining the constant deletes the
  entry, a lookup deletes it then (no define) warns "Expected F to define
  C" under VERBOSE and falls to const_missing, a failed require leaves the
  entry armed; the `success:` flag is gone; main.rb Kernel slots simplify
  to Object redirects.
- `$LOADED_FEATURES.replace` drops require_table entries for removed
  features (`Opal.loaded_features_dropped`) - the autoload "satisfied by
  require" reload only lines up when the table follows the array.
- Kernel#String over `Opal.check_funcall` (CRuby's rb_check_funcall:
  respond_to? gate, only the missing-dispatch NoMethodError rescued - and
  the raw JS catch must $pop_exception or $! leaks), plus
  `Opal.class_name_of` (Integer/Float by shape) and `Opal.method_name!`
  (Kernel#method/public_method/respond_to?/instance_method name checks);
  Kernel#=== is identity-then-== (no object_id/equal? sends);
  block_given? gets a real slot for `Kernel.block_given?`.
- Kernel#dup/#clone through `Opal.internal_copy_allocate` (rb_obj_alloc -
  user `def self.allocate` never consulted, the two ruby/spec internal-
  allocator pins; spec/opal/core/array/dup_spec.rb rewritten - its old
  example pinned the deviation); Time#dup retags BEFORE initialize_dup.
- `__dir__` (Opal.dir_of_file: realpath + .rb probe, "(eval)"/"(eval at
  ...)" answer nil, eval keeps the name as given) - and its boot-order
  trap: `realpath("#{path}.rb")` in runtime/method.rb made the file's var
  line capture an UNDEFINED $dstr (runtime/method boots before
  runtime/string) and poisoned every bundle until the JS concat replaced
  it; several cycles.
- Kernel#pp lazy-loads pp; Kernel#rand custom Range via
  Random::Formatter#random_range (CRuby rand_range: #-/#to_int sends,
  custom element types, Float/infinite arms); Kernel#system/shell split
  via node_compatible `spawn_shell_needed` (process.c metacharacter list +
  reserved words + leading '='): no shell, no sh "not found" on stderr.
- The autoload "included module's method" trio is order-dependent
  UPSTREAM: CRuby 4.0.9 mspec -H at the same seed fails the same names
  with the same messages (tmp/rt/al_cruby_rand.log) - filtered as such.

Refile: bugs/kernel.rb 127 -> 68 lines (65 names: Symbol==String
messages (Complex/Rational Symbol args, local_variables, singleton_class
Symbol, frozen-ivar pair, is_a? singleton literal), the 2**53 literal
class (sprintf large numbers, object_id Bignum pair), sprintf %c/encoding
gaps (no per-encoding codelen/char-range model), the eval-string cluster
(binding locals, Proc#binding, aliased eval, ... forwarding, magic
comments, refinements), Thread/Fiber gaps (exit/exit!/autoload-reload/
scheduler), JS dispatch-frame backtrace labels, warn :uplevel through the
bundle eval, and one port divergence kept by design (open-uri's
Kernel#open patch; the warn/Warning#warn-super recursion name now passes).
format-filters also re-sorted language.rb (the 3 off-glob entries folded
into alpha order, rationale inline).

Full matrix green at seed 67537 (`tmp/rt/matrix13.log`, run on the
committed tree): mspec_ruby 22508 examples (the 61 retired lines returned
63), mspec_opal 1732, 0 unfiltered failures, all node suites ok.
Commits: compiler autoload-cref/eval-bridge (ad0a6a16d), corelib Kernel
family (892a96b1b), filter refile + dup spec (2b2065462), docs
(002dd4758).

## Filter staleness sweep (2026-11-30)

Inverted leg (`SUITE=ruby INVERT_RUNNING_MODE=true RANDOM_SEED=67537
node tasks/test.mjs mspec_ruby`) -> "Expected 21 examples to fail": 21
filtered examples pass in the inverted context. Cut 17 (kept the 4
autoload "included module" lines: their inverted pass IS the documented
shuffle dependence, they still fail - like CRuby - in the matrix order).
Full leg at the pinned seed then failed 5 of the 17 - inverted-context
luck, not staleness: ArithmeticSequence.new (ArgumentError instead of
NoMethodError under the shuffle), const_source_location Symbol-scoped
(Symbol==String gap), and the three "No behavior expectation was found"
residue names (NoMethodError#message-false, byteindex/byterindex Symbol)
- restored all 5 with their original rationale comments. Net retirements,
12 lines / +12 examples, all superseded by earlier family work:
matrix.new-private (Matrix close), 5 BigDecimal#remainder (Numeric#
remainder from the Integer close), Module#constants-public +
deprecate_constant-accessing + extend_object + to_s singleton pair
(private_constant marking, warnings cluster, iclass propagation, the
anonymous-singleton rendering), NameError.new :receiver kwarg (the lazy
NoMethodError-message work). mspec_opal inverted: 0 stale.
Final mspec_ruby leg green at 67537: 22520 examples, 0 failures
(tmp/rt/kn12.log). Commits 46d4ac397 (filters) + 6e2185180 (docs: the
format-filters formatter drops any line not matching /^ {2}fails/ - a
re-appended line without its indent or after the block end vanishes
silently; and the inverted run is a candidate list, the full-order leg is
the verdict).

## Encoding family (2026-11-30)

Emptied spec/filters/bugs/encoding.rb (138 lines) and harvested the
true failures at seed 67537: 22650 examples, 127 failures
(tmp/rt/enc1.log, per-name reasons in tmp/rt/enc_reasons.txt). 13 lines
were stale (pass at HEAD); the rest split into one cheap-fix cluster and
model-gap buckets. Scope agreed with the user: stale retirement + refile
+ cheap fixes ONLY (no tag-propagation, transcode-bytes, mutation or
identity work).

Fixed (corelib, commit e3b803bff):
- Marshal String encoding ivar: I-prefix + the :E F/T / :encoding "NAME"
  synthetic ivar merged with real ivars under one count (E first),
  symlinked symbols; the reader force_encodes instead of boxing. CRuby
  4.0.9 wire bytes pinned by /tmp/opencode/marshal_ref.rb. The UTF-8
  pair that the earlier byte-wall judgement kept filtered actually
  PASSES (the binary-comment spec file keeps 1 char per byte).
- Marshal.dump(obj, port_or_limit, line_length): Integer 2nd arg is the
  depth limit ('exceed depth limit', nil/negative inert, depth
  decrements on siblings), non-IO port answers the 'instance of IO
  needed' TypeError, IO ports get binmode+write and are answered.
- Float dump body = shortest round-trip = JS String(f) + the -0 '-0'
  sign (fixes "Float much less than 1"; the 'much greater' pair stays
  filtered - whole-valued Floats are Integer primitives, 'l+' path).
- Encoding 'locale': aliases seeds {'locale'=>locale_charmap}, name_list
  answers it, find case-folds external/filesystem/locale/internal, and
  the charmap encoding carries 'locale' in #names - guarded, because
  runtime/string pre-seeds Opal.encodings with a bare POJO and register
  runs the aliases getter before UTF-8 lands.
- Registered CESU-8, CP50221, Emacs-Mule; IBM775 as CP775's ALIAS in one
  registration (CRuby: same object, names ["IBM775","CP775"]);
  Encoding::Converter pair class + ConverterNotFoundError for the
  Emacs-Mule pairs (also from String#encode, with the 7-bit generic-loop
  exception); String#ord raises ArgumentError 'empty string';
  Integer#to_s/Number whole-valued tail answers US-ASCII tagged Strings.

Refiled encoding.rb 138 -> 102 lines, every kept line's comment names
the harvested failure; one marshal.rb line dropped (dump depth limit now
real). Trap: the codepoints/each_codepoint round-trip names pass in an
isolated leg but fail in the matrix (binary-tagged accumulator) -
judge such names in matrix order, kept filtered with that rationale.
Process.wait2 "exitstatus nil" failed once at the pinned seed, passed
twice after - subprocess-load flake, not a regression.

Full matrix at 67537 green: mspec_ruby 22548/0 (+28 examples as filters
retired), mspec_opal 1732/0, all node/minitest legs pass
(tmp/rt/matrix_enc2.log). Commits e3b803bff (corelib), 0e334f672
(filters), 4755e1ee6 (docs/AGENTS bullets).

## The BigDecimal family (closed 2026-12-02)

Rewrote stdlib/bigdecimal.rb (1459 lines) over the vendored bignumber.js
core (bignumber.js.rb kept as the arithmetic substrate; shared JS
helpers in a class-body `Opal.BDH`). Harvest at seed 67537: 170 failures
-> 0 unfiltered, filter file 159 -> 4 lines (each pinned to a number
model gap: whole-valued Float primitives, the Rational(99999999999999999999)
literal parsing to a Double).

MRI-semantics pins that drove the design (probe batteries tmp/rt/bd_probe*,
ground truth /usr/local/rvm/rubies/ruby-4.0.9):
- every Double operand (constructor, arithmetic, comparison) converts
  through the shortest round-trip JS String TRUNCATED to 16 significant
  digits (ROUND_DOWN) - BDH floatBn; constructor digits>16 on a
  non-Integer Float raises 'precision too large.', rounding to digits is
  HALF_EVEN (BD(2.5,1) => 0.2e1).
- division precision = max(MRI-prec(x), MRI-prec(y), 16)+16 (MRI prec of
  2E55 is 56 - leading-zero exponents count; divide_spec pins the
  34-digit 0.1249999998453125001759570310498489e0). That guard is what
  makes divmod == (a/b).floor hold.
- divSig answers the quotient with ONE BigInt divmod of the mantissa
  digits at three guard digits - bignumber's decimal long division costs
  ~4x the whole call at these precisions; a zero remainder settles the
  exact short return, and the old times/cmp verify disappears.
- Kernel#BigDecimal's scanner has a fast path (one regex, straight to
  new BigNumber) and a fallback for _, d/D exponents and the trailing-dot
  forms; MRI quirk: one trailing underscore on a plain integer mantissa
  parses ("12_" is 12; "1.2_" and "1e2_" raise).
- Rational partners convert at 32 significant digits; MRI's bigdecimal
  patches Integer#coerce/Float#coerce to answer a Float pair - Opal
  patches Number#coerce once (the original is captured first).
- to_i/to_int answer raw JS Numbers (to_i_spec's bignum expectation is
  literally Opal's own 2*10**4000 double); one-arg div/divmod/floor/ceil
  keep a BigDecimal copy past 2**53; to_r fills the Rational slots
  directly past 2**53 (a gcd over Doubles is garbage).
- ** splits: powInt (bounded, squaring with digit caps), fracPower for
  small exact fraction exponents, exp(y*ln x) otherwise with the answer's
  decimal exponent bounded first (BigDecimal('2')**BigDecimal('1e30')
  answered Infinity instead of spinning millions of digits).
- BigMath.log/exp (core_spec): atanh series over square-root reduction.

Accepted model gap: bignumber.js RANGE caps exponents at 1e9, so
BigDecimal('1e2000000000').exponent answers 0 where MRI says
2000000001 (no spec passes 2E100000000).

Perf (ns/op, best of two runs of tmp/bd_perf.rb, drill, same box):
  to_s        19150 -> 380    | to_s(F)   40623 -> 447  (MRI %-format rewritten over the digits)
  inspect     20348 -> 383    | <=>         791 -> 229
  /           9040 -> 4716    | %         12899 -> 8080 (BigInt divmod)
  divmod     23046 -> 12468   | -@         5185 -> 1649
  ** 5       11259 -> 9361    | > Float    3001 -> 1836
  new(String) 3053 -> 3735    | new(Integer) 1315 -> 2080 (the real parser + MRI error model)
  round(4)    2182 -> 2726    | coerce     ~2100 -> ~2600
sqrt/exponent/precision are new (old implementation lacked them; sqrt(20) 71us).
Bundle (require "bigdecimal", exe/opal): 5,250,345 -> 5,332,830 bytes (+1.57%).

Full matrix at 67537 green: mspec_ruby 22698/0 (+150 examples as the
old filter lines retire), mspec_opal 1732/0, every node/minitest leg
ok (tmp/rt/matrix_bd.log; the single Process.wait2 "returns the pid and
status" failure on the first leg is the recorded subprocess flake - the
same seed reruns green, tmp/rt/matrix_bd_rerun.log). Commits: bigdecimal
core rewrite, util rebuild, filter refile 159 -> 4 lines, AGENTS bullets
(71f2d1010, 0b48930dc, 54e96134f, dd5ad8bca).

## Process family close (spec/filters/bugs/process.rb 186 -> 61)

Closed at seed 67537: the family PATTERN leg
(`PATTERN='spec/ruby/core/process/*_spec.rb' RUBYSPECS=true`) runs 249
examples / 0 failures; full node matrix green - mspec_ruby 22826/0
(+128 examples as filters retire), mspec_opal 1733/0, every other leg ok
(tmp/rt/matrix_h6.log). Commits: `Process kill`/wait/Status faithful
delivery, SignalException shape, rlimit/priority/getpgid, spawn/exec
options, the shell-builtin exec-precheck exemption, sentinel-liveness
reaping + `wait(0)` process-group waits, `Kernel#system`'s doRaise split,
CRuby 4 SignalException/Interrupt construction, and the self-signal
disposition model (648ce7d93 .. 3316e3ced, plus FOUR.md/AGENTS notes).

Key semantics pinned against CRuby 4.0.9 probes (tmp/opencode/*.rb):
- Kernel#system answers nil (with $? at 127) for EVERY pre-exec failure -
  missing command, empty string, chdir miss, non-executable - while
  spawn/backticks/popen raise the Errno (rb_spawner's doRaise flag; the
  seam takes a no_raise: option). Its signature must keep passing every
  non-exception: keyword through to the seam as the options Hash.
- A command whose first word is a POSIX builtin (process.c posix_sh_cmds)
  skips the executability precheck AND the shell-less spawnSync wait path;
  otherwise system("exit 0") execs a binary named exit and answers 127.
- Process.kill(sig, self) follows CRuby's Init_signal handlers: with no
  Signal.trap, INT raises Interrupt and INT/HUP/QUIT/TERM/ALRM/USR1/USR2
  raise SignalException (uncaught -> the re-kill dies BY the signal, which
  is what makes the wait status signaled?/termsig); PIPE/SYS/CHLD/CONT/
  WINCH drop; the rest reach the OS. trap entries carry dispositions:
  IGNORE and nil (CRuby 4's do-nothing handler) drop, DEFAULT restores
  CRuby's OWN handler (same path as fresh, NOT the OS), and trap answers
  the previous Proc/"IGNORE"/"DEFAULT"/nil ("DEFAULT" when untrapped -
  that string re-arms the raise path through kill_spec's ensure).
- SignalException: signm aliases message; the Integer form takes an
  optional 2nd arg as the verbatim message (nil answers the class name),
  the name form takes exactly 1 arg; Interrupt.new never validates (signo
  stays SIGINT, absent arg answers "Interrupt").

The mspec_ruby silent death that hunt cost the most: legs ending with no
`N examples` line after the sentinel's `sh -c ... Killed` stderr lines
were the RUNNER SIGTERM-killing itself at ruby/core/process/... shuffle
position #1535 - exception/signo_spec.rb's `Process.kill(:TERM, pid)`
handed TERM to node instead of raising. The heartbeat was a
`warn "[DBG-FILE] #{file}"` in the mspec submodule's files loop (debug
only, never committed; restore through the submodule's git dir:
`git --git-dir=.git/modules/spec/mspec --work-tree=spec/mspec checkout -- <file>`).

Remaining 61 filter lines, each a structural wall: no Thread.new
(Signalizer kill examples, detach, last_status thread, exit!/SystemExit
thread+fiber), Process.daemon/setsid/fork (fake fork: 24 daemon lines,
wait WNOHANG fork setup, waitall Fiber), in-memory IO.pipe (close_others
data cannot cross into the child), and the Symbol==String TypeError trio.
signal/trap_spec stays !-excluded in the selection (reserved-signal and
to_int/to_str models needed first); spec/ruby/core/process/status/* stays
out of the selection too (its 6 failures - Status#== signal-death via
ruby_exe, Status.wait WNOHANG - are a separate follow-up cluster).

## Browser legs after the Process close (-R chrome / -R firefox)

The chrome leg first died AT BOOT with "not opened for writing (IOError)":
the STD streams became modeless `IO.new(1, path: '<STDOUT>')` and io_open's
fd-mode default consulted `platform.fd_flags`, which only node_compatible.js
carried. browsers.js now answers the console directions (d8e02da17).

Name-set diffs vs the stored baselines (tmp/rt/br_ruby_{chrome,firefox}2.log,
seed 67537, tmp/rt/{chrome_h13,firefox_h14}.log):
- chrome 18992 examples / 276 failures vs baseline 18975/270: ZERO new names,
  2 Encoding.aliases names gone (the close fixed them).
- firefox 18989/297 vs 18972/292: zero new, same 2 Encoding names gone, plus
  the flip-flopping firefox-only `Predefined global $= warns...` name gone -
  the gvar warning's once-per-site dedup keyed a fixed stack index, which
  SpiderMonkey's frame count collapsed onto one key for BOTH spec lambdas;
  it now keys the joined caller-frame window (f152cfcb5).
- 4 ENV "uses the locale encoding" names that broke when ca118024e made
  find('locale') answer US-ASCII on browsers: env.rb now tags ENV strings
  with the locale encoding as CRuby does (86d534f2d) - they pass on both.
- The 40 Process names + 1 SignalException name the re-filed bugs/process.rb
  activated pass on node but hit the browser wall (no rlimit/pgid/priority/
  wait/sig-list seams): moved to spec/filters/platform/{chrome,firefox}/
  (52cd42bb4), following the 64612f536 precedent.

Browser legs stay non-zero by design: unfiltered harness-residue names
("An exception occurred during: before/after :each", 24/16 in chrome etc.)
predate the close; their COUNT grows with activated examples while their
NAME never changes, so the gate is the name-set diff, not the count.

## The Etc family (closed 2026-12-02) + the rubyspec-specials backtick bug

The harvest of an emptied spec/filters/bugs/etc.rb exposed a toolchain bug
that had hidden whole spec blocks for a decade: `nodes/rubyspec.mjs` (the
`rubyspec_specials` compile-time guards, ported byte-for-byte from the
2015 Ruby toolchain's mspec_special_calls.rb) DROPPED every
`platform_is`/`platform_is_not` call whose arguments OR block body
contained a backtick. `` platform_is_not :windows do; @gid = `id -g`; end
`` - ruby/spec's getgrgid/getpwnam/getpwuid, kernel/backtick_spec and
others - compiled to nothing: "0 examples, 0 failures", silently.

The specials make exactly one static decision: a literal `:opal` argument
(`platform_is_not :opal`/`not_supported_on :opal` blocks never run under
Opal, so they are dropped). Everything else is emitted as an ordinary
runtime call for mspec's guard machinery - an xstring only means the
guard cannot be decided statically. The fixture rubyspec/filters.rb + a
new spec/lib/compiler/rubyspec_specials.test.mjs pin it.

Activation effect: mspec_ruby 22826 -> 22865 examples; of the newly
registered ones exactly ONE fails on node - Kernel#` "handles invalid
UTF-8 bytes in command" (the node popen seam reads the child through a
lossy UTF-8 decode, invalid bytes collapse to U+FFFD) - filtered in
bugs/kernel.rb. The 22864-example matrix run is green.

stdlib/etc.rb: SC_*/CS_PATH constants at glibc numbers (CRuby's answers
on Linux), sysconf() reading the lazy `getconf -a` table through the
IO.popen seam on the node runner only (Node has no sysconf; browsers
cannot spawn, and POSIX lets the variables be undefined, so they answer
nil, which the spec accepts), SC_VERSION = the 200809 _POS2_VERSION
baseline (getconf -a prints no VERSION), confstr(CS_PATH) falling back to
the POSIX default '/bin:/usr/bin', unknown numbers raising
Errno::EINVAL ("Invalid argument - sysconf"), non-Integer names raising
TypeError via to_int. etc.rb keeps exactly one filter line: the
getgrgid multiple-threads example (Thread.new wall).

Browser legs after the fix (RANDOM_SEED=67537, tmp/rt/{chrome_h15,
firefox_h15}.log): chrome 19008/276, firefox 19005/297 - ZERO new
failure names vs the h13/h14 baselines. The 8 process-using etc spec
files are already excluded from the browser selections (spec/selection/
{chrome,firefox,edge,safari,quickjs}), so the newly-activated guard
lambdas (IO.popen at load time!) never run there; the sysconf/confstr
specs pass on browsers with the undefined-variable answers.

Popen byte fidelity (the Kernel#` invalid-UTF-8 wall):
- Compile side: the parser decodes broken \xHH escapes to U+FFFD in every
  string node's `unescaped`, and XStringNode#compileSend used it directly,
  so `echo "testing\xC2 ..."` sent U+FFFD to the shell. Fixed by compiling
  xstring parts through stringPieces/OpalStrPiece (the %q-style path: a
  broken segment becomes a $str("...\xC2...","BINARY") byte-per-char
  piece); literalKind now maps %x to "double". Fixture
  spec/lib/fixtures/compiler/misc/xstr_shell.rb pins the generated shape
  (shell-send form only: backtick_javascript files keep raw %x{} bodies).
- Read side: the process_spawn wait path answered res.stdout.toString(),
  a lossy UTF-8 decode (invalid byte -> U+FFFD). It now decodes with a
  fatal TextDecoder try and falls back to latin1 (one char per byte),
  returning stdout_raw/stderr_raw flags; Kernel#` tags a raw answer as a
  boxed String with binary_encoding BINARY and set_encoding(default_external)
  (label only) - the io/buffer.rb decode_buffer model. Valid UTF-8 output
  still decodes to characters; the encoding label follows default_external
  either way (CRuby probed: `echo disc`.encoding answers Shift_JIS when
  default_external is Shift_JIS, even for the raw case - the label is
  never BINARY).
- Model nuance kept out: the COMMAND side. `echo "testing\xC2 a"`'s
  literal is BINARY char-per-char in Opal (CRuby tags it UTF-8 carrying
  the raw 0xC2 byte), and node cannot put a raw 0xC2 character into a
  spawn string; the command reaches the shell as c3 82. The spec still
  passes because String#== compares characters and .b on the U+00C2 char
  answers byte 194, matching CRuby's stream byte - so no command-side
  byte transport was added (node's spawn takes JS strings, and the
  shell-joined argv is UTF-8-encoded by the OS layer anyway).
- Filter line removed from spec/filters/bugs/kernel.rb; runtime pin
  spec/opal/core/kernel/backtick_bytes_spec.rb covers backtick raw +
  valid bytes, \302 printf, the \x-escape command literal, and the
  IO.popen read path. mspec_ruby 22864 -> 22865 examples, 0 failures
  (RANDOM_SEED=67537, full matrix tmp/rt/matrix_h20.log all-ok).
- Browser legs after (tmp/rt/br_ruby_{ch,ff}_h20.log): chrome 19008/276,
  firefox 19005/297, ZERO new failure names vs the h15 baselines.

The warnings family (spec/filters/bugs/warnings.rb closed - file gone):
- Constant re-assignment now warns like CRuby's rb_const_set: "$lf$:LINE:
  warning: already initialized constant OWNER::NAME" plus "previous
  definition of NAME was here" from the earlier $const_locs stamp, gated
  on $VERBOSE not nil (false still warns; only nil silences), emitted
  through Warning.warn. An autoload placeholder never warns; the
  class/module keyword paths pass no_warn (6th $const_set arg from
  klass_def/module_def - CRuby raises "is not a class/module" with a
  previous-definition NOTE there, never a warning; a reopen never
  re-enters $const_set at all). Module#const_set gets its stamp from the
  compiler, so Struct.new('Person') re-definitions warn from the
  corelib/struct.rb site (CRuby says "redefining constant", the specs
  match /constant/). const_added now fires on EVERY set, re-definitions
  included (CRuby probe) - not only on new constants.
- Deprecated-gvar warnings now carry the "warning: " prefix ("warning:
  non-nil '$,' is deprecated"): mspec's regex requires it, and
  Warning.warn writes messages verbatim (Kernel#warn's prefix logic
  lives in Kernel, not the sink). The once-per-call-site dedup joins
  stack frames 2..5 as the key: SpiderMonkey frames lack the corelib
  file name, so the fixed index / file-name filter collided call sites
  and made $-0, $/ and $; shuffle-dependent on the firefox leg (the
  joined-window shape corelib already uses for $=).
- Hash#fetch warns "block supersedes default value argument" when both
  the default and a block are given (same as Env#fetch/Array#fetch).
- Harvest verdicts: the Array#join $, warning and the one-line pattern
  matching "Warning NameError" lines were STALE (pass already); the
  predefined_spec $-0/$/$\ "makes a new frozen String" lines too
  (unsupported/predefined.rb). Compound-constant &&=/op= (language),
  Module#const_added re-definition, Module#const_set overwrite and the
  privacy "remain private even when updated" lines all closed with the
  reassignment warning. Warning non-Symbol category (2 lines) stay:
  the spec's String category IS the legal :noop Symbol (Symbol is
  String). The Performance-warning-for-Integer#+ line stays (CRuby's
  JIT). "Warning.[]= :deprecated" and "Warning.warn returns nil" pass
  on node but use ruby_exe - filtered into
  spec/filters/platform/{chrome,firefox,edge,safari,quickjs}/warning.rb.
- mspec_ruby 22865 -> 22888 examples (+23 unfiltered), 0 failures
  (RANDOM_SEED=67537, full matrix tmp/rt/matrix_w2.log all-ok). Browser
  legs after the dedup fix + platform filters (tmp/rt/br_ruby_{ch,ff}
  _w2.log): chrome 19029/276, firefox 19026/297 - failure-name SETS
  identical to the h15 baselines.

The base64 family (spec/filters/bugs/base64.rb closed - file gone) plus the
set/timeout/english/objectspace survey:
- stdlib/base64.rb reimplemented over CRuby's base64 0.3.0 gem semantics
  (the gem is pure delegation to pack("m")/unpack1("m")/m0): encode64 wraps
  at 60 columns with a trailing newline; strict_* rejects every non-RFC
  form AND CRuby's m0 canonical rule that the bits of the last data
  character no output byte consumed are zero ('+/==' raises, 'MQ==' answers
  a byte - the old unpack m0 regex missed that second half); urlsafe_*
  mirrors the gem (tr + auto-padding on decode). Tags: encoders US-ASCII,
  decoders BINARY.
- The decoders answer bytes passed through a well-formed-only UTF-8
  pre-decode (overlong, surrogate, past-U+10FFFF and broken sequences
  leave their bytes as single characters) before the BINARY label - that
  is exactly what the parser compiles hex-escape literals of UTF-8-source
  files to, and Opal == compares characters. String#unpack("m"/"m0")
  instead got its own RAW decoder in corelib/string/unpack.rb: its spec
  files are binary-encoded source, where the literals pin one character
  per byte. The raw-vs-decoded split is source-encoding driven; it also
  cut the corelib -> stdlib `require 'base64'` dependency.
- Random#urlsafe_base64 never worked: it passed `padding` positionally to
  the kwargs-only Base64.urlsafe_encode64, and corelib/random/formatter.rb
  used ::Base64 without requiring it. Fixed + pinned by
  spec/opal/core/random/formatter_spec.rb.
- Harvest verdicts for the survey families (all at RANDOM_SEED=67537):
  English - the "$IGNORECASE to $=" filter line matched no example in the
  current ruby/spec (dead line, dropped); the two 1/0 names are the
  Integer#/ raw-division wall. Set - all 4 are primitives/dup-identity
  walls (1.0 IS 1 pair pin; String#dup of a primitive answers the same
  value). Timeout - all 3 need a watcher thread (Thread unsupported) and
  bare sleep must not block, so no deadline can fire. ObjectSpace - all 5
  verified walls: Symbol==String non-reference, proc/block capture-time
  self never stamped on the JS function (probed: block functions carry no
  $$s, so Proc#binding's receiver is nil - only Method#receiver is
  observable), no eval on a Proc#binding, no threads. Filter comments
  rewritten with the real rationale.
- mspec_ruby 22888 -> 22895 (+7 base64 examples), mspec_opal 1737 -> 1740
  (formatter pins); full matrix all-ok (tmp/rt/matrix_b1.log); chrome
  19036/276 and firefox 19033/297, failure-name SETS identical to the h15
  baselines (tmp/rt/br_ruby_{ch,ff}_b1.log).

---

## FINAL STATE — Ruby 4.0 complete (accepted)

Closed the last four open families: **popen** (spec/filters/bugs/open3.rb
gone; IO.popen/Process.spawn/wait/detach/$? over sentinel-sh scripts),
**warnings** (spec/filters/bugs/warnings.rb gone; constant
re-assignment, deprecated gvars, Hash#fetch), **base64**
(spec/filters/bugs/base64.rb gone; base64 0.3.0 gem semantics, strict
m/m0, the raw-vs-decoded split against unpack) and the small survey
families **set / timeout / english / objectspace** (verified model walls,
filter comments rewritten with the real rationale).

Full matrix at RANDOM_SEED=67537 (tmp/rt/matrix_b1.log): mspec_ruby
**22895 examples / 0 failures**, mspec_opal 1740 / 0, every other suite
ok. Browser legs chrome 19036/276 and firefox 19033/297 with
failure-name sets identical to the stored baselines. HEAD of `for_four`
is `d69186c87`.

### Everything done (one line each)

- Version stamp 4.0 (RUBY_VERSION, rbconfig, parser default, ruby_version
  guards), ruby/spec refreshed, mspec refreshed.
- Language: `it` parameter, one-line pattern match, hash-syntax
  precedence, pinned `&&=`, for-scope leak, assignment evaluation order,
  keyword-argument family (**nil, **nil call guard, ruby2_keywords).
- Corelib families closed: String (incl. boxed `<<`/concat/clear,
  byteslice/splice, succ/upto, to_f, tr), Array (set ops, pack/unpack
  cursor model), Hash (compare_by_identity/carry, inspect, encoding
  ivar), Integer / Float / Numeric / Rational / Complex (model-gap pins
  filtered), Range, Regexp (named captures, subexpression calls,
  validation), IO (buffered-write emulation, pipes, popen), File/Dir
  (path validation, encodings, Dir fds), ARGF, Kernel (raise/cause,
  warn/print/puts split, predefined globals, sleep), Method/UM/Proc
  (original_name, super_method, source_location, parameters metadata),
  Binding (hidden implicit params, ivar filtering), Module (visibility
  reporting incl. module_function/Kernel tables, private constants,
  refinements API, attr return value), ObjectSpace (each_object/_id2ref,
  finalizers), Exception (backtrace shape, full_message, detailed_message,
  Errno/SystemCallError model), Marshal (SafeMarshal-style read/write
  incl. user-defined `U:`, encoding ivar, link table), Time/Date/
  DateTime, Struct, Enumerable/Lazy value packing, thread (Thread stub
  with real semantics), process (spawn/system/wait/kill/Signal model),
  at_exit/END shutdown, GC stub, Encoding (locale trio, aliases,
  compatible?), Base64, Set, StringIO, URI, CSV, CGI, singleton/
  delegation, Refinement, TracePoint (limited), env/English/timeout/
  objectpace survey families.
- exes: drill is the runner, exe/ruby standalone with compile cache
  keyed by OPAL_COMPILER_KEY + OPAL_PROGRAM.

### What is NOT done, and why it cannot be

2624 filter lines remain (`spec/filters/bugs/` + `spec/filters/
unsupported/`); each carries a rationale comment. They fall into the
deliberate Opal model gaps — not unfixed bugs:

1. Mutable String methods (the `!` bang pair, `[]=`, slice!, setbyte,
   insert, prepend, replace and the specs that need them — the biggest
   share of unsupported/string.rb, parts of stringio/io/argf): Opal
   Strings are immutable JS primitives + boxed String objects with no
   mutable character store; mutation is out of scope forever (user
   decision). The `<<`/concat/clear box layer is NOT widened.
2. Symbol ≡ String (unsupported/symbol.rb, the payload-symbol Marshal
   lines, keyword-name message spellings, `Hash.[]` element-type names,
   Set member reference-identity examples): no runtime way to tell a
   Symbol from a String.
3. The number model: whole-valued Float primitives ARE Integers, so
   CRuby pair pins like `1.quo(0)` vs `1.quo(0.0)`, `0 ** -1` vs
   `0 ** -1.0`, Integer#/ floor-division vs Float#/ Infinity cannot both
   hold (unsupported/float.rb, integer.rb's floor-/ lines — tried and
   REVERTED, filters/bugs/bignum.rb's 2**53 spec-literal rounding,
   parts of pack_unpack's j/J/q/Q/l/L lines).
4. No method-visibility ENFORCEMENT model (unsupported/privacy.rb
   dispatch lines): visibility *reporting* is faithful; `private` methods
   stay callable, `ObjSpace`-style refinements outside `using`.
5. No threads (unsupported/thread-adjacent lines, timeout.rb's 3 names):
   a watcher thread cannot fire a deadline; bare sleep must not block.
6. Binding-eval new-local cluster (binding.rb): eval declares locals in
   the evaluated program; `local_variable_set` of an unknown name leaks
   a JS global — order-dependent by construction.
7. GC / object liveness (finalizer "runs after the object is unreferenced"
   names, WeakMap/WeakRef collection timing): no GC control in JS.
8. Proc/block capture-time self (`$$s` is never stamped on block
   functions) — ObjectSpace `each_object(:proc)`/Proc#binding receiver
   names, some Binding#receiver lines.
9. CRuby-implementation-visible seams the specs probe through
   `ruby_exe`/IO.popen processes on platforms without them (filtered
   into spec/filters/platform/*), JIT performance warnings, `--jit`,
   `frozen_string_literal` magic-comment copy semantics for `+@`.
10. ruby/spec `!`-excluded files and PATTERN-only files (e.g.
    complex/marshal) that the matrix never runs.

Nothing in the remaining inventory is a plain bug: every family was
harvested at RANDOM_SEED=67537, its survivors verified with CRuby 4.0.9
probes, and either fixed or pinned with the rationale above in the
filter file itself.
