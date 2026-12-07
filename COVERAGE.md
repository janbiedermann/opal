# Compiler-supported coverage for Opal — investigation and implementation plan

**WORKING DOCUMENT — do not commit.** Drop the final decisions into `AGENTS.md`
bullets and `docs/coverage.md` as the phases land; trim this file as they do.

Status: **P1 + P2 + P3 landed** on `under_cover` (`01233cfd7` begin.mjs shape
fix, `cfeb0f31f` the `coverage` option, registry, CLI flags and loader wiring,
`def66996c` real-path registry keys + CRuby line-event semantics, `c7f2cf399`
the `Coverage` module and its seams). `library/coverage` runs green as a
dedicated job: `COVERAGE=true PATTERN='spec/ruby/library/coverage/*_spec.rb'
node tasks/test.mjs mspec_ruby` (17 examples, 0 failures; 4 filtered: 3
eval-mode/Symbol cases). P2 decided against `Coverage.line_stub` — CRuby
answers trackable-lines-with-zeros, which needs a parse, and no ruby/spec
example uses it. P4 (at_exit dumps + the matrix seam) is next.

---

## 1. Goal

Give Opal a real code-coverage measurement that works **in the compiler** — so
that the same mechanism runs on Node.js and in the Chrome/Firefox runners — and
build on it:

1. a Ruby-side `Coverage` module that answers the ruby/spec suite
   (`spec/ruby/library/coverage`) as far as its semantics allow,
2. the test matrix runnable with coverage (`npm test -- --coverage`),
3. a `tasks/coverage.mjs` (npm `coverage`) reporting the percentage of covered
   lines per group — `opal/corelib`, `opal/runtime`, `stdlib`, `lib` — and
   comparing against a previous commit/branch, **failing on any reduction**,
   exactly like `tasks/codesize.mjs` gates on size,
4. user-facing docs in `docs/coverage.md`.

Non-goals for now: branch/method coverage, V8-native coverage, coverage of the
JavaScript toolchain (`lib/opal/**/*.mjs` — see §10), and packaging the gem-era
Coveralls flow (its leftovers were deleted in `fc10f55`).

---

## 2. What ruby/spec pins (the target semantics)

The pinned suite (`spec/ruby/library/coverage/`, ruby/spec @ `ee83ee683`) is:
`start_spec`, `result_spec`, `peek_result_spec`, `running_spec`,
`supported_spec`, plus fixtures `some_class.rb`, `second_class.rb`,
`start_coverage.rb`, `eval_code.rb`. Not in `spec/selection/common` today;
Opal answers `RUBY_VERSION = '3.2.0'` (`opal/corelib/constants.rb:5`), so the
`ruby_version_is '3.1'` and `'3.2'` guards all bite.

The fixtures pin the array shape precisely:

- `Coverage.result` → `{absolute_path => per-line array}`, one entry per file
  line (the 16-line `some_class.rb` answers a 16-entry array);
- `nil` — no code on that line (blank, comment, `end` keyword);
- `0` — code that never ran (un-called method body);
- `N` — hits; `class`/`def` lines count **when the file loads** (1 each);
- `Coverage.start` twice → `RuntimeError 'coverage measurement is already
  setup'` (3.1+); `Coverage.result` twice → `RuntimeError 'coverage
  measurement is not enabled'`;
- files loaded *before* `Coverage.start` never appear; nothing loaded during
  the session → `{}`;
- `peek_result` → same data, non-stopping, two peeks equal;
- `Coverage.running?`; `Coverage.supported?(:lines)` → true; `:branches`,
  `:methods`, `:eval` may answer false; unknown modes → false; non-Symbol →
  `TypeError`;
- 3.2 kwargs form `Coverage.start(lines: true, eval: true)` → results become
  `{path => {lines: [...]}}`, and `eval` coverage tracks `eval(src, bind,
  "test.rb")` — phase 2;
- `load` of the same file in a second session re-measures from zero
  (second run gives the same result).

`line_stub` (Ruby 3.2, `'*'` for no-code lines, `' '` for code lines) has no
spec at this pin, but simplecov wants it — cheap from the same data, so
implement it anyway.

---

## 3. Investigation

### 3.1 State today

Nothing measures coverage: no task, no flag, no `stdlib/coverage.rb`
(`require 'coverage'` → LoadError). The coveralls-era leftovers were removed
(`fc10f55`); `TODO.md` still lists `coverage`. The c8/nyc entries greppable in
the tree belong to vendored npm packages (`stdlib/dependencies/{ws,js-yaml}`),
not to this repo.

### 3.2 Engine-native coverage is not a viable base for the Ruby module

Investigated per runner; each fails a hard requirement of the suite —
`Coverage.result` must answer **synchronously, mid-program**, and MSpec
cannot await:

| platform | mechanism | verdict |
|---|---|---|
| Node.js | `node:inspector` Session + `Profiler.startPreciseCoverage`/`takePreciseCoverage` | works, but callback/async-only: a synchronous Ruby frame cannot pump the event loop, and the `# await:` poison is out of reach for MSpec (AGENTS: *MSpec cannot await*). `NODE_V8_COVERAGE` dumps only at process exit and must be set before spawn — can't follow a mid-run `Coverage.start`. ❌ as the `Coverage` module; keep as a possible *extra* export for branch coverage later. |
| Chrome | CDP `Coverage.startPreciseCoverage`/`takePreciseCoverage` exist in the vendored `chrome-remote-interface` protocol | the CDP client is the drill **parent** process; the Ruby program runs in the page; no synchronous page→CDP round-trip (`Runtime.addBinding` is one-way). ❌ |
| Firefox | WebDriver BiDi has **no coverage module**, and BiDi is Firefox's only remote protocol (CDP gone since 129, per AGENTS) | ❌ outright |
| everywhere | V8 block coverage is function/range granularity over compiled JS; mapping ranges back through the Opal source map (`lib/opal/compiler/source_map/file.mjs`) to CRuby-style per-line hit counts is a lossy impedance mismatch | semantic divergence guaranteed |

**Decision: compile-time instrumentation.** A transform injects per-line
counters into the generated JavaScript, and a small runtime registry collects
them. It is synchronous, identical on all three runners, needs no platform
seam, and maps 1:1 onto CRuby's per-line model.

### 3.3 The plumbing it builds on (verified this session)

Compiler core (`lib/opal/compiler/`):

- `compiler.mjs:41-94` — the `OPTIONS` table; adding `coverage: { default:
  false }` plus an `isCoverage` getter is the whole surface (option lookup at
  `option()` :136-152; magic comments optional).
- `parse()` (:279) wraps the tree in a synthetic `OpalTop` node and runs
  `transform(this, ast)` — `transforms/index.mjs:60-65` runs `PASSES`
  (`pass(compiler, ast)`), each gated on the parse census; a pass may also
  early-return on `compiler.option(...)` (that's the gate for coverage).
- `transforms/walk.mjs` — `eachChild`/`mapChildren`/`bodyOf` is the generic
  AST walk/replace API.
- **Synthetic-node precedent ×2**: `requireNode()` (`compiler.mjs:100-104`)
  builds raw `{type: 'CallNode', ..., synthetic: true}` objects;
  `dot_js_syntax.mjs` rewrites `.JS` calls to custom types (`OpalJsCall`)
  that `nodes/js_property.mjs:30` compiles via `this.handle('OpalJsCall')`.
  A coverage pass emits the same shape.
- `nodes/top.mjs:95` — a requirable file's body becomes
  `Opal.modules["x"] = function () { ... }`; everything lexical below it
  closes over its `var`s — so a **file-level counter variable is visible
  from every compiled method body** in the file (Opal compiles defs into JS
  functions nested inside that module function).
- `rubyspec_filters` (`OPTIONS`, `transforms/rubyspec_filters.mjs`) is the
  precedent for a compiler option carrying a data payload.

CLI plumbing (shared by `exe/opal` and `exe/drill`):

- `cli/options.mjs:86` — `--enable-source-location` is the exact template for
  a `--coverage` flag entry (`set('coverage')`); the ENTRY list (:137) is
  opal's, and `drill/options.mjs:52-65` (Compiler Options section) is
  drill's.
- `cli/program.mjs:17-21` — `COMPILER_OPTION_NAMES` is how a CLI key reaches
  every built file's compile; `:151-154` — `--verbose`/`--debug` show the
  pattern for emitting a runtime flag line (`builder.buildStr(..., {
  no_export: true })`) → `Opal.coverage_compile = true` for runtime requires.
- `builder/builder.mjs:61-79` + `builder/processors.mjs:150` — compiler
  options flow into `new Compiler(source, {...options, file})` for every
  statically built file (drill builds the whole program: opal boot, mspec,
  spec files — *including on the node runner*: `runners/system.mjs` writes
  one bundle file and spawns `node` on it via `runners/nodejs.mjs`).

Runtime require (files *not* in the bundle — mspec's fixture `require`s of
absolute paths):

- `opal/runtime/boot.js:493,507` — `Opal.require`/`Opal.load` dispatch to
  `Opal.platform.load_file(path)` for a missing module.
- `opal/runtime/platforms/node_compatible.js:905-919` — the node loader
  builds `new Opal.Opal.Compiler(ruby, Map{requirable, file})` per require
  (uncached). Adding `.set('coverage', ...)` gated on `Opal.coverage_compile`
  instruments fixture files at load time. **`browsers.js` has no `load_file`
  at all** — browsers cannot runtime-require `.rb`, so the fixture-driven
  coverage specs run on nodejs only (platform selection/filters).
- `lib/opal/exe/runtime_loader.rb` — the exe/ruby/exe/irb loader
  (`cached_compile`, :76 `{file:, requirable: true}`); **its cache key at
  :115-120 digests only `[source, file, kind, compiler_key]` — options are
  NOT fully in the key despite the docstring. The coverage flag must be added
  to that digest** (a non-instrumented `~/.cache/opal-ruby` entry would
  otherwise silently serve coverage runs).
- Cache safety elsewhere is already there: `processors.mjs:160` keys the
  builder FileCache on `[processor, filename, source, options]` and
  `cache.mjs:60-61` digests that whole array — a `coverage: true` compile
  can never collide with a cached plain compile.

Collecting the result (program exit):

- `Kernel#at_exit` is real (`opal/corelib/kernel.rb:289`); `Process.exit`
  raises `SystemExit` (`corelib/process.rb:185`) and the Opal queue top runs
  `$__at_exit__` in reverse order (`opal/runtime/misc.rb:37-40`; async
  variant `stdlib/await.rb:41-44`) **on every platform** — including
  browsers, where the exit handshake (`runners/browsers.mjs:263-269,
  :340-343, :394`, a *synchronous* XHR to `/exit`) happens after.
- `runners/browser_server.mjs:36-38,82-84` — the in-run dev server already
  dispatches POST routes guarded by a shared secret (`/exit` is one). A
  `/coverage` route receives the dump from the browser with zero changes to
  the CDP/BiDi interfaces.
- `runOpal` (`tasks/testing/common.mjs:63`) spawns drill as a child that
  inherits the environment → an `OPAL_COVERAGE_OUTPUT` directory env var is
  all the task harness needs to thread through.

Spec-suite harness:

- `tasks/test.mjs` parses suites/flags and hands Opal suites to
  `tasks/testing/mspec.mjs` (:132-134: the drill argv) and
  `tasks/testing/minitest.mjs`; env flows via `envData` (written into the
  generated runner file as `ENV[...] = ...` — so env settings reach even the
  mspec *Ruby* process, and `ENV` reaches probes spawned through `exe/ruby`
  by mspec's `ruby_exe` helper).
- `tasks/testing/mspec_special_calls.mjs` is the `--plugin` compiling spec
  files with `rubyspec_filters`; spec files become requirable bundle assets
  executed when MSpec requires them — which matters for *when* a file
  registers (at module execution, see §4.3).
- Platform selection: `spec/selection/{common,chrome,firefox,node}` (`!`
  lines exclude); filters: `spec/filters/{bugs,unsupported,platform/*}` read
  both at compile time (special-calls plugin) and at run time.

CI: `.github/workflows/build.yml` gates `performance` and `codesize` as
matrix entries with `fetchdepth: '0'` + `base_ref` (`GIT_BASE_REF`), compared
by checking the ref out with `git checkout --recurse-submodules`
(`tasks/codesize.mjs:143-149`).

---

## 4. Design

### 4.1 Compiler: option + transform + synthetic nodes

- `OPTIONS` gains:
  ```js
  // Injects per-line coverage counters (lib/opal/compiler/transforms/coverage.mjs)
  coverage: { default: false },
  ```
  plus `get isCoverage()`.
- New pass `transforms/coverage.mjs`, appended to `PASSES`, running only when
  `compiler.option('coverage')` is true (option gate, not census). It walks
  the tree with `mapChildren` and:
  - at the top-level body of the `OpalTop` (i.e. the file's / module
    function's first statement), prepends a synthetic
    `{type: 'OpalCoverageRegister', file, totalLines, lines: [...]}` node
    (built like `requireNode`/`dotJsSyntax` do);
  - before every statement inside every `StatementsNode` body (file top
    level, class/module bodies, method bodies, block bodies, rescue/ensure
    bodies, loop bodies...), prepends `{type: 'OpalCoverageHit', line}`
    keyed on the statement's `location.startLine`. Single-statement bodies
    (the `bodyOf` shape: `while ... do one_stmt`, `def m = expr`) are
    covered by the enclosing statement's own hit — documented deviation,
    matches CRuby ≤3.0 attribute rules more than 3.2's.
- New node handler `nodes/coverage.mjs` (registered like `js_property.mjs`'s
  `handle('OpalJsCall')`) emits:
  - register: `var $cov$ = Opal.$coverage_register("<file>", <totalLines>,
    [<counted lines>]);`
  - hit: `$cov$[<line>]++;`
  Both carry the node's `location` so fragments keep source maps intact
  (`fragment.mjs`), and hit fragments are `skipSourceMap`-eligible if noise
  shows up.
- Why a file-level `var` works: the register statement is the first thing in
  the module function (`top.mjs:95`), and every method/block of the file
  compiles to JS functions nested inside it → lexical capture, zero lookup
  cost per hit beyond one array index.
- Statements on one line share a slot (two hits, sum) — CRuby ≤3.1 does the
  same. `end`, comments, blanks register nothing → they stay `nil`.

Cost (to measure, §9): one `var` declaration + one array increment per
statement line, per execution. Expected run-time impact low single-digit
%; compile-time impact = one extra AST walk (the pass copies via
`mapChildren`).

### 4.2 Runtime registry (`opal/runtime/`)

A tiny always-on JS helper (`opal/runtime/coverage.js`, registered in the
runtime requires list) — must not grow boot cost:

```js
Opal.coverage = {
  counters: Object.create(null),   // path -> {total, lines, hits: Int32Array}
  active: false, tracked: [],      // the Coverage.start session
  compile_enabled: false,          // runtime-compiled files instrumented
};
Opal.coverage_register(file, total, lines) { /* create-or-reuse the entry;
  push to tracked when active; return hits array */ }
```

Semantics that fall out of *register-at-module-execution*:

- a file appears in results iff its module function **runs while
  `active`** — exactly CRuby's "loaded while coverage runs" rule (boot-time
  opal/corelib, the mspec runner file and the spec file itself register
  before any `Coverage.start` → never tracked; a fixture required inside an
  example registers inside the session → tracked);
- re-`require` after `$LOADED_FEATURES.delete` re-executes the module
  function: `coverage_register` reuses the same entry → counts accumulate
  for a double `load` within one session (CRuby does the same);
- `Coverage.start` clears `counters` + `tracked` → a fresh session re-measures
  from zero ("second run gives same result" spec).

### 4.3 `stdlib/coverage.rb` — the Ruby API

Faithful to the pinned specs: `Coverage.start(merge: false, **modes)`
(already-running → `RuntimeError 'coverage measurement is already setup'`),
`result` (stops; second call → `'coverage measurement is not enabled'`;
default form returns path→array built from the registry: `Array.new(total)`
filled `nil`, then each counted line → `hits[line]`, so unrun code answers
`0` and file length = file length in lines), `stop` (alias semantics per
spec), `peek_result` (copy, keeps running), `running?`, `supported?`
(`:lines` → true; `:branches`/`:methods`/`:eval` → false until phase 2;
unknown → false; the Symbol/`TypeError` checks are impossible — Opal's
`Symbol == String`, see §10), `line_stub` (`'*'` no code, `' '` code).
The kwargs form (`lines:`/`eval:`) and the `{lines: [...]}` result shape:
phase 2; until then those two result_spec examples are filtered.

Also: `at_exit` registration when coverage is compiled in
(`Opal.coverage_compile`) → dumps §4.5; `require 'coverage'` in a normal
program works with no CLI flag (in-process `Coverage.start` around
`require`'d files, the simplecov use case — the files must be compiled with
the flag on, i.e. the program was run `--coverage`).

### 4.4 Flag plumbing

Static builds (drill/opal bundles — every file the Builder compiles):

- `--coverage` in `cli/options.mjs` ENTRY (opal's list + drill's Compiler
  Options section), added to `COMPILER_OPTION_NAMES`.
- `Program#createBuilder` also emits (when the flag is set) a boot line
  `Opal.coverage_compile = true` via the `buildStr("(flags)",
  no_export: true)` pattern — so the *runtime* loaders instrument too.

Runtime requires:

- `node_compatible.js` `load_file`: `.set('coverage', !!Opal.coverage_compile)`
  on the Compiler Map;
- `runtime_loader.rb` (`exe/ruby`, `exe/irb`): `compile_feature` passes
  `coverage: true` when `ENV['OPAL_COVERAGE']` is set (this loader answers
  for programs started *without* the CLI flag — mspec `ruby_exe` probes),
  and **`cache_entry` adds the flag to its digest** (fix §3.3 finding);
  `Opal.coverage_compile` set from the same env at boot.

### 4.5 Result extraction (the dump)

`OPAL_COVERAGE_OUTPUT` = a **directory**; every instrumented process writes
one dump file `dump-<pid>.json` (pid + per-run token avoids races — mspec
spawns probes concurrently). The at_exit hook branches on platform:

- node: `fs.writeFileSync` (sync — safe in at_exit; boxed-String rule:
  `String(...)` around the JSON path inside the x-string);
- browsers: synchronous XHR `POST /coverage` with the JSON body, through the
  existing `browser_server.mjs` guarded-route machinery (same pattern as the
  `/exit` preload at `browsers.mjs:394`); the server writes the file beside
  the run before the exit handshake ends the page.

Dump JSON: `{"<abs path>": {"total": N, "lines": [counted lines], "hits":
[line-indexed counts]}}`. The task merges dumps by summing per line
(union of files). `OPAL_COVERAGE_OUTPUT` unset → the dump is skipped;
`Coverage.result` still works in-process.

### 4.6 What counts as "covered"

C0 line coverage, statement granularity: a registered statement line is
*covered* when its hit count > 0. Per-file percentage = covered registered
lines / registered lines. The task's groups (path prefixes against the repo
root): `opal/corelib/`, `opal/runtime/` (only the `.rb` runtime files and
`coverage.js` are instrumentable — the other `opal/runtime/*.js|rb` helpers
compile as runtime-mode Ruby; the pure-JS files report n/a), `stdlib/`,
`lib/` (the Ruby programs `lib/opal/exe/*.rb` and `lib/` — see phase 6 for
why this group needs coverage-built exes), everything under `spec/`,
`test/`, `examples/`, `benchmark/` runs but is **reported separately and
excluded from the gate** (it is the measuring stick, not the measured).

---

## 5. Running the tests with coverage

`tasks/test.mjs --coverage` (and `npm test -- --coverage`):

- sets `OPAL_COVERAGE_OUTPUT=<tmp/coverage/<label>>` and `OPAL_COVERAGE=1` in
  the suite env, and appends `--coverage` to the drill argv in
  `tasks/testing/{mspec,minitest}.mjs`'s `runOpal` calls;
- eligible suites: `mspec_opal`, `mspec_ruby`, `minitest_cruby` (all
  platforms; the browser ones exercise the `/coverage` dump route),
  `minitest_node`; the `spec/lib/*` node-test suites spawn exes themselves —
  their contribution lands only with phase 6 (coverage-built exes);
- `RANDOM_SEED` is printed and reused by the harness — `tasks/coverage.mjs`
  pins one seed for both sides of a comparison so coverage sets are
  reproducible;
- **default-on?** No for the local matrix (instrumentation costs compile and
  run time on every ordinary run, and coverage wants pinned seeds and
  tmp output); yes in CI, as its own matrix job (§6) — the same split
  `performance`/`codesize` use. If the phase-1 measurement (§9) comes back
  cheap (< ~5% wall on the matrix), revisit flipping node-only default-on.

---

## 6. `tasks/coverage.mjs` — the percentage task

Modeled on `tasks/codesize.mjs` (same CLI shape, same compare/gate skeleton):

```
npm run coverage                       # current checkout only
npm run coverage -- <ref>              # compared with <ref>
GIT_BASE_REF=master npm run coverage   # the CI form
```

- runs the suite set (§5) with `--coverage` for the current tree into
  `tmp/coverage/current/`, then `git checkout --recurse-submodules <ref>`
  (clean tree required — the codesize trap), same suites, **same seed**, into
  `tmp/coverage/previous/`, checks back out, merges dumps per side;
- prints, per group, the codesize-style line
  `corelib : 68.42% (2154/3148) -> 68.90% (2170/3149)  (+0.48 pp)` and a
  covered-lines count, then a `--- Failures ---` block;
- gate: **any group's percentage lower than the ref's → FAIL** (exit 1),
  plus a FAIL if a group present in the ref is missing now. Percentages are
  deterministic (fixed seed, fixed selection/filters) so no threshold slack;
  if runs drift, an epsilon constant is the escape hatch, not an env knob;
- a ref without compiler coverage support (predating this feature) answers
  "ref predates coverage support, cannot compare" and exits 0-with-warning
  when asked by CI, exits 1 when asked explicitly;
- top-10 regressed files listed on FAIL — the *why* for a drop
  (a filtered spec removed, a code path deleted) is the reviewer's job;
- CI: build.yml matrix entry `{name: coverage, fetchdepth: '0', base_ref:
  ${{ github.base_ref || ... }}, command: node tasks/coverage.mjs}` —
  exactly the codesize entry; package.json gains `coverage` (and the doc'd
  `test` passthrough).

Also planned: `--group <name>` and `--min <pct>` local conveniences (CI stays
strict-compare), and a `tmp/coverage/<label>/report.json` machine-readable
result.

---

## 7. `docs/coverage.md` — user-facing doc (draft skeleton, full text at
implementation time; npm-script naming per AGENTS rules)

1. **The Ruby API** — `require 'coverage'`; `Coverage.start`; run your code;
   `Coverage.result`; a worked snippet with a small annotated array
   explaining `nil` (no code there), `0` (never run), `N` (run N times);
   `peek_result`, `running?`, `line_stub`.
2. **Compiling with coverage** — the `--coverage` flag (drill/opal), what it
   instruments (every file the program loads, including runtime-requires),
   and that `Coverage.result` answers nothing until `Coverage.start` runs.
3. **Measuring the test suite** — `npm test -- --coverage`, where the dumps
   land (`tmp/coverage/`), and `npm run coverage` for the percentage table.
4. **Reading the table** — group meanings, what a percentage counts
   (statement lines, C0), what is excluded, and how the CI gate fails
   (coverage may not reduce against the base).
5. **Limitations** — line/statement granularity only for now; `:branches`,
   `:methods`, `:eval` answer `supported? == false`; fixture-based dynamic
   requires and thus parts of the coverage suite itself run on node only;
   JS runtime helper files aren't measured; multi-statement lines share one
   counter.

---

## 8. Specs and tests plan

- **ruby/spec**: add `ruby/library/coverage` to `spec/selection/common`;
  filters in `spec/filters/unsupported/coverage.rb` for, at minimum: the two
  `:eval` examples (`supported?(:eval) == true`, the `lines:/eval:` kwargs
  result_spec examples, `start_spec`'s eval example), `supported?`'s
  `TypeError`-on-non-Symbol example (Symbol==String), any multi-line
  attribution divergence found on first run; browser exclusions via
  `!ruby/library/coverage/result_spec` (and `peek_result_spec`) in
  `spec/selection/{chrome,firefox}` (no `load_file` in browsers.js —
  fixtures can't be runtime-required there).
- **spec/opal/core/coverage/**: Opal-specific MSpec specs — registry
  semantics (register-at-execution, session reset on `start`, accumulate on
  double `load`), result array shape (length = file lines), `line_stub`, the
  dump-file contract (run a fixture program, assert the JSON).
- **spec/lib/compiler/**: `coverage` compile fixtures (`spec/lib/fixtures/
  compiler/coverage_*.rb`, expected `.js` regenerated by `npm run
  compiler-gen-fixtures`) pinning the emitted `$cov$` shape for: file top
  level, class/def lines, blocks, rescues, single-statement bodies *not*
  instrumented internally, one-line two-statement sharing.
- **spec/lib/drill/** (cli suite): `--coverage` accepted by drill, rejected
  list unchanged for opal; instrumented bundle contains `$cov$` and the
  flag line; runtime require of a fixture gets instrumented (nodejs runner).
- **spec/lib/ruby/**: exe/ruby probe with `OPAL_COVERAGE=1` → dump written;
  the `~/.cache/opal-ruby` entry for a coverage compile differs from the
  plain one (cache-key regression guard).
- `test/opal/` minitest only if anything needs to await — the design is
  synchronous by construction, so MSpec covers it.
- The task itself: smoke case running `coverage.mjs` over one small suite
  (`mspec_opal`-style pattern) twice with equal results; comparison gate
  exercised with a synthetic previous file (no git checkout in the spec).

---

## 9. Budgets and measurements (take before merge)

- compile-time: `tasks/compiler-performance` on the corpus with the option
  on vs off (expect the extra walk; the pass copies nodes — if it measures
  hot, make the pass in-place when the option is off… it early-returns when
  off, so this is on-vs-off cost for coverage runs only).
- run-time: `tasks/performance.mjs` corelib benches with instrumentation on;
  wall time of `mspec_ruby` on/off (the decision input for §5's default).
- size: instrumented `stdlib` bundle delta (informational; the codesize gate
  measures *uninstrumented* bundles, so the gate is untouched — but a huge
  instrumented stdlib would hurt browser runs, so record it next to the run
  numbers).
- `tasks/codesize.mjs`/`performance.mjs` themselves: run the gates after the
  merge (the compiler's own hot path must not slow: the coverage pass runs
  only when the option is set; `PASSES` gains one gated entry — verify the
  census skip costs nothing).

---

## 10. Risks / open questions

1. **Cache poisoning** — the exe/ruby `cache_entry` digest gap (§3.3/§4.4):
   must land *with* the flag, else stale uninstrumented entries.
2. **Symbol `supported?` typing** — untestable/implementable faithfully
   (Symbol==String); filter, and note it in docs.
3. **Line attribution divergences** — multi-line statements, `if x` modifier
   forms, heredoc/class_eval bodies: CRuby 3.2 attributes some to expression
   *end* lines; we use the statement start line. Expect a handful of failing
   pinned arrays; filter with a divergence comment in
   `spec/filters/bugs/coverage.rb`.
4. **Instrumenting corelib/boot** — `opal/runtime` files compile with
   `opal_runtime_mode`; instrumenting them risks the module-body-return trap
   (AGENTS bullet). Decision: **do not instrument `opal_runtime_mode`
   files**; the `opal/runtime` group then only counts its Ruby-visible
   surface (`misc.rb` etc. — the runtime.rb-requires chain). If that group
   reads misleadingly small, present it as "opal/runtime (Ruby side)".
   The registry itself must live in a tiny plain-runtime file.
5. **DCE / `--dce`** (gems compile) — counters make everything "used"; DCE
   and coverage must not combine; assert the options conflict (like
   `cache_fragments`/`dce` coupling).
6. **Browser dynamic requires** — no `load_file` on browsers; phase 3 may
   add an in-page compiler + served sources for full suite runs, but the
   pinned coverage suite is accepted node-only for now (selection lines).
7. **`lib` group cost** — covering `lib/opal/exe/*.rb` and the gems stdlib
   through `spec/lib/{gems,ruby,up,irb}` needs the exes rebuilt with
   `--coverage` (bundle tasks pass compiler options — thread one through
   `tasks/{ruby,gem,...}/bundle.mjs`, output to `tmp/coverage/exe/`) so the
   specs spawn instrumented exes. Phase 6; until then the `lib` group only
   reflects `minitest_node`/drill payload loads and the table notes it.
8. **Speed of fixture recompiles** — every fixture `require` re-executes a
   compiled module; node already recompiles per `load_file` (uncached), so
   the flag changes nothing structurally there.
9. **Determinism for the gate** — same seed + same selection = same file
   set; but suites that skip machine-dependent examples (`not_supported_on`,
   filters) on *different machines* legitimately differ — the gate compares
   two runs on the same machine, so this is safe; cross-machine CI compares
   against the PR base in the same job anyway.
10. Future: V8-native branch coverage on node as an extra `:branches`
    channel (inspector, async-only, minitest/await side, §3.2) — explicitly
    parked.

---

## 11. Implementation plan (phases; each lands green with specs)

**P1 — compiler core** *(no behavior change while the flag is off)*
- `lib/opal/compiler/compiler.mjs`: `coverage` option + getter.
- `lib/opal/compiler/transforms/coverage.mjs` (+ register in
  `transforms/index.mjs`).
- `lib/opal/compiler/nodes/coverage.mjs` (+ node/index wiring): register +
  hit emitters.
- `opal/runtime/coverage.js` (+ `opal/runtime/runtime.rb` require):
  registry, `Opal.coverage_register`, `compile_enabled`.
- Specs: compiler fixtures + `spec/lib/compiler` cases.
Acceptance: `node exe/opal --coverage` emits `$cov$`; fixtures pinned;
uninstrumented output byte-identical to before (`compiler-gen-fixtures` diff
empty for all other fixtures).

**P2 — Ruby API + suite**
- `stdlib/coverage.rb` (module, start/result/peek/stop/running?/supported?/
  line_stub, session semantics).
- `spec/selection/common` line + `spec/filters/unsupported/coverage.rb`
  (+ bug filters for attribution edges) + `spec/opal/core/coverage/` specs.
Acceptance: `npm test spec/ruby/library/coverage` green on nodejs; the
fixture arrays (`some_class`/`second_class`) match CRuby exactly.

**P3 — flag plumbing**
- `--coverage` in `cli/options.mjs` ENTRY list, `drill/options.mjs`,
  `COMPILER_OPTION_NAMES`; `Opal.coverage_compile` boot line in
  `Program#createBuilder`.
- `node_compatible.js` `load_file` + `runtime_loader.rb` (env-driven flag +
  **cache-key fix**).
- Specs: drill CLI, ruby_exe probe, cache-key guard.
Acceptance: fixture requires instrumented at runtime; a coverage entry never
served to a non-coverage run (`--no-cache`-free runs included).

**P4 — dumps + `npm test -- --coverage`**
- at_exit dump (node fs; browser POST `/coverage` route in
  `browser_server.mjs` + preload wiring), `OPAL_COVERAGE_OUTPUT` threaded
  through `tasks/testing/{common,mspec,minitest}.mjs` + `tasks/test.mjs`
  flag.
Acceptance: `npm test -- --coverage mspec_opal` leaves well-formed dumps;
same on `-R chrome`/`-R firefox`.

**P5 — the task + docs + CI**
- `tasks/coverage.mjs` (run, merge, group, report, compare, gate),
  package.json `coverage` script, `.github/workflows/build.yml` matrix
  entry, `docs/coverage.md` (full text per §7).
- AGENTS.md bullet(s): the registry/register-at-execution model, the
  cache-entry fix, the dump-route shape — so later agents skip this
  investigation.
Acceptance: `npm run coverage` prints the four groups; `npm run coverage --
<ref>` (a ref ≥ P1) gates correctly and FAILs on a deliberately reduced
fixture run.

**P6 — widen** *(follow-ups, separate PRs)*
- coverage-built exes for `spec/lib/{gems,ruby,up,irb}` → real `lib` +
  `stdlib/rubygems` coverage;
- ~~`eval: true`~~ done (seams: the `call_specials.mjs` special forms, not
  just the `__OPAL_COMPILER_CONFIG__` bridge; kwargs result shape landed;
  the two `:eval` filter lines dropped);
- include-filter knob (`coverage: "opal,stdlib,lib"`) if the P1 run-cost
  measurement demands it;
- V8 branch coverage channel for `:branches` (parked design §3.2).

### Checklist (tick as phases land)

- [x] P1 compiler option + transform + runtime registry
- [x] P1 pinned compiler fixtures, zero diff otherwise
- [x] P2 `stdlib/coverage.rb` + filters + spec/opal specs (selection stays
      out on purpose: the suite runs as the COVERAGE=true dedicated job;
      `line_stub` deliberately not implemented)
- [x] P3 CLI flag + runtime loaders + cache-key fix
- [x] P4 dumps on node/chrome/firefox + `npm test -- --coverage`
      (the browser dump rides the existing `/File.write` route rather than
      a new `/coverage` one; the dump directory is stamped into the payload
      by `program.mjs`, not threaded per runner)
- [x] P5 `npm run coverage` + CI gate + `docs/coverage.md` + AGENTS bullets
      (pinned seed 4242: two runs of the same tree land bit-identical
      percentages - verified with `npm run coverage -- HEAD`: every group
      +0.00 pp; the gate FAIL semantics are pinned by
      spec/lib/drill/coverage_task.test.mjs; the checkout-back restores the
      recorded branch/commit - `git checkout -` moved the tree to an
      unrelated branch once; the predating-ref probe greps
      `ref:tasks/test.mjs` for OPAL_COVERAGE_OUTPUT instead of checking
      out; measured cost of the instrumented task run: mspec_ruby ~100 s
      vs ~83 s plain, whole task ~3.5 min per side)
- [ ] P6 coverage-built exes (`lib` group), eval coverage, cost knob
- [x] P6 item 2 `eval: true` (the eval bridges instrument only while a
      session started with `eval:` runs; the compiler's eval/instance_eval/
      module_eval/class_eval special forms compile the string themselves -
      the corelib methods only see send-shaped calls; within-session
      re-registration merges (lines union, shared hits) so the snippet
      folds into the file's one array; `__FILE__` names the file by its
      requirable name while the registry keys the real path - the seam
      folds that spelling; a file-less eval registers CRuby's
      `(eval at FILE:LINE)` shape entry with lines uncounted; the mspec
      runner requires opal-parser for the dedicated COVERAGE=true PATTERN
      job only; library/coverage now runs 20/0,
      spec/opal/library/coverage/eval_spec.rb pins the registry semantics;
      the minitest_cruby matrix uses the pinned OPAL_FILES list and gained
      test_coverage_eval.rb - without it the feature's new corelib lines
      dipped the corelib pp 0.02 and `npm run coverage -- HEAD^` failed
      the gate; with it: corelib +0.01, stdlib +0.01, spec +0.01,
      test +0.04 pp)
