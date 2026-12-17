# AGENTS Instructions

This file explains how automation and human contributors should work in this
repository. Follow the steps below to set up the project, run tests and keep the
codebase healthy.

Opal needs only Node.js (22 or later), git and npm; no Ruby.


## Setup
- Run `npm run setup` once after cloning to install the git submodules and
  the npm packages, then build the `exe/*` bundles and executables (the
  `.exe` steps need nvm's Node 26 and exit 69 without it).

## Directory overview
- `lib/opal/` holds the toolchain, written in JavaScript (`.mjs`):
  - `lib/opal/parser/` is Opal's built-in Ruby parser: a JS port of Prism
    1.9. See `docs/parser.md`.
  - `lib/opal/compiler/` is the compiler (`index.mjs`, `nodes/`,
    `transforms/`), the builder (`builder/`) and the compile-only CLI
    (`cli/`: `cli.mjs` with its output writer `compile.mjs`, `program.mjs`
    - the option-to-program assembly drill shares - `options.mjs`,
    `exe_compiler.mjs` for `--compile-to-exe`). `exe/opal` runs it and only
    emits JavaScript; `-e` and the `-R` runners there are answered with a
    pointer.
  - `lib/opal/drill/` is the running CLI (`cli.mjs`, `options.mjs`,
    `paths.mjs`) with the runtime runners (`runners/`: `nodejs.mjs`,
    `browsers.mjs` for Chrome and Firefox, `cdp_interface.mjs`,
    `bidi_interface.mjs`, ...). `exe/drill` runs it - the test matrix and
    working-tree probes; `lib/opal/exe/drill.rb` is its bundle program
    entry. drill imports the compiler, never the other way.
  - `lib/opal/dependencies/` only holds support files (`node_modules` with
    `chrome-remote-interface` and `terser`, the source-map shims), not the
    runners.
- `opal/` provides the runtime and Ruby core library. Its layout is:
  - `corelib/` contains Ruby's built-ins implemented in Ruby.
  - `runtime/` holds JS helpers required at execution time.
  - `opal/` offers entry points like `base.rb`, `mini.rb` and `full.rb` for
    loading subsets of the runtime.
- `stdlib/` contains Opal's standard library implementation.
- `spec/` and `test/` host the test suites: `spec/lib/{parser,compiler,drill,gems,ruby,irb,lsp,up}`
  (`node --test`), `spec/opal` and `spec/ruby` (MSpec), `test/` (Minitest).
- `examples/` shows sample applications.
- `vscode/` is the VS Code extension (plain JS): `client/` (activation and
  host selection in `extension.js`, the pure decisions in `host.js`/
  `state.js`/`features.js`/`toolchain.js`/`executables.js` - the vscode API
  stays out of those so `node --test` pins them), `test/` (`node --test`, the
  `vscode` suite;
  `toolchain.test.mjs` and `e2e.test.mjs` drive the *vendored* payload for
  the Lint/Run/Compile contracts and skip when `vendor/` is not assembled),
  `vendor/` (gitignored: `tasks/vscode.mjs` copies the built `exe/lsp`,
  `exe/drill`, `exe/opal-bundle`, `exe/gem`, `exe/bundler`, `exe/irb` and
  `exe/up` bundles in as `opal-lsp.mjs`/`opal-run.cjs`/`opal-build.mjs` plus
  `opal-gem.cjs`/`opal-bundler.cjs`/`opal-irb.cjs`/`opal-up.cjs`) and the
  `.vsix` (also gitignored) - `npm run build-vscode`
  (add `-- --assemble-only` to skip vsce packaging; run `npm run build` first).
  The vendored payload is a snapshot of the built `exe/*`: after changing a
  CLI option, rebuild the carrying exe and re-run the assemble, or the
  extension commands spawn a stale bundle that rejects the new flag (a
  `--xstring-source-maps` debug build answered "unknown option" until the
  payload was re-assembled).
  The extensions there are load-bearing: `exe/drill` and the four T3 bundles
  are CommonJS (they splice runtime JavaScript with raw `require`, and the
  extensionless `exe/*` parse as CJS for want of a package.json `type`), so
  shipping one as `.mjs` answers "require is not defined" at boot, masked by
  `$uncaught_exception`'s `e instanceof Opal.SystemExit` crash; only `exe/lsp`
  and `exe/opal-bundle` are ESM.
  The T0/T1 commands ride the server's custom requests
  (`opalLsp/showSyntaxTree`, `opalLsp/compileToJs`), `exe/lsp
  --check DIR --json`, and the `runArgv`/`compileArgv` mapping of the
  `opal.compiler.*`/`opal.compile.*` settings; `opal.server.enabled` gates
  the server (§8.2 of "VS CODE.md"). For `Opal: Build Executable` the
  *extension* resolves the SEA-capable Node (client/executables.js, same
  order and cache layout as cli/node_download.mjs - pinned by a parity test
  that imports it): the CLI never prompts a non-TTY and its re-run path
  skips a `.mjs` entry, which the vendored opal-build.mjs always is; the
  build terminal's shell is the found node, `--compile-to-exe node` writes
  the executable at `-o`, and the download lands in the CLI's own
  `~/.cache/opal-node` entry. The T3 terminal commands (client/projects.js:
  command tables + argv + the TCP `waitForPort` preview gate) drive the four
  new bundles: Gem Command, Bundle Command (quick pick or free arguments),
  Open IRB Console (the editor pty is a TTY, so reline's raw driver works),
  and Serve/`-p` + Open Preview - exe/up prints no ready line, so the port
  probe is the signal. The Test Explorer (client/tests.js: static scan,
  run argv, report parsers, coverage merge) runs minitest through
  `vendor/minitest/` (tasks/vscode.mjs TREES copies `vendored-minitest/` in
  - the drill payload carries no test framework) always with `--verbose`
  (skip details are hidden otherwise; verdict lines + `N) Failure/Error`
  blocks), and MSpec only against the workspace's `spec/mspec` tree with the
  mspec task's build-time stubs (`fiddle`, the launchable formatter) plus
  `-ropal-parser` (mspec loads spec files at run time). `--coverage` must
  sit after the bundle and before the file (a trailing one reaches
  minitest's parser); dumps ride `OPAL_COVERAGE_OUTPUT` and their
  1-based line indices feed the editor decorations + summary webview.
- `docs/` provides documentation for contributors and users.
- `tasks/` holds the development scripts (`tasks/*.mjs`, run with `node`).

## Running tests
- `node tasks/test.mjs` (or `npm test`) runs every Node.js suite in about
  40 seconds; ensure it passes before committing:
  - `parser`: the parser specs (`spec/lib/parser/*.test.mjs`, about 8,500 cases)
  - `compiler`: the compiler, builder and CLI specs (`spec/lib/compiler`)
  - `drill`: the exe/drill specs (`spec/lib/drill`)
  - `ruby`: the exe/ruby integration specs (`spec/lib/ruby`)
  - `irb`: the exe/irb session specs (`spec/lib/irb`)
  - `lsp`: the language-server specs, the stdio parity suite and the
    baked-index staleness gate (`spec/lib/lsp`)
  - `up`: the exe/up server-command specs (`spec/lib/up`)
  - `mspec_opal`: the Opal-specific specs under `spec/opal`
  - `mspec_ruby`: the ruby/spec compatibility suite (`PATTERN=<glob>` limits
    the run, `RUBYSPECS=true` with it only takes files of `spec/selection/common`)
  - `minitest_cruby`: the stdlib and runtime minitests in `test/opal`
    (`FILES=<glob>` runs other test files instead)
  - `minitest_node`: integration tests in `test/nodejs`
- Name suites to run only those (`node tasks/test.mjs mspec_ruby`; `mspec` and
  `minitest` name both of theirs), or pass spec/test files or directories to run
  just them. `-R chrome` (or `-R firefox`) runs the
  Opal suites on another runner; `safari` only exists on macOS and the other
  suites (`parser`, `compiler`, `drill`, `minitest_node`) always run on Node.js.
  `RANDOM_SEED` repeats a randomized order.

## Linting
- Run `node tasks/lint.mjs` (or `npm run lint`) to check the JavaScript style. It
  checks that `lib/opal/parser/parser.mjs` matches its parts, runs ESLint on
  the parser, the compiler, `lib/opal/gems`, the JS specs under `spec/lib`
  (the compiler step covers `spec/lib/gems` - bundler specs once failed its
  semicolon rule after the commit) and the tasks, then builds the corelib
  and stdlib and lints the result.
- After editing `lib/opal/parser/parts/*.mjs`, regenerate `parser.mjs` with
  `node tasks/parser/assemble.mjs` (`node tasks/build-parser.mjs
  runs all three parser generators, from the vendored
  `lib/opal/parser/prism-2.1.0.config.yml`; the npm scripts are
  `parser-assemble`, `parser-gen-converter`, `parser-gen-field-order` and
  `build-parser`).
- The Ruby code style is described by `.rubocop.yml`; checking it needs a Ruby
  with `rubocop` and `rubocop-performance` (optional).

## Notes
- Debug research (branch `embrace_and_debug`, plan of record `VSDEBUG.md`): visual
  debugging = **build→debug the compiled artifact under `node` with js-debug** — V8
  never resolves original-source URLs for breakpoints (raw CDP `setBreakpointByUrl`
  on a `.rb` URL answers `locations: []`); all Ruby binding is js-debug's
  source-map math, verified end-to-end in headless VS Code for BOTH artifact
  shapes: directory mode (`exe/opal --directory`, copied `out/opal/src` tree) and
  the single-file bundle (data-URI **index map**, `sourceRoot ""` → section sources
  resolve against the *script's directory*, so run it from the repo root — with
  drill's `debug:true` runner option that's the kept `opal-system-runner.js` in
  cwd). js-debug's `resolveSourceMapLocations` defaults to the workspace folder:
  an artifact in drill's `/tmp/opal-system-runner-*` gets NO map resolution
  (set it to `null`). Debugging *through* `exe/drill` (auto-attach grandchild)
  leaves Ruby breakpoints unbound — the adapter parses the map and creates the
  source but never issues the CDP setBreakpoint; don't chase it, launch the
  artifact. Short apps outrun map parsing (~1-3 s for the 95-section bundle map):
  use `stopOnEntry`/entry-pause, not racing. x-strings debug from BOTH sides:
  the map gives a Ruby view of the body (display only — not enough to debug
  the JS), while the JS view (native bp/step/locals/REPL in the dir-mode
  generated `<name>.js` script, maps excluded with
  `resolveSourceMapLocations: ["!**/out/**"]`) debugs the body as real
  JavaScript (verified; Ruby locals compile to plain JS locals so they read
  identically). The polished form is now implemented: the compiler option
  `xstring_source_maps` (CLI `--xstring-source-maps`, opal + drill) adds an
  x-string **mirror source** `<file>.rb.x<N>.js` per body — a map source
  (and in dir mode a real file beside the copied source, under
  `opal/src/`) holding the body verbatim in a 2-line
  `function opal_xstr_N() {}` shell; body fragments map to mirror line
  2+body-line at body-relative columns, `#{}` interpolations keep mapping
  to the `.rb`, so ONE session with maps ON breaks in the `.rb` and in the
  body as JS (locals/REPL/stepping verified, VSDEBUG.md §5a(ii), suite 6).
  Generated JS is byte-identical to the flag-off output; the option stays
  OFF by default because mapped x-string frames would move Ruby backtraces
  (the matrix pins those; probed: an uncaught trace's frame
  `runtime/misc.rb:104:in 'klass.run_end_procs_and_exit'` reads
  `runtime/misc.rb.x10.js:3` with the flag on). Single-line bodies still map
  as one segment (their bps snap to the body start). What js-debug can't do is Ruby
  semantics (values render as JS internals, console evaluates JS, every `rescue`
  trips pause-on-caught) → the custom-DAP-adapter option in VSDEBUG.md §7B; the
  TracePoint/instrumentation option is rejected (main-thread pause would starve
  the same-thread transport; `trace_point.rb` is partial). exe/ruby and SEA exes
  are not debug targets (in-process `eval`).
 - M-A editor debugging (VSDEBUG.md §10, smoke 11/11): `Opal: Debug File`
   dir-builds an ABSOLUTE entry path into `<ws>/.opal-debug/<name>/`, and the
   dir-mode map bridges the two languages by itself - `builder.mjs`
   writeDirectory keeps the Ruby source as the absolute editor path (gutter
   breakpoints bind there with no `sourceMapPathOverrides`, frames name the
   real file) and names x-string mirror sources RELATIVE to `sourceRoot` so
   they resolve onto `opal/src/`; `sourceRoot` must count real segments (an
   absolute entry's phantom leading "/" put one `../` too many and js-debug
   then bound NOTHING - every bp "Unbound", even a plain-JS control).
   `sourceMapPathOverrides` cannot rescue a mis-bridged map: raw-source and
   resolved-path keys are both ignored (probe suites in VSDEBUG.md Appendix A).
   For editor-harness legs: with `console: integratedTerminal` js-debug shows
   a parent PROXY session (answers `loadedSources` with `[]`, its
   `customRequest` bps/continues are inert) plus the auto-attached child
   `"<program> [pid] « <name>"` - drive the child; and never `await` DAP
   `continue` (its response arrives at the next pause, so a looping program
   hangs the suite). `timeout`-killed editor runs can leak a js-debug adapter
   + target that poison the next run's binding - kill strays first.
 - M-B DAP-adapter spikes (VSDEBUG.md §11, both green in tmp/dbg/): the
   `--inspect-brk` entry pause only materializes AFTER
   `Runtime.runIfWaitingForDebugger` (Debugger.resume cannot release it),
   node CJS callFrames carry `url:""` and resolve only through
   `location.scriptId` vs the `Debugger.scriptParsed` table, step pauses
   report reason "step" (breakpoints "other"), pending setBreakpointByUrl
   answers `locations: []` yet is the verified state, and CDP
   setPauseOnExceptions state "uncaught" never fires under Opal (the queue
   boundary catches everything) - Ruby-class exception filters ride
   Debugger.paused `data.description`, whose first line is exactly
   "<RubyClass>: <message>", filterable for a ~0-3 ms resume round trip.
   Productized M-B.0 (`vscode/adapter/` -> `vendor/opal-dap.mjs`,
   contributed `type: "opal"`) cost two more traps: VS Code spawns stdio
   adapters from its own binary, so the adapter's `process.execPath` is
   the Electron executable (the path contains NO "electron" to test) and
   any child it spawns needs `ELECTRON_RUN_AS_NODE=1` unconditionally
   (real Node.js ignores it; otherwise the child opens a GUI and dies
   `FATAL electron_main_delegate` while the adapter reports only "no
   inspect URL"); and VS Code 1.149 gates `configurationDone` on the
   protocol object's capabilities, where the initialize RESPONSE-body
   merge lands nested under a `capabilities` key - only the DAP
   Capabilities EVENT merges unwrapped into the store the gate reads, so
   an adapter that does not also emit that event never receives
   configurationDone (the session stalls before the entry stop, with no
   error anywhere). For editor-leg bring-up: a stdio wire proxy in the
   manifest's `program` field sees everything, but it must relay whole
   frames (header + body) or both endpoints die; and `pkill -f <path>`
   matches your own shell when another argument of the same command
   names that path - run the kills in their own invocation. B2 (stack
   Ruby-ification) learned: runtime dispatch frames map to
   `.rb.x<N>.js` MIRRORS, so hide machinery on the SCRIPT url
   (`opal/<v>/runtime/`, `opal.js`, `node:*`, the dir-mode launcher)
   before any map lookup - the map cannot tell a `$send2` x-string body
   from app code; the compiler names a def's function expression ONLY
   when the body uses its identity (`$$each`, corelib-heavy; app defs
   are anonymous - recover the name by scanning the mapped Ruby line up
   for its `def`); and a block's DAP label follows the LEXICAL ancestor
   in the same source ("block in <main>" for the program's `loop` block,
   never "block in Kernel#loop"). B3 (Ruby values) learned: inside a
   compiled app frame the bare `Opal` identifier is the `Opal.queue`
   callback's PARAMETER and is out of the block's closure context -
   `typeof Opal` answers `"undefined"` and a use throws ReferenceError -
   so every injected evaluate must reach the runtime as `globalThis.Opal`
   (that is also why `Opal.dbg` is injected lazily: at the entry pause
   there is no Opal yet); V8 keeps a context slot only for a local a
   closure READS, so an uncaptured top-level local is invisible in a block
   frame (js-debug has the same limit - pin fixtures with a local the
   block actually uses); corelib Structs carry no `$$is_struct` instance
   flag (the class holds `$$struct_members`), Hash iteration must go
   through `#to_a` (the side `$$keys` map), and ivars read as plain JS
   properties; and the adapter must kill its `--inspect-brk` child on
   stdin end/SIGTERM or an aborted session leaves a debuggee squatting
   the inspect port for the next run. B4 (Ruby console) learned: the
   injected `Opal.dbg.run(function (Opal) { return <compiled eval program> })`
   wrapper works because the parameter shadows the unreachable bare
   `Opal` while `self` and the locals stay free variables of the paused
   frame; a JavaScript catch that swallows a Ruby raise MUST pair it with
   `Opal.pop_exception` (discriminator: a raw V8 error answers the bare
   bridged `Opal.Exception` as `$$class` with a native constructor, an
   Opal raise carries its own class or the `klass` constructor); console
   `puts` needs an explicit `$stdout` flush (the IO buffer's queue-tail
   boundary never arrives at a pause); `eval_return_orphan: true` makes a
   console `return` raise CRuby's LocalJumpError from the program itself
   (`next` stays a parse error); and the helper source is one JS template
   literal - a prose backtick inside its comments ends the string and
   terser then fails mid-"comment". B5 (exception filters) learned: V8
   pause-on-exceptions is unusable for Opal (state "uncaught" never fires,
   and state "all" re-pauses ONE uncaught raise at every async-unwind hop,
   after whose last resume node never finishes exiting) - the shipped
   filter is a CDP breakpoint on the artifact's compiled `Kernel#raise`
   body entry (`$def(self, '$raise', function` in opal/<v>/corelib/kernel.js:
   every raise form funnels there, rethrows never re-enter it), with the
   class name and rescue-shaped ancestor chain read there by an injected
   `Opal.dbg.raiseInfo(arguments)` (the def is `function ($a)` with args
   re-sliced from `arguments`, and an interpolated message is a BOXED
   String - no `typeof === "string"` gate, `String()` unwraps both
   shapes); and after an uncaught exception node HOLDS the debugged
   process ("Waiting for the debugger to disconnect...") - the adapter
   must close its CDP socket on that stderr line or `terminated` never
   arrives. Two funnel traps: `setBreakpointByUrl` must NOT pass
   `columnNumber: 0` there (the explicit column pins the bp to the `$def`
   line itself and it never fires - line-only lets V8 snap to the body's
   first breakable position), and a negated name segment in
   `setExceptionOptions` (the `!Name` exception input) must land in the
   DENY set - merely skipping the allow-add leaves the `raised` filter
   stopping it anyway. B6 (polish) learned: V8 reports `Debugger.paused` reason
   `"ambiguous"` when the step handler and a live breakpoint match at one
   position (stepping back onto the line stepped from) - treat it as a
   step pause; `Debugger.stepOver/Into/Out` answers "Can only perform
   operation while paused", so the machinery-transparent repeat lives in
   the pause handler (fire the verb once, re-fire at each hidden pause),
   with the cheap form of the framesFor filter as the visibility test, a
   hop cap, and the DAP `pause` request as the escape hatch that stops on
   the hidden frame.
- `exe/up` boots `opal/assets` into its bundle (tasks/up/bundle.mjs
  bootNames): a config.ru's `use Opal::Assets` (stdlib/opal/assets.rb)
  answers with no require, and it must not add one — up compiles the
  config.ru wrapper with `await: ['require']`, so a require inside the
  `Rack::Builder.new do … end` block compiles to an async arrow the
  sync `instance_eval` never joins: `use`/`run` silently never execute
  ("No app run" from the builder stand-in). The asset middleware builds
  its graph with `Builder#build_require` (build()/build_str() mark the
  entry's requires RUNTIME, so the bundle's `require 'greeter'` would
  resolve to nothing); the whitelist (`project_load_path`) is enforced
  by the `fileFilter` gate in builder.mjs #read — a refused file is
  never read and answers as a missing require, so bare, `../` and
  absolute requires that reach a blacklisted root file all fail the
  build; Opal's own tree stays valid (the gate passes files outside
  the project root). `Opal::Builder#append_paths` String()-coerces:
  node's path API rejects boxed Ruby strings.
- The Opal::Assets serving seams (stdlib/opal/assets.rb), each one found
  through a probe: the **URL space is the project, the load path is the
  require space** — a bare `.js` name resolves through
  `Opal::Builder#expand_path` (the bridge's view of `Builder#expandPath`;
  an unanswered name falls back to the cwd join, which names no file, so
  check existence before trusting it) and a name resolving to an existing
  file OUTSIDE the project root goes back to the app — without that gate
  `/set.js` or `/corelib/array.js` compiles and serves Opal's own tree.
  Refusals memoize behind a size cap so a crawler cannot grow the memo.
  **Dev revalidation** stamps the graph's files with
  `fs.statSync().mtimeMs` (float: two writes in one millisecond still
  differ) and rebuilds when any moved. **Build failures** answer the
  JavaScript-that-throw body with no etag, cached in production only —
  dev retries them, so a mid-edit source recovers without a restart.
  Terser runs synchronously there (`cli/minify.mjs`'s `minifyJsSync`, a
  Rack `#call` cannot await) and `minify_sync` differs from `minify` on
  parse errors: it lets terser's own `JS_Parse_Error` escape instead of
  answering `result.error`. The gzip variant travels as a node Buffer, so
  `http_res_write_chunk` (node_compatible.js) passes `Buffer`/
  `Uint8Array` body parts through untouched beside its `IO::Buffer`
  branch. exe/up carries the source payload for all of it (opal/,
  stdlib/, `lib/opal/dependencies` with its package.json files): 4.2 →
  7.6 MB, ~13 MB unpacked once per payload key; drill's payload still
  carries no npm tree, so `exe/drill --minify` away from a checkout
  answers the loadTerser error. Spec traps: Prism is error-tolerant
  (`def x(` compiles with recovery nodes), so a spec that needs a build
  to fail uses a missing require; and node's HTTP parser accepts a
  percent-encoded `%00` request target, which the middleware decodes and
  refuses before any File call. `examples/up/` is the live demo (its
  `use Opal::Assets`, `app.rb` + `greeter.rb`, HTML index loading
  `/app.js`) and the up suite copies those real files into a run — the
  URL entry names the requirable file, so `/app.js` needs `app.rb`: a
  differently named entry answers the can't-find-file throw body.
- The Opal::Assets dev **live channel** (P6): the push seam is the
  handler's `rack.upgrade` contract — the middleware answers
  `env['rack.upgrade'] = <handler>` with `[0, {}, []]` and
  `Rack::Handler::Up` builds ONE `PubSubClient` per connection and hands
  it to the handler's `on_open`/`on_message`/`on_close`; `write`/`open?`
  are the push and liveness probes (define the hooks through procs if
  they must reach the middleware's private methods — a private method is
  not callable with an explicit receiver). The browser client is
  `stdlib/opal/assets/live.js`, read from `Opal::Builder.new.paths` (so a
  payload-carrying exe serves it too) and served VERBATIM — building it
  would wrap plain JS in module machinery. In production the reserved
  URL falls into the asset space and answers the can't-find-file throw
  (spec-pinned, not a bug). The poll is a `setInterval` in the class-body
  x-string and its tick MUST sit in a JS try/catch: a throw inside a
  timer callback reaches `$uncaught_exception` and takes the server down.
  Semantics pinned (P7): only graphs served at least once are watched —
  per entry in `@live_graphs` (`{stamps, modules}`, the Builder's
  `modules_map` ride-along: name -> {path, source}), and the poll
  rebuilds from that WATCH record, not `@cache` (a dev failure is never
  cached but is still watched). Same module SHAPE with moved sources
  broadcasts an `update` frame with just the changed modules; a shape
  that changed, or a graph whose last build never loaded, broadcasts
  `reload` instead. The swap helper returns `false` for "shape changed"
  — a JS `null` back in Ruby is neither nil nor false and dies on any
  message. A failed build keeps the last good modules as the patch base
  and MERGES its stamps over the good graph's (`opal_assets_merge_
  stamps`: a file only the broken version requires must still be
  watched, and `opal_assets_changed` answers true for an empty stamp
  set); the failure reloads once per distinct message (`@live_reported`),
  not once per poll. The fallback the page asks for: live.js reports
  `{"type":"failed","seq":n}` (the handler's `on_message` hook — a third
  proc on LiveChannel), and the server reloads that connection alone;
  frames carry a `seq` and the client ignores any frame older than the
  last it handled, so an ack and a broadcast cannot both reload a page.
  The reload's reason is built in JS (`opal_assets_failed_reason`): a
  Ruby `#{}` inside a JS string literal splices the variable's NAME, and
  a Ruby-built String splices as a box. The biggest trap was invisible
  from the server side: the page patches fine yet the console stays
  silent — the re-run's `puts` sits in the `$stdout` IO buffer, which
  only drains at an `Opal.queue` tail, and a WebSocket callback is
  outside any queue; live.js must `$flush` `Opal.gvars.stdout` (and
  stderr) after applying, and replay the ENTRY (`load_normalized`
  re-runs the body even when the require_table has it). Probe that leg
  with headless chromium + the vendored chrome-remote-interface over a
  dev server; `page.addScriptToEvaluateOnNewDocument` to watch the
  page's own WebSocket. The interval stops with the last client.
  Compiler trap that broke the exe build: a Ruby `proc { ... }`
  literal inside a `#{}` in a single-line backtick body mis-nests the
  braces (terser then fails the whole bundle with "Unexpected token punc
  «{»") — put the proc in a local and interpolate the local.
- `Opal::HtmlReload` (`stdlib/opal/html_reload.rb`, booted into
  exe/up next to `opal/assets`): a dev middleware riding the Assets
  live channel through `Opal::Assets.live_channel` (a process-wide
  handle, set by a dev Assets only) and the class-level
  `pending_live_watches` list ([watcher, reason] entries a dev Assets
  adopts at its own initialize via `watcher.attach(reason, self)`).
  No silent failure anywhere by design: loaded under another RACK_ENV
  it warns once at boot that reloading is development-only (the docs
  show the guarded config.ru line, `use Opal::HtmlReload if
  (ENV['RACK_ENV'] || 'production') != 'production'`); loaded in dev
  without Opal::Assets the first request raises naming the middleware
  and client script it needs. Trap that cost a cycle: Rack's Builder
  constructs the stack INSIDE-OUT (a `use Opal::HtmlReload` written
  after `use Opal::Assets` initializes BEFORE it), and a first-request
  attach is NOT enough - a WS upgrade to /__opal_live__ never descends
  past Assets (it claims the upgrade itself), so a WS-only page leaves
  an inside-positioned HtmlReload unattached; the boot-time pending
  adoption is what covers both orders. The channel's poll calls each
  watch proc and a true answer broadcasts
  `{"type":"reload","reason":"html changed"}` once (the watcher keeps
  and compares its own stamps); the middleware re-globs its files
  every tick (`Dir.glob("**/*.html", base:)`) so a file created after
  boot is watched, and `html:` narrows the globs. Verify the leg in a
  real page with a sessionStorage counter (window globals reset on
  reload, sessionStorage survives it - the counter ticking to 2 is
  the proof).
- The parser-as-npm-package plan of record is `PP.md` (probed 2026-12-16, not
  yet implemented). Measured there, so it needn't be re-probed: `lib/opal/parser`
  is **browser-clean** (headless chromium loads it as plain ESM: parse/lex/envelope
  work, a module *worker* works when served as a URL - a blob-URL worker cannot
  resolve `import "/index.mjs"` - no `process`/`require`/`module`/`global`, only
  `performance.now()`; the standing in-repo proof is `spec/opal/stdlib/prism`
  running in the mspec_opal chrome leg, 470 examples green), and it has **zero**
  runtime npm deps (the only `node:` import is `node:fs` in `cli.mjs`, so the
  `bin/` wrapper must keep that out of the browser path and `cli.mjs` must stay
  shebang-free for js_linker). `version()`/`PRISM_VERSION` answers **"1.9.0"**
  (the ported preview1 `version.h`) while the vendored grammar is
  `prism-2.1.0.config.yml` - `pm_version` has no consumers outside the parser, so
  aligning it is contained. npm packaging trap: a `files` allowlist **does**
  override the gitignore exclusion of the generated trio (1.1 MB tarball), but a
  glob entry like `"*.mjs"` ships *nothing* but package.json/README - list
  explicitly and pin the file set with a spec. Names: `opal-parser`,
  `@opal/parser`, `@opal/prism` are all free on the registry; the npm **org
  `opal`** exists (`@opal/corelib`, `@opal/stdlib`, 6-year-old alphas, publisher
  `elia`), and `@ruby/prism` (WASM) is at 2.3.0 while this port tracks 2.1.0.
  Decided: publish as **`@opal/parser`**, v1 = phases P0-P4 + P6 (manifest,
  packed-artifact gate, README with runnable examples, generated types, CDN
  bundle), `parts/` stays out of the tarball.
- The language server (`exe/lsp`, built by `tasks/lsp.mjs`/`tasks/lsp_exe.mjs`
  from the plain-JS tree `lib/opal/language-server/` - the Ruby server
  and `lib/opal/exe/lsp.rb` were replaced by this port in P8): the exe is
  one minified Node program - `tasks/lsp/bundle.mjs`
  inlines the static ESM graph (server + parser + Compiler + the two bake
  payloads) with `lib/opal/compiler/builder/js_linker.mjs`, then terser.
  Its stdio transport is byte-exact (`fs.readSync` into raw bytes,
  `TextDecoder('utf-8')` per body, `Buffer.byteLength` on write — LSP
  counts UTF-8 bytes while JS strings are UTF-16). LSP positions and
  `parseWithMetadata`'s envelope offsets are both UTF-16 code-unit indices
  (the envelope's `offsets` line table turns one into line/character), so
  the utf-16 positionEncoding is arithmetic, no conversion. Tests are the
  async stdio harness in `spec/lib/lsp/lsp_cli.test.mjs` (spawnSync
  would block the loop piping the frames); `LSP_EXE=<entry>` points that
  parity suite at another server entry (the black-box scoreboard of
  the port), `--check DIR [--json]` runs the parse gate headless - the
  JSON form is the editor contract (`vscode/`'s Lint Workspace).
  js_linker traps that cost a debugging cycle: a `node:` builtin must be
  imported by name (a default import resolves to the missing `.default` of
  the CJS exports -> undefined), the entry .mjs must carry no shebang (it
  lands inside a module body and terser chokes), and the bundles minify
  mangle-only now (see the terser bullet under the committed bundles) -
  human output still goes through `process.stdout.write`.
  Name-keyed index maps and method buckets need `Object.create(null)` +
  `Object.hasOwn` reads: the ported gems call a real method `constructor`,
  and through a plain `{}` literal that key answers `Object` as if it were
  a record.
- The language server's corelib/stdlib index is baked at exe
  BUILD time: `node tasks/language-server/update_baked_index.mjs` runs the
  plain-node bake driver (`indexer/bake.mjs`, the same
  DeclarationListener the live server uses) and regenerates the two
  generated modules `lib/opal/language-server/baked_index.mjs`
  and `corelib_sources.mjs` (gitignored build outputs, rebuilt by
  `npm run lsp-gen-index-sources`) — re-run it after changing
  corelib/stdlib sources or the indexer; the JS driver reproduces the
  original Ruby driver's payloads byte-for-byte.
  `spec/lib/lsp/lsp_baked_index.test.mjs` is the staleness gate: it
  recomputes the bake's FNV-1a digests over the live tree in plain node.
  §10.6 settled the record shape by benchmark (`tasks/language-server/bench_index.mjs`):
  POJO literals boot 1.7-2.8x faster than either Map construction; baked
  and live records share that one plain JS shape now, keep it.
- The stdio transport writes frames with `fs.writeSync`, not
  `process.stdout.write` (transport.mjs): the stdout pipe drains inline only
  up to its ~64KB capacity, and `process.stdout.write` then queues the rest
  as an async libuv write the synchronous readSync loop never pumps - a
  >64KB response (documentSymbol on a 600KB file, semanticTokens on big
  files) stayed unanswered until the client sent another message, each loop
  turn pumping one more chunk: it looked like "the server freezes after a
  while", but perform() had already finished (instrument with
  `process.stderr.write` - terser strips `console.*` from the exe/lsp
  bundle). benchmark/parser/bench_lsp.mjs compares exe/lsp's didOpen /
  didChange (keystroke) / documentSymbol latencies against the same files'
  warm parseWithMetadata times: after the P8 port + index-on-idle + the
  single-walk API gate the gates+publish add ~1.5x over parse (~40ms per
  keystroke at 640KB; the live re-index runs once per typing burst at the
  next index-reading request, not per key; 9-17x/~0.5s was the Ruby server).
  didChange fixtures use the LSP field name `text`, not `newText`:
  `Document#pushEdits` reads `change.text`, so a change built with `newText`
  silently *deletes* the range (a gate-answers-nothing assertion then passes
  because the file stopped parsing and the parse gate owns it).
- The x-string JavaScript gate (`lib/opal/language-server/features/
  xstring_lint.mjs`, plan of record in ACORN.md): every `%x{}` body of a
  `# backtick_javascript: true` file is parsed as JavaScript, so broken JS
  in an x-string answers a diagnostic at its Ruby position on the keystroke
  path, on save/pull, and headlessly through `exe/lsp --check` (the
  source-level sibling of the eslint-over-compiled-corelib lint). Parser is
  **acorn**, imported by *path* (`../../../../node_modules/acorn/dist/
  acorn.mjs` - js_linker resolves relative paths only; no new build
  dependency, the lsp task already needs node_modules for terser). Never
  vendor it under `stdlib/dependencies/` - that tree is embedded into the
  drill/ruby/gem payloads; acorn belongs to the lsp graph alone. Not terser:
  its parser is an old acorn fork that *accepts invalid regex literals*
  (`/x(/`, `/x/q`) and is 3-4x slower per body, and terser is a build tool
  only, never in exe/lsp at run time. Each body is parsed in BOTH shapes (a
  statement list, and one expression) inside an **async** function wrapper
  with `allowReturnOutsideFunction: true`, and only a body failing both is
  flagged: the compiler's position decision (`returning` / `isRecv` /
  `JS_STATEMENT_HEAD` in nodes/x_string.mjs) is not recoverable from the
  Prism tree - `Binding.new %x{ function(js){…} }` (opal/corelib/binding.rb)
  is an *argument*, not a tail - and the async wrapper is what makes the
  `# await:` bodies' bare `await` legal. Mask interpolations with
  same-length `_` runs (whitespace strands `#{x} + 1`) and assemble the body
  by `slice`: `charCodeAt` re-encodes corelib's Japanese comments as decimal
  digits, which next to a mask reads to acorn as "Numeric separator must be
  exactly one underscore" - ~100 files of false positives until pinned.
  Files without the magic comment stay silent (their backticks are shell
  commands at run time; `stdlib/irb/command/irb_info.rb`'s `chcp` pins that
  side). Cost is all acorn: `opal/corelib/string.rb`'s 230 bodies walk and
  extract in 0.27 ms and parse in 11.4 ms, so verdicts are memoized per
  Document keyed on the **body text** (a ParseResult-keyed memo saves
  nothing - every keystroke makes a new parse result): keystroke there
  6.7 ms without the gate, 14.1 ms cold, 7.4 ms memorized. Only a
  heavy-corpus leg sees it (`tmp/lspbench/xcorpus`):
  `benchmark/parser/corpus` carries no backtick file, so before/after there
  is noise. `exe/lsp` grows +124 kB. Zero diagnostics over the repository's
  own 4245 bodies is the corpus gate in `spec/lib/lsp/xstring_lint.test.mjs`
  - the net for any shape change.
- The builtin formatter (VSFORMAT.md phase C, docs/LSP.md §9 P9):
  `lib/opal/language-server/features/formatter.mjs`, selected by the
  `opal.server.formatter` / `OPAL_LSP_FORMATTER` value `builtin` (a
  non-null value also flips the `documentFormattingProvider` capability;
  empty keeps today's no-formatter answer). It edits whitespace only —
  tokens emit verbatim, so x-string/heredoc/`%w`/`__END__` interiors can
  never change — and answers per-gap TextEdits (never a whole-document
  replace). The corpus gate (`spec/lib/lsp/formatter.test.mjs`) is the
  repository's own Ruby trees: formatting must change no token sequence
  (up to the blank-run policy), add no parse errors, and stay idempotent —
  the same "the repo is the corpus" pattern as the x-string lint. Traps
  that cost a cycle: prism's lex order puts heredoc bodies before the
  invocation line's tokens, so ALWAYS sort tokens by `start`; blank lines
  are `PM_TOKEN_IGNORED_NEWLINE` *tokens* (the blank-run collapse is a
  token-run rewrite, and these tokens must be excluded from per-line maps
  or comment alignment and continuation scans abort on blank lines);
  `unless` is its own prism type (`UnlessNode`, `unless_keyword_loc`) —
  missing it in the indent walk silently drops the subtree's assertions;
  indent insertion needs zero-length-gap ops, so the same-line
  single-space collapse must guard `gap === ""` (or `x=1` gains spaces);
  the CRLF's `\r` belongs to the NEWLINE token, keep it when stripping
  EOL whitespace; whitespace-only documents must not gain a final newline
  (the token sequence would grow an IGNORED_NEWLINE — `stdlib/iconv.rb`
  is the empty stub that proved it); an empty/comment-only token-less
  document answers null. Style decisions (not RuboCop-exact): expression-
  tail `if/case` (`x = if ...`) reflows to statement-aligned clause
  keywords, and only AST-asserted lines are rewritten — unfinished-operator
  continuation lines stay verbatim, and constructs anchored on one use a
  computed continuation indent (enclosing bracket / unfinished-operator
  line + 2) so chains like `foo(bar,\nbaz) do` stay idempotent; since G2 a
  CLOSED multi-line bracket region is asserted as a unit (content lines at
  base+2, lone closer at base, multi-line hash literals the same from the
  AST). The blank-line model
  is line-based, not token-count-based: prism lexes a line's own newline as
  a NEWLINE token *or* an IGNORED_NEWLINE token depending on lex state
  (after `do |x|`, after a trailing operator, a comment line), and a
  COMMENT token's span eats its line's newline — so a run of k blank
  tokens means k or k-1 blank lines depending on whether the previous
  token already closed its line; count newline CHARACTERS in the run and
  subtract one only when the run's first newline is a line terminator
  (the `do |x|\n\nbody` single blank = two tokens tripped this; so did
  `# c\n\n\n# d`, where the comment closes its line from OUTSIDE the run).
  A blank run after an unfinished line (`x = 1 +\n\n  2`) keeps its blank
  line. Trailing spaces after the last newline must not add a second
  final newline (test `source.slice(0, cursor)`, not `source`). The corpus
  gate compares token TYPES+TEXTS with IGNORED_NEWLINE tokens filtered
  (they are pure line structure the policy moves; NEWLINE separators
  must match, plus the documented final-newline addition). G1/G2 gap
  policy (`gapTokenPolicies` + the AST entries `computeIndents`' walk
  stamps into the same sets, per-offset HUG/PAD sets): hug inside `(`/`[`/hash
  braces and before commas; pad after commas and around `=`, AST-decided
  operators, the lambda `->`/`{` and brace-block insides (`foo {}` →
  `foo { }`). Traps: operators are NEVER token-level policies (a `^`
  token can be a symbol's name `:^`, a `def ^` name, or the ambiguous
  splat/multiply — skip symbol interiors from SYMBOL_BEGIN to the name
  token or STRING_END, and skip explicit `obj.+(x)` after a dot); unary
  vs binary comes from the receiver's position (`-x` hugs, `a - b` pads,
  a numeric-literal receiver stays verbatim so `- 2` cannot fold into the
  UMINUS_NUM `-2`); and a hug that would splice two tokens into a new one
  (masgn's `* =` → `*=`, `+`/`-` before a number literal) must be refused
  and DOWN-GRADED to the plain space collapse — an early `return` there
  skipped the collapse and pinned `+      1` verbatim. Whole-line comments
  before a closing/clause keyword (`end`/`rescue`/`ensure`/`else`/`elsif`/
  `}`/`)`/`]`) take that keyword's column + 2: the comment belongs to the
  BODY that ends there (comment-only blocks and trailing comments before
  `end` got the keyword's own column before); `when`/`in` are NOT in that
  set — they are their own level. G3 chains: a leading-dot line anchors
  on the enclosing multi-line bracket region (base + 4) or the closest
  asserted line above (+2) — the region pass must SKIP DOT-leading lines
  or they get the plain content indent and the chain rule is locked out
  (first-wins); block-parameter pojo field is `parameters`, NOT prism-C's
  `block_parameters` (a rule reading the C name silently never fires).
  G4 fit (120-col break of over-long single-line bracket groups): break
  decisions go outermost-first with a nested group's base adjusted by
  +2 per exploding ancestor, or pass 2's G2 assertions drift; a group
  holding a single-line string token must never break (prism lexes a
  NEWLINE separator after a closed string even inside open brackets —
  the break changes the token stream AND prism re-fuses the line, an
  instability that mis-lexes everything downstream); `do |(a, b)|` lists
  stay out of fit (the G3 bp rule owns them). The contIndent bracket
  scanner must pop LIFO on EVERY closer (same-line-only popping anchors
  every later unasserted line inside a closed region) and re-anchor a
  line whose first code tokens are closers outside the regions those
  closers end. The repository corpus gate compares NEWLINE-filtered
  token sequences and backstops with a recursive StatementsNode count
  (a fit break adds NEWLINE tokens; a fused/split statement changes the
  AST total and is the real alarm). G4b chain-break traps (one per
  cycle): a chain of 2+ depth-0 dots splits only when EVERY link
  carries a call (`(`/`[` args or a `{ }`/`do` block — the message
  token is `PM_TOKEN_IDENTIFIER`, and one bare hop (`Foo.bar`, an
  argument-free link) blocks the whole rule and the group rule owns
  the line); body/element assertions must skip the line holding
  their construct's OPENER (a `{ |p| call(...) }` body statement
  starts on the link line and steals the chain anchor); the G3
  owner scan must skip sibling dot-leading lines EVEN when an AST
  assertion claimed them (a brace-block closer sitting on a link
  line) plus every line of a bracket region opened on a link line,
  or each pass slides the chain +2; and formatSource/perform
  iterate the layout to a fixed point (4-pass budget) — a chain
  break moves the anchor line of the block under it, so one pass
  need not be a fixed point; perform answers one whole-document
  edit when its first pass was not settled. G5 option plumbing:
  formatSource/perform/layout take `{tabSize, insertSpaces, lineWidth}`
  through normalizeOptions, and the defaults (2, spaces, 120) must
  reproduce the pre-G5 bytes byte-for-byte (the scoreboard ratchets on
  them). tabSize is the INDENT STEP everywhere (hangs are 2*step), not
  just a rendering hint; with insertSpaces: false an asserted indent
  renders as one tab per step plus remainder spaces, and the document
  stays a fixed point only because lineCols/baseOfLoc count a tab as
  `step` columns — do not re-hardcode a 4 there. The server merges the
  request's FormattingOptions with `state.formatterWidth`
  (initializationOptions.formatterWidth / OPAL_LSP_FORMAT_WIDTH, the
  extension's `opal.server.formatterWidth`), which wins over the
  request's non-standard `lineWidth`. Quote style stays out of the
  model: it rewrites tokens. Pass budget (perf pass): ONE AST walk per
  layout serves both policies (gapTokenPolicies' token scan plus
  computeIndents' walk filling the same sets); G4 group entries link
  parents (`parent`/`depth`, never a per-opener `stack.slice()` copy);
  the blank-run start/end tests read precomputed `firstCodeTok`/
  `lastCodeTok` bounds (the per-run `toks.slice().every()` was
  quadratic); perform() continues its iteration from text1 instead of
  restarting formatSource (which paid both layouts over again). Proven
  byte-identical by a double-import harness over the repository corpus
  (layout op-lists AND formatSource text, five option sets).
- Phases H1+H2 x-string body formatting (`lib/opal/language-server/
  features/xstring_format.mjs`, `bodyFormatOps` merged into `layout()`'s
  ops; Ruby ops win overlaps): a multi-line body shifts as whole lines so
  body-base === closer-column + step, and same-line token gaps follow a
  G1-style policy (hug before `,;)]` / after `([`; pad after `,;`, around
  binary operators, before `else/catch/finally`, after control keywords,
  before block `{` after `)`/`=>`/`do`/`try`/`else`/`finally`). NO
  absolute JS depth model (probed: uniform brace depth disagrees with
  6968/30790 corpus body lines — switch/case bodies carry an extra step,
  closer lines return to the opener's level; the constant shift is what
  is safe). Traps each cost a cycle: the body's trailing whitespace IS
  the closer line's indent (stop the line walk at the closer line or
  `    }` gets trimmed); an empty body line has a zero-length ws run and
  must not enter the min-base (it made base 0 and shifted a whole body
  +6, inserting text at column 0); H1 shifts only — never trims, never
  moves a newline (JS ASI depends on newline positions). acorn's bare
  TOKENIZER is the substrate, and its decisions key on TYPE LABELS, not
  values (punctuation has no value; labels group by kind: `</>/<=/>=`,
  `_=`, `+/-`, `++/--`): exprAllowed tracking makes a regex one `regexp`
  token (never mis-split as division), a template chunk one `template`
  token (chunk spaces are content, its `${}` expressions are fixable
  JS), and `+ - *` binary iff the token before ends an expression — a
  gap policy written on source text would edit string interiors. The
  corpus is NOT gap-clean (an early probe sliced a.end..b.end instead of
  a.end..b.start and skipped every pair, reporting a fake 0): 24k+
  violations, mostly the generated encoding-table x-strings and vendored
  bignumber.js; H2 fixes them all — corpus footprint 29 files, pinned by
  name in the double-import harness. So the corpus bodyShape gate pins
  the safety contract, not a no-op: strip spaces/tabs (keep newlines)
  per body range and the text must be identical — horizontal-whitespace-
  only edits. Cost: the textual SUSPECT prescan runs per CONTENT SPAN
  (never the joined body — joining across interpolation holes fires on
  artifacts), its glue rules exclude `++`/`--`, unary `!`/`~` and
  operator-operator pairs (a miss only skips a fix); it tokenizes ~11%
  of bodies; analyzeBody memoizes tokens/opaque/gap decisions keyed on
  masked body text + mask-offset signature (same idea as the lint's
  verdict memo). Layout corpus 509 -> ~870 ms one-pass (tokenizing all
  4110 bodies every pass was ~1030; the fast path + cache pay off on
  repeat passes/keystrokes). Verbatim zones: lines starting inside `#{`
  (Ruby), inside a JS token or comment interior; any H2 pair touching a
  mask; closer shares its line with code -> no H1 anchor, skip;
  untokenizable body -> skip; files without the magic comment are shell
  commands, skip.
- The rubyfmt fixture scoreboard (`spec/lib/lsp/pretty_printer.test.mjs`,
  VSFORMAT.md G0): `spec/lib/fixtures/pretty_printer/rubyfmt.json` holds
  the 206 `fixtures/small` pairs (rubyfmt 0.14.1, MIT) whose expected
  output preserves the input token TYPES+TEXTS — regenerate with `node
  tasks/fmt/gen_rubyfmt_fixtures.mjs` against a built checkout under
  `tmp/fmt/rubyfmt-src` (`git clone --depth 1 https://github.com/
  fables-tales/rubyfmt && cargo build --release`; the binary is
  `target/release/rubyfmt-main`, 180/388 pairs rewrite tokens — quote
  flips and comment-text fixes included — and stay out). It hard-gates
  token-safety/parse/idempotence on that adversarial corpus and pins the
  exact-match score (205/206 through G4b; only `string_concat` remains)
  as the phase-G ratchet.
  rubyfmt's whole fit policy: a breakable group renders single-line
  unless it holds a hard element or exceeds 120 columns
  (`render_queue_writer.rs`).
- More x-string traps, each costing a debugging cycle: a **multiline**
  backtick body splices as a *statement* (in a method tail or assignment
  the value is silently dropped — `digest` returned undefined this way);
  only a **single-line** backtick splices as an expression, so multiline
  expression x-strings must be a single-line `` `(() => {...})()` `` or a
  `%x{}` whose body ends with an explicit `return`. Inside `#{}` in an
  x-string the text is **Ruby**: naming a body-local JS variable there
  parses as a method call (`undefined method 'path'`). And node's fs
  rejects *any* Ruby-built path string — both interpolation and `String#+`
  box (`typeof` says object) — wrap them as `String(#{x})` inside the JS.
  But `xstringIsSingleLine` also answers true for a *multiline* block that
  contains a `return` (`node.returning`), and such a block still splices as
  its several statement lines (corelib/comparable's `normalize` splice) —
  read the source span, not that helper. And a *single-line* body can be a
  JS *statement* (the `inspect_stack` guards: `` `if (pushed) inspect_stack.pop()` ``).
  BeginNode#isSimpleChildren now keeps IfNode and such spliced x-strings out
  of the comma-inline path (they reach it via `ensure` bodies, and via
  coverage hits turning a one-statement body into a list), and a spliced
  x-string tail skips the `returns` wrap in returnedChildren (a prepended
  `return` over a splice is a syntax error); before the coverage work that
  shape was a latent miscompile.
- A **one-content-line** `%x{}` (the cosmetic newlines get stripped, so
  `isSingleLine` answers true) in a **tail** position takes the `return `
  prepend even when its body opens a JavaScript statement: a method, block
  or file ending in `%x{\n  throw "x"\n}` compiled to `return throw "x";`
  and the program died as a JS SyntaxError at *load* time (`if (c) return 1`
  the same way - the `hasEmbeddedReturn` test is `/^return\b/m`, so a return
  deeper in the body does not count). x_string.mjs now skips the prepend for
  a body matching `JS_STATEMENT_HEAD` (throw/if/for/while/do/switch/try/
  var/let/const/function/class/break/continue): the body splices as a
  statement and its value is dropped, as a multiline body's always was.
- Exception is bridged to JS Error (`class ::Exception < \`Error\``,
  corelib/error.rb), so `$$is_exception` lives on `Error.prototype` and
  `$$class` reads through a bridged getter: **every** raw JS Error already
  answers `$$is_exception` truthy (`rescue Exception` catches it and its
  `.stack` serves as the backtrace), so an uncaught-handler guard keyed on
  `!error.$$is_exception` only ever sees *non-Error* throws - a string, a
  plain object - which must become a RuntimeError before
  `run_end_procs_and_exit` sends `.nil?` to them (that crash read
  "Cannot create property '$$at_exit_reported' on string"). A load failure
  in the node seam raises `Opal.LoadError` (the class CRuby uses), never a
  bare `new Error`.
- The Range family close (`spec/ruby/core/range`, its filters reduced to the
  integral-valued-Float model gaps): `Range#initialize` follows `range_init`
  (FrozenError on a frozen self, `<=>` skipped for Integer/nil pairs, the
  freeze only when the exact class is Range) and the compiler's literal fast
  path `Opal.range` (opal/runtime/misc.rb, emitted as `$range(...)`) must
  stamp `$$frozen` itself - a literal never runs initialize. `#bsearch`
  dispatches on *Ruby* Float-ness that JS cannot see, so the endless/beginless
  exponential probe must hand over to the double-as-int64 grid once the
  doubling leaves the safe-integer horizon, or `(-0.0..).bsearch { nil }`
  spins forever. `String#next`/`#upto` follow `str_succ`: walk codepoint
  **numbers** (`Array.from(self)`'s strings poison `String.fromCodePoint`
  with "Invalid code point NaN"), U+00FF is the stand-in for CRuby's raw
  0xFF byte (the `"\xFF"` literals the specs pin decode to it), a next code
  point in the surrogate gap lands on U+E000, and the `\p{L}`/`\p{Nd}` ctype
  tests must not use the sticky `y` flag (a `lastIndex` leak showed up 2458
  vs 2459 characters into the Bengali succ run).
- The Float family close (`spec/filters/unsupported/float.rb` carries the
  whole-valued model gaps; `spec/filters/bugs/float.rb` is gone): `Float#to_s`
  reimplements numeric.c `flo_to_s` over JS's shortest digits (JS `String(x)`
  produces the same digit string as `ruby_dtoa`): fixed form when
  `decpt > 0 && decpt < digs`, `digits+'0'*n+'.0'` when `decpt <= 15`,
  `0.000ddd` when `decpt > -4`, else `d.ddd` + `e%+03d` (sign, min two
  digits) - and it answers a US-ASCII tagged String (`Opal.str`). The gate is
  `self % 1 !== 0`: whole-valued primitives share the Integer rendering (the
  unfixable pin class, also `round(0.0)`-inspect and `-0.0`'s rationalize
  sign). JS Math has **no frexp/ldexp** and the bare `Math` in compiled code
  is the `::Math` constant slot - take them at Ruby level:
  `#{::Math.frexp(`f`)}`. `Float#rationalize` (default) = rb_flt_rationalize:
  simplest fraction in the closed half-ulp window by continued fraction
  **in BigInt** - double endpoints collapse at 54-bit coefficients; the eps
  path reuses `Rational#rationalize`, whose break is `c < b` strict (CRuby
  `f_lt_p`, not `<=`). `truncate(ndigits<=0)` is sign-dispatched ceil/floor
  (never `parseInt`, which reads "-1.12e-45" as -1) and `-0` normalizes to
  Integer 0; `to_i`/`truncate` raise FloatDomainError for NaN/Infinity on the
  **::Number** body slot (Float's own `to_i` is alias-only on the bridged
  prototype); `negative?` is plain `self < 0` (CRuby says false for -0.0);
  `Float::MIN` is 2.2250738585072014e-308 (smallest NORMAL, not
  `Number.MIN_VALUE`). `Numeric#__coerced__` adds CRuby's TypeError 'coerce
  must return [x, y]' (an Array of exactly 2); `Float#%` is one fmod plus one
  sign correction (the old `(m+other)%other` zeroes large operands -
  `0.59 % 7.761e-11` answered 0); `Rational#*` falls to the Float answer when
  the product leaves the doubles (an Infinity ratio recursed
  Kernel.Rational's reduction forever).
 - The Integer family close (`spec/filters/{bugs,unsupported}/integer.rb`,
   refiled at the family close): the number model answers CRuby's pins only
   through the whole-valued and Double-precision filter classes - CRuby
   `Integer /` is floor division with a ZeroDivisionError, Opal's `/` stays
   raw JS division (floor-`/` was tried and REVERTED: whole-valued Float
   primitives are the same Double, so `1.0` cannot take Integer's raise
   path; div/divmod/%/fdiv/remainder stay independent and faithful).
   `Numeric#div` = num_div (rb_equal(0,y) raises FIRST, then
   `(self / other).floor`) but Integer receivers dispatch fix_divide with
   op `div`, whose non-numeric arm is rb_num_coerce_bin: **other** receives
   #coerce (do_coerce sends `y.coerce(x)`) and the coerced left side
   receives #div (the mock pin). `Numeric#remainder` = num_remainder: one
   do_coerce for a non-Numeric other, `z = x % y`, then `z - y` when z is
   non-zero and x,y carry opposite signs (message sends - the spec mocks
   pin the order; an infinite y answers x). `Integer#[]` mirrors
   int_aref1/int_aref2 + big_shift2 shift-width guards: raw
   ±Infinity/NaN bound → FloatDomainError naming the sign, huge FINITE
   right counts answer 0/-1 unshifted, left count ≥ 2**64 RangeError
   'shift width too big', a bignum result ≥ 2**53 NoMemoryError.
   `**`'s BigInt square-and-multiply (intpow_checked) belongs to INTEGER
   BASES only - a Float base with an Integer exponent is flo_pow (a
   fractional base reached BigInt and died "not an integer", which killed
   Numeric#abs2). `Integer#coerce` = rb_int_coerce: number other →
   [other, self], else Kernel.Float(other) boxes the TypeError/ArgumentError
   itself. `__coerced__` must split do_coerce's err flag: a NIL #coerce
   answer aborts to nil on the comparison family ONLY, any other misshapen
   answer raises 'coerce must return [x, y]' for BOTH families (the Float
   'raises TypeError when #coerce misbehaves' pin answers
   Symbol-junk, the Integer pin answers nil). `num_fast` records the
   pristine operator fn on first call and keeps JS `+ - * /` while the
   prototype chain still answers it - a redefined Integer#+ keeps running
   the pristine path (the '+ can be redefined' filter line). Pair pins like
   `1.quo(0)` ZDE vs `1.quo(0.0)` Infinity, or `0 ** -1` vs `0 ** -1.0`,
   are whole-valued-unfixable - one primitive, two expected answers.
   Note `spec/ruby/core/complex/marshal_dump_spec.rb` sits under a `!`
   selection exclusion - PATTERN legs run it and the matrix never does.
- `library/coverage` (P2): `stdlib/coverage.rb` fronts the `opal/runtime/coverage.js`
  registry; its session semantics (a `session_id` bumped by `Opal.coverage_start`)
  give a file re-executing in a new session fresh counters, so
  start/require/result twice answers the same arrays. It runs as a dedicated
  job - `COVERAGE=true PATTERN='spec/ruby/library/coverage/*_spec.rb' node
  tasks/test.mjs mspec_ruby` (tasks/testing/mspec.mjs adds `--coverage`) - not
  from `spec/selection/common`, since counters only exist when the run is
  instrumented. Three toolchain seams make those specs pass: the compile-time
  `fixture()` expansion (transforms/rubyspec_filters.mjs) roots `__FILE__`
  with the new `absolute_path` compiler option (set by the Builder's
  `Processor#compilerOptions` and node's `load_file`), matching mspec's
  realpath-based keys to the registry's; the Builder's PathReader resolves an
  absolute require path by hiking the extensions in place (it was a
  build-time MissingRequire before); and `$LOADED_FEATURES.delete`
  (corelib/variables.rb) also drops the `Opal.require_table` entry and the
  recorded normalized name - the CRuby delete/re-require cycle only lines up
  for the path form the require used, since Opal records requires by their
  normalized name.
- Code coverage (P1+P2): the `coverage` compiler option injects a per-line
  hit before every statement (lib/opal/compiler/transforms/coverage.mjs) and
  registers the file's Int32Array through a `$cov$` scope temp (nodes/top.mjs
  reads `compiler.coverageData`); the registry is opal/runtime/coverage.js
  (`Opal.coverage.counters`), keyed by the `coverage_path` option - the real
  source path, set by the Builder's `compilerOptions` (absPath), by
  node_compatible.js's load_file and by lib/opal/exe/runtime_loader.rb
  (`file` stays the require name). CRuby counts *one line event per move to a
  new line*, tracked per frame (a def body, a block call, a class body each
  restart): nodes/scope.mjs's `$pl$ = 0` temp plus nodes/coverage.mjs's
  `$pl$ !== L ? ($cov$[L]++, $pl$ = L) : 0` guard give that, and WhileNode
  resets `$pl$` to the loop's line (silently) at the top of every iteration -
  a body line counts once per iteration, statements sharing a line collapse,
  the test line counts once. tmp/covcmp (uncommitted) holds the 26-variant
  Opal-vs-CRuby comparison harness that pinned those semantics. The pass runs
  FIRST in PASSES: normalize's `bodyOf` unwraps one-statement bodies and the
  tail-rewriting passes (returnableLogic, targetedPatches) swallow tail
  statements, so instrumenting later loses lines. `--coverage` is an ENTRY
  flag of both the opal and drill CLI tables (program.mjs also boots
  `Opal.coverage.compile_enabled = true`, which the platform loaders and
  lib/opal/exe/runtime_loader.rb read to instrument run-time requires;
  exe/ruby honours `OPAL_COVERAGE` and keys its compile cache apart by the
  flag). spec/lib/compiler/coverage_tree.test.mjs is the cheap gate: it
  compiles every corelib/stdlib file instrumented and vm-parses it, only
  reporting a file whose uninstrumented output parses (a few files - e.g.
  corelib/comparable - have a top-level backtick block with `return` and
  never parse standalone); ~3 s, and it is what catches the codegen traps.
- Coverage P4 (dumps + the instrumented matrix): the `--coverage` boot line
  (cli/program.mjs) also registers an at_exit block calling
  `Opal.coverage_dump` (opal/runtime/coverage.js) - the block must answer
  *nil*, because stdlib/await.rb's async `Kernel#exit` runs every at_exit
  block's value through `.await` and JS `undefined` crashes it. Node reads
  the `OPAL_COVERAGE_OUTPUT` env at dump time and writes one
  `dump-<pid>.json` per process; browsers have no environment, so
  program.mjs stamps the resolved directory into the payload at BUILD time
  (`Opal.coverage.output_dir`) - a runner-side stamp added after
  `data.builder()` lands the module after the program, which runs too late
  for the dump - and the page POSTs `dump-browser-<token>.json` through the
  runner server's `/File.write` route, which does not mkdir. `node
  tasks/test.mjs --coverage` sets COVERAGE/OPAL_COVERAGE_OUTPUT and
  recreates tmp/coverage/current; tasks/testing/{mspec,minitest}.mjs turn
  COVERAGE=true into the `--coverage` flag. `library/coverage` stays out of
  the plain matrix for that reason (its specs need the instrumented job).
- `npm run coverage` (tasks/coverage.mjs, modeled on tasks/codesize.mjs):
  it runs mspec_opal, mspec_ruby, minitest_cruby and minitest_node with
  `--coverage` and one pinned RANDOM_SEED (the gate needs the same
  selection on both sides), merges tmp/coverage/<label>/dump-*.json (hit
  counts are per line index; one file runs in several processes), and
  prints per-group percentages - corelib/runtime/stdlib/lib gate (any pp
  drop against the ref fails, a vanished group fails), spec/test/examples/
  benchmark are reported but never gate. It overrides OPAL_COVERAGE_OUTPUT
  per side (tasks/test.mjs --coverage honors a preset one, defaulting to
  tmp/coverage/current), and a ref without the compiler's coverage support
  or without that seam (checked by greping its tasks/test.mjs) "predates
  the coverage measurement task"
  (exit 0 from CI's GIT_BASE_REF, exit 1 when given explicitly). CI has a
  coverage matrix entry; its gate only means anything once master carries
  the feature. The merge/gate spec lives in spec/lib/drill/
  coverage_task.test.mjs (pure functions exported from the task). The
  checkout-back at the end restores the recorded branch/commit explicitly:
  `git checkout -` after `git checkout HEAD` (the detach) restores the
  *last branch switched from*, which once moved this session's tree from a
  detached HEAD to an unrelated branch.
- Coverage P6 (the `eval: true` mode): the string-eval bridges instrument
  only while a session started with `eval:` runs (`Opal.coverage_eval_on`,
  state set by `Opal.coverage_start(eval_mode, hash_form)`), and the
  keyword start form switches the result values to `{lines: [...]}`
  Hashes. The eval'd string is compiled by THREE layers, and only two of
  them go through the corelib methods: `call_specials.mjs` special-forms
  `eval`/`instance_eval`/`module_eval`/`class_eval(string, file, line)`
  with plain args into a runtime `$compile` + JS `eval` that never reaches
  `Module#module_eval` (the `class_eval <<-RUBY, __FILE__, __LINE__ + 1`
  fixture shape hits this - the corelib seam alone answers nothing). The
  shared JS seam is `Opal.coverage_eval_opts` (opal/runtime/coverage.js);
  `call_specials` calls it directly, and the corelib/`Kernel#eval` methods
  reach it through `Coverage.eval_coverage` + `Opal.coverage_apply_eval_opts`
  (guarded by `coverage_eval_on`, so `::Coverage` is loaded whenever the
  call happens). Re-registering a path inside one session MERGES (lines
  union, total grows, both compilations share the hits Int32Array) -
  CRuby folds eval'd lines into the file's single array; the old
  shape-change-replaces branch is gone (session bumps cover reloads).
  `__FILE__` in a compiled file is its *requirable name* while the
  registry keys the real path (`coverage_path`), so `resolveEvalKey` folds
  the leading-slash/`.rb` spellings onto the registered key. A file-less
  eval registers CRuby's `(eval at FILE:LINE)` entry with the string's
  shape and NO counted line (the special forms know the call site at
  compile time; the method bridges read `caller(2, 1)`), and its own
  compile stays uninstrumented. Ruby `nil` interpolated into an xstring
  argument is an object, not null - the seam tests `file.$$is_string`.
  Line-count of a shape entry tolerates the trailing newline. The mspec
  runner adds `require 'opal-parser'` ONLY for `COVERAGE && PATTERN` runs:
  ~67 selected spec files call `eval` and would change behavior in the
  full-matrix legs. `test/opal/test_coverage_eval.rb` keeps the bridge
  lines covered in the coverage task's minitest leg (without it the
  feature's own new corelib lines drop the corelib pp and the gate
  fails); that leg runs the PINNED `OPAL_FILES` list in
  tasks/testing/minitest.mjs - a new test/opal file is not in the
  matrix until it is listed there. stdlib/coverage.rb, corelib
  module.rb/basic_object.rb and opal-parser.rb changed - drill rebuild +
  baked-index re-run needed.
- Ruby `eval` dispatch splits at compile time (`lib/opal/compiler/nodes/`):
  a receiver-less single-arg `eval(str)` is a **special form** that inlines
  `$compile(str, {scope_variables: <caller locals>, arity_check: -A flag,
  file:, eval: true})` + JS `eval` and never reaches the stdlib bridge, so
  debug edits to `stdlib/opal-parser.rb`'s `Kernel#eval` answer nothing for
  that shape (cost a long cycle); 2+ args or an explicit receiver do reach
  the bridge. `usingEval()` (nodes/call.mjs) must gate on
  `isVariableLike()` like `usingIrb()` does: naming a caller local is only a
  variable read when the call is bare, so `pid = eval("Process.pid")` keeps
  its receiver (without the guard it compiled to `return pid` and answered
  nil). CRuby names a file-less eval `(eval at FILE:LINE)` and nests the
  name; the eval and the string `instance_eval`/`module_eval`/`class_eval`
  special forms build it from the compiler's file + line, the opal-parser
  bridge derives it from `binding.source_location` (Binding ivars compile to
  *plain* JS property names - `binding.source_location`, not
  `$$source_location`), and the corelib send-shape bridges keep the
  `'(eval)'` fallback (no call site to read). An empty/comment-only eval
  answers plain nil: nodes/top.mjs must not use the `Opal.return_val`
  marker shape for `eval:` programs - the JS `eval` never unwraps it, and
  `eval("")` showed as `#<Proc:0x6>`. Binding-based evals define on the
  binding's definee because the eval IIFE pins `self` and `def` compiles to
  `Opal.def(self, ...)`. Opal has **no method-visibility model** (`private
  def` is a plain prototype method, `Module#private` a stub in
  unsupported.rb), so `method_defined?`/`private_`/`protected_`/`public_`
  share one lookup - the inherit flag walks the JS prototype chain with
  `Object.getPrototypeOf` and checks `Object.prototype` last (a Module's
  chain never reaches it, which gives CRuby's "does not search Object or
  Kernel"); never try to close the private/protected spec examples without
  modeling visibility first.
- The instrumentation must never disturb expression-shaped positions: a
  pattern guard (`in X if cond`) holds its pattern in the guard IfNode's
  `statements.body[0]` (normalize turns it into OpalInGuard *after* the
  coverage pass), so the walk must not prepend a hit to that list; a
  `defined?` body never runs, so DefinedNode sits in the coverage OPAQUE
  set; returnableLogic's ParenthesesNode case must skip OpalCoverageHit
  children when forwarding `ifTest`, or the test takes the temp form and
  `!limit` becomes a `$!` send that dies on `undefined` defaults
  (opal/corelib/numeric.rb's `step(limit = undefined...)`). And a multi-child
  value begin must wrap its While/Until tail in OpalJsReturn (begin.mjs's
  returnedChildren): the begin IIFE otherwise drops the break value - a
  pre-coverage bug: `x = begin 1; while true; break 3, 4; end end` answered
  undefined before this fix too.
- `tmp/` is gitignored scratch space. Some of it is created by the tasks:
  `tmp/performance` (tasks/performance.mjs: the generated benchmark corpus
  and the bench results),
  `tmp/codesize` (tasks/codesize.mjs) and `tmp/compiler_performance/corpus`
  (tasks/compiler-performance.mjs, via `node benchmark/parser/gen_corpus.mjs
  <dir>`). Anything else under `tmp/` is a leftover of past sessions: don't
  depend on it, recreate what you need.
- The JavaScript target is ES2024: current and previous Chrome (including
  Android 14), Firefox, Safari (including iOS 18 and macOS) and Node.js 22.
  IE11 and other ES5-era engines are not supported, so generated code and the
  runtime may use `?.`, `??`, `??=`, class fields, `Object.hasOwn`, `Array.at`,
  `Object.groupBy`, `Promise.withResolvers` and the RegExp `v` flag.
- Opal transpiles the Ruby `/x` (extended) regexp flag - statically through
  `opal/runtime/regexp_transpiler.mjs`; `/o` is honored as a per-literal memo
  (`($rxo$N ??= $regexp([...]))`, the slot a bare temp of the nearest enclosing
  class/module/file scope, because def/iter var lines re-run per call; two
  source-text occurrences of one regexp pattern are two literals with two
  slots). Only `n`/`e`/`s` are dropped, with a warning.
  Ruby's line-anchored `^`/`$` compile to explicit groups - `(?:^|(?<=\n)(?!$))`
  and `(?:(?=\n|$))` (group-wrapped: Ruby quantifies anchors, which the u flag
  forbids on bare assertions) - never to the JS `m` flag, which would also
  line-anchor the `^`/`$`
  that `\A`/`\z` rewrite to and count `\r`/`\u2028` as breaks Ruby does not.
  Ruby `/m` (dotAll) works too. But a `/x`
  pattern that interpolates another Regexp (`space = / /` then `#{space}{2}`,
  as upstream's lockfile parser does) breaks at run time: `$regexp` inserts
  the interpolated source unguarded, the x-transpile drops that space and
  leaves the `{n}` quantifier dangling ("Nothing to repeat"). Write those
  literals as escaped spaces (`\ {2}`) in the extended pattern instead.
- The list of MSpec files is in `spec/selection/common` (with per-platform
  additions/exclusions in `spec/selection/<platform>`, `!` lines exclude) and
  filters live in
  `spec/filters` (`npm run format-filters` sorts them, `npm run
  remove-filters` removes the ones passed as arguments or piped in on
  stdin from an inverted run). To find filters that became stale after a
  fix, run `SUITE=ruby INVERT_RUNNING_MODE=true node tasks/test.mjs
  mspec_ruby` before and after: the `Expected N examples to fail:` section
  lists filtered examples that now pass; extract its lines with
  `grep -oP '^\s*\d+\) "\K[^"]+' | sort -u` and diff the two sets (the
  randomized order makes raw diffs useless).
- Tests depend on initialized submodules (`spec/mspec`, `spec/ruby`);
  `node tasks/git-submodule-fast-install.mjs` (`npm run
  git-submodule-fast-install`) fetches them as archives.
- The compiler fixtures' expected `.js` are generated from the committed
  `.rb` inputs by `node tasks/compiler/update_fixtures.mjs`
  (`npm run compiler-gen-fixtures`) and are gitignored; review the regenerated
  diff before relying on it.
- JS indexes UTF-16 units while Ruby indexes characters, so an
  `indexOf`/`lastIndexOf` fast path answers in characters only when no surrogate
  pair precedes the match, and a test that proves it costs a scan of the whole
  string. A fast path guarded that way is 10-40% slower for text outside the BMP,
  which is the text most of the world writes. `benchmark/corelib/string-performance.rb`
  covers this with its fourth case, ASCII strings ending in `𠀀` (U+20000, a
  surrogate pair in JS; the `あ` case alone cannot see that cost); keep that
  case when measuring string changes.
- The vendored js-yaml (stdlib/dependencies/js-yaml, 5.5.0 fork, built dist
  linked into stdlib/yaml.rb through `require 'dependencies/js-yaml/dist/
  js-yaml.mjs'` + `Opal.esm[...]`, the prism shape) is Rubyfied at the source:
  `src/common/ruby.ts` feature-detects `globalThis.Opal` and the mapTag then
  builds `new Map()` containers - under Opal 2 a plain Map IS a Ruby Hash,
  `class Hash < \`Map\`` leaves Hash.prototype === Map.prototype and
  $$is_hash on it, exactly what corelib's own `let hash = new Map()` sites
  return. The traps: `Reflect.construct(Map, [], Opal.Hash)` does NOT work -
  Opal.Hash.prototype is the auto-created Function artifact, not $$prototype,
  so the object lands on that dead proto (no Map methods, no Hash methods,
  not instanceof Map); and raw `Map.set(obj_key, v)` stores keys that inspect
  prints but Hash#[] cannot read - corelib's key model keeps object keys (a
  Ruby nil from `~:`, complex keys) in a side `$$keys` map, so pairs go
  through the public `Opal.hash_put`/`Opal.hash_get` seam (primitives still
  hit the plain Map fast path). Null scalars answer `Opal.nil`; YAMLException
  returns a `YAML::SyntaxError` instance from its constructor, since a bare
  JS error escapes every Ruby rescue and every throw site goes through it.
  `npm run build` + `node --test test/core/**/*.test.mjs` (317 pass) prove the
  plain-JS paths untouched: the RUBY branch only lives under Opal. yaml.rb
  itself keeps the mergeTag (Psych folds `<<`, js-yaml 5's CORE_SCHEMA does
  not) and returns nil for blank/comment-only documents, which js-yaml 5
  raises "expected a document" for. Specs: spec/opal/stdlib/yaml/.
- A file under stdlib/ that the load-path walk embeds into the exe/drill
  payload (tasks/drill/bundle.mjs, `.rb/.mjs/.js` under opal/ and stdlib/,
  node_modules skipped): a full npm clone there drags its test/benchmark/
  support trees in (~660 kB for js-yaml); pruning that is a packaging TODO.
- Measure YAML.load with tmp/yaml_bench/{bench_load,small,big}.yml (bench
  0.5 kB + 160 kB lockfile-style): direct-Hash js-yaml beats the old 3.6.1 +
  native.rb conversion path by ~35% on the big file (7.7 -> 5.1 ms) and ~20%
  on the small; with the native conversion kept it had been +9% slower.
- The generated `lib/opal/language-server/{baked_index,corelib_sources}.mjs`
  hold the whole stdlib as one-line JSON: any repo-wide grep hits them;
  exclude them, and re-run `node tasks/language-server/update_baked_index.mjs`
  after touching stdlib sources or the staleness gate fails the lsp suite.
- `null:` as a YAML key is a null *scalar* key (nil), not the string "null" -
  two spellings of it in one mapping are a duplicate-key error, as in Psych.
- Measure a JavaScript construct *inside* the Opal runtime, not in a clean V8:
  corelib extends `Array.prototype` and `String.prototype`, and V8 then drops the
  fast path of several builtins (the comment at `opal/corelib/array.rb:14-22`
  already says this for `shift`). A `[...a, ...b]` spread is 3x faster than
  `a.concat(b)` in a fresh process but 7x slower once `corelib/array` is loaded;
  `a.slice(0).sort(cmp)` is 3x slower than `a.toSorted(cmp)`; `s.replace(/lit/g, x)`
  is 3-6x slower than `s.replaceAll('lit', x)`. `Object.prototype` is untouched,
  so object spread keeps its speed. Bisect by loading one corelib file at a time
  into the same process, and measure with small probe scripts: a Ruby file that
  requires the corelib files under test and times the construct, run with
  `node exe/drill <probe.rb>` (write them under tmp/, they are throwaway).
- Do not run a before/after comparison with `git stash push <file>`: when that
  file already matches HEAD the push is a no-op, both runs then measure the same
  code, and the following `git stash pop` applies an unrelated older stash entry
  (it left mode changes and two unmerged paths here once). Swap the file instead:
  `git checkout <base> -- <file>`, measure, `git checkout HEAD -- <file>`.
- A git *worktree* at a base commit does not check out the submodules: run
  `git submodule update --init spec/mspec spec/ruby` inside it once (the objects
  are shared with the main checkout, no network) or every mspec leg there dies
  at the build with MissingRequire `mspec`.
- The per-method ns harness does not work under `-R chrome`/`-R firefox`: both
  browsers clamp `performance.now()`, so a 250 ns call reports `0.0` and a 1 ms
  quantum is 333 ns per call at 3,000 iterations. Time 20k-30k calls per sample
  and take the minimum over samples: write a loop harness (a Ruby file that
  calls the method in a nested loop, an `INNER` multiplier raises the
  resolution) and run it with `node exe/drill <harness.rb>`.
- Other tasks:
  `node tasks/performance.mjs [<ref>]` (the parser, compiler and corelib
  benchmarks, compared with <ref> when given one; results in tmp/performance),
  `node tasks/codesize.mjs [<ref>]` (generated
  code size of the opal/mini, opal/base, opal/full and full-stdlib bundles,
  compared with <ref> when given one; results in tmp/codesize), `node
  tasks/compiler-performance.mjs` (compiler speed on the parser corpus;
  results in tmp/compiler_performance), `node
  tasks/string-performance.mjs` (ns per call of every `String` method on
  ASCII, Japanese, ASCII-with-a-Japanese-last-character and
  ASCII-with-a-surrogate-pair-last-character (`𠀀`, U+20000) strings of 1,
  5, 25 and 125 characters; the benchmark is
  `benchmark/corelib/string-performance.rb`, `--methods=`/`--lengths=` limit the run).
- `benchmark/corelib/*-performance.rb` (README there lists the family) time one
  call of every corelib method per class family; `tasks/performance.mjs`
  auto-discovers them. The coverage reference is the runtime's own
  `instance_methods`/`singleton_methods` inventory MINUS the
  `corelib/unsupported.rb` stubs (a `raise NotImplementedError` body has
  nothing to measure - never add those cases) MINUS Enumerable/Comparable-
  owned methods on classes Array/Hash already cover; destructive system
  calls (mutating ENV, `File.unlink`, `chdir`) are never benched: the loop
  would change the machine. The per-case rescue must be
  `rescue StandardError, NotImplementedError` (it is a ScriptError), and
  raw JS Exceptions escape any Ruby rescue: `Object#<=>` on `true`/`false`
  and instance-variable writes on primitives crash the whole run, so those
  receivers are guarded to n/a. `FileTest` is autoloaded - a standalone
  bench must `require 'corelib/file_test'`; `Random#urlsafe_base64` is
  broken in corelib (formatter.rb passes `padding` positionally to a
  kwargs-only `Base64.urlsafe_encode64`).
- `node tasks/ruby.mjs` (`npm run build-ruby`) builds the `ruby` command
  (lib/opal/exe/ruby.rb) into exe/ruby (terser-minified, reproducible): a
  standalone Node program bundling opal, opal-parser and the whole stdlib
  and lib/ as requirable modules, which loads, compiles and runs the
  given script in its own runtime. It supports -e -c -I -r -w -W -v -d -n -p
  -0 -E - `--` --enable[=F] --disable[=F] -h --version (the two long ones are
  accepted and ignored: Opal literals are immutable, and mspec's frozen-string-
  literal probes pass them); a script's runtime requires answer from the
  bundle's module table first, and `Opal.platform.load_file` runs only on
  a miss - it resolves installed gems and -I paths against $LOAD_PATH and
  the cwd. It caches compiled JS at runtime (like the builder's FileCache, but
  keyed by source+options and OPAL_COMPILER_KEY, a digest of the compiler
  sources baked into the bundle by tasks/ruby/bundle.mjs; dir
  ~/.cache/opal-ruby or OPAL_CACHE_DIR/opal-ruby, OPAL_CACHE_DISABLE turns
  it off; the asciidoctor run went 1.5s -> 0.9s). The builder's own
  ~/.cache/opal-js entries can't be shared: its key embeds the options
  object and the compiler files' mtimes, which don't exist in the bundle.
  Traps found building it: a file using `%x{}` needs the
  `# backtick_javascript: true` magic comment or x-strings compile to shell
  calls; `builder.build(path, { load: true })` is what puts a library in the
  bundle's boot index before the program (buildRequire alone doesn't);
  `Opal.normalize` drops the leading "/" of absolute require paths, which
  require_relative produces for absolute scripts; -n/-p wrap the source in
  an ARGF loop (line numbers shift by one) and Opal lacks CRuby's Kernel
  `$_` helpers and mutable String methods (`gsub!`); and Opal strings can be
  boxed String objects (corelib's `$str(s, enc)`): JS `eval(x)` returns a
  non-primitive argument *without evaluating it* (silent no-op) and node's
  fs/crypto reject them, so wrap interpolated strings passed to those in
  `String(...)`. That `String(...)` has to sit inside the JavaScript: in Ruby
  it parses as a method call and changes nothing, so
  `eval(String(File.read(f)))` keeps the conversion in the backtick body.
  `node tasks/ruby_exe.mjs` (`npm run build-ruby-exe`) builds exe/ruby.exe,
  a single-file executable (Node SEA, `--compile-to-exe node`): it re-runs
  itself under the nvm Node.js 26 because the system Node.js lacks the SEA
  fuse, and it embeds a copy of that Node.js (~150MB, too big to commit).
- `exe/up` (tasks/up.mjs, program `lib/opal/exe/up.rb`) is built with NO
  trailing `::Kernel.exit` (the listening socket owns the process) and runs
  the app's config.ru through RuntimeLoader.cached_compile + a JS eval,
  async-poisoned like exe/ruby's script. Three async traps there each cost
  a cycle: with opal-parser loaded the Ruby `eval(js)` is `Kernel#eval`,
  which compiles its argument **as Ruby** - running a compiled-JS string
  needs the raw `eval(String(#{js}))` in an x-string (the poison turns the
  Ruby form into `Opal.compile`, and the JS reads as e.g. "target of repeat
  operator is not specified"); a program queued by `Opal.queue` carries the
  queue's own `.catch($uncaught_exception)`, so its boot failure prints its
  own Ruby backtrace and exits 1 - the queueing code cannot rescue it; and
  an async frame's `exit` must be stdlib/await.rb's async `Kernel#exit` (a
  plain `Kernel#exit` raises SystemExit, which in an async def only becomes
  a rejected Promise), so an await-poisoned entry like `UpCommand.run` must
  rescue everything and never reject, or node dies on an unhandled
  rejection. rack is not vendored: the wrapper's `require "rack/" +
  "builder"` is a computed name so the builder's static scan leaves it, and
  it activates the installed rack gem through the loader - `exe/bundler
  install` (Gemfile) lands it in `Gem.default_dir`
  (`~/.local/share/gem/opal/<version>`), which the exe's `Gem.try_activate`
  searches; a system-Ruby gem (or a matz `gem install`/`bundle`) is
  invisible without GEM_HOME. See `examples/up/`.
- The compiler timing comparison (`tasks/performance.mjs <ref>`) is noisy: two
  runs of the same code report +-3.4% on the total and up to 330% on one
  stage. The CI matrix now gates on both comparison tasks (performance
  totals more than 5% slower, codesize more than 1%/5% larger fail the
  build), so a compiler-total FAIL on a PR may be that noise: rerun the
  job. For a before/after, compile the corpus in several separate processes
  and keep the min per stage (+-1% on the total, +-3% on parse), and swap the
  file in with `git show HEAD:<file>`
  instead of timing two runs of the same tree. A min-of-three of those can
  still sit 3-4% apart when the changed code is compile-time cold (the
  untouched parse stage moved +5.7% between runs of the same tree); decide
  it by bounding the change's cost directly: import both versions of the
  pure-JS module into one node process (check the base out to a tmp/ file)
  and feed them the same real-input set - the regexp transpiler's whole
  corpus delta measured that way was 0.04 ms over 168 literals, 0.003% of
  the 1.5 s compile, and the rerun then reported the new tree 11% faster.
- `tasks/codesize.mjs <ref>` and `tasks/performance.mjs <ref>` check the ref
  out and back (`git checkout --recurse-submodules`): run them on a clean
  tree - a modified tracked file aborts the checkout with a node error stack -
  and their run briefly moves the working tree to the ref's files.
- A refactor of the toolchain has a stronger check than timing: the emitted JS
  must be byte-identical. Compile `tmp/compiler_performance/corpus/*.rb` (the
  corpus `node tasks/compiler-performance.mjs` writes, or generate one into any
  directory with `node benchmark/parser/gen_corpus.mjs <dir>`) plus a
  few corelib files and hash the output before and after.
- `lib/opal/parser/convert.mjs` is generated by `node
  tasks/parser/gen_convert.mjs` from the vendored
  `lib/opal/parser/prism-2.1.0.config.yml` (`--config=` overrides), and unlike
  `parser.mjs` nothing checks that it is up to date; the duplicated object
  literal in each converter (with and without `flags`) is what keeps one hidden
  class per node type. Change the generator, not the file.
- The parser is packaged as **`@opal/parser`** (plan of record `PP.md`; P1+P2
  landed, README/types/CDN/publish are P3-P6). The packaging files live in
  `lib/opal/parser/npm/` (manifest, `bin/opal-parse.mjs`, later the README) - a
  nested `package.json` in the parser dir itself would ride into every
  payload-carrying bundle (`exe/opal-bundle` ships `lib/`) and make npm read the
  tree as a workspace - so `npm run parser-pack` (`tasks/parser/package.mjs`)
  **stages** the union (manifest, the repository `LICENSE`, every `files` entry,
  resolved from `lib/opal/parser/` first then `npm/`) into
  `tmp/parser-package/pkg/` and packs there, because npm packs the directory its
  manifest sits in. `files` names the four generated modules by name (the
  gitignore fallback does not ship them, and a `"*.mjs"` glob entry ships nothing
  but the manifest). `spec/lib/parser/package{,_install}.test.mjs` pin the
  contract: manifest, version, license, the tarball set, the import graph, no
  Node APIs outside `cli.mjs`/`bin/`, and an installed-tarball API run by bare
  specifier (its consumer project needs its own `package.json` or npm walks up
  and installs into the repo).
- The package `README.md` (PP.md P3) lives in `lib/opal/parser/npm/` and is a
  gate, not prose: `npm run parser-readme-check` (`tasks/parser/check_readme.mjs`)
  runs every ` ```js ` block against a copy of the staged package in a throwaway
  consumer project (` ```js expect-fail` blocks must throw), and `parser-pack`
  runs it after packing. Facts the blocks pinned: the envelope `magic_comments`
  spans are source offsets, the `offsets` table is line *starts*, `parse("def x(")`
  answers 3 recovery errors (`def_params_term_paren` first), `walk`-style
  traversal keys on `typeof node.type === "string"`, a POJO `version` option
  must be the numeric `PM_OPTIONS_VERSION_*` (a string is silently ignored;
  `pm_options_version_set` is the door for `"3.4"`/`"latest"` and answers false
  for unknowns), `main_script` only affects shebang/`-x` handling, and
  `scopes` is not a POJO key (it carries `locals_count` bookkeeping - use
  `pm_options_scopes_init`/`scope_init`, then write `scope.locals[i]` strings).
  `spec/lib/parser/readme.test.mjs` is the matrix leg and stages into its own
  `readme-stage/` - the parser spec files run concurrently, so never `rm` the
  shared `pkg/` from another file (`stage(dest)` takes a destination).
- The TypeScript surface (PP.md P4) is generated: `tasks/parser/gen_types.mjs`
  (the fourth step of `npm run build-parser`, a lint `--check`) writes the
  gitignored `nodes.d.ts` (one interface per grammar node from the vendored
  `prism-2.1.0.config.yml`, config field order, the concrete interface when
  `kind:` names one, `integer` fields `number | bigint`), `index.d.ts` (the
  public API + a curated `pm_*` surface) and `ast.d.ts` (ast.mjs's numbers as
  literal types). `index.d.ts` re-exports the nodes through `export * from
  "./nodes.js"` - the `.js` spelling is the only one both `bundler` and
  `nodenext` resolution accept (extensionless dies under nodenext, `.mjs` finds
  no declaration). `options.d.ts`/`token_type.d.ts` are hand-maintained beside
  their committed .mjs; the manifest's `exports` values are now `{types,
  default}` condition maps (`entryOf` in the package spec). Gate
  `spec/lib/parser/types.test.mjs` re-derives the config's node/field lists
  independently and pins ast.d.ts constant-for-constant; its `TSC_BIN=<tsc>`
  leg compiles a typed consumer under both resolution modes and skips without
  the binary - the only way a broken *resolution* (not structure) shows up.
  Split `GENERATED` in the package spec: the import graph reaches only the .mjs,
  the .d.ts ride the types conditions.
- The CDN bundle (PP.md P6) is generated at pack time: `tasks/parser/cdn_bundle.mjs`
  (called from `package.mjs`'s `stage()`, rebuilt every stage; gitignored
  `lib/opal/parser/dist/`, shipped via `files` `dist/` and `exports["./esm"]`)
  flattens the shipped graph with js_linker (`linkModules` + `assembleLinked`)
  and emits one `export const { names } = <IIFE>;` facade - the linker's IIFE
  answers the entry's exports object, the facade names come from its export
  pairs. Terser is MANGLE ONLY (minify_sync, vendored in lib/opal/dependencies)
  like the exe tasks: full compress DCEs the linker's `__exports[...] =`
  assignments and boots EMPTY (probed); the ESM facade's usage analysis is what
  keeps them alive in module mode. 410 kB (89 kB gz) from 1384 kB linked.
  Gate: `spec/lib/parser/browser.test.mjs` serves the STAGED bundle over http
  to headless chromium (vendored chrome-remote-interface; parse the
  `--remote-debugging-port=0` "DevTools listening on" URL; --no-sandbox as
  root) and parses in the page and from a module worker importing the same
  URL - stage into a private `browser-stage/` (the parser specs run
  concurrently over `pkg/`), and await the chrome child's `close` before
  `rmSync`ing its profile (it keeps writing after kill - ENOTEMPTY).
- The parser's `version()` is **the Opal version**, not Prism's. Since the
  package root *is* `lib/opal/parser`, it cannot import
  `../../../opal/corelib/version.mjs`, so `tasks/parser/copy_version.mjs` copies
  it to `lib/opal/parser/version.mjs` (gitignored; the fifth step of
  `npm run build-parser` and a lint `--check`), and
  `spec/lib/parser/version.test.mjs` imports the canonical file - a stale copy
  fails the parser suite. The package version is the same number in npm syntax
  (`4.1.0dev` -> `4.1.0-dev`, a dev line as a pre-release, like the VS Code
  extension), gated by `checkManifestVersion`. No package-only `LICENSE.md` or
  `CHANGELOG.md`: the license is copied from the repo root at pack time and the
  project keeps no changelog.
- Bumping `OPAL_VERSION` is wider than it looks: it is the banner of generated
  code, so `spec/lib/fixtures/compiler/**/*.js` regenerates
  (`npm run compiler-gen-fixtures`); it names the dir-mode output tree
  (`opal/<major>.<minor>/` - specs must read `Builder#versionPrefix`, not spell
  `"opal/3.2"`); it is the LSP's `serverInfo.version`; and it is the VS Code
  manifest's partner, so `npm run build-lsp` + `npm run build-vscode --
  --assemble-only` must follow or the editor leg compares a new manifest against
  a vendored server that still answers the old version.
- The toolchain runs in Node with untouched prototypes, but Opal compiling
  itself in a browser runs the same files with corelib loaded, so the
  tampered-prototype results above apply to `lib/opal/` as well.
- Compiling the corpus spends 24% of its time in the garbage collector and no
  function reaches 0.4% of self time (`--cpu-prof`, and `--heap-prof` for the
  allocation sites): the compiler is allocation-bound, so a syntax-level change
  cannot move it, and the top sites are `Array#push` on the fragment arrays,
  `compileToFragments` and the DCE `Directive` objects.
- The browser runners find the system browser in `PATH` (`google-chrome-stable`,
  `chromium`, `chromium-freeworld`, `chromium-browser`; `firefox`,
  `firefox-esr`), so on this system `-R chrome` uses `chromium-browser` and
  `-R firefox` the packaged Firefox. `GOOGLE_CHROME_BINARY` /
  `MOZILLA_FIREFOX_BINARY` only point them at another binary. As root the
  Chrome runner adds `--no-sandbox` itself and warns; setting
  `CHROME_OPTS=--no-sandbox` stays supported and silences the warning. The
  Firefox runner drives Firefox directly
  over WebDriver BiDi (Firefox >= 112; Firefox 129+ dropped CDP, BiDi is
  its only remote protocol), the Chrome runner stays on CDP. A stray
  Firefox left on the runner port (9333) keeps an active BiDi session and
  later runs fail with "Maximum number of active sessions" - kill
  lingering `firefox` processes. On a minimal EL10 system the browsers need
  `dnf install atk at-spi2-atk at-spi2-core libXcomposite libXdamage
  libXfixes libXrandr mesa-libgbm libxkbcommon alsa-lib gtk3 libXcursor`.
 - Browser legs (`node tasks/test.mjs mspec_ruby -R chrome|firefox`) break when a
   corelib seam exists on node only: the STD streams are modeless
   `IO.new(1, path: '<STDOUT>')`, and `io_open`'s mode default and mode refusal
   consult `platform.fd_flags` (node reads `/proc/self/fdinfo`; browsers.js must
   answer the console directions 0-read/1-2-write) — without the seam `$stdout`
   opens read-only and the whole bundle dies at boot with "not opened for
   writing (IOError)". Browsers have no locale env: `Encoding.locale_charmap`
   answers ANSI_X3.4-1968, so `find('locale')` is US-ASCII — ENV strings must be
   tagged with `Encoding.find('locale')`, not their literal tag (node's UTF-8
   locale hides that). And the once-per-site dedup of the `$=` gvar warning must
   not key one fixed `stack.split('\n')[N]` index: SpiderMonkey counts frames
   differently from V8, so two different spec lambdas share a key (the joined
   caller-frame window keys them apart). Judge a browser run by its failure-name
   SET diffed against a stored baseline log, not by counts — the unfiltered
   "An exception occurred during: before/after :each" contamination names
   multiply whenever filters activate new examples. Filter browser-infeasible
   names into `spec/filters/platform/<runner>/*.rb` (per runner) and re-run
   `npm run format-filters` — an unindented filter line is silently dropped.
 - The browser legs (chrome/firefox x mspec_opal/mspec_ruby/minitest_cruby)
   went green on the 2026-12-09 pass, at these seams: `Compiler.moduleName`
   must drop the leading "/" of absolute paths - Opal.normalize skips empty
   segments at require time, so an absolute-path module the Builder bundles
   (the `fixture(__FILE__, ...)`-expanded `autoload` targets ruby/spec uses)
   was registered under an Opal.modules key no runtime require could ever
   ask, and one fix cleared the whole ruby/spec autoload cluster plus the
   Module-family NameError cascade behind it. `dir_of_file`
   (opal/runtime/method.rb) must rescue NotImplementedError from
   `::File.realpath` - browsers raise it (not a SystemCallError), and without
   the expand_path fallback `__dir__` kills every ruby spec file that
   requires spec_helper (it calls `__dir__` at file top) at load in browsers.
   `!` lines in spec/selection now expand directory entries, and SUITE=opal
   honours the `spec/selection/<platform>` exclusions - the only way to drop
   per-runner the files whose before hooks touch fs/FileUtils/IO.pipe, since
   a filter cannot stop a dying hook and the inventory then fills with
   "An exception occurred during: before :each" contamination names. The
   mspec `ruby_exe` helper is browser-infeasible (its `File.exist?(RUBY_EXE)`
   answers NotImplementedError): the END/magic-comment/at_exit/finalizer/
   Warning/rand/English/process names die there and sit filtered per runner
   in spec/filters/platform/<runner>/ (those files load ONLY for that runner
   - firefox additionally filters the Exception#backtrace/caller/warn-uplevel
   frame-shape names, which chrome passes). For the mspec_opal suite the
   only name-level filters are `spec/filters/**/*_opal.rb`, loaded by every
   runner, so they need `opal_filter "X", except: :nodejs do` to keep node
   coverage (::NodeJS is defined on the node runner only). minitest_cruby
   browsers died at load on an `end`+`if` glued into `endif` in
   test/opal/unsupported_and_bugs.rb - `endif x` parses as a method call
   (ruby -c says Syntax OK), so a node-hidden `unless %w[node nodejs]` body
   NameErrors only in browser legs.
 - (History, for A/B baselines) The browser legs were long red on this branch
   (established at seed 4242
    between `432f07450` and the debug-arc tip: identical failure-name sets on
    all four legs — chrome mspec_ruby 253 names, firefox mspec_ruby 274,
    chrome mspec_opal 125, firefox mspec_opal 126; minitest_cruby -R chrome
    dies at load in `test/opal/unsupported_and_bugs.rb`'s browser branch on
    both trees). They crept in unreported: until `5c15f169c` (2026-11-01,
    "drill: keep async browser programs alive past page load") the browser
    runners set no `OPAL_EXIT_CODE = "noexit"` sentinel, so the page shut
    down at load with status 0 — EVERY non-zero exit was lost (even a suite
    failing 6/6 exited 0), and async programs also died at their first
    post-load timer/fetch. The suites only started failing at CI the day
    the exit status came back; the failures themselves date from the
    node-dependent additions that landed from 2026-10-18 on: `SUITE=opal`
    globs all of `spec/opal/**` and ignores the
    `spec/selection/<platform>` exclusions, so the node-only gem/bundler
    specs (fs/process) and the zlib ones fail unfiltered in browsers, and
    some mspec_ruby Zlib names (family selected into `common` by
    `a9007b0bd`) sit outside the filter files. For a real A/B:
    the main checkout's `spec/{mspec,ruby}` are plain directories, *not*
    initialized submodules (`git submodule status` shows `-`) and their
    content drifts from the pins — run the legs from a `git worktree` with
    `git submodule update --init spec/mspec spec/ruby`, a `node_modules`
    symlink, and `npm run build-parser` first (parser.mjs/convert.mjs/
    field_order.mjs are gitignored build outputs); pin `RANDOM_SEED` or the
    shuffle manufactures 2-3 contamination names. And a PATTERN isolation
    leg dies in browsers on any spec using `__dir__` (platform `realpath`
    is NotImplementedError), so order-dependent browser names cannot be
    isolated that way — diff the full-run sets at one seed instead.
- When porting Ruby bodies to `%x{}` JS: a raw `catch` that swallows an exception must call
  `$pop_exception(e)` (helper `pop_exception`) or `$!` leaks and later `raise`s get a wrong
  `cause`; JS regexes have no `\A`/`\Z` (use `^`/`$`); Opal `nil` is truthy in JS, so test
  `x === nil` instead of `!x`; `super` inside `%x{}` loses JS locals (call the superclass
  method directly instead).
- More `%x{}` traps, each one found through a failing suite: the body sees the
  compiler's JS names (`@begin` is `self.begin`, `Opal.destructure` is
  `Opal.$destructure`, `Opal.inspect` is `Opal.$inspect`) and only the helpers
  listed in the file's `# helpers:` comment; a Ruby parameter named after a
  JS reserved word (e.g. `def merge(enum)`) is rewritten by the compiler for
  Ruby code but is a syntax error inside `%x{}`, so rename the parameter; a
  `def m(n = nil)` default is `Opal.nil`, a JS object, so a body guard
  `n == null` never matches it (a `n = undefined` default does) - test
  `n === undefined || n === nil` like Enumerable#min does; an absent `&block`
  parameter is `nil` as well, so a guard `block === undefined` is never true and
  sends every call down the block path (Array#count measured 12x slower that
  way); `Opal.is_a(x, K)`
  bypasses an overridden `is_a?` (ruby/spec's `SetSpecs::SetLike` catches
  that) while `x['$is_a?'](K)` does not; and `Opal.Enumerable['$include?']`
  is `Module#include?`, not the instance method - the faithful `super` is
  `$send2(self, $find_super(self, 'mid', self['$mid'], false, true), 'mid', [args], nil)`.
- More `%x{}` traps from the corelib pass: `# helpers: X` binds `var $X = Opal.X`
  at file top, so it is undefined when the file itself defines that constant
  (math.rb's `Math`, number.rb's `Integer`/`Float`) - use `#{::Math}`, a cached
  constant fetch; a method named `float!` has jsid `$float!`, only reachable as
  `obj['$float!'](...)` (`$Math.$float!(x)` is a JS syntax error); inside `#{}`
  in a `%x{}` body the code is Ruby, so `#{pattern.$class()}` parses `$class` as
  a global variable and the compile dies; and a single-line `%x{}` body must not
  end with `;` - the compiler strips it and warns "Removed semicolon ending
  x-string expression".
- A statement `%x{}` in a *class body* (outside any def) splices JS helper
  functions shared by every x-string of that file (opal/set.rb's
  `check_iterating`, `$set_to_s`, `all_included`); but a bare `$raise` is not
  bound there unless the file has unqualified `raise` calls - a file that
  only writes `::Kernel.raise` answers "NameError: $raise is not defined" at
  run time, so those helpers call `Opal.Kernel.$raise(Opal.RuntimeError, m)`.
  And a Ruby `@hash` ivar and the JS property `self.hash` name the *same*
  slot: x-strings can read it while the class also defines `def hash`
  (set.rb's content hash is `@hash.hash`).
- Two lint traps on `%x{}` bodies: two bodies in one method share a scope for
  eslint, so a same-named `var` in both is a `no-redeclare` FAIL (rename per
  body); and a `function`/`let` in a bare `case` arm needs `{ }` around the
  arm (`no-case-declarations`).
- `private def x`/`private :x` compile to `Module#private` calls, and that
  method only exists once corelib/unsupported loads - files required before
  it (corelib/time.rb) must keep such methods plain defs. Opal's Time is a
  JS Date subclass whose tag props carry `$$` prefixes (`$$timezone` in
  offset SECONDS, `$$utc_flag`, `$$zone`, `$$subsec`, `$$exact`) so
  `each_ivar` never sees them. JS Date traps there: a Ruby Rational is a
  boxed object and poisons the Date constructors with NaN (split whole
  seconds first), and `set(UTC)FullYear(y, mo, d)` re-clobbers the
  day/hour roll-overs the constructor normalized - re-read the constructed
  date's own `get(UTC)Month/Date`, under the 0..99 two-digit-year guard
  only (a year outside it lands in the century of `abs(year)`).
- mspec harness deaths report as `An exception occurred during: <context>`
  names, and a file that dies mid-describe leaks its mocks and hooks into
  the *later files* of the same process (`Mock.verify_count`, `before
  :each`, `after :each` names - fix the dying file, not the reported
  name). An unrescued raise in one example can also be reported under
  *another* family's name once the shuffle makes them neighbors (a
  `'|'`-pipe NotImplementedError escaping `ruby/core/io/write_spec.rb`
  showed up as a new `Exception#set_backtrace ...` name): run any "new"
  full-run name isolated before calling it a regression. stdlib/uri:
  `library/uri/parser/parse_spec.rb` guards example
  registration with `URI::DEFAULT_PARSER == URI::RFC2396_Parser` - a
  NameError here killed the file and contaminated `URI#select`'s MatzRuby
  example; CRuby 4.0.9 still ships `RFC2396_Parser`/`RFC2396_PARSER`, so
  the port names them for the 3986 parser. Both guards answer false in
  CRuby (instance vs class), so no example registers either way.
- mspec's `raise_error` matcher formats its failure message with `<<`,
  which is `Module#include` on Opal - the harness's own NotImplementedError
  (String#<<) masks the example's real reason; and `SpecEvaluate.desc` is
  global, so an `evaluate <<-ruby` example registers as "X evaluates ..."
  or "X for definition ..." depending on shuffle order. Filter both
  spellings when the family fails (the proc_spec `**nil` pair).
- The mspec legs compile EVERYTHING with `-A` (arity checks, see
  tasks/testing/mspec.mjs's runOpal args) while drill compiles without
  any: corelib methods on raise/rescue/constructor paths must carry the
  splat/optional shapes CRuby's C versions have, and drill probes cannot
  see arity bugs - reproduce them with `node exe/drill -A file.rb`.
- The `rubyspec_specials` compile-time guards (lib/opal/compiler/nodes/rubyspec.mjs)
  make ONE static decision - a literal `:opal` argument, whose
  `platform_is_not`/`not_supported_on` blocks are dropped; every other
  platform guard stays a runtime call. The old xstring check also dropped
  blocks whose *body* merely contained a backtick, so
  `platform_is_not :windows do; @gid = \`id -g\`; end` (ruby/spec's
  getgrgid family, kernel/backtick_spec) silently registered ZERO
  examples - a PATTERN leg reporting "0 examples, 0 failures" for a file
  that clearly has specs is this bug. The rubyspec/filters.rb fixture
  plus spec/lib/compiler/rubyspec_specials.test.mjs pin the semantics; a
  change here reshuffles the whole mspec matrix (it had been hiding ~40
  examples), and guard *lambdas* (`guard -> { IO.popen ... }`) then run
  at file-load time - on browser runners only the spec/selection
  exclusions keep such files from spawning.
- Kernel#raise follows CRuby's raise.c: the `#exception` protocol is
  called with all remaining args through `$send(first, 'exception', rest)`
  - the BARE name, because '$exception' gets jsid'd to '$$exception',
  send2 misses it and method_missing raises the very NoMethodError being
  raised (endless recursion). Only Exception classes/objects respond to
  `$exception`, so plain objects fall to "exception class/object expected"
  by themselves. `cause` attaches at RAISE, never in `Exception.new`; the
  implicit `$!` attach only when the exception carries no cause yet, never
  nil, never onto $! itself, and a would-be cycle is SKIPPED SILENTLY -
  only an explicit `cause:` kwarg overwrites and answers ArgumentError
  'circular causes' (ruby-spec's "previously rescued exception" block
  pins all of it). A bare `raise` must early-throw $! without pushing it
  onto `Opal.exceptions`: a compiled rescue's finally `$pop_exception`
  pairs with one push per raise, and the re-raise's extra push keeps a
  leaked $! alive forever (mspec saw 9293 leaked-$! protects vs 2108).
  clone/copy copy the cause slot only when the source has one. A cleared
  backtrace is refilled at raise gated on the backtrace SLOT only
  (set_backtrace(nil) stores Opal nil, truthy in JS): reading the `.stack`
  accessor formats the whole V8 trace, and under the node runner's
  source-map-support shim that dies with a SyntaxError when program text
  embeds opal-parser - stdlib/opal/source_map/map.rb's map footer
  `//# sourceMappingURL=data:...` is scannable source there. `raise Klass`
  calls Klass.new with NO args, so exception `initialize`s need CRuby's
  optional message (NameError/NoMethodError/KeyError/FrozenError/
  LocalJumpError; UncaughtThrowError stays required, CRuby requires it
  too); `Exception#exception` is `*args` splat (CRuby's C one is variadic,
  `raise exc, msg, bt` passes msg+bt through it); `def raise(*args)` must
  not take `**kwargs` - the bridge's `$ensure_kwargs` rejects exception
  objects that respond to `to_hash`.
- `NoMethodError` follows CRuby's lazy-message model (`opal/corelib/error.rb`):
  `method_missing` and `Opal.find_super` raise it with a NIL message plus
  `receiver:`/`super_method:` kwargs, and `NoMethodError#message` formats
  "undefined method" (or CRuby's "super: no superclass method" when
  `super_method` is exactly `true` - the ivar default is Opal nil, truthy
  in JS) from `@name`/`@receiver` WITHOUT ever sending `#inspect` to the
  receiver (the ruby/spec pin); `#receiver` answers ArgumentError 'no
  receiver is available' when the slot was never filled. Traps found
  building it: `Opal.raise` (opal/runtime/exception.rb) is compiled as
  `function (klass, message)`, so a one-arg `$raise(exc)` calls
  `$Kernel.$raise(exc, undefined)` and CRuby's `#exception` protocol then
  clones the exception with a NIL message (`exc.exception(nil)` returns a
  `#{clone}` whose `message = nil` - only `raise exc, nil` may do that);
  3+ args reach `klass.$new(...slice(1))` whole, kwargs included, through
  `Opal.hash({...})` - a plain JS object is not a Ruby Hash and
  `$extract_kwargs` drops it. Inside a class-body `%x{}` the Opal.inspect
  helper binds as `Opal.$inspect` (`Opal.inspect` is not a function), and
  a JS regexp literal `/0x[0-9a-f]+/` in an x-string body is fine but
  colon-cuts like `.replace(/^#<Class:/...)` end the body at `{` - read
  ivars in x-strings as their plain JS properties (`self.message`), not
  `self["@message"]`. A stale `~/.cache/opal-js` entry served an old
  corelib through a drill rebuild once: wipe it before chasing ghosts.
- Backtrace frames (the `Exception#backtrace`/`caller`/`warn uplevel:`/
  TracePoint#path family, the shape-critical seam): Ruby frames are
  `path:line:in 'label'` - no column, single quotes - built by
  `correct_backtrace` (corelib/error.rb), which also parses the
  source-map-support rendering drill installs (under exe/drill every
  `.stack` read arrives pre-formatted as `  from file:line:col:in \`name'`,
  source-mapped - those Ruby-ish stderr frames ARE that rendering, not
  Ruby frames). It drops `<internal:runtime/*` + the legacy
  corelib/runtime.rb + the Kernel#raise/fail/caller/caller_locations def
  frames, and qualifies plain corelib method names through the
  `OPAL_BT_CORELIB_CLASS` map (`Array#each`); block/dispatch functions
  (`$$17`, `yieldX`, `send2`) keep the JS name - compiled-function naming
  for CRuby's `block (2 levels) in Object#m` labels is the residue that
  keeps the two language `does not introduce extra backtrace entries`
  names and caller's offset/at_exit/public_send names filtered, and any
  positional index into a backtrace still lands on the dispatch-frame
  list. Exceptions carry NO backtrace until raised: Kernel#raise stamps
  `$$bt_live` (copied by `copy_instance_variables`, so dup/clone answer
  the raise's trace), and `backtrace`/`backtrace_locations` fill lazily
  from `exception.stack`. CRuby's two slots stay separate: a String
  `set_backtrace` leaves `backtrace_locations` nil, a Locations array
  fills both (converted into a COPY - CRuby never rewrites the caller's
  array), and both slots reset with JS `delete` - an Exception's ivars
  reach `Marshal.dump`, and CRuby's stream has no `@backtrace_locations`
  key for nil (assigning nil added a junk ivar and broke the Exception
  dump specs). `Exception#==` is class+message+backtrace (nil==nil makes
  the no-backtrace examples hold). `caller` cuts its own def frame and
  its splat-dispatch helpers from the RAW stack lines (everything up to
  the first line labelled `caller`) - the mis-mapped helper frame arrives
  as `kernel.rb:<def line>:in 'send2'` under drill, so name-based hiding
  cannot catch it, and `start` must count over CRuby's visible list
  (caller(0) answers the frame that called caller). Trap that cost a
  cycle: a bare `raise` outside a rescue re-threw `$!` even when
  popped-empty JS **undefined** (not Opal nil) and died in
  `$uncaught_exception` as `Cannot read properties of undefined (reading
  'toString')` - guard `exception != null && exception !== nil`.
  CRuby's `caller` counts start/length over the *visible* list, so it
  builds the filtered list first - and then a start past the end answers NIL
  (exactly at it []), which consumers must guard: `Kernel#warn(uplevel:)`
  prepends nothing, `caller_locations` forwards nil (it also adds its own
  frame to the list, so its exactly-at-end shape is off by one), and
  `stdlib/coverage`'s eval frame reads `&.first`.
- `Method/UnboundMethod#original_name` (CRuby's definition-site name):
  `$$original_name` lives ONLY on the wrapper functions - `Opal.alias`
  stamps its wrapper (with the source slot's own stamp, else the old
  name; an optional 4th argument overrides), and the define_method
  Method/UnboundMethod wrapper inherits `body.$$original_name || source
  name`. A plain slot (def/attr/define_method-with-block/Proc) carries
  NO stamp and original_name falls back to the slot name - that matches
  CRuby, where attr/def/define_method(name,proc) report the slot name
  (and reusing one Proc under two names reports each name, so stamping
  defn bodies or Proc objects would be wrong). CRuby's
  is_a?/kind_of? are two definitions sharing one C body: `==` true but
  each keeps its own name - Opal keeps the shared body through the alias
  (`$$alias_of`) and stamps the name with `Opal.alias(self, 'kind_of?',
  'is_a?', 'kind_of?')`. CRuby 4's #inspect/#to_s print
  `#name(original_name)` when the two differ, and to_s aliases inspect.
  The define_method UM wrapper must stay a SINGLE-LINE backtick (a
  multiline body splices as a statement and `block` silently becomes
  undefined).
- `__method__`/`__callee__` method-frame slot (corelib/kernel.rb,
  runtime/method.rb, nodes/def.mjs + call_specials.mjs): `Opal.current_method`
  is the dynamic frame name, stamped by a def that def.mjs marks
  *reflective* - subtree reads the frame (a bare `__callee__` through
  blocks, a receiver-qualified call, or a send/eval naming either one as a
  String/Symbol ARGUMENT) - with a save/try/finally prologue, restored on
  exit. A bare `__method__` marks and reads nothing: it stays the
  compile-time definition-site literal (the scope walk stops at
  class/sclass/top, where CRuby answers nil). An alias hands over its own
  name: Opal.alias stamps `$$reflective_stamp` on the wrapper of a
  reflective body, wrap_method_body publishes it per call and the body
  prologue consumes it from `Opal.pending_method`, else the body stamps its
  own name. Module#define_method's Proxy wrapper stamps the define_method
  name on entry (the block IS the method frame; blocks inside it read the
  same stamp). The real `Kernel#__callee__`/`#__method__` readers read the
  slot and never restamp it (that is the shape `send "__method__"`
  dispatches to) - never stamp the readers themselves. Trap: a Prism
  CallNode's `arguments` is an ArgumentsNode object, not an array - a
  for-of over it dies "object is not iterable", unwrap `.arguments` first.
- `Method`/`UnboundMethod#==` (corelib/method.rb) compares the resolved
  *definition body*: `resolve_method_body` unwraps `$$alias_of` and compares
  JS function identity - CRuby's equality is the definition site, not where
  the method was looked up from, so the `@owner`/`@source`/`@receiver`
  slots must not participate in the UnboundMethod one (one method reached
  through two subclasses, inclusion or extension, and an alias's wrapper
  too; only Method#== keeps the receiver). `eql?` is `alias eql? ==` on
  Method/UnboundMethod/Proc. `#hash` keys on the body's `__id__` (Method
  folds in `@receiver.__id__` too - CRuby answers false for
  `obj.method(:foo).hash == Foo.instance_method(:foo).hash`). Still filtered:
  the `Method#== missing methods` name (method_missing path) and
  `Proc#==` public/dup names (the inherited BasicObject#== identity).
  Refiling trap: match filter names exactly, not by substring - a
  `Proc#==` substring pattern also matched the `Proc#===` lines and dropped
  filter lines that were still needed.
- Proc objects are JS functions (corelib/proc.rb): a Proc-subclass instance
  needs `$$class` stamped AND `Object.setPrototypeOf(copy, klass.$$prototype)`
  (a function literal's chain reaches Function.prototype = Proc.$$prototype
  only, so subclass methods like an `initialize_dup` hook are unreachable
  without it); the wrapper's own `length` is not writable (`Object.define
  Property`, or curry's `self.length` reads 0); Opal stores ivars as *plain*
  property names (`alpha`, not `@alpha`) - `Method`/`UnboundMethod#
  instance_variables` filter their internals (receiver/owner/name/method,
  +source) because CRuby's are C-struct slots; `Proc#==`/`#hash` are the
  original body's identity through `$$original_proc` (a dup is `==` to its
  original); and `freeze` needs two fixes for functions: Kernel#freeze must
  branch on `typeof(self) === "function"` too, and `Opal.freeze` must
  pre-declare the `$$p` slot before `Object.seal` - Proc#call writes it, and
  the strict-mode assignment on a sealed function is a TypeError.
- Module ancestor-chain propagation (the include/prepend family): a module's
  embedded iclass copies live in `$$iclasses` (only modules get copies);
  append_features/prepend_features snapshot them and call
  `Opal.propagate_included`/`Opal.propagate_prepended` after the splice -
  include rebuilds the segment below each copy of the includer, prepend
  inserts the prepended module's chain above each copy of the prepended-to
  module; `$$chain_parent` back-pointers must be kept in sync at EVERY
  `$set_proto` site, and replaced orphans get `$$dead` (propagation skips
  them). CRuby's re-include of a module already in the ancestors is a full
  NO-OP (the old segment-rebuild branch is gone); Opal's "Prepending a
  module multiple times" RuntimeError is gone too - direct re-prepend is
  silent, a mod reaching the chain only via an embedded module prepends
  again at the front (`[m, c, m, ...]`). `Opal.ancestors` is a hybrid walk:
  class entries from `$$super`, iclass segments from the prototype chain
  below each entry - never read `$$class` off a chain prototype
  (TrueClass/FalseClass share `Boolean.prototype`, whose `$$class` getter
  answers FalseClass when read on the prototype itself: `this == false`
  stringifies Boolean.prototype to "false" and JS says true - that poison
  made `TrueClass === false` true and only mspec_opal's boolean_spec saw
  it). A `$$dummy` head contributes nothing; its iclass copy in the segment
  carries the entry (that is how a parent's prepend shows in a SUBclass
  chain).
- Bridged numerics + operator fast paths: Integer/Float share the native
  `Number.prototype` table, so prepend_features redirects prep_proto there
  (flush_methods_in_proto + create_dummy_iclass's from_proto arg) and
  `Opal.effective_proto` gives find_super the same redirect (super from a
  prepended numeric module). The `rb_plus`/`rb_lt` family fast path must
  gate on the found function being the boot one (`num_fast` records the
  pristine `$+`/`$<`... on the first both-numbers call and calls the chain
  method after any override) - CRuby invalidates numeric inline caches on
  redefinition, and the ungated fast path kept `1 + 2` JS-adding after
  `Integer.prepend(M)`.
- mspec PATTERN legs print long backtraces; piping to `tail` truncates the
  `Finished N examples` line mid-stack - redirect the leg to a file and
  grep it, don't judge a "crashed" leg from a truncated pipe.
- stdlib/socket.rb is a minimal unix-socket layer, not the library/socket
  port: BasicSocket + Socket constants + UNIXServer, whose bind is really
  synchronous (uv_pipe_bind runs inside `net.Server.listen`; the socket
  file is stat-able the moment listen returns), while bind *failures*
  (EADDRINUSE) arrive async on an 'error' event the sync model cannot
  join - the handler rethrows rather than answer a half-made server.
  connect/accept are async on node and deliberately absent. Its x-string
  needs `# helpers: raise` (the file writes no unqualified Ruby `raise`).
  Re-run the baked-index update as the LAST edit before the matrix: an
  `# helpers` touch after the bake fails the lsp staleness gate.
- throw/catch is control flow, not an exception (the ensure/throw family):
  `Kernel#throw` builds an `UncaughtThrowError` and marks it `$$throw_flow`
  ONLY while `Opal.catch_tags` (pushed per `Kernel#catch` frame, popped in a
  `finally` so an unwinding jump leaves the stack right) holds a matching tag;
  `Opal.rescue` (opal/runtime/exception.rb) answers no match for a flagged
  object, which is what makes every compiled `rescue` - at any class - and
  `defined?`'s receiver try/catch transparent to the jump. CRuby probes that
  pinned the model: with no matching catch the throw IS an ordinary
  UncaughtThrowError ("uncaught throw :a", rescuable), `catch(:a) { raise
  UncaughtThrowError.new(:a, 1) }` escapes the catch (so catch's handler
  cannot be a Ruby `rescue` clause - it is a raw JS catch taking only the
  flagged error for its own tag, and it must `$pop_exception(e)` to pair the
  raise's push), and ensure blocks still run on the jump. Related compiler
  trap: `defined?(recv.call.other)` must evaluate the receiver as an
  ORDINARY call (real arguments, side effects - the ScratchPad pins), not as
  a nested defined?-existence test; the old shape called it with NO arguments
  and read the resulting ArgumentError as "not defined".
- String interpolation (`$dstr` -> `Opal.to_s`, opal/runtime/string.rb)
  coerces by *sending* `to_s` like CRuby's rb_obj_as_string: no live slot
  (a BasicObject descendant) goes through `Opal.send` and answers
  method_missing's NoMethodError, and a non-String answer falls to
  `Opal.fallback_to_s` - the old `obj.toString()` branch interpolated
  "[object Object]" instead. A method_missing that answers a Symbol cannot
  be told from one answering a String (Symbol is String), so CRuby's
  "#<Foo:0x...>" for that shape stays out of reach.
- Module#const_source_location (family closed full126): the definition
  stamps ride a per-module `$$const_locs` map written by `$const_set`
  (the qualified-name `Opal.const_locations` registry has no key for an
  anonymous module); Opal's corelib is CRuby's C-core analogue, so a
  `corelib/`-prefixed file stamps nothing and those constants answer `[]`
  - do NOT also skip the `opal/` prefix: spec/opal files load as
  `opal/core/...` and would lose their stamps. The compiler appends the
  call site as trailing optional args to plain 2-positional `const_set`/
  `autoload` calls (the corelib defs widened to take them; Kernel's
  delegators must widen too or -A dies with "given 4, expected 2"). The
  SPECIALS trap: earlier registrations run outermost-first, so an
  `autoload` stamp special in call.mjs ran before call_specials'
  dependency tracker, its `args.length === 2` guard failed, and
  trackRequire dropped the autoload target - boot then dies as "file
  'corelib/error/errno' cannot be loaded, please require 'opal-parser'
  first"; register stamp specials inside call_specials.mjs after the
  tracker. `Opal.opal_core_file` gates both the const stamps and
  Module#autoload's entry `loc`. Stay filtered as model gaps: fixture
  constants keep the requirable-name file vs the spec's File.expand_path
  realpath, a normalize-dropped leading "/" on absolute autoload paths,
  the Symbol-'::' NameError forms (Symbol==String), and Opal's silence
  on constant re-assignment.
- `Method`/`UnboundMethod#super_method` walks the receiver's (or @source's)
  ancestors starting strictly *after* the position of the definition, and
  for an alias entry that position is the aliased body's home under the
  original slot name - CRuby alias entries share the original definition
  for the super walk, so `C`'s `alias_method :meow, :derp` with B/A holding
  `derp` answers super_method.owner == A, not B. That is why `Opal.alias`
  stamps `$$source_name` (the old slot name) on the wrapper next to
  `$$alias_of`. Search skips `$$stub` slots (undef'd parents answer nil).
  Trap: a JS array from the helper cannot be indexed inside `#{}` (a Ruby
  `[]` send), and naming a body-local JS var inside `#{}` parses as a Ruby
  call - build the Method/UnboundMethod through `Opal.Method.$new(...)` in
  the JS body instead.
- `source_location` stamps (def.mjs, `--enable-source-location`): the file
  part is the compiler's `file` - the requirable name, the same string as
  `__FILE__` - for defs AND blocks (the iter path stamps blockopts too). Do
  NOT root it with the Builder's `absolute_path`: CRuby stamps are the
  load-name string, and ruby/spec's Proc#to_s and Proc-same-line pins spell
  the file as the relative require name (their regexes absorb only the
  address token), while Method/UnboundMethod/Proc "sets the first value"
  expect `File.realpath` of a require_relative'd fixture - CRuby's load of
  it IS absolute; that spelling gap stays filtered (3 lines) rather than
  splitting the stamp from `__FILE__`. `__OPAL_COMPILER_CONFIG__` carries
  `arity_check` + `enable_source_location` so a def inside eval is stamped
  like any other; Kernel#eval (opal-parser) pads the string with
  `"\n" * (line - 1)` because the compiler takes no line offset. Method/UM
  `source_location` has NO `['(eval)', 0]` fallback (the respond_to_missing?
  -generated Methods answer nil); `Method#to_proc` copies the method's stamp
  but skips the `<internal:`/`<js:` tag - Opal's corelib is CRuby's C
  builtin analogue and answers nil there.
- Binding internals (corelib/binding.rb): `@jseval`/`@scope_variables`/
  `@receiver`/`@source_location`/`@implicit_parameters`/`@irb_vars` are
  Opal's model of CRuby's C-struct slots - `instance_variables` filters
  them (the `binding_ivars` class-body helper, same shape as
  `method_ivars`), which is what makes clone/dup "copies instance
  variables" pass and tidies the `#{inspect}` in NameError messages.
  Binding-eval model gap (the filtered `local_variables`/`local_variable_*`
  new-variable cluster): eval compiles new locals into the evaluated
  program, and `local_variable_set`'s `js_eval("x = ...")` of an unknown
  name leaks a GLOBAL (sloppy direct eval) - those specs turn order-
  dependent: an earlier example's leak makes a later "reads variables
  added later"-style NameError expectation pass or fail. Judge such names
  in the matrix order, not in one PATTERN run.
- Hash compare_by_identity/carry model (corelib/hash.rb, runtime/hash.rb):
  the flag is `$$by_identity` (keys bucketed by `Opal.id` instead of
  `$hash()`); CRuby's carry rules split per method - hash_clone
  (dup/clone/to_h/merge copies) and compact carry it (compact also the
  default/proc; the others only the flag), transform_keys does NOT,
  replace takes the ARGUMENT's flag, and `==`/eql? flag-mismatch is
  false only for non-empty hashes (two empty ones are equal). rehash is
  a rebuild: first key of a collided group survives, last value wins.
  Two gaps stay filtered: `Hash.new(unknown: true)` cannot raise while
  `Hash.new({unknown: true})` stays a legal default (trailing kwargs and
  a positional Hash literal reach initialize identically - never add a
  `**kwargs` slot there, it turns every positional hash default into
  kwargs: 663 failures), and `Hash.[]`'s "wrong element type Symbol at
  N" names a String under Symbol==String.
- SystemCallError/Errno message model (corelib/error/errno.rb): the CRuby
  table is one class per errno NUMBER (the first name defines the class,
  aliases are extra constants; each class carries its number as the
  `Errno` constant), `Opal.errno_classes`/`Opal.errno_msgs` feed the
  constructor, and messages compose at construction: "<strerror> -
  <mesg>", "<strerror> @ <loc> - <mesg>", "Unknown error N", nil errno
  -> "unknown error". `SystemCallError.new` redirects to the Errno class
  its errno names; a lone Integer argument is the errno ONLY on the base
  class - on an Errno class the 2nd argument is the location. Three
  x-string traps each cost a cycle: methods that read an ivar get
  `$proto.<ivar> = nil` from the compiler, so a raw-JS read of
  `self.errno` answers Opal nil, never JS undefined (track presence in a
  local); class-level plain properties do NOT ride class objects' JS
  prototype chain, so a subclass finds its errno by walking `$$super`;
  and object primitives carry `$$stub` functions on their prototypes for
  methods they lack - `5["$to_str"]` is truthy and calling it raises
  NoMethodError - guard `!fn.$$stub` at duck-typed call sites.
  Subclass construction must dispatch through `obj["$initialize"]` (the
  "can be subclassed" specs override it). SyntaxError#path: attr_reader
  on ::SyntaxError; opal-parser's compile catch sets it from the JS
  error's `.file` (the ivar is the plain JS property `path`); the
  fixture-path example stays filtered - the mspec runner's `-s`
  pre-skip of ruby/core/exception/fixtures/syntax_error makes its
  require_relative compile to a no-op answering true.
- Reserved-word keyword arguments and Binding: `def m(if:)` compiles its
  slot as `if$` (finish()/fixVarName rename only JS-reserved names;
  argName keeps the Ruby name), but Binding#local_variable_get/
  local_variable_set js_eval the bare name, and eval("if") is a JS
  SyntaxError the rescue reports as NameError. The bridge: ExtractKwarg/
  ExtractKwoptarg record the rename on ScopeNode.kwargRenames, the
  `binding` special form passes it as Binding.$new's 6th positional arg
  (merged up the iter chain via kwargRenamesChain, so blocks in the def
  work), and corelib/binding.rb's $kwarg_slot rewrites the eval name.
  Eval'd code still cannot see ANY kwarg - kwargs never enter
  scope_variables (the general eval gap, untouched).
- ObjectSpace each_object registries (boot.js): `Opal.all_modules`
  remembers every allocated class/module/singleton in WeakRefs (fed from
  $allocate_class/$allocate_module) and `Class#allocate` keeps per-class
  `$$live` WeakRef lists (self-cleaned by FinalizationRegistries); ids
  (booleans 0/2, nil 4, small Integers 2n+1, objects even from 6) are
  identity-only now - Ruby 4.1 removed `ObjectSpace._id2ref`, so the
  id -> WeakRef back-ref table (`Opal.id_register`/`id_ref_get`) and
  number.rb's `number_id_back` are gone (keep them gone unless a
  compatibility shim is asked for). Three traps
  cost a cycle: every walk must snapshot `all_modules.length` first, because
  an `is_a?` inside the walk's own block materializes virtual metaclasses
  into that very array mid-walk; only METAS BUILT AS MACHINERY are marked
  `$$hidden_meta` - those created inside an is_a walk (`Opal._hidden_meta_depth`
  > 0), the super-metaclass chain one of those builds, and the ones boot's
  $allocate_class eagerly inherits - while a singleton class a caller ASKED for
  never is (get_singleton_class branches on that depth and even clears the flag
  off a boot-inherited meta it hands back), or each_object hides a real
  singleton (CRuby's shows it) or answers machinery; and Class#to_s nests the
  attached object's own rendering ("#<Class:#<Class:0x..>>", and
  "#<Class:#<#<Class:0x..>:0x..>>" for an object whose class is anonymous) - a
  bare "#<Class:>" made every anonymous singleton read alike and mspec's "does
  not walk hidden metaclasses" matched one.
- ObjectSpace finalizers follow CRuby's table, NOT FinalizationRegistry
  (whose callback may never run): entries hold the targets strongly until
  exit, dedupe callables by `==` (Proc#== original-body) answering the
  stored [0, callable], and `Opal.run_finalizers` sweeps after the at_exit
  blocks in BOTH exit paths (misc.rb's run_end_procs_and_exit AND await.rb's
  async Kernel#exit - one without the other silently drops them); the sweep
  drains the list so finalizers defined by a running finalizer also run; a
  dying finalizer's exception - even the SystemExit of an `exit` called
  inside one - is reported as 'warning: Exception in finalizer ...' and the
  sweep continues; that report goes to `process.stderr.write` directly,
  because Kernel#warn's IO buffer is NOT flushed at exit.
  undefine_finalizer raises FrozenError first (frozen object keeps its
  finalizer). WeakMap iteration keeps its own insertion-ordered entries
  list (JS WeakMaps are opaque) with WeakRef key AND value slots kept
  INDEPENDENT: `map[obj] = 1` (object key, primitive value) died the first
  attempt with 'WeakRef: invalid target' - primitives cannot be WeakRef'd.
- at_exit/shutdown semantics (opal/runtime/misc.rb's
  `Opal.run_end_procs_and_exit(system_exit, uncaught)`, boot.js's
  `$uncaught_exception` and `Opal.recorded_exit_status`): handlers run
  with `$!` set to the uncaught exception, the walk runs before its report;
  `$!` must be written from an x-string `` %x{ $gvars['!'] = ... } `` (the
  compiler treats `$!` as read-only, and a Ruby-level `$gvars[...]` write
  double-mangles). A dying handler reports immediately and leaves its
  exception in `$!` for the later handlers - Opal's rescue epilogue
  restores `$!` in its finally, so that `$gvars['!']` assignment belongs
  AFTER the begin/rescue block; a raising handler forces status 1, an
  `exit N` in a handler overrides it, and an uncaught exception carries its
  1 over into the exe's trailing second `Kernel#exit` walk (CRuby has one
  exit_status through the whole shutdown, later plain exits cannot
  downgrade it).
- IO.popen `err: [:child, :out]` must merge at the fd level - the node
  seam wraps the command as `/bin/sh -c "exec 2>&1\nexec ..."`
  (node_compatible.js's SpawnPipe): concatenating stdout then stderr
  loses the write ORDER, and mspec's `ruby_exe(..., args: "2>&1")` turns
  into exactly that popen option (the at_exit/END stderr specs read the
  merged stream).
- Child-output byte fidelity (the popen read seam): `process_spawn`'s wait
  path must not answer `res.stdout.toString()` (a lossy UTF-8 decode turns
  an invalid byte into U+FFFD) - it decodes through a fatal TextDecoder
  try with a latin1 fallback and returns `stdout_raw`/`stderr_raw`, and
  `Kernel#\`` tags a raw answer like io/buffer.rb's decode_buffer (boxed
  String, `binary_encoding = BINARY`, then set_encoding(default_external)
  as a label only; the label is NEVER BINARY - CRuby probes show the
  default_external tag even for broken bytes). The COMMAND side of a
  backtick never transports raw bytes (node spawn strings are UTF-8); the
  `\xC2`-in-a-command-literal spec passes anyway because `String#==`
  compares characters and the U+00C2 char's `.b` answers byte 194.
  Compile side, shell xstrings build their parts through
  `stringPieces`/`OpalStrPiece` (the parser's `unescaped` replaces broken
  \xHH escapes with U+FFFD, so a literal with a broken escape must come
  from the raw source as a `$str(...,"BINARY")` piece). Debug trap:
  probing whether an edit reached the live bundle with
  `fn.toString().includes(marker)` LIES when the edited code landed in a
  separate helper function - probe behavior instead.
- Kernel functional odds (c43707592): CRuby 4 has NO Object#=~ (the
  Kernel stub is gone, `x =~ y` on a bare object is the NoMethodError,
  `nil =~ x` answers nil through NilClass's own =~, `Kernel#!~` stays and
  raises through the missing send; a stdlib `undef =~` then dies at boot -
  pathname.rb's went). `lambda(&obj)` splits at compile time (nodes/call.mjs
  addSpecial("lambda") only when the block is an *expression*
  BlockArgumentNode) into `Opal.lambda_amp`: the very proc for a lambda,
  #to_proc conversion otherwise, the literal-block ArgumentError for plain
  Procs; the method body answers CRuby's ArgumentError for a bare lambda.
  Beware Opal's Enumerable#to_proc (Numeric reaches it through IO, answers
  self) and that primitives carry real `to_proc` stubs - guard `!fn.$$stub`
  AND the result's shape. StopIteration#result: the Enumerator Generator
  records its body's finished value (`gen_end`, the breaker value too,
  marker on `$$prototype` - a class-body JS property is not on instances'
  chain!) and Enumerator#peek_values raises the end-of-walk StopIteration
  with it attached at Ruby level. A module object's singleton INHERITS the
  module in CRuby, so `Module#include` mirrors onto `includer.$$meta`
  (module objects only, through `Opal.$append_features` so the
  append_features hook stays un-fired). Runtime-mode file traps
  (opal/runtime/*.rb): `# helpers: raise` binds `var $raise = Opal.raise`
  at FILE BOOT, when the method slot is often still undefined - call
  `Opal.$raise` (the live ::Opal method) instead; `this.helper("x")` in a
  node class only DECLARES `$x`, the pushed code must spell it; and an
  inner `#{x.$name()}` inside an x-string parses `$name` as a Ruby global
  - backtick-wrap the whole call `#{`x.$name()`}`. corelib/kernel.rb's
  x-strings bind NO $raise/$inspect (add_stubs doesn't reach x-string
  bodies; the helpers line lacks them) - build those messages in plain JS
  with `Opal.$raise` or at Ruby-level `#{::Kernel.raise ...}`.
- The predefined-globals family (corelib/variables.rb owns the `$gvars`
  accessors): each guarded global keeps its value in a private backing slot
  (`$rs_value`, `$ro_?`, `$ro_<`...) so a plain read compiles through the
  accessor; a read-only global's GETTER must never answer nullish (`$X`
  compiles to `$gvars.X ??= nil`, and a nullish read runs the SETTER - the
  read-only NameError fired from a bare `$FILENAME` read). $/ and $-0 share
  one slot; non-Strings are refused with TypeError "value of X must be
  String" and Strings are stored frozen; only $stdout=/$stderr= gate on
  #write - $stdin= accepts ANY object (ARGF then takes #readline's
  NoMethodError). corelib writes into read-only slots ($?, $<, $FILENAME)
  through seams EXPOSED ON `Opal` at the TOP of the file's x-string
  (`Opal.gvar_set_child_status(...)`) - a `# helpers:` binding is taken at
  boot, before later files' expose lines ran, and answers undefined.
  CRuby's warning categories are fixed from the BOOT verbose level:
  runtime `$VERBOSE = true` never moves `Warning[:deprecated]`; the CLI
  flags (`exe/ruby -w/-W<n>`, drill `--verbose`) therefore stamp the
  category themselves, and gates must test `W['$[]']('deprecated') === true`
  (the getter answers a real false). `Warning.warn` does NOT append a
  newline (Kernel#warn does). Kernel's emitter split (corelib/kernel.rb +
  io.rb): `Kernel#print` never dispatches `print` - rb_io_print runs on
  $stdout sending `write` per object ($, as its own write with the
  "is set to non-nil value" deprecation, $\ one trailing send, an unset $_
  reads nil); `Kernel#puts/#putc` split on identity `recv === $stdout` (the
  recursion breaker - an own #puts wins the forward, a bare writer reaches
  IO's own implementation, which is why puts works on a write-only object);
  rb_io_writev sends line+newline in ONE write, split into separate sends
  only when write's arity is exactly 1 (read `$$arity` when defined - a
  rest-arg def's JS `length` lies) with the "outdated interface" warning
  gated on runtime $VERBOSE AND the category AND stream !== $stderr; puts'
  newline is "\n", never $/. The drill node runner stamps $0 through the
  OPAL_PROGRAM_NAME ENV, never by prepending a line to the runner bundle -
  that shifts every source-map position and breaks the backtrace specs.
  `Opal.load` always calls `platform.load_file` (CRuby re-reads and
  re-executes); the node loader skips the recompile when the registered
  module holds the same source, or when a build-baked module's file has not
  been touched since boot, and never re-reads a require already in the
  require_table (mspec's spec_helper chain names a bare "mspec", which
  lands on a directory).
- `Kernel#autoload`/`#autoload?` are compile-time cref special forms
  (call_specials.mjs `crefAutoloadRecv`/`crefAutoloadFallback`): bare,
  self-qualified and Kernel-qualified calls run against
  `$nesting[0] ?? <definition-time fallback>` - a def body takes the
  enclosing class/module body's self when it has one, else
  `self.$$s ?? (self.$$is_a_module ? self : self.$class())` (a def written
  in a `Class.new` block takes that block's definee), a bare block takes
  `self.$$s ?? Opal.Object`, top level Object. (`$$owner` rides the
  function, not the receiver self - never usable inside a def body.) Other
  receivers dispatch at run time: a Module object keeps the
  receiver-honoring `Module#autoload`, and corelib/main.rb's Kernel slots
  redirect to Object. The runtime model (runtime/const.rb `handle_autoload`,
  after variable.c): `$const_set` deletes a pending `$$autoload` entry for
  the name; a lookup deletes the entry, warns "Expected F to define C"
  under VERBOSE and falls to const_missing when nothing was defined, and a
  failed require leaves the entry armed. The four "called from included
  module's method" examples are order-dependent UPSTREAM: CRuby 4.0.9
  mspec run with `-H` at the same seed fails the same four names with the
  same messages - judge an order-dependent cluster in the same shuffle on
  both engines (`cd spec && RANDOM_SEED=<n> ruby --disable=gems
  -Imspec/lib mspec/bin/mspec-run -f s -H <spec>`).
- A runtime-mode file that boots before `runtime/string` (runtime.rb load
  order: method at 18, string at 24, helpers at 33) must never use Ruby
  `#{}` interpolation: the generated var line binds `Opal.dstr` when the
  module factory runs, so a `realpath("#{path}.rb")` in runtime/method.rb
  captured an undefined `$dstr` for the whole process and died at first
  call - "$dstr is not a function" with a frame far from the cause. Write
  `realpath(\`String(#{path}) + ".rb"\`)` (helpers.rb's `# helpers: ...
  dstr` line is safe, it loads later).
- The eval bridge's cref and orphan returns: a receiver-less `eval`
  compiles with `nesting_inherit: true` (top.mjs declares no `$nesting`
  temp - the program reads the caller's cref through the JS eval closure,
  so a class defined in eval lands where the eval was written), while
  instance_eval/module_eval/class_eval keep the receiver-as-cref rule
  (the BasicObject constant-lookup pins). When the eval-return thrower
  chain has no lambda-style frame (`this.thrower("eval_return")` answers
  "orphan"), the call site passes `eval_return_orphan: true` and the
  eval'd program raises LocalJumpError 'unexpected return' itself.
- Kernel#dup/#clone allocate through `Opal.internal_copy_allocate` (CRuby's
  rb_obj_alloc): a user-level `def self.allocate` is NEVER consulted - the
  two ruby/spec "uses the internal allocator and does not call #allocate"
  names pin it, and spec/opal/core/array/dup_spec.rb was rewritten for it
  (its old example pinned Opal's deviation). Time#dup must `time_retag`
  BEFORE `initialize_dup`: Kernel#initialize_copy refuses a copy of another
  class, so the bridged-subclass instance must answer its class when the
  copy hook runs. `Kernel#String`/`Opal.check_funcall` gate the
  conversions through respond_to? and rescue ONLY the missing-method
  dispatch's NoMethodError - the raw JS catch must `$pop_exception` it or
  `$!` leaks and a later bare raise re-throws it under a foreign example's
  name. `$LOADED_FEATURES.replace` drops the require_table entries of the
  removed features too (`Opal.loaded_features_dropped`, variables.rb) -
  the CRuby delete/re-require cycle only lines up when the table follows
  the array.
- exe/ruby's compile cache keeps parse warnings (lib/opal/exe/runtime_loader.rb):
  a cached program never parses, so the "END in method; use at_exit"
  family went silent on warm entries - CRuby re-parses every run and keeps
  warning. cached_compile records the texts through a temporary swap of the
  `Warning.warn` singleton (the single sink every warning reaches -
  stdlib/opal-parser.rb's Opal::Compiler wrapper overwrites any caller
  `warning:` option with its own handler), writes a `<entry>.warn`
  sidecar, and replays it on hits; `$stderr` flushes after each warning,
  since the Ruby-level $stderr buffer only drains at the queue tail
  (Warning.warn writes through `$gvars.stderr`; that buffered loss made
  the END probe's stderr answer "") - boot.js's `io_flush_at_queue_tail`
  and misc.rb's walk now flush both std streams. Traps there cost a
  cycle: a raw JS error from `require("fs")` in an x-string escapes every
  Ruby rescue (the rescue's class test fails on a JS Error) - use corelib
  File (rescuable SystemCallError) or a JS try/catch; and `proc_ref.call(x)`
  inside an x-string body is Function.prototype.call - the Proc runs with
  `this` = x and NO arguments (its parameter sees undefined; call
  `['$call'](x)` or call from Ruby).
- Array set operations follow CRuby's small-array model (corelib/array.rb,
  the Array family close): the hash path only engages for big arrays, per
  operation (probed on 4.0.9): union/| hashes when the COMBINED length of
  all arrays (self included) exceeds 16 - not per-array; &/intersection
  hashes unless BOTH arrays are within 16; -/difference hash only when
  BOTH exceed 16. The linear path never sends `#hash`: it matches identity
  first, then `#eql?` (which is what dedups `[x].|x` under a non-reflexive
  `eql?` without calling it), and a linear intersection must reproduce the
  hash path's hash-delete semantics exactly - consumption alone (each
  other-element matches at most once) answers `[1,1] & [1,1] == [1,1]`,
  dedup alone breaks the eql?-stubbed example. `Array#union` under the cap
  walks all arrays with the linear scan (never `self.uniq` - that reaches
  `#hash`). `Array#assoc`/`#rassoc` probe non-Array elements through
  `#to_ary` (nil = not a candidate, a non-Array answer = the TypeError) and
  return the converted array; real Arrays never see `to_ary`. `Array#index`
  is an alias of a real `find_index` (the Method#== body-sharing pin).
- Struct family (corelib/struct.rb, close of ~14 names): `members` and
  `keyword_init?` are singleton methods of each `Struct.new` product (in
  `class << self` inside the product's `Class.new` body) - `Struct` itself
  and direct subclasses of it answer NoMethodError, while subclasses of a
  product keep them through the singleton chain. Member names live in the
  JS field `$$struct_members` (copied in `inherited` - the old `@members`
  was shared by reference, so `Class.new(product)` + define_struct_attribute
  grew the parent). `Struct#deconstruct_keys` lives in corelib/struct.rb,
  NOT in pattern_matching/base.rb - base.rb carried an approximation that
  loaded after struct.rb and overwrote whatever you defined there (it keeps
  only `alias deconstruct to_a` now); the CRuby walk: keys longer than the
  members answer {}, a name-miss or out-of-range position STOPS (the hash
  so far is answered), other keys go through `#to_int` and
  `$coerce_to_or_raise` builds CRuby's messages ("can't convert X into
  Integer (X#to_int gives Y)" / "no implicit conversion of Array into
  Integer"), non-Array non-nil keys give "wrong argument type X (expected
  Array or nil)". `initialize(*args, **kwargs)`: keyword_init structs take a
  single positional Hash too; a plain struct with kwargs-only initializes
  by name (CRuby 3.4+ feature) - but Opal delivers a positional trailing
  Hash through the same kwargs slot, so the key shape decides (all keys
  are members -> name-init, any foreign key -> the Hash is the next
  positional value); with positionals present kwargs always fall to the
  next positional slot. `Struct.new(*args, keyword_init: nil, **rest)`
  pushes leftover kwargs into the members (the "Hash with an unknown key"
  TypeError), and only an uppercase LETTER names a constant (`'1 non
  symbol member'`-style members) - the :Foo-symbol vs "Foo"-string split
  is the unfixable Symbol==String residue (2 unsupported lines). Writers
  and `[]=` call `$deny_frozen_access(self)` first; `to_h(&block)` calls
  the block with two arguments (an `|*args|` block must see [k, v], so no
  $yield1 there) and lets Array#to_h raise the wrong-element/-length
  errors; `values_at` is CRuby's cursor model (bare out-of-range Integer
  -> IndexError, Range elements past the end -> nil, negative out-of-range
  Range begin -> RangeError naming the range, beginless/endless fine);
  `dig` also digs by index (out of range answers nil, no IndexError).
  Two x-string traps hit here again: interpolations naming a body-local JS
  var need backticks (`"#{`elem`} out of range"`), and a multiline %x{}
  cannot be an if/elsif branch's value - read values back with
  single-expression backticks instead.
- Enumerable/Lazy value packing (the `spec/ruby/core/{enumerable,enumerator}`
  family close): CRuby's Enumerable consumers take each source yield as ONE
  entry - `Opal.enum_entry(args)` (zero yields -> nil, one -> itself,
  several -> Array copy) at every Enumerable iterator boundary,
  `lazy_pack_values` at every Lazy stage's yield. Exceptions forward the
  yields raw: map/collect, collect_concat, count-with-a-block, and
  take_while/drop_while tests (a zero-value yield reaches those as one nil
  through `lazy_raw_values`), while select/reject/uniq/chunk/grep/zip stage
  values pass PACKED to their blocks. Enumerable's no-block
  each/first/to_a-style walks pack; `Enumerator#each` itself keeps
  block-arity semantics (ruby/spec's :enum_each family).
- Strings have two internal shapes - JS primitives (literals) and boxed
  `String` objects (`+@`) - but the user has NO Ruby API to tell them apart,
  so the two shapes MUST behave identically in Ruby space. Never write a
  method whose Ruby-visible behavior branches on `typeof self === "string"`
  (the shape): a bang that "computes and answers the new value" on a
  primitive while really mutating (and raising FrozenError) on a box is a
  semantic divergence inside one class String - a hard no-go (a whole
  String-mutators batch was REVERTED for exactly this, and so was the
  `<<`/`concat`/`clear` boxed-String layer that briefly shipped: Opal has
  NO mutable String API). All mutators - the bang pair, `[]=`, `slice!`,
  `setbyte`, `insert`, `prepend`, `replace`, `<<`, `concat`, `clear` -
  stay NotImplementedError stubs in corelib/unsupported.rb: their specs
  stay filtered as the mutation/frozen-literal model gap. The Ruby-4.1
  bit mutators (`bit_set`/`bit_clear`/`bit_flip`,
  `bitwise_and!`/`or!`/`xor!`/`not!`) answer the modified COPY like
  bytesplice/append_as_bytes, their "returns self"/read-back examples
  filtered with it. Specs whose OWN harness accumulates into a String
  die too and are filtered per family: mspec's `ScratchPad <<` (the
  IO#puts family, ARGF.getc's shared example, the endless-method
  method_spec name). Ported Ruby code concatenates instead
  (`msg += ...`, or Array + `join` - see the gem/bundler builder rule;
  stdlib/irb/command/base.rb `wrap_lines` was the last String-receiver
  `<<` and went to `current = current + part`).
- Internal `$$chars` seam (NOT a String API): the out-parameter APIs CRuby
  documents as rewriting a caller's String in place - IO#read's
  `out_string`, Array#pack's buffer, the StringIO backend (`commit_string`)
  - write boxed receivers through `Opal.string_data`/`Opal.set_string_data`:
  a `new String(...)` object cannot rewrite its [[StringData]] slot (its
  index properties are non-writable), so the rewritten box keeps its
  characters in an own `$$chars` property that `String.prototype.valueOf`
  and `#toString` read. Both natives must be CAPTURED before the
  overrides (calling `this.toString()`, or `String.prototype.valueOf`,
  after them re-enters and overflows the stack - and
  `+this` inside valueOf is the same ToPrimitive trap). valueOf must answer a
  primitive: the compiler emits `switch (x.valueOf())` for case/when and a switch
  compares with === (a boxed answer silently misses every `when` - it killed mspec's
  boot through `SpecGuard.ruby_version`). The base value and length/index views stay
  stale (non-configurable): every corelib reader goes through valueOf/toString, the
  contract stated at the top of corelib/string.rb. Stub pairs need a real `alias`
  where CRuby has one (next!/succ!): the define_method loop answers two bodies and
  the `instance_method(:x) == instance_method(:y)` pins fail. What stays unfixable:
  CRuby 3.4+ copies "optimized" literals through +@ and Opal marks literals as
  such nowhere (the `String#+@` no-magic-comment name is filtered as the
  frozen-literal model gap).
- Stale-view audit of that contract: on a rewritten box only JS *property
  reads* (`x.length`, `x[i]`) see the stale base value - String.prototype
  methods (`slice`, `split`, `charCodeAt`, `startsWith`, regexp ops)
  ToPrimitive through the overridden `toString` and see the current
  characters. An `if (self.length === 0)` guard in a corelib fast path is a
  latent bug that any *new* in-place box writer turns live (the StringIO
  family's eager `commit_string` did): `String#chomp` returning self on an
  in-place-rewritten `StringIO.new(+'')` backend box silenced exe/irb's
  result echo (the port buffers each result through `StringIO.new(+'')` +
  ColorPrinter). string.rb's readers
  now valueOf first (`empty?`'s comment there is the pattern); grep
  `self\.length` before adding a String fast path. UTF-16/32-style
  `Encoding#bytes`/`#byte_at` still read native views, so in-place
  rewrites must skip ascii-incompatible tags (stringio's `commit_string`
  hands those a fresh String object instead).
- String#[]/#byteslice "bignum too big to convert into 'long'" guards (mspec's
  `bignum_value` is 2**64): the signed-long range check must exempt JS `Infinity` -
  String#index slices internally with `self[offset, Infinity]`, and an unexempt
  guard turned every offset search into that RangeError. Paragraph-mode
  each_line/lines with `chomp:` drops the WHOLE separator group
  (`value.chomp(a[i + 1])`): chomping one "\n" off a "\n\n" separator leaves a
  trailing newline.
- Dir fds are DIR* entries (the Dir family close): the node seam's `dirp` object is
  what `Dir.for_fd` shares (new `platform.dir_dup`, which answers the SAME fd like
  CRuby's dir_fd), so the walk position AND the close are one object and the
  second close answers Errno::EBADF('closedir'); `Dir#fileno` says IOError 'closed
  directory' (not 'closed stream'), and a for_fd Dir answers `path` nil. The
  emulated fd NUMBER must come out of the process's real fd table - the seam opens
  a placeholder (`fs.openSync('/dev/null')`, the `Pipe.get_fd()` trick) - because a
  private counter put the first Dir at `$stdout.fileno`'s number, and
  `Dir.fchdir($stdout.fileno)` then found that table entry and answered 0 instead
  of ENOTDIR (the ruby/spec Dir.fchdir examples went shuffle-dependent that way).
  Dir.fchdir/for_fd resolve real fds through fstatSync + /proc/self/fd
  (`platform.dir_path`) raising EBADF/ENOTDIR('fchdir') - the stat_ok flag is set
  AFTER fstatSync succeeds, setting it before the throwing call mis-raised ENOTDIR
  for invalid fds, and a table entry whose `dirp.closed` a twin already flipped
  answers EBADF too. node has no fchdir, so Dir.fchdir is path-based (block form
  restores the cwd and answers the block's value; wrap the Ruby-built path in
  `String(...)` inside the x-string). Dir.glob/Dir.[] tag each entry with the
  pattern's encoding (`arg.patenc` + `Opal.str`).
- ARGF passes the argument through VERBATIM to $stdin's readline/readlines (a mock
  without public readline must get the NoMethodError, not ARGF's own reader), wraps
  stdin only when `args.length` is empty (not on respond_to? alone), `to_a` is a
  real alias of readlines, and read_nonblock returns '' once at a mid-stream EOF
  before advancing - the CRuby ARGFio EOF split. IO#read_nonblock validates the
  `exception:` kwarg (CRuby's ArgumentError wording).
- IO buffered-write emulation (the IO family close): `IO#write` queues strings in
  the `write_pending` ivar without advancing `self.pos`; CRuby's stdio flush
  boundaries are reads (do_sysread/plain read/gets/getbyte/getc), `pread`, `pos=`,
  seek/sysseek (do_sysseek), `rewind`, `sync=`, `fsync`, `close`, the *`pos` reader
  itself* (CRuby's io_flush_sync - that is why `pos` reads 15 after a buffered
  write + copy_stream), the queue tail (boot.js `Opal.io_flush_at_queue_tail`) and
  `run_end_procs_and_exit` (misc.rb). CRuby's stdio also flushes when its buffer
  FILLS: auto-flush past 64KB of pending (`pending_bytes`) - without it a popen
  child piping forever buffers in-process and never SIGPIPEs/maxBuffer-dies (the
  infinitely-looping popen spec hung for 76 s on child OOM before this).
  `flush_pending` re-entry is real (syswrite's `if (self.sync) self.$fsync()` tail
  -> fsync -> flush): the guard must read `io.flushing === true` - the finally
  clears the marker to **Opal nil, which is truthy in JS**, so a plain
  `if (io.flushing)` guard silently no-oped every flush after the first (all puts
  output vanished from statement 2 on, exit code 0 - the "silent death"; JS-level
  MARK probes show the code ran, only the writes died).
  syswrite does NOT flush or clear the pending buffer (it only warns - the buffer
  flushes later and lands *after* the syswrite bytes: the "BBBAAAe CONTENT" probe);
  only a FAILED direct write clears (purge_failed). copy_stream flushes the
  destination IO's buffer once before its unbuffered chunk writes. Single-argument
  `write` skips the writability check entirely (`f.write("")` answers 0 on
  read-only AND closed streams); 2+ arguments check up front (CRuby's GetWriteIO),
  so an all-empty multi write raises IOError. `IO.pipe` ends default sync=true +
  nonblock=true - gate on `self.fd > 2`: `io_open` marks a non-tty std stream as a
  "pipe" too, so an ungated rule makes $stdout sync=true and changes everything.
  popen: mode 'r' spawnSyncs eagerly in the SpawnPipe constructor WITH the 15 s
  timeout guard the deferred `_run()` also sets; a timeout-kill answers
  `status: null` - SpawnPipe.close must pass it through (`status ?? exitCode ??
  null`), an `undefined` there leaves `$?` nil where CRuby answers a Status with
  nil exitstatus. Emulated Pipe mirrors the OS: 65536 capacity, EPIPE once the
  opposite end is closed (`Errno.$new()` - no message argument), O_NONBLOCK fd
  answers the short write, blocking-full answers EAGAIN.
- Ruby 4.1 `IO::Buffer` (opal/io/buffer.rb, the Storage/Slice split): a view is
  a *range*, not a pointer - `(src, vbase, vsize)` resolved through the source
  chain on every access (CRuby's `io_buffer_try_get_bytes`), so a Storage's
  resize/free/transfer/re-init invalidates exactly the views that no longer fit
  and **shrinking a view back into range validates it again** (a generation
  counter misses that). `::new` answers a Storage, `::for` a non-owning EXTERNAL
  READONLY Storage whose `source` is the String (the block form frees it again);
  only `#slice` answers a Slice, and a Slice carries no flags - `readonly?`
  walks the source chain and the SLICE label is `src != nil`, so a slice of a
  for-buffer reads `READONLY SLICE`. Slice#resize asks its *source* first
  ('Buffer is invalid!'), then bounds the new size by the source's CURRENT vsize
  ('Resized slice exceeds its source buffer!'). `null?`/`valid?` split: a freed
  or transferred buffer is null but valid (size 0, `get_string` "", reads answer
  0), an out-of-range view is invalid (keeps its size, header
  `NULL SLICE INVALID`). The allocation lives in the `$$data_view` field; the
  plain `data_view` property is an accessor over the *resolved* window, because
  the corelib `Encoding#decode!/decode`, IO and StringIO read it and a Slice has
  no window of its own (a source-less buffer answers its own allocation, so the
  io.rb/stringio hot paths build nothing). `get_raw_string` answers a BOXED
  `$str('', encoding)` when there is nothing to decode - a primitive there makes
  stringio's `commit_string` die in `Opal.set_encoding` (FrozenError) on the
  `'w'`-mode truncate path. TRAP that cost a long cycle: the file's shared JS
  helpers must all sit in ONE class-body `%x{}` - a class-body x-string reaches
  only that class's own x-strings, so a helper defined in `class Buffer` is
  invisible to the `Storage`/`Slice` method bodies; splice them at the
  `class ::IO` level and qualify the constants inside the function bodies
  (`#{Buffer::READONLY}` - those interpolations run when the function runs, when
  the constants exist).
- Errno classes are one-per-number (the Errno/IO::Wait* family close): the
  `corelib/error/errno.rb` table memoizes by errno number, so `EWOULDBLOCK`
  (11) is the SAME class object as `EAGAIN` and `ENOTSUP`/`EOPNOTSUPP` (95)
  likewise - CRuby shares those uclasses and the "same class as ... if they
  represent the same errno" specs pin it. `IO::WaitReadable`/`WaitWritable`
  are NOT included into `Errno::EAGAIN` (CRuby's ancestors say false) - they
  ride on the per-errno uclasses `IO::EAGAINWaitReadable`/`WaitWritable`
  (subclass of the Errno class; the EWOULDBLOCK spellings name the same
  objects), and a would-block read/write raises THAT class from all three
  seams (io.rb's do_sysread nb site, syswrite's short-write site, and the
  node Pipe/SpawnPipe emulated-full sites via `Opal.IO.EAGAINWaitWritable`).
  The `write_nonblock` `rescue ::Errno::EAGAIN` sentinel arm still matches
  (the uclass is a subclass); the ARGF/socket `IO::EAGAINWaitReadable`
  filter names can be harvested again whenever those families run.
- `&obj` block-pass codegen (`BlockPassNode` + `Opal.to_proc_check`,
  opal/runtime/proc.rb): `&expr` compiles to `(t = expr, $to_proc_check(t,
  t.$to_proc()))` — the to_proc send must stay a real compiler-emitted call
  (synthetic `OpalCall` over an `OpalJsTmp` receiver — NOT `OpalJsTemp`, an
  unregistered type that dies "Unsupported node") so `using`-scope files get
  the refined_send form (the Refinement "honored by &" spec pins it);
  CRuby's split: "no implicit conversion of X into Proc" when to_proc is missing
  or answers nil, "can't convert X into Proc (X#to_proc gives Y)" on a
  non-Proc answer, and Opal needs one extra rule because BasicObject#to_proc
  answers self — `converted === value` is CRuby's "has no to_proc". `&nil`
  works through that chain (nil.to_proc -> nil -> passthrough = no block).
  A helper that calls `value.to_proc` itself (no compiler dispatch) silently
  loses refinement reachability.
- `Opal.defs` frozen guard (opal/runtime/method.rb): CRuby answers FrozenError
  for `def o.m` on a frozen Object, but nil/true/false are ALLOWED
  (`def nil.foo; end; nil.foo` answers the method — only Integer/Symbol reach
  "can't define singleton"), so the `obj.$$frozen` guard must exempt the three
  primitives; a leaked FrozenError from `nil/singleton_method_spec`'s ensure
  contaminated an unrelated `Kernel#raise` name in the full-matrix inventory.
  `Opal.to_proc_check`'s class names print Integer/Float by shape (the
  bridged Number carries no Ruby class name) and `ENV.replace` must apply
  the hash left-to-right with NO rollback (CRuby keeps the prefix applied
  before a mid-way TypeError, and drops the absent names only after every
  pair set). `stdlib/time.rb` used to clobber corelib's `Time#iso8601`/`xmlschema`
  (its `def_formatter` predates the corelib port — check for double owners
  before chasing a formatter bug). `Encoding.locale_charmap` is the locale
  captured AT BOOT (glibc nl_langinfo), memoized on `Opal.locale_charmap`:
  `ENV['LC_ALL'] = ...` mid-process must not move it (mspec pins that).
- mspec filter semantics for the name-diff gate: a plain mspec_ruby run SKIPS
  filtered examples (they leave the `N examples` count and never appear in the
  `fails` inventory), so the inventory is exactly the UNFILTERED failures - dropping
  a filter line for an example that still fails turns it into an inventory name.
  Harvesting a family's true failures means emptying that family's filter block
  only, and a PATTERN glob is non-recursive (`spec/ruby/core/string/*_spec.rb`
  never runs `string/unpack/*_spec.rb`), so those lines cannot be judged from the
  leg and stay untouched.
- A filter line that passes in a local harvest is not automatically stale: CI also
  runs windows/macos/safari matrix entries (`node tasks/test.mjs` on
  windows-latest, not permissive), and `spec/filters/bugs/*.rb` applies to ALL of
  them (filterFiles globs `platform/<runner>/**` without an OS split - the
  platform/node/{linux,macos,freebsd} files all load everywhere). Lines whose
  comment quotes a `C:/...` path are Windows failures: keep them when the Linux
  harvest shows them passing (12 of the File family's 33 were exactly that).
- `tasks/format-filters.mjs` REBUILDS each filter file: only lines matching
  `/^ {2}fails/` survive (plus the group headers) - a re-appended filter line
  without its two-space indent, a bare comment line, or a line after the
  block's `end` is silently dropped. A full-run leg, not an inverted one, is
  the stale-filter verdict: an inverted run selects only the filtered
  examples, and shuffle-sensitive names (autoload order clusters, "No
  behavior expectation was found" residue names) pass there yet still fail
  in the matrix order (5 of 17 sweep candidates did).
- `Regexp#===` records `$~`/`$1` (match or nil; a non-string without to_str
  clears $~ too): `case arch when /re/` bodies read `$1`, and
  `stdlib/rubygems/platform.rb` boots on exactly that - a non-recording
  `===` kills exe/ruby and exe/gem at boot, and drill probes never see it
  because the bundles boot corelib compiled *into* the bundle (rebuild
  `node tasks/{ruby,gem,drill}.mjs` after corelib edits before spawning
  exes). CRuby's grep/grep_v split: with a block the Regexp match is
  recorded (nil for a failure and for a non-string element), WITHOUT a
  block the walk must not touch `$~` - so grep matches Regexp patterns
  through `exec` directly, never through the (recording) `===`. Lazy
  grep/grep_v record in both shapes. `Enumerable#count(pattern)` compares
  with `==`, not `===`.
- Enumerator::Lazy stage state lives on the stage Lazy itself: `$$reset_walk`
  (run by the generator body at the top of every walk) and `$$flush_w`
  (run by `lazy_end_of_walk` only when the source ended on its own - a
  take/first StopLazyError stop drops the pending buffered group). `take`
  raises StopLazyError *after* handing the last value over; `take(0)` wraps
  `Enumerator.for([], :each)`. `Lazy#to_enum(:m)` wraps a `Dispatcher` that
  sends the stage method and walks a returned stage with `{ nil }`
  (reproduces CRuby's to_enum(:map) identity / to_enum(:select) all /
  to_enum(:take,1) empty). `Lazy#each(*args, &block)` answers self with a
  block; `peek_values` pulls `take(cursor+1).force` because Opal's
  Enumerator#peek_values materializes the whole walk.
- The Delegator `equal?/==` recursion (why "SimpleDelegator can be
  marshalled" and the `Delegator#==/!=` names stay filtered): corelib
  aliases `String#equal?` to `===` (primitive Strings carry no object
  identity), so `Delegator#=='s `obj.equal?(self)` takes `String#=='s
  to_str back-comparison through the delegator and the pair recurses to a
  JS stack overflow. Replacing the alias with a JS-identity
  `` def equal?(other); `self === other`; end `` fixes delegate+marshal but
  FAILS two `spec/ruby/core/method` names ("returns true if the two core
  methods are aliases", "Method#receiver returns the receiver"): their
  `receiver.equal?` compares *boxed* String literals, which the old alias
  answered true by value - the identity model gap again. Filter it, do not
  fix it through equal?.
- The payload-carrying bundles (`exe/drill`, `exe/opal-bundle`) embed the
  *Ruby sources* under `globalThis.OPAL_PAYLOAD_SOURCES` (renamed from
  `OPAL_DRILL_SOURCES`; the reader still honors the old name), a gzip->base64
  JSON map keyed by `opal/corelib/...` paths. If a bisect or checkout accident
  reverts an uncommitted file, a bundle exe built *after* the edits restores it
  exactly: match the constant in the exe, `zlib.gunzipSync`, `JSON.parse`,
  write the entries back. (Plain `git checkout HEAD -- <file>` destroys
  uncommitted work with no git object to recover from - back files up under
  tmp/ first.)
- Hash#inspect's CRuby 3.4+ form is `{k => v}` (spaces around the
  arrow); `stdlib/pp.rb`'s pp_hash carries the arrow too and ruby/spec's
  "PP.pp correctly prints a Hash" builds its expectation from
  `hash.inspect` DYNAMICALLY, so the format flip must land in both
  (and `spec/lib/irb/irb_cli.test.mjs` pins an inspect echo as a JS
  regex). The `key: value` symbol-key spelling is unreachable - Symbol
  is String and `:a.equal?("a")` is true, so no probe can tell a symbol
  key from a string key - the four eval-round-trip/quote names are
  filtered as the Symbol≡String residue.
- `Kernel#inspect` (corelib/kernel.rb) follows CRuby 4.0's rb_obj_inspect:
  instance variables render as `@name=value.inspect` joined with `", "`
  (older CRuby used single spaces), and the optional
  `instance_variables_to_inspect` hook answers the filter - an Array of
  ivar names (shown in the object's own ivar order, not the hook's), nil
  shows all, anything else raises TypeError 'Expected
  #instance_variables_to_inspect to return an Array or nil, but it
  returned Hash'. The class label and the hook must not send #class or
  #respond_to? to the receiver (a BasicObject answers both NameError):
  read `self.$$class.$to_s()` and find the hook through the JS prototype
  chain (`self['$instance_variables_to_inspect']`, guarded `!hook.$$stub`
  - BasicObject's stub methods are functions too). In an x-string body
  the inspect helper is `Opal.$inspect(...)` - `Opal.inspect` is a Ruby
  method on ::Opal, not a JS function (jsid trap).
- `Enumerator.produce` (corelib/enumerator.rb) is built on `Enumerator.new`'s
  generator form, so a non-callable `size:` is coerced with `to_int` at
  *construction* - that is CRuby's construct-time TypeError for `size: :nope`.
  The default size must be a *callable* `proc { Float::INFINITY }`: Infinity
  is not an Integer and `to_int` would reject it. The signature is
  `(*args, **kwargs, &block)` with the unknown-keyword ArgumentError raised
  by hand, so the message reads "unknown keywords: :a, :b" whatever the
  `-A` flag does; `kwargs.key?(:size)` is how presence is told from `size: nil`.
- `Kernel#singleton_method` (corelib/kernel.rb) reads `self.$$meta` directly
  (no `get_singleton_class`: a miss must not materialize one, and primitives
  answer NameError in CRuby too). The found body is only a singleton method
  when its `$$owner` sits *before* the boundary in `Opal.ancestors($$meta)`:
  the object's class - or its first own `$$own_prepended_modules` entry, the
  same boundary `singleton_methods` walks (class-level prepends belong to the
  class chain; singleton-class prepends and extend-modules answer).
- `stdlib/matrix.rb` traps (the Matrix family close): bare `Proc.new`
  (CRuby's implicit-block capture) is unsupported in Opal - it raises
  "tried to create a Proc object without a block" even when a block was
  passed - so `Matrix#each` takes an explicit `&block`. `** 0` must answer
  the identity *before* touching `inverse` (CRuby answers it for singular
  matrices; ErrDimensionMismatch for rectangular). `unitary?`'s sum is
  `rows[k][i].conj * rows[k][j]` (conj of the COLUMN, i.e. A^dagger A);
  conj-ing the row was port drift and answers false for Complex unitaries.
- `stdlib/date.rb` + `stdlib/date/date_time.rb` traps (the Date/DateTime
  family close): the JD core is the class-body x-string `Opal.dateJd` in
  date.rb — its `jsd_strptime` mirrors ext/date's `date_strptime.c`, the
  completion table CRuby's `rt_complete_frags` 11 groups, and
  `jsd_frags_to_jd` carries the `%U`/`%W` weeknum arms; `Date._strptime`
  converts the JS frag object through `Object.keys`, `Date.strptime` defaults
  to `'%F'`. `Date._parse_rules` returns a Ruby fragment Hash
  (`Opal.hash(h)`, NOT `Opal.hash2` — that factory is gone) which
  `_frag_to_jd` validates: an invalid civil part raises Date::Error where the
  old JS-`new Date()` consumer silently ROLLED over (DateTime.parse runs the
  same pipeline plus the ISO regex plus `_zone_offset`; the old Time.parse
  fallback recursed back into DateTime.parse — stack overflow). `_dt_new`
  keeps CRuby's argc-aware `num2int_with_frac` fall-through: a RATIONAL slot
  argument is split Ruby-side (integer part for the Double scan, the exact
  `[num, den]` fraction at the slot's SECOND scale) — day/month-scale slots
  must NOT be pre-floored (their Double fraction feeds the invalid-fraction
  guard); Float fractions sum at whole-µs resolution (`Math.round`) before
  Time sees them (a plain Double sum makes `29.000001` land at
  29.000000999... and Time's usec seam truncates to 0), while exact Rationals
  reach Time as `Rational.reduce` seconds so `%N/%9N/%12N` keep ns. The exact
  fractions ride in a JS `({})` object: a Ruby Array's unfilled slots hold
  Opal nil, which is JS-TRUTHY (the slot guards all fired). ajd differences
  decompose into `_ajd_day`/`_ajd_secs_of_day`/`_ajd_usecs` and recombine as
  `days + Rational(secs*1e6+us, 86_400_000_000)`: corelib's `Integer+Rational`
  sums past 2**53 answer double-rationalized garbage (the arithmetic goes
  through a JS Number), so a whole ajd in seconds is never formed. CRuby's
  `Date#jd` answers the day NUMBER even for a fractional date (a `df` JS
  field carries the fraction; `<=>`/`-` add it — the Comparable-based `==`
  then keeps CRuby's `Date.jd(2451545.5) != Date.new(2000,1,1)`).
  `DateTime#to_s` was hidden by mspec's `with_timezone` skip (Date's day-only
  to_s was inherited); `%Z`/`%+`/`%Q`/`%:z` are ext/date extras patched onto
  corelib Time's strftime.
- corelib boot-order trap in `String#tr` (cost two debug cycles): the
  `# encoding` attribute reader compiles to a *property* `encoding` on
  String.prototype, and before corelib/string/encoding.rb finishes its
  boot that property resolves to the attr reader's function - truthy,
  with no Encoding methods, so an x-string that probes `self.encoding[...]`
  runs into `method_missing_stub`. Call `self.$encoding()` instead: it
  answers nil/undefined during boot (property unset) and the real
  Encoding after. The file also calls `tr` DURING its own boot
  (`Encoding.register`'s `encoding_name.tr("-", "_")`), so any encoding
  gate in common_tr must skip itself when the Encoding machinery is not
  up - and note `?`-named methods need bracket calls in x-strings
  (`enc_mod['$compatible?'](a, b)`; `.$compatible?(...)` is a JS syntax
  error).
- `String#to_f` (corelib/string.rb) is a strtod-shaped scanner building a
  cleaned numeric string, not a `parseFloat(s.replaceAll('_',''))` shortcut:
  `_` is a digit-to-digit separator only and ENDS the number anywhere else
  (so `1__2` -> 1.0, not 12, and `+_1` -> 0.0), a bare `.` counts only with
  fraction digits after it, or when an exponent follows and it synthesizes
  ".0" - CRuby's quirk `1.e2` -> 100.0 (`1.e-2` -> 0.01, the
  `ruby_bug "#20705"`-guarded example; `1..e3` -> 1). A non-ASCII-compatible
  receiver raises CompatibilityError "ASCII incompatible encoding: X" (the
  old shape died in a `String#<<` stub there instead).
- `File.path`'s validation lives in `coerce_to_path` (corelib/file.rb), the
  single seam every File/Dir path coercion runs through - the same place CRuby's
  rb_get_path checks, so it also closes File.exist?/size/open/basename/dirname
  NUL and ASCII-incompatibility behavior for free. Two exceptions there:
  `File.join` passes a custom NUL message ('string contains null byte', not
  'path name contains null byte') and skips the ascii-compatibility check
  (CRuby's join checks the pieces' mutual compatibility and joins EUC-JP-class
  encodings fine). The CompatibilityError message names the encoding and
  inspects the path: 'path name must be ASCII-compatible (UTF-16LE): "abc"'.
- File path methods carry the path's encoding tag on their answers
  (the File family close): basename/dirname already `$str(result, enc)`-tag;
  `join` must accumulate a plain JS string and tag ONCE at the return
  (`+=` on a boxed string silently drops the tag); `split` tags both array
  elements; `extname` re-tags the slice with the basename's tag. realpath
  FORCES the *pathname's* encoding on the answer even when the resolved bytes
  aren't characters in it ("forces the encoding ... when conversion fails"),
  realdirpath keeps it only while the resolved bytes are ASCII ("retains the
  encoding of the resolved path") - and both must read `pathname.encoding`
  BEFORE `self.$join(dir_string, pathname)` boxes the tag away. A `%x{}`
  touching `$gvars` needs `gvars` in the file's `# helpers:` line (io.rb gets
  it free from its Ruby `$stderr` writes; file.rb had none).
- An rvm-exported shell pollutes suites: GEM_HOME/GEM_PATH send the
  `Gem paths` specs at /usr/local/rvm and IRBRC makes every exe/irb run
  print an RC-file error. Run suites with
  `env -u IRBRC -u GEM_HOME -u GEM_PATH node tasks/test.mjs`.
- `Random.generator=` (corelib/random.rb) reseeds the existing `Random::DEFAULT` with a
  bare `DEFAULT.reseed`, so `Random#reseed`'s seed argument must stay optional; the
  path never ran before `corelib/random/seedrandom` (which sets the generator at
  require time) hit it. A spec file that dies mid-load shows up as mspec's misleading
  "`<file>` was executed but did not reset the current example" - to see the real
  error, temporarily `warn` inside the `protect` rescue of
  `spec/mspec/lib/mspec/runner/mspec.rb` (submodule: debug there, never commit).
- Vendored code must not put enumerable properties on `Math`
  (`spec/opal/core/iterable_props_spec.rb` guards it): seedrandom hands its factory
  to the capture tail through `$seedrandom_factory` instead of `Math.seedrandom=`.
  Its autoseed draws from `platform.crypto_get_random_values` - browsers.js has
  WebCrypto, node_compatible.js `randomFillSync`; do not default it in unknown.js,
  a platform without the seam must fail at require (seedrandom guards with
  `__not_implemented__`). `SecureRandom.bytes` and the MT `new_seed` consume the
  same seam (the MT falls back to `Math.random` without it, SecureRandom warns
  and polyfills). `Random.urandom` is core in CRuby but rides SecureRandom in
  Opal — it must lazy-`require 'securerandom' unless defined?(::SecureRandom)`
  or a fresh program NameErrors. The size gate lives in `Random._verify_count`:
  CRuby converts the count through NUM2LONG, so past the signed-long range
  (the LP64 model) it answers RangeError "bignum too big to convert into
  'long'" BEFORE the negative-size ArgumentError — probed pair: -2**64 is
  RangeError, -2**63 is the ArgumentError (the raw JS "Invalid typed array
  length" Exception escapes every Ruby rescue without that gate).
- `PATTERN=<glob>` in `tasks/test.mjs` must match files: a directory pattern
  (`PATTERN=spec/ruby/core/time`) dies with MissingRequire on the directory.
  Use `PATTERN='spec/ruby/core/time/*_spec.rb'`; under PATTERN the
  `Time#_dump`/`Time._load` marshal specs fail (they are excluded by the normal
  selection) - pre-existing, not a regression. A directory line in
  `spec/selection/common` expands NON-recursively (`spec/<dir>/*.rb`), so the
  files under its subdirectories (like `spec/ruby/library/date/format/` or
  `.../date/infinity/`) are not in the matrix at all, and a
  `.../library/<dir>/*_spec.rb` PATTERN harvest is complete coverage of what
  the matrix runs for that family. PATTERN also bypasses the `!`
  exclusions in `spec/selection/common`, and some of those files break the
  *build* when selected (`PATTERN=spec/ruby/core/module/*_spec.rb` dies with
  MissingRequire from `autoload_spec`'s fixtures): check the selection before
  calling a name seen in a PATTERN run a regression.
- Never combine `INVERT_RUNNING_MODE` with `PATTERN` (the inverted selection is
  the filter files, and PATTERN then selects 0 examples). To find filters that
  became stale after a targeted fix, read the runner's `Filters for failed
  examples:` block of the plain PATTERN run instead. And never run two
  mspec_ruby legs concurrently: they share `tmp/mspec_nodejs.rb`.
- The compiled-corelib lint step fails on *warnings* too
  (`tasks/linting-parse-eslint-results.js` counts every eslint message), so an
  inline `/* eslint rule: "warn" */` inside an x-string fails the gate; use a
  `/* eslint-disable rule */` ... `/* eslint-enable rule */` pair (comments in
  x-string bodies survive compilation verbatim).
- A frozen module/class is JS-frozen-in-extend: writing a *new* property to it
  throws "object is not extensible" (existing own properties stay writable).
  boot.js's `const_set` and `Module#name` must therefore guard the
  `$$temp_cleared`/`$$full_name` cache writes (skip when the property is
  absent or `Object.isExtensible` answers false) - a frozen anonymous module
  assigned to a constant is a spec (spec/opal/core/module_spec.rb).
- Files reached only through an `autoload` (like `opal/set.rb` - the target
  of `autoload :Set, 'set'` - and `corelib/struct.rb`) are in none of the
  `tasks/codesize.mjs` bundles; measure
  their size with `node exe/opal --no-cache -c` on a script that requires or
  uses the class and diff the byte count. `--no-cache` also matters there:
  `exe/opal` caches compiled corelib, so probing an edit without it shows the
  old code.
- Per-method ns/call benchmarks that allocate (Array#sort, #reverse, #drop,
  anything returning a new collection) are GC-dominated and swing by an order
  of magnitude between runs; only compare runs of the same case, and re-measure
  those methods in plain node with `acc += result.length` (keeping the result
  alive in a variable makes the allocation cost the whole measurement).
- Replacing an operator call with the generic comparison helper is not a speedup:
  `Comparable#between?` written with the file's `cmp_or_fail` instead of `self <
  min` went 174 -> 320 ns, because `Integer#<` is a specialized JavaScript
  comparison while `cmp_or_fail` sends `<=>` and normalizes the result. Follow
  the dispatch, do not shortcut it.
- `node --cpu-prof` on a compiled bundle (e.g. `tmp/codesize/current/stdlib.js`,
  the full-stdlib bundle `node tasks/codesize.mjs` writes) plus aggregating
  self time per function is the fastest way to pick what to optimize; the
  callers of a hot function come from walking `parent` links of the profile
  nodes. Beware: `bin/opal` on `master` is still a Ruby script, so building a
  bundle with `> file` after checking out master leaves an empty bundle - the
  shell truncates the file before the command fails.
- The builder resolves every literal `require` at build time even inside a
  method body or an unreachable branch: `require "openssl"` in a rescue'd
  probe fails the whole bundle with MissingRequire when the stdlib is not
  vendored. A non-literal require name passes the scan, but at run time the
  platform loader *silently skips* an unresolved require - no LoadError - so
  the probe's later constant use dies with NameError instead. Answer such
  guards directly instead of probing for a missing stdlib (bundler's
  `md5_available?` does). Also: corelib `Module#method_defined?` takes only
  the name, no inherit flag; `p` of a JS `undefined` returned by a Ruby
  method crashes, so don't assert on implicit returns.
- Ruby code style for the port keeps upstream's `# frozen_string_literal:`
  headers, but corelib has no mutable `String#<<`: lock/pretty-printer
  builders (`Gem::Dependency#to_lock`, `Bundler::SharedHelpers
  .pretty_dependency`) must concatenate (`msg += ...`), and `Array(hash)` in
  Opal is `[hash]`, which upstream's `Array(x || [])` relies on.
- `node tasks/test.mjs compiler` once showed a stale failure referencing
  files that did not exist in the tree; a rerun passed. Suspect the
  `~/.cache/opal-js` FileCache before chasing ghosts: probe edits with
  `exe/opal --no-cache`.
- On a machine in UTC, time zone bugs stay hidden; run the ruby/spec suite in
  other zones too (`TZ=America/Los_Angeles`, `TZ=Pacific/Chatham`) after
  changes to Time, Date or DateTime.
- The node runner runs the `node` found in `PATH`; `NODE_EXE` points it at
  another Node.js binary and `NODE_OPTS` adds its arguments.
- `node --test` on Node 22 does not accept a directory; pass the files
  (`node --test spec/lib/parser/*.test.mjs`).
- `Array#hash`, `Hash#hash` and `Struct#hash` share the chain of structures
  being hashed (`Opal.hash_ids`, bound with `# helpers: hash_ids`) and collapse
  any structure containing a cycle to `Opal.cyclic_hash`; that value propagates
  up, which is what makes `rec.hash == [[rec]].hash` hold without comparing
  anything. A `hash` must not call `eql?`: the map of every previously hashed
  object these methods used to keep sent `eql?` to unrelated types and raised
  inside PubGrub's failure reporting.
- `exe/ruby` builds `opal/full` and `stdlib/thread.rb` into its bundle, so
  `FileTest`, `Marshal`, `pack`/`unpack`, `ObjectSpace`, `Set` and
  `caller_locations` work with no `-I` and no require; the whole stdlib and
  the port's lib/ join as requirable modules (tasks/ruby/bundle.mjs's
  sweep), so a script's `require 'optparse'` or `require 'bundler/setup'`
  answers from inside the program - OPAL_HOME, the baked checkout path
  that used to join $LOAD_PATH, is gone and the exe is relocatable (the
  sweep skips opal-builder: it links builder.mjs, whose erb worker loads
  from a file beside the checkout, and its import.meta.url bakes as the
  build machine's URL); and `find_feature` finds a `<path>.js` as it stands. Its `caller_locations` frames are
  JavaScript ones: the script runs through `eval`, so a script frame names the
  bundle, not the `.rb` file.
- `--compile-to-exe node` runs `node --build-sea=config.json` on Node.js 26 or
  newer: one step, no postject/npx/codesign, and the config's `output` names
  the executable instead of a blob. Below 26 the old
  `--experimental-sea-config` + postject path runs, and it needs a build with
  the SEA fuse, which the system `node-22` lacks (the CLI exits 69, and the
  `cli.test.mjs` sea case returns early). The startup snapshot's cut is
  `SNAPSHOT_CUT`, a *literal* match for the boot line top.mjs emits for a
  `load: true` require (`Opal.queue(()=>{ Opal.load_normalized("opal") });`,
  the `nodejs` name it keyed off is gone); miss it and `snapshotEntry`
  answers null, so the exe silently falls back to the code cache. Probe the
  path headless with `echo 'puts ARGV' | ~/.nvm/versions/node/v26*/bin/node
  exe/opal --compile-to-exe node -o tmp/app` (exe/opal takes no `-e`).
- Inside a single-file executable, every `require()` compiled into the bundle
  is Node's embedder require, which answers only built-in modules
  ("No such built-in module: <path>") - a userland path on disk is not
  loadable, and baking a checkout path into the exe would make it non-
  relocatable anyway. The pattern for JS the bundle needs: keep the module
  CommonJS with built-in requires only, embed its source as a Ruby constant
  (builder.buildStr input is COMPILED AS RUBY - `Opal.x = ...` becomes a
  Ruby setter call and dies; use `NAME = "<json>"`) and run it
  through `new Function("require", "module", "exports", src)` - the scope's
  require still answers built-ins inside; `new Function` and
  eval'd Workers are unrestricted in a SEA. (That is how the vendored `ws`
  used to load, as the ws_source.rb string constant; it is now the npm
  package under stdlib/dependencies/ws - see the next bullet.)
 - Vendored npm JavaScript dependencies live in `stdlib/dependencies/` as
   the npm package itself (ws: `stdlib/dependencies/ws`, documented by the
   README_OPAL.md there). A literal `require "x.js"`/`"x.mjs"`/`"x.cjs"`
   makes the builder's `js_linker` link the entry's whole JavaScript
   dependency graph into the program as one IIFE - and only the graph
   files. A `.mjs` with import/export syntax (or a `.cjs`, or a `.js`/
   `.mjs` with `module.exports`/`exports.` markers) is a link entry; its
   `module.exports`/namespace lands in `Opal.esm["<name as required>"]`
   (extension kept for the CJS shape - `Opal.normalize` collapses
   `"./name.js"` to the very name a Ruby `require 'name'` asks with). A
   marker-free `.js` (Opal's own runtime files, a gem's compiled tree)
   still splices verbatim. node builtins (bare or `node:`) become
   `process.getBuiltinModule`; an unresolvable optional native
   (`bufferutil`, `utf-8-validate`) stays a dynamic `require()` against a
   `__nativeRequire` seam; CJS cycles carry node's partial-exports
   semantics, a pure-ESM import cycle is a LinkError. Literal requires
   still splice into EVERY build (a Ruby `if OPAL_PLATFORM == "node"`
   guard does not stop that - separate pending improvement), so what
   keeps browser loads (`-R chrome`/`-R firefox`) alive is the guard
   *inside* `ws/index.js`: the whole npm body sits in
   `if (typeof Opal === "object" && typeof Opal.platform === "object" &&
   Opal.platform.name === "node")`, and on a browser the guarded entry
   body never runs, so the graph's lazy `__require` calls never fire.
   `OPAL_PLATFORM` is the platform *name* (node/chrome/firefox...), set
   in `opal/runtime/platform_support.js`. The only consumer,
   `stdlib/net/http/server/backend.rb`, carries the guarded require and
   reads `Opal.esm["dependencies/ws/index.js"]` (`ws_library` raises
   NotImplementedError when the entry body never ran). drillSources()
   embeds the package into the drill payload (the walk takes
   `.rb/.mjs/.cjs/.js`, skips `node_modules`, and prunes
   test/benchmark/doc/example/browser directories under
   `stdlib/dependencies/` only - never part of a required graph); the
   unpack key is the payload's own sha256, so a rebuilt drill gets a
   fresh `sources-<key>` directory.
- HTTP/2 WebSocket upgrade (RFC 8441 extended CONNECT) cannot be
  built on node's own `http2`, probed on 22.23.2 and 26.12.1: the
  server never advertises `ENABLE_CONNECT_PROTOCOL`
  (`remoteSettings.enableConnectProtocol: false`, there is no
  `enableConnect` server option), an extended CONNECT (`:method
  CONNECT` + `:protocol websocket`) is answered
  `NGHTTP2_PROTOCOL_ERROR`, and the client session has no `connect`
  method (`session.connect: undefined`). The vendored `ws` has no h2
  transport either.
- The gem port (the ported gems, `stdlib/rubygems/`) requires its files eagerly - no
  `autoload` - so a compiled bundle can carry them; `tasks/ruby/bundle.mjs`
  bundles `stdlib/rubygems.rb` into `exe/ruby` (1.4MB -> 2.06MB as the port grew) and
  `find_feature` calls `Gem.try_activate` when a path is not on `$LOAD_PATH`,
  so a feature that no gem owns must raise LoadError, not the ENOENT
  `Opal.platform.load_file` raises (Opal compiles `require` to the runtime, so
  upstream's `core_ext/kernel_require.rb` hook has no Ruby-level hook point).
- The `exe/ruby`, `exe/gem`, `exe/bundler`, `exe/drill`, `exe/irb`, `exe/lsp`,
  `exe/opal-bundle`
  and `exe/up` bundles are generated
  build outputs: gitignored, never committed, produced by `npm run build`
  (which `npm run setup` runs). The `.exe` files were already gitignored.
  Suites that spawn an exe rebuild it in place first (the `gems` suite rebuilds
  `exe/gem` through `tasks/gem.mjs`'s default OUT, the lsp specs rebuild
  `exe/lsp`, the up specs rebuild `exe/up`), and CI runs `npm run build` before
  the matrix. Changes to `lib/`
  only reach an exe after rebuilding the exes that carry the changed source
  (`node tasks/{ruby,gem,bundler,drill,lsp,irb,up}.mjs`); corelib/stdlib changes additionally
  need the baked-index re-run above.
- The CLI seam after the opal/drill split: `compiler/cli/program.mjs`'s
  `Program` owns the option-to-program assembly (input, boot, load paths,
  gems, plugins, `createBuilder()`) and is what drill builds through; the
  compiler has no runner machinery left - `cli/runners/` is gone, `compile.mjs`
  is opal's single output writer reading top-level option keys (`-P --watch
  --no-source-map --minify --mangle` are plain fields, no `runner_options`
  bag; `-c/--compile` are gone - exe/opal always compiles, and the
  `--compile` prefix now abbreviates to `--compile-to-exe`). `-R --server-port --runner-options`
  exist only in drill's table: `drill/cli.mjs` takes the `runner`/
  `runner_options`/`no_source_map` keys off the Program, composes the runner
  data `{options, output, argv, builder, err}` and dispatches `RUNNERS[...]`
  - that runner contract lives in drill alone. Keep `cli/minify.mjs` at its
  path (six `tasks/*/bundle.mjs` import it) and remember `options.mjs` imports
  `exe_compiler.mjs` (EXE_RUNTIMES), so drill's bundle still links it: the SEA
  fuse stays assembled at runtime.
- `exe/drill` (the run exe: `tasks/drill.mjs` + `tasks/drill/bundle.mjs` +
  `tasks/drill_exe.mjs`, program entry `lib/opal/exe/drill.rb`, core
  `lib/opal/drill/cli.mjs`) is what runs programs from the command line: the
  test matrix (`tasks/testing/common.mjs`'s `runOpal` spawns it and
  `ensureDrill()`/`ensureRubyExe()` keep both exes fresh) and working-tree
  probes. Its bundle boots like exe/ruby's but also embeds the *Ruby sources*
  of opal/ and stdlib/ (gzip -> base64 constants), unpacked once into
  `~/.cache/opal-payload/sources-<key>` (the payload machinery is shared:
  `lib/opal/compiler/paths.mjs` finds the tree and unpacks the payload,
  `drill/paths.mjs` is drill's view of it, tasks/bundle/payload.mjs collects
  it) - sources, not precompiled JS, so the Builder keeps its build-time
  autoload/ERB handling. A tree beside the exe wins over the payload
  (disk-first): `paths.mjs`'s `treeHome()` walks up <=4 directories from
  `process.execPath` then `argv[1]` (in a SEA argv[1] is the first program
  arg), so an in-checkout exe/drill compiles live edits; away from a checkout
  it unpacks the payload (drill's payload carries no lib/: a relocated drill
  builds programs, not toolchains - `exe/opal-bundle` is the payload that
  does, see below). Spec files that need it
  rebuild a private copy with `OUT=tmp/...` (the task joins OUT to ROOT):
  parallel `node --test` files must not truncate one tracked exe. Its
  FileCache entries carry the bundle's baked `OPAL_COMPILER_KEY` digest, so
  they can't go stale the way the toolchain's `~/.cache/opal-js` can. mspec's
  `ruby_exe` helper spawns `RUBY_EXE` - stdlib/rbconfig.rb names `exe/ruby`
  for its probe programs (exe/opal ran them before the split).
- `exe/opal-bundle` (`npm run build-opal-bundle`, `tasks/opal_bundle.mjs` +
  `tasks/opal_bundle/bundle.mjs`, entry `lib/opal/compiler/cli/exe.mjs`) is
  the *compile* command as one relocatable Node.js program: no checkout and no
  Node.js install assumed (it is what a packaged tool, e.g. the VS Code
  extension, ships). It boots the CLI with `OPAL_PROGRAM="opal"`, stamps
  `OPAL_COMPILER_KEY` and carries a payload: `opal/`, `stdlib/`, `lib/`
  (excluding `lib/opal/language-server/`) plus `lib/opal/dependencies/
  node_modules` (terser/acorn/@jridgewell, `.json` included) - so a relocated
  copy compiles, `--minify`, renders `.rb.erb`/`.js.erb` (the erb worker
  source rides as `OPAL_ERB_WORKER` and runs through `new Worker(src,
  {eval: true})` when erb_worker.mjs is not on disk) and `require
  "opal-builder"` inside a compiled program. `exe/opal-bundle.exe` SEA output
  is never packaged. No bundle may name the build machine: the Builder takes
  `jsBundleUrl: true` (set by every exe-bundle task) and js_linker replaces
  every linked `import.meta.url` with one `__bundleUrl` temp derived at run
  time from `process.argv[1] || process.execPath` - `grep -o <checkout path>
  exe/* | wc -l` must answer 0 (the compiler spec `opal_bundle.test.mjs`
  pins it, and runs the bundle from a temporary vendor/ directory).
- `--compile-to-exe node` (and the `*_exe` tasks) need a Node.js carrying the
  SEA fuse, and 26+ for the one-step `--build-sea`; distribution Node.js
  builds often lack the fuse. Instead of only answering exit 69, the CLI and
  tasks/sea_exe.mjs resolve one through `lib/opal/compiler/cli/
  node_download.mjs`: `OPAL_SEA_NODE`, nvm's installs, a previous download, or
  an offered official download (nodejs.org, verified against the published
  SHASUMS256.txt, unpacked atomically into `~/.cache/opal-
  node/<version>-<platform-arch>` - win32's dist name is "win", not
  process.platform). `OPAL_NODE_DOWNLOAD=ask|always|never`, default "ask":
  prompt on a terminal, refuse (exit 69 kept) where nobody can answer - CI
  stays deterministic. Trap: the blob and the embedded binary must come from
  ONE Node.js, so the CLI does not graft a found binary onto the running
  process (a V8-22 snapshot in a V8-26 binary) - it re-runs the whole CLI
  under the found node (`OPAL_SEA_NODE_RERUN=1` guards the loop) and only
  when the run is a standalone program: argv[1] ending in `.mjs` means an
  imported CLI (the spec harness, a library) with no command line to replay,
  which keeps the exit-69 answer. The download is a synchronous child-Node
  fetch - a sleep-loop around an async fetch never completes, Atomics.wait
  blocks the very event loop the sockets need.
- A bundle that links `lib/opal/compiler/cli/exe_compiler.mjs` must not carry
  the string `NODE_SEA_FUSE_fce680ab2cc467b6e072b8b5df1996b2` literally in its
  source: `node --build-sea` scans the payload for that sentinel and refuses
  one that already contains it. exe_compiler assembles it at runtime
  (`"NODE_SEA_" + "FUSE_" + "fce6..."`), mangle-only terser keeps it that way -
  keep the split.
- The exe-bundle tasks minify with terser `{ mangle: true }` only (no
  compress): the bundle builds roughly halve (ruby and bundler 10s -> 5s,
  gem 7.5 -> 3.7s, lsp 4.7 -> 2.7s) for +1-5% bytes on the bundles (+0.1%
  on the 150MB SEA `.exe`). terser's `console.*` removal is a compress
  side-effect, so bundled `console.*` calls (e.g. stdlib/console.rb)
  survive and print in the task-built exes; the CLI's own `--minify` and
  `--compile-to-exe` still compress.
- IRB port: `stdlib/irb.rb` + `stdlib/irb/**` are vendored from ruby/irb
  (v1.18.0 series); `exe/irb` is built like `exe/ruby` (`tasks/irb{,_exe}.mjs`,
  same bundle shape and shared `RuntimeLoader`, `OPAL_PROGRAM = "irb"`).
  The layers: `stdlib/prism.rb` is the Ruby Prism API over the vendored JS
  parser (fixture gate `spec/opal/stdlib/prism`), the eval bridge is the
  `Binding#irb_vars` flag plus the `irb: true` compile inside opal-parser's
  `Kernel#eval` (irb mode pins `self` to `Opal.top`), and `stdlib/reline.rb`
  is the ported stub - tier-2: a raw-mode line editor over the node driver's
  `platform.tty_*` primitives, which also set the `platform.ioctl` marker
  io/console's termios branches gate on (completion menus, C-r search, the
  dialogs and wide-char cursor columns are still missing; the cooked-mode
  reader answers pipes). Traps that
  cost a cycle there: vendored optional libraries (rdoc, debug,
  repl_type_completor, stackprof, ext/readline) need
  `raise LoadError unless defined?(X)` guards where upstream wrote
  `begin require 'x'; rescue LoadError` - the builder resolves literal
  requires at build time and a dynamic require that misses at run time is
  silently skipped; Opal implements `throw`/`catch` as a flagged exception
  that `Opal.rescue` refuses while a matching `catch` tag is on
  `Opal.catch_tags`, so `throw :IRB_EXIT` unwinds through eval_input's
  `rescue Interrupt, Exception` to the outer `catch(:IRB_EXIT)` as CRuby's
  does (no port workaround needed there any more);
  `Proc#parameters` answers `[]` for blocks; and Prism `alias` + `super`
  demands the Visitor's base methods be eager under the *defining* name.
  For the raw reader: node's stdin fd is **non-blocking**, so
  `fs.readSync(0)` raises EAGAIN whenever the user has not typed yet -
  pre-buffered pipe input hides that completely - and the retry loop must
  sleep synchronously (`Atomics.wait`, not a timer, which would reenter the
  Opal queue under the read); the Reline `prompt_proc` contract is chomped
  lines in, an Array of per-line prompts out (index `lines.size - 1`); and
  Opal's `Process.kill(self, :INT)` raises a bare `Interrupt` *without*
  running installed `Signal.trap` handlers, so IRB's SIGINT flows
  (`signal_handle`) need Ruby-level dispatch where the signal would unwind.
- The async pass (`# await: <names>` magic comment, or the compiler option
  `await:`): the poison wraps same-named *call sites* in JS `await`; a block
  that joins passed to a sync iterator (each/map/select/reject/loop, TSort,
  `&:sym`, MSpec's assert_raise) compiles to an async arrow the iterator
  never joins - the body is silently dropped, so rewrite such walks as index
  loops. The detached-Promise failure class: a sync frame calling an async
  def discards its Promise (silent missing work); `__await__`/`.await` joins
  at the boundary, an async def that raises answers a rejection (a Ruby
  rescue inside an async def catches awaited rejections), and an async def
  without any await still answers plain values fine.
- MSpec cannot await, so async-facing specs live as minitest under
  `test/opal` with `# await: *await*` + `require "await"` (the poison joins
  every `.await`, the vendored minitest chains examples through
  `run_one_method(...).await`); read expected rejections through
  begin/rescue in the test body, not assert_raise with an awaiting block
  (dropped async arrow). `test/opal/unsupported_and_bugs.rb` carries the
  retired filters.
- The Firefox BiDi runner (bidi_interface.mjs) kills the session only on
  `log.entryAdded` type "javascript" entries carrying a `stackTrace`:
  Firefox logs CORS-blocked fetches as such entries *without* one, and a
  program that handles the fetch rejection must keep running.
- Keep `# backtick_javascript: true` wherever backticks remain after a JS
  port (open-uri's `Meta#last_modified` still uses `Date.parse(...)`):
  without the comment a backtick body runs through sh at *run* time and the
  test spawns a shell instead of evaluating JS.
- `exe/gem` is `tasks/gem.mjs` (bundle in `tasks/gem/bundle.mjs`, single-file
  executable in `tasks/gem_exe.mjs` and `tasks/sea_exe.mjs`, which both `*_exe`
  tasks share): opal, opal/full, thread and rubygems at boot, opal-parser
  requirable, and its fetches run on `Net::HTTP::Client` over the platform
  seam (`Opal.platform.http_request`) - so the exe fetches with no tree beside
  it and bakes no
  checkout path: every exe is relocatable (pinned by bundle-shape cases
  in `cli.test.mjs`, `ruby_exe.test.mjs` and `bundler_cli.test.mjs`). No
  bundle bakes a path now: `tasks/{ruby,bundler}/bundle.mjs` stamp
  `OPAL_COMPILED_BUNDLE`/`OPAL_PROGRAM` (name-only constants stdlib/bundler
  answers paths with: `SharedHelpers#program_path` is `process.execPath`
  in a single-file executable and node's argv[1] in a node bundle; a
  hosting program names its sibling `bundler` in the same directory),
  and the stdlib sweep means no loader ever needs a tree. Plus
  `OPAL_COMPILER_KEY` (below, for
  compiled trees). The command classes are required eagerly by
  `stdlib/rubygems.rb`, which is also why `Gem::CommandManager` no longer requires
  a command by name: a require path with an interpolation in it still reads as
  static to the builder, which then asks for `rubygems/commands/_command`.
- `exe/bundler` is `tasks/bundler.mjs` (bundle in `tasks/bundler/bundle.mjs`,
  single-file executable in `tasks/bundler_exe.mjs`): the gem bundle's shape
  plus `stdlib/bundler.rb` at boot and `lib/opal/exe/bundler.rb` as the program.
  Thor is not vendored, so `Bundler::CLI` restates every `method_option` in
  per-command tables and a hand-rolled scanner builds the same options hash
  (Opal's Symbol == String makes the String/Symbol key mix the command
  classes read one lookup). Traps found building it: CLI's initialize rebuilds
  the UI in an `ensure`, so `@options` must be set before its parser raises
  InvalidOption or the ensure dies on nil; upstream's `options =
  self.options.dup` in `CLI#install` would hoist a local over the `options`
  reader across the whole method, so the copy keeps its own name; the
  `all_aliases` table maps alias->command, so a canonical name must pass
  through it with `|| name`; and an unported command must skip option
  parsing so it reaches the "Could not find command" answer instead of the
  stray-positional one.
- The Bundler root's singleton `def require(*groups)` shadows every bare
  `require` written *inside* `class << self` - `eval_gemspec`'s
  `require "opal-parser"` became infinite recursion through `Bundler.require`
  once that method existed. Spell in-singleton requires `Kernel.require`
  (upstream itself does this for psych, bundler.rb:637). Same family:
  SharedHelpers' `find_file`/`find_directory` need an explicit trailing
  `nil`, because Opal's `while` ends at undefined and CRuby's returns nil,
  and callers do `find_gemfile.to_s`.
- `Kernel#load` hands the path to `Opal.load`, whose normalize drops the
  leading "/" of absolute paths; the plain node platform loader then misses
  and appends `.rb` (exe/ruby's own loader resolves them fine). Extension-less
  executables - gem `bin_file`s, binstubs - hit this: where the port must
  load an exact file it uses `eval(File.read(f), TOPLEVEL_BINDING, f)`
  (`Gem.activate_and_load_bin_path` and `Bundler::CLI::Exec#kernel_load`
  both do). Kernel.exec has no node shim either (a node process can't exec
  over itself): `bundle exec` emulates it with Kernel#system (sync spawn,
  stdio inherited) + exit($?.exitstatus); Process.spawn/system/trap all
  exist in the node platform.
- Async `Process.spawn` (node platform) runs the command through a *sentinel*
  `/bin/sh` script (`/tmp/opal-spawn-<ppid>-<seq>.{sh,st,pid,err}`,
  node_compatible.js): the EXIT trap writes the child's status to the `.st`
  file, TERM-family traps forward the kill and exit 143, env/chdir are script
  lines; a 300 ms *peek* probe detects exec failures and re-keys the managed
  entry from the sentinel pid to the command's own pid (from the pidfile), so
  `pgrep -P <spawn_pid>` is empty and `Process.kill`/`kill(0,...)` target the
  command. CRuby contract implemented: spawn raises `Errno::ENOENT/EACCES/
  ENOTDIR` after the fact with the *bare* subject (`raise Errno::X, subject` —
  SystemCallError prepends strerror itself, a pre-joined message doubles it),
  always leaves `$?` at exit 127, and reaps the failed child (its later wait
  answers ECHILD) while a fast clean exit stays waitable; a PATH-searched
  non-executable file answers ENOENT with the bare token; `Process.wait2`
  (aliased `waitpid2`) sets `$?`, signal death is WIFSIGNALED (status>128 →
  termsig=st-128); `kill(0, pid)` is a liveness probe raising ESRCH. A
  Worker+SharedArrayBuffer variant was prototyped and rejected: node 22 has
  no `waitpid` seam at all. Trap that cost a cycle: `misc.rb`'s spawn-args
  `args.map!` returned `ag.$inspect()` (upstream `161050904`) — harmless
  under node's naive shell join, corrupting once `shell_join_call` quotes
  words for sh. `Opal.coerce_to_or_nil(str, Opal.String, "to_path")` answers
  nil because String has no `to_path` — a chdir-style coercion chain must fall
  back to `#to_str` on the original object. Dir restore through an unlinked
  directory (CRuby fchdir's a saved DIR*) is unfixable on node path-chdir.
- CRuby's `rb_spawner(..., doRaise)` split lives in the seam: `Kernel#system`
  answers nil (with `$?` at exit 127) for EVERY pre-exec failure (missing
  command, empty command, chdir miss, non-executable file), while
  spawn/backticks/popen raise the Errno — the seam's `no_raise:` opts flag
  makes `process_spawn_opts_and_execute` hand back a synthetic
  `{status: 127, error: null}` instead of raising. `system`'s signature must
  also hand every non-`exception:` keyword back to the seam as the trailing
  options Hash (`**rest` + `argv.push(rest)` — a bare kwarg slot silently
  swallows chdir:/out:/... options). POSIX shell builtins (`POSIX_SH_CMDS`,
  process.c's table) skip `precheck_exec`, and must skip the shell-less
  spawnSync wait path too (`spawn_shell_needed` answers true for them) or
  `system("exit 0")` execs a binary named `exit` and answers 127.
- `Process.kill(sig, own_pid)` models CRuby's Init_signal handlers, not the
  OS: with no `Signal.trap` handler, INT raises Interrupt and
  HUP/QUIT/TERM/ALRM/USR1/USR2 raise SignalException (uncaught they die
  *by* the signal through `Opal.signal_death`'s re-kill — that is what makes
  the wait status `signaled?` with `termsig`); PIPE/SYS/CHLD/CLD/CONT/WINCH
  are dropped, the rest reach the OS. Trap entries carry their DISPOSITION
  (block/ignore/default): IGNORE *and trap(sig, nil)* drop the signal (nil
  installs CRuby 4's do-nothing handler); DEFAULT restores CRuby's OWN
  startup handler — the same path as a fresh state (raise-set etc), NOT the
  OS; and trap answers the previous entry as the Proc, "IGNORE"/"DEFAULT",
  nil (after a nil trap) or "DEFAULT" when nothing was Ruby-trapped. Handing a no-handler self-SIGTERM straight to node instead
  SIGTERM-kills the mspec runner mid-file: the leg prints no `N examples`
  line and its last output is the spawn sentinel's `sh -c ... Killed` lines
  (`exception/signo_spec.rb` is that spec — and the trap(:SIGTERM, "DEFAULT")
  that kill_spec's ensure restores from a fresh trap's answer re-arms it, so
  a wrong DEFAULT disposition kills the runner again from file #1535 on). `SignalException#signm` is an
  alias of #message; `SignalException.new` arity splits per arg shape (the
  name form takes 1 arg, the Integer form 1..2 — the 2nd becomes the message
  verbatim, nil answers the class name), and `Interrupt.new` never validates
  its argument (signo stays SIGINT, no arg answers "Interrupt").
- `stdlib/racc/parser.rb` (the Racc runtime that racc-generated gem parsers
  `require 'racc/parser'` for) was removed from stdlib: such gems must
  `gem install racc` (pure Ruby, found by `find_feature`'s `try_activate`), and
  without it the require raises LoadError. The DCE roots (`_racc_do_parse_rb`,
  `/^_reduce_\d+$/`) and the `targeted_patches` `_reduce_NNN` rewrite stay for
  those gems' generated parsers. Same for the non-standard `Buffer`
  (`stdlib/buffer{,/view,/array}.rb`), which had no users at all.
- The experimental output shapes are not run by the runtime matrix, and two
  of them boot broken on node: `--dce` drops boot-live methods (corelib/main
  dies in `Opal.rescue` reading `undefined.$$is_array`, masked until
  unmasked as `$uncaught_exception`'s `error instanceof Opal.SystemExit`
  TypeError), and `--esm` output answers the same masked crash when *run* as
  an ES module (the spliced runtime JavaScript keeps a raw `require`). The
  `vscode/` extension pins those switches at the argv level only.
- `gem compile` (D7) writes `<gem_dir>/compiled/<full_name>/<digest>/` and
  `BasicSpecification#full_require_paths` prepends that directory when the
  digest matches, so the `.js` wins the directory search (`gem which` shows
  it). The digest hashes the gem's on-disk sources *and* `OPAL_COMPILER_KEY`,
  which both bundles stamp from the one `compilerKey()` in
  `tasks/ruby/bundle.mjs` - if they disagreed, `exe/gem compile` would write a
  tree `exe/ruby` could never find. Editing an installed gem's `.rb` therefore
  invalidates its compiled tree by design and the `.rb` answers again;
  *deleting* the `.rb` makes that require a LoadError, which is the digest
  working, not a loader bug.
- The builder's `--gem NAME`/`-g` and `add_gem_dependency` resolve installed
  gems through `lib/opal/compiler/builder/gem_paths.mjs` (GEM_PATH/GEM_HOME,
  stub gemspecs parsed by regex, compiled digest dirs first). The toolchain
  has no `OPAL_COMPILER_KEY`, so it trusts the compiled tree without the
  digest check. A bundled `.js` ends with a *conditional* `Opal.loaded` mark
  (`processors.mjs`): unconditional marking of module-form JS turned the next
  require into a silent no-op, because `Opal.normalize("./greet.js")` is the
  very name `require 'greet'` asks with.
- A `spec/lib/gems/*.test.mjs` case that runs `exe/gem` and answers its HTTP
  requests from the test process must spawn it asynchronously: `spawnSync`
  blocks the event loop that serves the fixture, the child waits for a response
  that cannot arrive, and the transport's 30s timeout burns minutes
  (`spec/lib/gems/cli.test.mjs` has both runners). Give every run its own cwd,
  and a temporary `HOME`, `GEM_HOME`, `GEM_PATH` and `GEM_SPEC_CACHE`; keep
  `GEM_SOURCES` empty to hold resolution off the network.
- RubyGems' ported code reads `Gem.ruby_version.segments` (a `Gem::Version`,
  not `RUBY_VERSION`) and `Gem.rubygems_version`; `Gem.default_user_install`
  must answer false on Opal, else an install into `GEM_HOME`/`--install-dir`
  is redirected to the user directory. Node has no `flock`, so
  `Gem.open_file_with_lock` is an exclusive-create `<path>.lock` file, stolen
  once older than `Gem::LOCK_TIMEOUT`.
- `Gem::Resolver` *is* the PubGrub source object: it feeds `VersionSolver`
  (`source: self`) and turns decisions into `ActivationRequest`s. A failed
  resolution is `Gem::DependencyResolutionError` whose message is PubGrub's
  explanation; a root dependency nothing provides is the pre-check's
  `Gem::UnsatisfiableDependencyError.new(dep_request, platform_mismatch)` —
  upstream 4.1's shape, which takes a `DependencyRequest` and answers
  `#dependency` and `#errors` rather than an `original` exception. Install the
  resolved set in `Gem::RequestSet#sorted_requests` order — TSort over the
  requests, dependencies first, while `#specs` keeps resolution order. Sorting
  is not optional: `Gem::Installer` refuses a gem whose dependencies are not in
  place yet, and hand-sorting with `Gem::DependencyList#dependency_order` gives
  the reverse (dependents first).
- The install driver: `Gem::DependencyInstaller#install` builds a
  `Gem::RequestSet` over a `Gem::Resolver::InstallerSet`. `RequestSet#resolve`
  hands the set its `remote=`, and `InstallerSet#remote=(true)` widens a
  `:local` domain to `:both` - an offline caller must answer that back with
  `request_set.remote = set.consider_remote?` (upstream's installer does), or
  the lookup walks into the remote seam. `Gem::Cooldown` is not ported, so
  `cooldown` stays nil everywhere and the cooldown filters in `resolver.rb`
  stay inert; `DependencyInstaller#in_background` runs inline because Opal's
  `Process.fork` is not a fork - it hands the block to the Opal system runner.
- `exe/ruby`'s `find_feature` searches the current directory *last*, so an
  integration test that keeps several runs in one temporary directory has to
  give each run its own cwd: a `helper.rb` another test left in the shared cwd
  shadows the installed `helper` gem (as `spec/lib/ruby/ruby_exe.test.mjs`
  does with its per-run `cwd`).
- Opal compiles a Ruby hex-escape literal as UTF-8: `"\xE2\x88\x82".b` ends
  up the *decoded* "∂" tagged BINARY, and Opal `String#==` compares
  characters, not bytes — CRuby's byte-equality specs against such literals
  only pass if the implementation hands out bytes decoded through the
  encoding then tagged (a raw byte-per-char string compares unequal). A
  tagged raw-backed string (from `Opal.set_encoding` on byte chars) answers
  `.bytes` as the char codes; a decoded one re-encodes. StringIO's length
  reads use the decode-then-BINARY-tag shape for exactly this.
- String#bytesplice/#append_as_bytes follow the copy-and-return model: the
  result must be built from *decoded* slices (`String.slice` at walked JS
  indices), never re-rendered from raw bytes — Opal `==` compares
  characters, so `String.fromCharCode(byte)` pieces never equal a decoded
  literal — and `force_encoding` decodes raw-backed content at tagging, so
  a *broken* UTF-8 string cannot be built by joining raw bytes
  (valid_encoding? stays true; the "broken strings" append specs are
  filtered for it). A primitive String is the frozen literal
  (`"hello".freeze` IS `"hello"`), so FrozenError specs on literal
  receivers are unreachable — only a boxed `+"x".freeze` raises, and
  bytesplice/append_as_bytes guard on `self.$$frozen` with CRuby's exact
  message. The class-body `%x{}` near the top of corelib/string.rb holds
  the file-shared JS helpers; `$raise` is NOT auto-bound for raw-JS call
  sites — name it in the file's `# helpers:` line or it dies at run time.
- Reading a binary format with text in it: an Opal String holds characters, a
  stream holds bytes, and none of `force_encoding`, `encode`, `pack('C*')` or
  `unpack('U*')` decodes UTF-8 bytes into characters - they retag or keep one
  character per byte, so "café" reads back as 5 characters. Decode with
  `new TextDecoder('utf-8')` over the bytes (`stdlib/rubygems/safe_marshal/visitors/to_ruby.rb#decode_utf8`).
  A string tagged US-ASCII/BINARY must keep its bytes or "\xff" becomes U+FFFD.
  `Marshal` here has no Time support either: `Time._load` (and `#_dump`) do not
  exist, it reads CRuby's user-defined body as a `time_t` and answers 1970 -
  the reason every "Marshal.load for a Time" example sits in
  `spec/filters/bugs/marshal.rb`, and why the SafeMarshal port reads
  `rb_time_mdump`'s body itself (`ToRuby#time_from_dump`) instead of taking
  upstream's rebuild-and-`Marshal.load` path. `Marshal` is not
  a constant outside `opal/full` (which autoloads it): `require 'corelib/marshal'`.
  A marshalled payload written by CRuby cannot be generated by Opal (Opal dumps
  an object with ivars where CRuby writes a user-defined one), so those payloads
  are committed as fixtures under `spec/opal/gems/fixtures/`.
- Reading a marshal stream by hand: a fixnum encodes NONZERO small values as
  `value + 5` (so 1 is 6, and a negative mirror runs the other way) but
  ZERO is a bare `\x00` byte (`Marshal.dump(0)` is `i\x00`, an empty Hash
  `{\x00`); a `u:`
  body is `length + raw bytes` with no `"` marker after it; and a Time dump is
  two packed little-endian words - read them with division and remainder, never
  `>>`/`&`, which coerce to a signed int32 and lose the high word.
- The `corelib/marshal` model (family closed `e714cf154`, 112 filter lines
  carry the rationale): the write/read buffers are CHAR-indexed end-to-end -
  `write_string` must NOT use bytesize (it breaks round trips); structural
  names (class/ivar/member symbols) intern into the symbol link table
  (`;` + index) but data Symbols never reach it since Opal writes them
  through `write` (Symbol==String - the payload-symbol filter class);
  canonical class names come through
  `Module.instance_method(:name).bind_call(klass)` so a `def self.name`
  override cannot steer the stream, and anonymous heads refuse with
  `Opal.has_permanent_name` (boot.js `$const_set` + corelib/module.rb);
  primitive Strings - raw or boxed by `Opal.str` - CANNOT carry instance
  variables: `instance_variable_set` silently no-ops and
  `instance_variables` answers `[]` (every String-ivar marshal spec line is
  filtered for this).
- A marshalled index carries `Gem::Version` and `Gem::Platform` *objects*
  (`gem generate_index` dumps them), and `Gem::NameTuple.new` does not coerce:
  a fixture that dumps the plain strings builds fine and only blows up later in
  `s.version.prerelease?`. `SafeMarshal` reads both classes, so dump the real
  ones in specs.
- Marshal's String encoding ivar (the encoding family close): CRuby's
  w_encoding prefixes any String whose tag is neither ASCII-8BIT nor dummy
  with TYPE_IVAR ('I') and merges one synthetic ivar into the ivar section
  under ONE count, first: symbol `E` answering `F` (US-ASCII) or `T`
  (UTF-8), or symbol `encoding` answering a `"NAME"` String - the body's
  own TYPE_STRING byte is written by w_encoding, not by write_string - and
  the `E`/`encoding` symbols ride the symlink table (`;\x00` on repeats).
  The reader maps them to `force_encoding` (never an ivar, never a box) and
  must apply them ONLY to Strings: Regexp streams also carry the ivar
  (`IC:*\x06Regexp/\x00\x00\x06:\x06EF`) and stay filtered.
  `Marshal.dump(obj, port_or_limit, line_length)`: an Integer 2nd arg is the
  depth limit (raise 'exceed depth limit', nil/negative never binds; the
  depth counts nested `write` calls and must decrement on siblings, so the
  guard wraps write_entry in begin/ensure), and a non-IO port answers the
  GetWriteIO TypeError 'instance of IO needed'. Float dump bodies are the
  shortest round-trip form, JavaScript's own `String(f)` (1e-5,
  98743561239011; `-0.0` needs '-0' - JS String drops the sign); whole-valued
  Floats are Integer primitives and still dump as 'l+ bignum' (the pair-pin
  filter class), and CRuby's `StringSubclass.new` is ASCII-8BIT tagged
  (String.new is empty+BINARY), so its plain `C:` dump expectation is the
  String.new-tag model gap.
- The 'locale' encoding trio: seed `Encoding.aliases` with
  `{'locale' => locale_charmap}`, `name_list` answers 'locale', and
  `Encoding.find` case-folds the special names external/filesystem/locale/
  internal; CRuby also keeps the alias name on the encoding it names
  (#names), and the aliases getter runs during corelib boot (register
  seeds it) - `opal/runtime/string.rb` pre-seeds `Opal.encodings["UTF-8"]`
  with a bare `{name, names}` POJO, so the names-join must skip objects
  without `$$class`. Alias encodings are ONE registration
  (`register 'IBM775', aliases: ['CP775']` - one class, both constants,
  names canonical-first), never a second class beside the original.
- CRuby's Integer#to_s (every base) and the whole-valued tail of
  Number#to_s answer US-ASCII tagged Strings: stamp `Opal.str(s, US_ASCII)`
  guarded by `Opal.Encoding && ...`, since these bodies run before the
  Encoding class lands at boot.
- An empty `**kwargs` forwarded to a method with an optional *positional*
  arrives as that positional (an object, not nothing): `Zlib::GzipWriter.wrap`
  forwarding to `new(io, level = ...)` handed it the empty Hash, which then
  reached node:zlib as the compression level. Guard with
  `kwargs.empty? ? new(*args) : new(*args, **kwargs)`.
- A `# opal_runtime_mode: true` file must end with a top-level expression
  *outside* its `module ::Opal` block (the `::Opal` idiom in
  `opal/runtime/*.rb`): if the file's top level is a lone module node, the
  module-body `return` wraps the whole spliced body - `return` + newline is
  a bare JS return by ASI and every def/assignment in the file goes silently
  dead (typeof Opal.load_parser answered undefined; the module marked
  loaded, its function never run).
- An x-string cannot sit in assignment position, in either direction:
  `x = %x{ var t = 1; t }` splices the body into an expression (`(self.b = var t
  = 1; t)` - SyntaxError), and a statement x-string under a memoized `begin`
  splices `try {...}` between commas. Keep the x-string in statement position and
  read the value back with a single-expression backtick:
  `%x{ window._x = build() }` then `` `window._x` `` (that shape is
  `stdlib/zlib.rb`'s gunzip, for one).
- `String#*` must re-tag its result `Opal.str(result, self.$encoding())`
  (an untagged answer re-reads ASCII-8BIT characters as UTF-8 -
  `[0xCF].pack*2` answers [195,143,195,143]).
- An x-string body is *raw JavaScript source*: backslashes pass through
  untouched, so a JS regex literal inside takes one backslash (`/:(\d+)$/`)
  - writing `\\d` in the Ruby file yields the JS regex `/\\d/`, which
  matches a literal backslash and silently never fires. JS *string*
  escapes are the opposite: they must already be doubled in the body
  (`c === "\\"` is a JS source escape, correct as written).
- A statement-`if` guard whose assignment RHS starts with interpolation and
  whose condition is an x-string (`line = #{count} - 1 if \`#{line} >=
  #{count}\``) silently swallows the *next statement* into that line: a
  multiple assignment after it compiled as `line = [recv.$a(), (b = ...)]`
  with LHS names turned into method calls - no error, wrong code. Reorder
  or rephrase the guard (a plain RHS like `line = 0` does not trigger it).
- `stdlib/uri/rfc3986_parser.rb`: upstream's `\g<seg>*+` is a *subexpression
  call* - the star applies to the whole re-expansion - so the relative-ref
  `path_absolute` is `/SEG*`, which is what makes `URI.parse("/")` parse. With a
  `+` there, `uri.merge("/")` raises InvalidURIError, and that is exactly what
  `Gem::Source#enforce_trailing_slash` merges for a source given without a
  trailing slash (ruby/spec parses no lone slash, so nothing covers it:
  `spec/opal/stdlib/uri/parse_relative_ref_spec.rb` does).
- `stdlib/prism.rb` is the Ruby Prism API over the vendored JS parser
  (`require 'opal/parser/index.mjs'`, `Opal.esm["opal/parser/index"]`) -
  the parse/lex layer of the IRB port. Its parity gate is
  `spec/opal/stdlib/prism/*` with fixtures from the *prism 1.9.0 gem*
  (regenerate with `ruby tasks/prism/gen_prism_fixtures.rb`, CRuby needed).
  The JS parser now ports **prism 2.1.0**, whose node-type and location-field
  names differ from 1.9 (MissingNode became ErrorRecoveryNode, plus seven
  renamed `_loc` fields); since IRB 1.18 and the 1.9 fixtures are pinned to
  the old API, `stdlib/prism.rb` carries a compat table `$prism_api_renames`
  that maps each 2.1 pojo back to the 1.9 shape inside `Node.wrap_node`
  (`api_pojo`): the `type` rename plus field renames, applied only when a
  rename hits (always copying then, because `stdlib/irb/color.rb` walks the
  raw 2.1 pojo). Dropping the layer means regenerating shim + fixtures
  together from a 2.1 prism gem. The reference WASM `@ruby/prism` is likewise
  **2.1.0** now (`spec/lib/parser/support/ref-envelope.mjs`), so fixture
  node/field expectations track 2.1, not 1.9. Traps that cost
  a cycle: the parser reports UTF-16 code-unit offsets while C Prism
  reports UTF-8 bytes - columns are byte-based on both sides, so compute
  them with a JS `code.slice(from, to)` + `bytesize`, never `code[a...b]`
  (Opal indexes characters: a surrogate pair shifts it by one); both
  implementations only report `invalid_yield` at top level when NO scope
  was pushed, so generator and specs pin every case with `scopes: [[]]`;
  and the prism.js lint bundle embeds the parser, so it lives in the
  eslint override alongside opal-parser/opal-builder. The WASM is the
  *released* 2.1.0 while preview1's vendored prism is unreleased work
  past that tag: when an AST mismatch vs the WASM is one preview1's
  source clearly intends (extra recovery nodes, void-value warnings),
  it is reference skew to pin with a comment, not a port gap - the
  C-harness below settles which side is right (preview1's prism
  *crashes* on some fuzzer inputs the released 2.1.0 handles: it
  segfaults on `t next&&do end&=` and heap-corrupts on `x = begin
  return; rescue; return; else return end` - the WASM wins there).
  Error fixtures whose expected text changed at 4.1 split by version
  directory (`spec/lib/fixtures/parser_errors/3.3-4.0/` and `4.1/`);
  a 4.1 re-pin regenerates itself: `errorsFormat(stripCarets(oldText),
  env.errors, env.offsets)` from `rawEnvelope(source, { version })` is
  the fixture text byte-for-byte.
- To probe preview1's (or 4.0.9's) real C parser directly - the ground
  truth the port must match - link a tiny `ptest.c` against the vendored
  `.o` files: `gcc ptest.c shims.c -I<RUBY>/gems/src/prism/include
  -I<RUBY>/prism $(ls <RUBY>/prism/*.o | grep -v 'extension.o\|api_node.o')`,
  where `shims.c` supplies malloc-based `ruby_xmalloc/xcalloc/xfree/...`.
  `extension.o`/`api_node.o` pull in the whole `rb_*` runtime, so exclude
  them. preview1 uses the arena API (`pm_arena_new()`,
  `pm_parser_init(arena, &parser, src, len, NULL)`); the complete
  `pm_parser_t`/`pm_diagnostic_t` structs live in the *internal* headers
  (`prism/internal/parser.h`, `.../diagnostic.h`), not the public ones, and
  there is no `pm_node_destroy` in the arena build - just leak the arena in
  a throwaway probe (freeing it aborts). For a full AST dump (to compare
  preview1 against the WASM reference on any snippet) also call
  `pm_prettyprint(pm_buffer_new(), &parser, node)` - `pm_buffer_t` is
  internal in 2.x (`prism/internal/buffer.h`), use `pm_buffer_new`, skip
  the free. The preview1 tree is labeled 1.9.0
  (`prism/version.h`, gemspec) but carries the 2.x line: ErrorRecoveryNode,
  arena API, new `regexp.c` - trust the diff, not the version number.
- `spec/opal/gems/support/http_fixture.rb` restarts its Worker when a call adds
  a route, and a restart means a new port: a spec that registers routes inside
  an example invalidates every port captured earlier in the file. Put all the
  routes of a file in its `before :all` and read the port it returns.
- MSpec in `spec/opal`: expect `-> { }.should raise_error(X)` (space, not
  `.should.raise`); `start_with` and `be_truthy` matchers do not exist there;
  a predicate that answers an object (`Gem::SourceList#include?` finds and
  returns) needs a `.nil?` assertion; a `def` written directly inside a
  `describe` block lands on the per-example receiver's SINGLETON (the bare
  call works but `self.class.instance_method` raises NameError) - specs that
  reflect on methods (`instance_method`, `#parameters`) need an explicit
  class at the file top instead.
- Opal has `Symbol = String` (`opal/corelib/string.rb`, at the end), so
  `Symbol === x` and `x.is_a?(Symbol)` are true of *every* String and a Symbol
  cannot be told from one at run time. Upstream Ruby that branches on a Symbol
  argument needs a shape test instead: `Gem::Command#add_option` reads a leading
  dash to tell an option flag from the option-group name it also accepts first.
- optparse registers its `Officious` switches (`--help`, `--version`) on every
  parser: `--help` prints that parser's own banner and exits, `--version` aborts
  with "<program>: version unknown" when the parser has no version, and an
  unknown option is shifted off the argv *before* `InvalidOption` is raised, so a
  scan that rescues ParseError silently eats it. That is why `Gem::ConfigFile`
  reads its few options with a hand loop (upstream 4.1 does the same) instead of
  with a parser: `gem --version` and `gem --frobnicate` belong to
  `Gem::CommandManager`, which never sees them otherwise.
- `Dir.glob(pattern, base: nil)` ignores the nil and searches the current
  directory (CRuby raises TypeError), so a nil directory handed to
  `Gem::Util.glob_files_in_dir` reads whatever gemspec sits in the cwd. Keep
  `Gem.default_specifications_dir` a real path - upstream's, under
  `Gem.default_dir` - rather than nil, which is what `Gem::Specification
  .default_stubs` assumes.
- `Kernel#eval` raises RuntimeError "You need to provision opal-parser yourself
  in this environment" unless opal-parser is loaded, so a ported body that evals
  has to `require "opal-parser"` (as `Specification.load` and
  `Installer#ensure_loadable_spec` do). That require is static, so any bundle
  compiling those files carries the whole parser and compiler whether it wants
  them or not: `exe/gem` is 2.2MB, the size of `exe/ruby`, because a `.gemspec`
  is Ruby source.
- Reading a gem from a real source reaches code the fixtures never touch, and the
  failures are Opal's, not the port's: `tr!` and `String#<<` raise
  NotImplementedError at run time, and they sat in `SpecFetcher`'s name
  suggestion and in `Gem::YAMLSerializer`'s folded plain scalars (a real
  `metadata.gz` wraps a long summary onto the next line). A bundle's stack
  frames are byte offsets, so reproduce with `node exe/drill <probe.rb>` running
  `Gem::DependencyInstaller.new(domain: :both).install("thread_safe")` — that
  answers a Ruby backtrace.
- An installed gemspec is stub format here (`# stub:` header, no `files:`),
  because upstream writes it through `to_ruby_for_cache` and `for_cache` nils
  `files` — CRuby's `specifications/*.gemspec` look the same. `gem spec`
  answering `files: []` is not a port bug.
- `Time.iso8601`/`Time.xmlschema` (the parse class methods, and the `httpdate`
  and `rfc2822` ones still missing) are core in CRuby and absent in Opal; the
  port added them to `stdlib/time.rb`, where the instance formatters already
  live. `Time.utc`/`gm`/`local`'s seventh argument is microseconds and must be
  read with `typeof usec === 'number'`: the C-style call
  `Time.utc(1,15,20,1,1,2000,:ignored,:ignored,:ignored,:ignored)` puts junk
  there, and `Number(:ignored)` turns the whole Date into NaN.
- `Kernel#sleep` (corelib/kernel.rb) follows CRuby's rb_time_interval: Numbers
  and Rationals convert directly, any other object goes through `divmod(1)` and
  sleeps quotient+remainder (a bad divmod answer is the TypeError "can't convert
  X into time interval"), and the negative message is 'time interval must not be
  negative'. NEVER make `sleep(nil)`/bare `sleep` block forever: Opal's
  `Process.fork` runs the block *in-process*, and fork blocks in
  spec/ruby/core/process/{wait,status/wait}_spec contain a bare `sleep` - an
  endless `Atomics.wait` hangs the whole mspec_ruby leg. `sleep_atomics`
  (opal/runtime/platform_support.js) must not `Math.round` its ms argument:
  fractional ms resolve to microseconds, so `sleep(0.0001)` actually sleeps
  (the nanosecond-precision spec pins that; rounding made it a 0-ms wait).
- A compact-index fixture's *versions* line is `name v1,v2 <md5-of-info-file>`
  - one checksum per gem name covering the whole info file. The source's
  listing walks the versions line, not the info lines: a versions line naming
  only `0.1.0` hides the second version of a two-version info file, which is
  what makes `gem update` answer "Nothing to update" against a fixture meant
  to have one.
- A compiled bundle carries no file tree next to its code, so
  `lib/bundler/templates/{Executable,Executable.standalone,Gemfile}` cannot be
  read at run time: they are embedded as strings (installer.rb, cli/init.rb).
  This stdlib's ERB carries only `ERB::Util.h`, no `#result`, so the binstub
  generator fills the `<%= %>` holes with gsub - non-greedy `/<%= .*? %>/`,
  the greedy one swallows both holes on the `load Gem.bin_path(...)` line.
  The generated shebang reads `opal` because stdlib/rbconfig names the
  interpreter that; run a binstub through `exe/ruby`, not straight.
- `stdlib/bundler/fetcher.rb` reads `Bundler.settings` at require time, so files
  loaded while the root is still being defined (`source/rubygems.rb`) must not
  require it - `require_relative "fetcher"` belongs at first use instead
  (the autoload shape upstream leans on).
- The bundler CLI scanner registers command-table switches before the global
  ones and keeps the first (`switches[s] ||= name`): Thor's precedence of
  method_options over class_options, without which the global `-r` (retry)
  hijacks `add -r` (require).
- A gem can fail for a reason outside the port: Opal compiles some Ruby regexp
  literals (`'\)'` escapes under the `/u` flag, as in addressable) into a JS
  expression JavaScript rejects, so `require 'addressable/uri'` dies in the
  loader while `require 'public_suffix'` from the same install works.
- `opal/runtime/regexp_transpiler.mjs` is a *compile-time* dependency:
  `compileStaticRegexp` bakes its answer into literals, and `tasks/ruby/bundle.mjs`'s
  `compilerKey()` now digests `opal/runtime` along with `lib/opal/{compiler,parser}`
  so a transpiler edit invalidates `~/.cache/opal-ruby` and the gems'
  `compiled/` digest trees. Before that it did not: a rack 3.1 lint.rb probe
  kept failing on `[\000-\037]` from a pre-octal-fix cache entry while the
  tree compiled it fine (`OPAL_CACHE_DISABLE=1` or a key bump proves it).
- Regexp name plumbing (corelib + transpiler traps, each found by a rack
  probe): `Regexp#named_captures` numbers a named group among ALL capture
  groups (rack's `(?:(:(?<port>\d+)))?` - the unnamed one shifts port to 5),
  and its scanner must not use `=~`: it runs through `MatchData#[]` on a
  name, and a `=~` miss answers `$~` nil over there, which turned
  `Regexp.last_match(uncoercible)`'s TypeError into nil (test with a frozen
  char-list `include?`). Onigmo allows one group name twice where JS
  rejects it: the transpiler renames later definitions `name_<n>` (only the
  definitions - `\k<`/`\g<` keep the name, which stays the first) and
  `MatchData#named_captures` answers the group of that name that captured,
  last when several did. `\g<name>` re-expands the *pattern*, so
  `/(?<d>\d)\g<d>/` matches "56" while `\k<d>` needs "55" - write specs
  against CRuby, not intuition. Literal specs (`/(?<a>x)/`-style) exercise
  the runtime `$regexp` assembler, not compile-time literals: the compiler
  routes `/\(\?[(<>#]|[*+?]\+|\\G/` patterns to it (nodes/regexp.mjs).
- Regexp.new/compile substrate: `validateRegexp` in
  `opal/runtime/regexp_transpiler.mjs` answers Onigmo's RegexpError messages
  ('unmatched close parenthesis', 'invalid Unicode list', 'target of repeat
  operator is not specified', ...) and both factories call it -
  `Opal.validate_regexp` in corelib `Regexp.new`, and `Opal.regexp` for
  interpolated literals; statically compiled literals bypass validation (the
  compile path is unchanged). `fixLetterEscapes` drops backslashes Onigmo
  reads as the plain letter but JS-u rejects (`\N`); its KEPT_LETTER_ESCAPES
  set must carry every escape a later pass reads - dropping lowercase `h`
  turned `\h` into a literal h and broke the URI parser and every
  `#<Klass:0x\h+>` inspect regex (23 spurious matrix names, one fix each).
  An unexpanded `\g<` after `expandSubexpressions` must never reach the
  engine: the no-u retry in `Opal.build_engine` reads `\g` as a plain letter,
  so both factories raise RegexpError 'never ending recursion: /…/' when the
  transform leaves one. Subclass support: the factory builds the engine with
  `Reflect.construct(RegExp, [src, fl], self.$$constructor || self)` (the
  bridged prototype identity gives the right `$$class`), then sets
  `$$initializing` and calls `$initialize` down the chain - `Regexp#initialize`
  cannot refill JS construction-time slots, so base init steps aside on that
  flag, answers TypeError 'already initialized regexp' on a second send, and
  `$deny_frozen_access` first. The verbose-mode ignorecase warning reads
  `$gvars.VERBOSE` (no `$` in the key), and the shown source's encoding tag
  goes through `Regexp.regexp_source_encoding` *lazily*: the factory runs at
  boot from the `runtime/regexp_anchors.rb` class body, before the Encoding
  class lands. try_convert's message follows ruby/spec's "can't convert X
  into Regexp (X#to_regexp gives Y)" - CRuby 4.0.9 says "to", but mspec's
  `raise_consistent_error` checks the message on non-CRuby engines only.
- Refiling filter files against a PATTERN run: never match spec names through
  shell double quotes - names carrying `\\u{}`/`\\xHH` get mangled and lines
  are silently dropped (match with `grep -F -f` off a names file). Drop a line
  only when its example ran unfiltered and passed: names outside the
  PATTERN'd directory never appear in that run's log and their lines must be
  kept untouched.
- Method/Proc#parameters metadata (`$$parameters`) is emitted **only under
  the `-A` arity-check flag** (def.mjs gates it), and nothing else in the
  runtime reads it: without -A `Proc#parameters` answers `[]` and
  `Method#parameters` dies on undefined (mspec always compiles with -A, so
  drill probes never see the difference). Anonymous `*`/`**`/`&` carry the
  compiler's internal `$fwd_rest`/`$fwd_kwrest`/`$fwd_block` names, which
  leak into the metadata unless parametersCode maps them to CRuby's `:*`
  `:**` `:&` (String values '*','**','&' under Symbol≡String); `def m(...)`
  also reports the *implicit* `**` (the fwdAll marker on the restarg adds
  the entry). The implicit `it` (ItParametersNode) is reported WITHOUT a
  name under 4.0 ([[:opt]]/[[:req]]) - the `hidden` flag; explicit `|it|`
  keeps its name, and numbered parameters keep `:_1`. In
  `parameters(lambda:)`, an explicit `lambda: nil` must test `=== nil`
  (Opal nil is JS-truthy), and a nameless `['req']` converts to a nameless
  `['opt']`, never `['opt', nil]`. When re-appending filter lines to a
  filter file, insert them inside the `opal_filter ... end` block - after
  the `end` they are a NoMethodError at filter load (cost a cycle).
- Exception#full_message passes non-String `#detailed_message` answers
  through `String()` (Kernel#String: to_str else to_s), and an exception
  that answers nil or has no `#detailed_message` at all (undef on its
  singleton) gets the default through
  `::Exception.instance_method(:detailed_message).bind_call(self, **kwargs)`
  as a super-less fallback. `#detailed_message` itself raises the
  ArgumentError 'expected true or false as highlight: <inspect>' for
  non-bool/non-nil highlight. `order: :bottom` must reverse
  newline-preserving lines: a `split("\n").reverse.join("\n")` round trip
  drops the trailing newline and the `lines[-1]` specs then end without
  one (re-add the final `+ "\n"`).
- `tasks/performance.mjs <ref>` can FAIL on identical code: parser totals
  swung +0.94% to +8.26% and compiler totals -1.95% to +7.54% between runs
  of the same trees on an idle box (the parser suite is byte-identical for
  most diffs). Bound a suspected regression instead: import both versions
  of a changed pure-JS compile-time module into one node process over the
  corpus literals (the transpiler's gap-10 passes costed 0.015 ms over 16
  literals), and run `benchmark/parser/bench_compiler.mjs tmp/performance/
  corpus` in separate processes per tree, swapping the base file in with
  `git checkout <ref> -- <file>`, keeping the min per stage. The `all file
  total` FAIL is one line: its `glob` case (`Dir.glob` on a two-entry dir)
  is bimodal at ~1.0/1.5 ms in the full bench - GC pressure from the
  preceding cases; ~62 us run alone - and either tree can sample either
  mode, so that one line moves the whole family past the 5% gate.
- The codesize task's `opal/full` bundle must be entered as `require "opal"`
  plus `require "opal/full"`: `opal/opal/full.rb` is only the extra-corelib
  layer and requires neither the runtime nor mini, so a standalone entry
  measures just the patch layer (a byte-identical full bundle hid a 57 kB
  dev growth in the mini-bundled `opal/runtime/regexp_transpiler.mjs`).
- Ruby 4 suite work: `spec/support/guard_platform.rb` (a repo file, editable)
  models an LP64 target - `POINTER_SIZE = RbConfig::SIZEOF["void*"] * 8` (64) -
  because `platform_is pointer_size: 64` gates whole spec blocks (bignum bits,
  Integer shifts, pack formats). Flipping it surfaces *new failing examples*:
  those are guard activations, not regressions - triage by name-diffing the
  failure inventory of two full runs (`sed 's/\x1b\[[0-9;]*m//g' LOG | grep -E
  "^  [0-9]+\. " | sed 's/^  [0-9]*\. //' | sort`).
- `ruby_version_is ""..."4.0"`-guarded spec examples never register under Four, so
  the filter lines that guarded them sit silently stale; a *missing* name in a run
  log is not evidence a family works. Removing filters can also *reveal* a missing
  method the old lines hid (that is how `CGI.escapeElement` appeared "new" in
  full19: unguarded spec, filtered at HEAD since it never existed). To refile a
  filter file, delete it and re-run the family PATTERN: the failures that return
  are exactly the lines to keep. Also: Node 22's V8 accepts possessive
  quantifiers (`[^<>]*+`) but rejects atomic groups (`(?>...)`, V8 13+); when
  porting Onigmo patterns, open the group when the repetition cannot backtrack
  anyway (mutually exclusive alternatives, optional tail).
- `Array#pack`/`String#unpack` follow CRuby's cursor model (validated against
  CRuby probes): pack's `'@*'` sends the output cursor back to 0, bare `'@'`
  counts 1, `'X'` past the start raises 'X outside of string'; unpack's `'@'`
  indexes absolutely from the String start even with `offset:` and implicitly
  counts 0, `'X*'` moves back by the remaining length. Result tagging: pack
  answers binary unless every directive is in {U,u,M,m}, then US-ASCII (UTF-8
  only when a U appeared); unpack tags B/b/H/h US-ASCII, m0 is the strict
  base64 form (ArgumentError 'invalid base64'), handlers receive `(chunk, count)`;
  pack('U') answers CRuby's extended UTF-8 (5/6-byte heads) for 0x110000..0x7FFFFFFF.
  The remaining j/J/q/Q/l/L byte-diff failures are the 2**53 class: spec literals
  past 2**53 round to doubles at parse (the writers are byte-exact - filter them).
- Base64 has TWO decoder shapes and they must not be unified (source encoding
  decides): `String#unpack("m"/"m0")` answers RAW one-character-per-byte
  (corelib/string/unpack.rb carries its own decoder - its spec files are
  binary-encoded source, where hex-escape literals keep byte values), while
  the stdlib/base64.rb decoders run the bytes through a well-formed-only
  UTF-8 pre-decode (overlong, surrogate, past-U+10FFFF and broken sequences
  leave their bytes as single characters, matching the parser's decoding of
  UTF-8-sourced literals) before the BINARY tag. m0's validation is the RFC
  group regex PLUS CRuby's canonical-padding rule - the bits of the final
  data character no output byte consumed must be zero ('+/==' raises,
  'MQ==' answers). `Base64.urlsafe_encode64` takes `padding:` as a keyword;
  a positional pass-through there silently did nothing (Random#urlsafe_base64
  shipped that bug), and corelib files using `::Base64` must `require 'base64'`
  themselves - unpack.rb no longer does.
- `Integer#<<`/`#>>` must not splice JS `<<`/`>>`: JS takes the shift width
  modulo 32, so `1 << 31` answered -2147483648 (and poisoned String#[] length
  guards). Multiply / `Math.floor(n / 2**k)` instead; ruby/spec's contract for
  non-CRuby engines (limit 2**32): a non-zero left shift that wide raises
  RangeError 'shift width too big', a right shift that wide answers 0/-1.
- `Rational#**` (corelib/rational.rb): an exponent at or beyond 2**63 (CRuby's
  "Bignum") must raise ArgumentError 'exponent is too large' unless the base is
  0 or ±1 - let through, `@num**other` reaches the Integer-to-Rational
  conversion and recurses to a stack overflow. Opal's numbers are JS doubles, so
  `-1.0 IS -1` and `Integer === -1.0` is true: CRuby raises ZeroDivisionError
  for `Rational(0) ** -1` but answers Infinity for `** -1.0`, and no Opal
  implementation can tell them - the negative-zero-base shape must answer
  INFINITY (the pin that reaches it is the Float one), and CRuby's
  ZeroDivisionError names stay filtered in both filter files. `bignum_value(1)`
  (2**63+1) rounds to the even double 2**63 too, so the Rational(-1) odd-parity
  name stays filtered.
- `Opal.coerce_to`'s fast path answers whatever `to_str`/`to_int` returns
  without validating it (the "raises a TypeError if #to_str does not return a
  String" specs hit this) - corelib readers check `typeof`/`$$is_string`
  themselves, and `str && str.$$is_string` is a JS falsy trap: '' skips the check.
- Opal's Time is JS Date-based: epochs past ~8.64e12 s answer a NaN year
  (`Time.at(2**44)`), so the far-future `File.utime`/`lutime` specs are
  unfixable; `File.lutime` needs utime's nil -> `Time.now` guard before node's
  lutimes rejects nil.
- Opal makes Kernel's methods public, so `print puts readline readlines gets putc`
  appear in `Delegator.public_api`, and `DelegateClass(File)` subtracts that list:
  a delegator class like Tempfile must re-delegate those by hand or `t.puts`
  becomes `Kernel#puts` ($stdout), `t.readline` becomes `Kernel#readline` (STDIN,
  answers nil). stdlib/tmpdir.rb requires `corelib/string/unpack` for its
  `unpack1("L")` naming (opal/full loads unpack otherwise only in full builds).
  An mspec "NotImplementedError: String#<< not supported" on a `should.raise(...)`
  example is often mspec's own failure-message formatting dying: the real mismatch
  (e.g. Symbol≡String making CRuby's conversion TypeError unraisable) hides behind it.
- Assignment evaluation order (family closed be89d9bf3): CRuby evaluates
  each assignment target's receiver, index arguments and constant-path
  parent exactly once, left to right, BEFORE the RHS. The
  operator_assignment transform caches non-pure receivers/args into
  `$logical_op_recvr_tmp_N`/`$binary_op_recvr_tmp_N` (a splat ALWAYS
  caches - its #to_a is part of the single evaluation even for a pure
  lvar - and the temp holds the built Array, both call sites re-splat it;
  KeywordHash/ForwardingArguments args are excluded because a temp would
  strip their call-site flags). masgn emits a hoisted prelude before its
  RHS temp. Traps: a `*nil` RHS arrives as ArrayNode [SplatNode(nil)],
  not a bare SplatNode (CRuby 4.0 converts it to [] with NO method call);
  a ConstantPathNode target parent can be nil (`::C ||=`); ConstantReadNode
  counts as pure (CRuby 4 fires no const_missing for op-assign bases); and
  `Opal.const_set` (boot.js) must guard a non-module cref with the Ruby
  TypeError '... is not a class/module' - a primitive String base
  otherwise dies in JS *after* the value evaluated. Six
  compiler_rewrites.json pairs pinned the old re-evaluating desugaring
  and were dropped; Opal warns nowhere on constant re-assignment, so the
  two 'already initialized constant' &&=/op= warning names stay filtered.
- Implicit parameters vs Binding (family closed 182ef14c1): CRuby keeps
  it/_1.._9 in the frame but OFF the local-variable table —
  binding.local_variables hides them; local_variable_get/set/defined?
  raise NameError 'numbered parameter \'_1\' is not a local variable'
  for _N, while :it reads as undefined (get raises the normal not-found
  NameError, defined? false) and local_variable_set(:it) is ACCEPTED and
  must not rebind the it-param. The compiler marks those descriptors
  implicitParam and passes Binding.$new a hidden-locals chain (an inner
  block's binding hides the enclosing block's implicit params too); trap:
  the inline-args builder args.mjs `node()` rebuilds each descriptor with
  only {name, argName} and drops any extra descriptor field silently.
  An explicit `|it|` param stays a normal visible local — the split must
  be a compile-time marker, never a name regex at run time.
 - The defined? method protocol (family closed 624e280bf): when the slot
  is missing, `defined?(recv.name)` asks `recv.respond_to?(:respond_to_missing?,
  true)` (ONE argument when respond_to? has the deprecated 1-param
  signature, warning then — gated on `Warning[:deprecated] === true`,
  default off in CRuby 4.0.9 and Opal) and then `respond_to_missing?(name,
  false)`; the helper is `Opal.defined_respond_to_p` (opal/runtime/method.rb)
  and must send the arity the signature declares (under -A a 2-arg send to
  a 1-param respond_to? raises ArgumentError; read `$$parameters`, fall back
  to fn.length without -A). CRuby labels a plain receiver "Klass#" and a
  singleton one "#<Object:0x...>."; its "respond_to? is defined here"
  second line carries a definition-site stamp we only have under
  --enable-source-location, so it goes out bare (mspec's complain matches
  the signature text). Compiler traps in nodes/defined.mjs: the protocol is
  consulted ONLY when the slot is absent (a `||` chain runs the warning
  beside a live slot and lets the helper's false poison the chain); a
  stub slot answers falsy with no protocol at all; argument conditions need
  `$truthy(...)` (AND-ing raw values makes `defined?(a[0] = 1)` nil because
  JS `0 &&` is falsy); CallWriteNode/IndexWriteNode are no default case —
  compile them as `name=`/`[]=` sends; and the call code compileDefinedSend
  returns is the EXTRACTED slot: a bare `tmp()` in the strict-mode compiled
  module arrives with `this === undefined`, so every evaluated defined?
  receiver-call (`defined?(R1.new.tap)`) died in the try/catch as "not
  defined" — it must be `tmp.call(recvValueTmp)`. That accident kept the
  protected-method spec passing; its true answer is the visibility gap
  (no model), filtered like the private line.
 - The for-expression scope family (closed full105): the for-rewriter's
   LocalVariableAssigns walk must stop at BLOCK_SCOPES = BlockNode AND
   LambdaNode (`-> { }` parses as a LambdaNode in Prism 1.9 - stopping at
   BlockNode alone leaves the lambda names leaking) - CRuby for-leaks
   chain through nested for bodies only; blocks start new scopes. And the
   eval bridge: usingEval() must NOT gate on scope.isTop() - a bare name
   that is a caller local resolves at ANY depth of the eval'd program
   (eval closes over the caller frame; the for rewrite puts the body in
   an each-block, which is how `for ofor&.target in m` inside eval died);
   isVariableLike (no receiver/args/block) is what keeps Process.pid-style
   sends. Probe eval'd shapes by compiling directly:
   new Compiler(src, { eval: true, scope_variables: [...] }).compile() -
   both options are needed (isEval gates the scope_variables wiring), and
   bare names in the output are JS-closure reads, exactly how the bridge
   works at run time.
 - The keyword-argument family (**nil + nil-splat, closed full103): Opal's
   call convention delivers trailing kwargs as a plain positional Hash, so a
   `**nil` def could not tell `m(a: 1)` from `m({a: 1})` — the fix flags the
   keyword FORM at the call site: KeywordHashNode arguments compile through
   `$hash_new_kw`/`$hash_new2_kw` (HashNode `kwmarked`), kwsplats through
   `$mark_kwargs` (it DUPLICATES before flagging — flagging a user Hash
   breaks a later positional call with "no keywords accepted"), and
   ArityCheckNode emits the `arguments[last].$$is_kwargs` guard for
   kwnilarg defs/blocks BEFORE the $ac/$block_ac call (CRuby names the
   keyword error over the arity one), gated independent of -A and excluded
   from the body SHORTCUTS (`compileBodyOrShortcut` must bail for kwnilarg).
   `Opal.kwsplat` is Ruby 3.4's ** expansion: nil (literal OR dynamic) →
   empty Map before to_hash; `{**h}`/`m(**h)` with h nil answer {}/{}; a
   literal `**{}` in a call is dropped at compile time (CRuby counts no
   argument — a dynamic empty hash still passes one, positionally, as
   `mkw(**{})` shows: CRuby binds x = {}). The mark_kwargs copy also fixed
   CRuby's two "makes a copy" pins. mspec_opal's puts_spec once wrote to a
   bare `IO.new(123, 'w')`, which assumed fd 123 was free — an earlier
   spec's pipe landing on it made io_open's mode check answer EINVAL, and
   adding or reordering ANY spec/opal file reshuffles that (it now takes
   its own `IO.pipe` pair).
 - The Module#attr + frozen-primitives family (closed full107, 16 filter
   lines): `attr`/`attr_reader`/`attr_writer` answer CRuby's array of
   defined names (attr_accessor interleaves reader,writer per name — and
   it is now plain Ruby `attr_reader(...).zip(attr_writer(...)).flatten`,
   which works because attr_* return real Arrays), and every name goes
   through the file's `ensure_symbol_or_string` helper (CRuby's two
   messages: "X is not a symbol nor a string" / "can't convert X to
   String (X#to_str gives Y)" — note Opal names the class `Number` there,
   the bridging model gap). That helper's fast path must test
   `typeof name === 'string'` FIRST: a string primitive has no
   `$$is_string` until corelib/string installs the bridge, so a
   `$$is_string`-only test makes corelib's own boot-time `attr_reader`
   reach for the String constant and die in const_missing — masked at
   boot by `$uncaught_exception`'s own `e instanceof Opal.SystemExit`
   crash ("Right-hand side of 'instanceof' is not an object"), which is
   how a boot failure presents; to see the real error, sed the built
   bundle's `if (error instanceof Opal.SystemExit)` line to print the raw
   error first. Same family: `Opal.deny_frozen_access`
   (opal/runtime/freeze.rb) now treats JS primitives as the frozen
   values CRuby says they are — `typeof obj === 'boolean' ||
   typeof obj === 'number'` — because a primitive carries no `$$frozen`
   flag, and without this `true.instance_variable_set` / an attr writer
   defined on TrueClass died with the raw JS TypeError ("Cannot create
   property...") that escapes every Ruby rescue. Its message needs
   `Number.isInteger` to answer Integer/Float (Opal primitives report the
   bridged Number class, and the pins say "can't modify frozen Integer:
   1") and `obj === Opal.nil` to render "nil" (there is no `$$is_nil`
   flag). String primitives stay able to "carry" nothing silently — the
   Symbol≡String model gap means `:sym.instance_variable_set` cannot
   raise while mutable-string ivar specs stay filtered, so do not add
   strings to that guard.
 - The Refinement API family (closed full108, 5 matrix names + 2 filter
   lines): CRuby's `Module#include`/`#prepend` and `Object#extend` refuse a
   refinement with TypeError ('Cannot include refinement' / 'Cannot prepend
   refinement' / 'Cannot extend object with refinement') BEFORE
   append_features/prepend_features/extend_object run, and
   `Refinement#include`/`#prepend` are removed entry points answering
   'Refinement#include has been removed'. Refinement instances carry
   `$$is_refinement` (set on `$$prototype` from the class body - the `$$`
   prefix keeps it out of the ivar and method walks); the guards sit in the
   three public loops in corelib/module.rb and corelib/kernel.rb#extend.
   Letting those through is a CONTAMINATION source, not merely a wrong
   message: `module/include_spec.rb` includes a refinement into
   `ModuleSpecs::Basic`, which then surfaces in `Module#included_modules`
   and `ancestors` names from OTHER spec files, so those names shuffle in
   and out of the inventory. Ruby 4.0 renamed `Refinement#refined_class` to
   `#target` (the old name must not respond at all); the internal JS
   property keeps the old spelling because `Module#refinements` and
   `Refinement#inspect` read it. What gates the 14 `Refinement#import_methods`
   lines and the `using`/`used_refinements` cluster: Opal activates a
   refinement only through `using`, while CRuby also activates it lexically
   inside the `refine` block - `refine String do; def foo_bar; end; p
   "x".foo_bar; end` answers NoMethodError in Opal (a two-line drill probe
   shows it), and every import_methods spec asserts inside that block.
 - The block-autosplat-with-keywords family (closed full106, 12 filter
   lines + 2 unfiltered names): CRuby's rule is that a block/lambda with
   keyword parameters NEVER autosplats a yielded Array, a positional
   tail Hash NEVER becomes keywords, and the positional arity counts
   POSITIONAL slots only. The compiler stamps `$$expand_pos` (positional
   slot count) in the iter's blockopts — yield1_expanding/yieldX must
   expand on that, not JS `length` (kwargs slots inflate `length`);
   `yield k: 1` kwmarks its trailing KeywordHashNode with `$$is_kwargs`,
   and that kwmark belongs in callArguments/yield.mjs — a `yield`
   compiles through callArguments, NOT expandArguments. Blocks use the
   flag-aware soft helpers `extract_kwargs_soft`/`ensure_kwargs_soft`
   (opal/runtime/hash.rb): a positional Hash landing in a kwargs slot is
   IGNORED, never CRuby's "expected kwargs" raise; required block kwargs
   raise through `OpalCheckRequiredKwargs` with CRuby's one-error naming
   ALL missing in def order ("missing keywords: :b, :c"). The old HARD
   `$ensure_kwargs` raise had been MASKING positional arity errors
   (`lambda { |**| }.(1)` must ArgumentError and answered it only by
   accident), so arity must come first: maxArity = args+optargs+postargs
   and the tail Hash leaves `$arity` under a FLAG ASYMMETRY —
   lambdas/blocks subtract it only when flagged `$$is_kwargs` (CRuby
   rejects a positional tail Hash for them), plain DEFS subtract any Hash
   tail (`$$is_hash`) because corelib's own JS bridges call e.g.
   `File.new(path, mode, perm, opts)` with their **opts Hash
   positionally — keying defs on `$$is_kwargs` turned those bridges into
   "wrong number of arguments (given 4, expected -2)" and took down all
   14 END_spec examples (a -2 expected in that message is a legal
   arity-with-kwargs encoding, not a bug). spec/opal/core/block_kwargs_spec.rb
   pins the semantics; "empty kwargs treated as if not passed" stays
   filtered (the kwsplat-empty-tail gap).
 - The ruby2_keywords family (closed full121): `$$is_kwargs` doubles as the
   "keywords Hash" marker - `Hash.ruby2_keywords_hash?` answers it, every
   kwargs call site flags its (copied) trailing Hash, and every *splat CALL
   site copies-and-unflags a flagged tail: the SplatNode handler in
   call.mjs emits `Opal.to_a_r2k`. There is no marked-body prologue and no
   Opal.send hook - CRuby's pins (`single(marked)` passes the flagged Hash
   through, `mark(**last)` copies it) fail any model that copies at the
   receiver or at definition-binding time instead. `yield *args` compiles
   through `OpalYieldSplat` (plain `$to_a`): a block's kwargs binding reads
   the flag that survived the yield, and stripping it there made
   `m1(str: "bar", &blk)` answer the default in test/opal/test_keyword.rb's
   TestKeywordArguments#test_block. Opal's `$$parameters` spells post-required
   params `req`/`opt` after the `rest` (no `post` type) - the
   ruby2_keywords shape guard (Opal.ruby2_keywords_shape) checks for any
   binding after the splat. A Proc/lambda literal's `$$p` is Opal.nil
   (JS-TRUTHY) - body selection must test `$$p == null || $$p === nil`.
   `Kernel#private_methods`/`#protected_methods` were unsupported.rb stubs
   answering []: the real walk (Opal.receiver_visibility_methods) reads the
   per-module mark tables along the receiver's singleton chain through
   resolve_visibility, and the CRuby all=false shape scans only the
   singleton's own + the class' own tables (included/prepended marks stay
   out). The main singletons' `public`/`private` were no-op stubs too: they
   must redirect to ::Object, else `eval "public :x", TOPLEVEL_BINDING`
   silently changes nothing.
 - The class-definition TypeError family (closed full101, 5 names): the
   compiler stamps every class/module/constant write with a file-level temp
   `$lf$` (base.mjs `fileLocVar`, one string literal per file — per-site
   `['file', line]` literals cost +1.35% generated bytes, the temp +0.74%,
   inside the codesize gate) plus the literal line. Shape trap that cost a
   cycle: `$const_set(cref, name, value, file, line)` takes file and line
   SEPARATELY, while `Opal.klass`/`Opal.module` hand the stamp over as one
   `loc` array — feeding the array into the `file` slot made every
   "previous definition of X was here" line read
   "path.rb,N:undefined: previous definition". The compiler's
   `$klass_def`/`$module_def` call shape must always pass the body +
   parent_nesting slots (`null, null` for empty bodies, `, null` when the
   body never reads `$nesting`) so the stamp keeps its position. CRuby
   probes that pinned the guards: `class obj::Foo`/`module obj::Foo` raise
   "<inspect> is not a class/module" (inspect, not to_s); `class << "str"`
   is ALLOWED (only frozen primitives answer "can't define singleton", and
   a frozen Object is fine); the singleton-class superclass message is
   "can't make subclass of singleton class". To bound a codegen size delta
   without the codesize task's checkout dance, compile every
   corelib/runtime/stdlib .rb with the Compiler and sum the bytes
   (tmp/csize.mjs), swapping the changed nodes files with
   `git show HEAD:<file>`.
- The BigDecimal family (stdlib/bigdecimal.rb over the vendored bignumber.js
  2.1.4): an interpolated constructor inside an x-string,
  `new #{BigNumber}(x)`, compiles to `new $$('BigNumber')(x)` and JS takes
  the first parens as the `new` arguments — the class is then called as a
  plain function ("BigNumber() constructor call without new"); bind it
  first (`var BN = #{BigNumber}; new BN(x)`). bignumber.js stores its
  coefficient in base-1e14 CHUNKS: `c.join('')` is garbage — read the
  significant-digit string from `toFixed()` and take `sd()` digits, and
  remember `bn.e` is already the first significant digit's exponent.
  CRuby 4's BigDecimal#sign range: 0 NaN, ±1 signed zero, ±2 finite,
  ±3 infinite (the SIGN_* constants already matched); every Double
  operand (constructor, arithmetic, comparison) converts through the
  shortest round-trip decimal TRUNCATED (round DOWN) at 16 significant
  digits (BDH floatBn is the one bridge); `BigDecimal.new` is really
  gone (undef_method on the singleton). Model gap pins stay filtered:
  Opal float primitives report class Number and whole-valued floats
  report Integer, so the `coerce`-produces-Float class pins fail,
  Rational#coerce's "given a Float" vs "given an Integer" arms cannot both
  be satisfied (1.0 IS 1 as a JS number), and bignumber's RANGE caps
  exponents at 1e9, so `BigDecimal('1e2000000000').exponent` answers 0
  where MRI says 2000000001. BigMath.log rides the atanh series with
  square-root argument reduction under a raised DECIMAL_PLACES config
  (v2.1.4 has no ln; div honors it globally; bound the squarings and the
  exp() exponent horizon FIRST or `BigDecimal('2')**BigDecimal('1e30')`
  squares into millions of digits). MRI division precision is
  max(MRI-prec(x), MRI-prec(y), 16)+16 with prec = max(sd, e+1)
  (prec("2E55") is 56) — divide_spec's 34-digit answer pins it, and the
  +16 guard is what keeps `divmod == (a/b).floor`; answer that quotient
  with ONE BigInt divmod of the mantissa digits at three guard digits
  (a zero remainder settles the exact short return) — bignumber's decimal
  long division costs ~4x the whole `a/b` call at these precisions. The
  Kernel#BigDecimal scanner keeps a fast path (one plain-decimal regex
  straight into new BigNumber) and reads NaN/Infinity namedness from a
  `$BDH.scan_named` scratch flag, not a second regex; MRI quirk: one
  trailing underscore parses on a plain integer mantissa only ("12_" is
  12, "1.2_"/"1e2_" raise). bignumber `cmp()` answers JS null for NaN
  pairs — guard `r === null` at Ruby level, and remember a bare value at
  a mid-method `if`-branch tail is not a return: the fall-through re-cmp
  with a null operand died inside the vendored core.
- Module visibility reporting (the module_function family): `Opal.defn`
  reads body-scope state on the defining module (`$$private_toggle`,
  `$$protected_toggle`, `$$module_function`) and marks names into per-module
  `$$private_names`/`$$protected_names` (own lists, `Object.hasOwn`);
  `initialize` is implicitly private; an alias under the module_function
  state gets the private instance copy but NO module copy. The state is
  body-scope: `klass_def`/`module_def` (runtime class.rb/module.rb) and
  corelib `module_eval`/`module_exec` save/reset/restore it around the body.
  The trap that cost a cycle: a static `module_eval "def x"` never reaches
  the corelib method at all — the compiler's `call_specials.mjs` inline
  special form compiles `$compile` + JS eval — so the wrappers live THERE
  too: eval saves/restores the toggles WITHOUT reset (CRuby's visibility is
  per-frame: set-before reaches the eval'd def, set-inside never escapes),
  module_eval/class_eval reset+restore. `Module#private/#public/#protected`
  mark on the OWNING entry via `visibility_owner` — an ancestor walk that
  must test own properties (`$$prototype[id]` reads through the iclass
  chain and answers the includer, breaking "does not clone method from the
  ancestor"). `private/protected_instance_methods` hide a name the receiver
  undefined: Class and Refinement `undef_method` the include hooks
  (append_features/...), and the stub entry stops `slot_reachable` before
  Module's entry — same mask keeps `undef module_function` off Class's
  lists. respond_to?/dispatch still never consult the lists (no
  enforcement model).
  Related: `Method/UnboundMethod#parameters` must answer `$$parameters ||
  []` — the metadata only exists under `-A`, and stdlib/fileutils'
  OPT_TABLE walk (`instance_method(name).parameters.map!`) crashed every
  exe bundle boot without the fallback.
- Kernel visibility reporting (the ~50 "Kernel#x is a private method" /
  "Kernel.x is a public method" family, closed full116/117): CRuby's named
  `public/private/protected :name` on R resolves the method CRuby-style
  (`Opal.resolve_visibility` walks `ancestors()`: the first table with a
  mark list wins, otherwise the first own non-stub proto entry; a stub
  entry answers null and stops the walk; dummy protos redirect to
  `$$define_methods_on`), flips the mark in place at R's own table, and
  clones the method into R's table ONLY when the visibility actually
  changes; public clones ride in `$$public_names` so
  `public_methods(false)` lists them. `Opal.defn` un-marks the
  priv/prot/pub tables of the defining module on redefinition (a stale
  private mark otherwise survives a later public redefinition) and
  re-applies `Opal.Kernel.$$pin_names[jsid]` (recorded by
  `Opal.kernel_function`), else corelib's re-openers silently make
  Kernel function methods public. Singleton-class bodies now
  save/reset/restore the three toggles (SingletonClassNode in
  nodes/module.mjs) — `class << self; private def x` used to leak the
  toggle into the enclosing body.
  `instance_methods`/`own_instance_methods` exclude private-resolving
  names, and `public_instance_methods` became a real method (the
  unsupported.rb alias had to go — that file loads last).
- The privacy/visibility family close (reporting faithful; the DISPATCH
  enforcement stays the deliberate Opal gap - the 18 surviving filter lines
  all need it): the named visibility commands resolve through
  `Opal.resolve_visibility(mod, jsid, start_at_mod = true)` - CRuby's
  `rb_export_method` searches from RCLASS_ORIGIN, so a class' OWN def wins
  over a module prepended to it, and a Module receiver falls back to Object
  (Object contains Kernel). The commands' CLONE of an inherited name is not
  a function copy: CRuby installs a ZSUPER, so Opal uses an alias-shaped
  live trampoline (`$$alias_of` snapshot + `$$vis_clone = [mod, jsid]`,
  body re-resolved by `Opal.visibility_clone_body`) - a later redefinition
  at the home is seen through the clone (ChildPrivateMethodMadePublic),
  `Method#super_method` skips entries whose resolved body equals the
  current method's (the InheritedMethods pins answer the GRANDPARENT, past
  clone and home), and the clone must mirror `$$source_location`.
  Toplevel `def` marks private at the def site (`Opal.defs` on
  `obj === Opal.top` unless `Opal.Object.$$private_toggle === false`); a
  bare toplevel `public`/`private` flips that toggle, and
  `Opal.load_normalized` save/reset/restores Object's three toggles around
  every required file body - CRuby file frames leak nothing, and
  `spec/ruby/language/fixtures/def.rb`'s file-level `private` had been
  poisoning every later file's define_method in an mspec process.
  private_constant/public_constant: per-module `$$private_constants` marks
  + `const_cache_version++`; the gate fires on QUALIFIED reads only -
  `Opal.const_get_qualified(..., skip_private)` via the never-cached
  `Opal.const_priv_hit` marker, `Opal.klass_def`/`module_def` take a
  compiler-emitted 8th `qualified` arg (ConstantPathNode form only, a bare
  name never checks - the `X is not a class` TypeError path), the `::X`
  form goes through the name==null shortpath; bare reads, const_get/
  const_defined?, assignment and in-scope defined? stay open (probed). The
  NameError `private constant OWNER::NAME referenced` names the marked
  entry's OWNER in message, e.receiver AND e.name (a privately-inherited
  name read through a child names the defining class, not the read base);
  `Opal.constants()` excludes marked names. `Marshal::WriteBuffer#write`
  must probe `respond_to?(:marshal_dump, true)` - Rational's marshal
  protocol methods are private, as in CRuby (private_constant also needed
  `name` validation from `Opal.const_name!` only - a hand-rolled
  CONST_NAME_REGEXP check reached the `Opal::CONST_NAME_REGEXP` const read
  inside runtime-mode files and broke boot).
- `Opal.kernel_function`'s `Kernel.<name>` singleton must be a CALL-TIME
  FORWARDER, not a snapshot copy: lib/opal/compiler/cli/program.mjs boots
  a trailing `::Kernel.exit` (compiled file `(exit)`) and stdlib/await.rb
  replaces `Kernel#exit` with its async version AFTER corelib boot — a
  snapshot copies the pre-await method and hijacks the shutdown chain,
  and the minitest legs then die SILENTLY (exit 1, no report; bisect with
  a HEAD worktree + a `KF_ONLY` name filter inside kernel_function, not
  exception tracing). The forwarder resolves `Opal.Kernel.$$prototype[id]`
  per call, transfers `$$p` (Opal's block-pass-by-slot property) to the
  body before apply, mirrors `$$parameters`/`$$arity`/`$$original_name`/
  `$$source_name` from the instance slot (the arity pins
  `Kernel.method(:warn).arity < 0` need the copied `$$arity` — compiled
  defs carry it only under `-A`), and when the instance slot is an alias
  installs a `$$alias_of` getter (`Object.defineProperty`, found through
  an `Object.getOwnPropertyNames(proto)` identity search — `for-in` misses
  accessor slots) returning `Opal.Kernel[oldid]`, so `resolve_method_body`
  unwraps both singleton Methods to one body and
  `Kernel.method(:fail) == Kernel.method(:raise)` holds.
- The warnings cluster (full118-120): a flip-flop literal side is CRuby's
  no-argument form — Prism keeps the IntegerNode in the FlipFlopNode and the
  semantics are `$gvars["."] == lit` on both sides (the plain-truthiness
  miscompile kept the flip-flop permanently on). Verbose-level parse warnings
  forward through the `verbose_warnings` compiler option behind a TYPE
  whitelist (`duplicated_when_clause`): Prism's verbose set is wider than
  CRuby's -w set and forwarding everything made the -W2-only
  `unused_local_variable` warning regress the shadowing spec.
  `Module#alias_method`'s "discarding old NAME" warning fires iff the
  discarded own method's `$$original_name` differs from the aliased
  method's. deprecate_constant warns through all three lookup paths in
  runtime/const.rb plus `const_remove` (bug #20900). The `:strict_unused_block`
  gate per CRuby 4.0.9 probes is "verbose OR category true": the READOUT
  answers false even under $VERBOSE=true and `= false` disables nothing —
  the "can be disabled" spec passes on the per-(call-site, definition) dedup
  table. Its -A-gated stamps: def `$$ub=[name,file,line]` (scan skips nested
  defs, exempts initialize, and bare `super` is a ForwardingSuperNode in this
  Prism), block-opts `$$cl=[file,line]`, check in Opal.send NOT send2, label
  bare for object singletons / K#m / K.m. Note mspec's spec files execute
  from the build-required Opal.modules (Kernel.load reuses them), so the
  leg's -A flag reaches every spec def.
- Ruby 4.1's two `rb_add_alias` deprecations live in `Opal.alias`
  (opal/runtime/method.rb) — both the `alias` keyword (AliasMethodNode →
  `$alias`) and `Module#alias_method` reach it. The GATE: both warnings
  come from `rb_warn_scheduled_deprecation(unconditional, removal, ...)`,
  which below the `unconditional` version takes the
  `rb_warn_deprecated_to_remove` arm — gated on `deprecation_warning_enabled()`
  = `$VERBOSE != nil AND Warning[:deprecated]` — NOT on `$VERBOSE == true`,
  and mspec's `mspec/utils/warnings.rb` turns the CATEGORY on at startup
  while the complain matcher only drops `$VERBOSE` to FALSE (not nil), so
  the two pinned prepend complain examples fire in the matrix. Opal's
  Kernel#warn keeps the VERBOSE-nil half, so the runtime side checks only
  `Opal.Warning['$[]']('deprecated') === true` and writes 'warning: ...'
  through `Opal.Kernel.$warn` (Kernel#warn adds no prefix without uplevel:).
  The *fallback to Object* warning fires in the module branch when the
  chain walk misses and Object answers (BasicObject methods like `!` count).
  The *prepended module* warning needs the OWN prepend segment only: walk
  the JS proto chain from `obj.$$prototype` — only when it is a `$$dummy`
  (a non-dummy prototype carries no own prepend entries) — stopping at
  `$$define_methods_on` (the target's own methods); a module prepended to
  an ANCESTOR is SILENT (probed, CRuby scans RCLASS_SUPER(target) up to
  the definition window) and `$$included` iclasses are silent; the holder
  iclass's `$$module` names the message's module.
- The constant-reassignment warning (family close): `$const_set` warns
  "already initialized constant OWNER::NAME" (location from its own
  file/line stamp, "previous definition of NAME was here" from the
  earlier `$$const_locs` entry) when `$VERBOSE` is NOT nil - false still
  warns, only nil silences - and skips it when the entry was only an
  autoload placeholder. The class/module keyword paths pass a 6th
  `no_warn` arg (klass_def/module_def): CRuby raises "X is not a
  class/module" there with a *previous-definition note*, never a
  warning, and a reopen never re-enters $const_set. Module#const_set is
  compiler-stamped, so `Struct.new('Person')` re-definitions warn from
  the corelib/struct.rb site (CRuby's wording there is "redefining
  constant", specs match /constant/). `Module#const_added` fires on
  EVERY set including re-definitions (CRuby probe) - the `new_const`
  guard there was wrong. Deprecated-gvar warnings must carry the
  "warning: " prefix (Warning.warn writes verbatim; Kernel#warn's
  prefix logic lives in Kernel). Their once-per-call-site dedup key
  JOINS stack frames 2..5: SpiderMonkey frames lack the corelib file
  name and a fixed frame index collides call sites, which made the
  predefined_spec $-0/$/$; warnings shuffle-dependent on the firefox
  leg only - same reason `$gvar_ignore_effect` keys on a frame window.
- If an agent discovers information that required significant setup time, condense
  the result into a short bullet in this file so later agents can skip the same
  work.
- In user-facing documents (`docs/`, `README.md`, `HACKING.md`,
  `CONTRIBUTING.md`, the examples' READMEs) name a task by its npm
  script - `npm test`, `npm run build-up`, `npm run codesize -- <ref>` -
  never a `node tasks/*.mjs` command line; arguments go after `--`. Only
  point at a `tasks/*.mjs` path to identify the file itself, and give a
  task a package.json script before citing it as a command.
- Write commit messages in the `subsystem: summary` form so changes are easy to
  track.
- New features or bugfixes should come with tests. For parser, compiler,
  builder or CLI changes add specs under `spec/lib/{parser,compiler}`; for
  the command exes under their suite's directory (`spec/lib/{drill,gems,ruby,irb,lsp,up}`);
  for runtime or stdlib consult the ruby/spec suite first and add new specs under
  `spec/opal` if needed.
- See `HACKING.md` and `CONTRIBUTING.md` for more detailed guides on
  collaborating on Opal.
- Do not commit changes to external submodules such as `spec/ruby` or
  `spec/mspec`. Instead add new files under `spec/opal` so they remain within
  the `opal` namespace.
- In a spec/corelib file WITHOUT the `# backtick_javascript: true` magic
  comment a backtick body compiles to a *shell command* (the `sh -c`
  syntax errors from the compile read like flaky test output); and never
  insert that magic comment ABOVE a `# encoding: binary` line — the
  encoding directive only counts on line 1 and moving it retags every
  byte-escape literal in the file (it silently broke two
  spec/opal/core/marshal dump expectations). Before debugging
  order-dependent pass/fail flips in an mspec leg, wipe
  `~/.cache/opal-js`: a stale pre-edit corelib entry did exactly that.
- `Regexp#dup/#clone` (the 4.1 frozen model): a Regexp's pattern slots
  are JS construction-time internals, so Kernel#dup's
  allocate-then-refill can never copy one (it answered `/(?:)/` forever,
  invisible because the pinned ruby/spec has no Regexp dup specs).
  `Opal.regexp_copy` (opal/runtime/regexp.rb) rebuilds the engine with
  the receiver's `$$class` as new.target; Regexp#dup stays unfrozen,
  #clone carries `$$frozen` and accepts `freeze: false`. Freeze itself
  is the `$$frozen` flag + a pre-declared `$$g` own property — never a
  JS seal (the gsub family drives lastIndex on the pattern object).
- mspec's raise-matcher message ("no exception was raised (X was
  returned)") describes the matcher's `@result`, not the failing source
  line: in a two-assertion example it blamed the first line while the
  second one was the one that didn't raise — split or annotate
  assertions before bisecting.
- The extension's version policy (M7): `vscode/package.json`'s `version` is
  the CORE of `OPAL_VERSION` (`3.2.0dev` → `3.2.0`), enforced by
  `checkVersion` in `tasks/vscode.mjs` (which now imports
  `opal/corelib/version.mjs` and runs its gate only under a direct run -
  `vscode/test/packaging.test.mjs` imports it). The Marketplace accepts only
  `major.minor.patch` and refuses a pre-release sharing a number with a
  release, so a `dev` engine line packages as a **pre-release** of the core
  (`--pre-release`, what `vscode/CHANGELOG.md` and the README say).
- Publishing (`tasks/vscode/publish.mjs`, CI `.github/workflows/vscode.yml`
  on tag `vscode-v*` / dispatch / daily): pure plan helpers
  (`publishPlan`: skip when a store already carries the version, refuse a
  lower one) over live store reads - Marketplace
  `POST /_apis/public/gallery/extensionquery` (flags 2, `versions[0]`) and
  `open-vsx.org/api/<ns>/<name>` (404 until published). Global Azure DevOps
  PATs were retired 2026-12-01: publish with `vsce publish --oidc`
  (`permissions: id-token: write`; vsce 4 has NO `--org` flag - the GitHub
  OIDC token, audience `marketplace.visualstudio.com`, is exchanged for a
  publisher credential), Open VSX needs `OVSX_PAT`. The VSIX's vendor
  payloads deflate to 11.35 MB with **zero** cross-file saving (gzip's 32KB
  window); xz sees ~43% shared - the single-bundle decision of VS CODE.md §16.
- The M7 editor leg (`vscode/test/editor.test.mjs` + `test/integration/
  suite.cjs`): @vscode/test-electron **3** renamed `runTest` to `runTests`;
  VS Code 1.149 runs fully **without Xvfb** under
  `--ozone-platform=headless --disable-gpu --no-sandbox` with a fresh
  `--user-data-dir` (that fresh profile is what makes the first-run notice
  testable); pass `cachePath` or test-electron parks ~1 GB of VS Code in a
  `.vscode-test/` under the *cwd* (the repo root). `vscode.commands.
  executeCommand("vscode.executeCodeActionProvider", uri, range, kind)`
  wants the CodeActionKind *string* - a context object answers "Invalid
  argument 'kind'". `activate()` returns the extension's read-only API
  (`serverReady()`, `lastNotice()`, ...); the suite asserts through it.
  `build.yml` runs it as the `vscode-extension` matrix entry (a `setup:`
  combo field runs `npm install --prefix vscode` + assemble-only first).
- `docs/LSP.md` is the as-built language-server spec and KEEPS the deleted
  root `LSP.md`'s section numbering (§0-§13) - 12+ comments in
  `lib/opal/language-server/`, `tasks/lsp*` and `spec/lib/lsp` cite
  `docs/LSP.md §2/§5/§9 P7/§10.6/§13`; the full original plan is
  `git show '2df68e512^:LSP.md'`. License hygiene shipped the texts at
  `vendored-minitest/LICENSE` (minitest 5.5.1's MIT text lives in the
  published gem's `README.txt`, not the upstream repo),
  `stdlib/bigdecimal/LICENSE.md` and the VSIX's `NOTICE.md`.
