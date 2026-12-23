# AGENTS Instructions

This file explains how automation and human contributors should work in this
repository. Follow the steps below to set up the project, run tests and keep the
codebase healthy.

Opal needs only Node.js (22 or later), git and npm; no Ruby.


## Setup
- Run `npm run setup` once after cloning to install the git submodules and
  the npm packages, then build the `exe/*` bundles and executables. The
  `.exe` steps need a Node.js 26 carrying the SEA fuse: it is resolved from
  `OPAL_SEA_NODE`, an nvm install, a previous download or an offered
  official download, and the task exits 69 where no such Node.js is found
  and nobody can be asked. The official linux Node.js builds need
  `libatomic` installed (`dnf install libatomic`), or a downloaded one
  starts with "error while loading shared libraries: libatomic.so.1".

## Directory overview
- `lib/opal/` holds the toolchain, written in JavaScript (`.mjs`):
  - `lib/opal/parser/` is Opal's built-in Ruby parser: a JS port of Prism
    2.1.0. See `docs/parser.md`.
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
- `vscode/` is the VS Code extension (plain JS): `client/` (activation, the
  LSP + DAP wiring and the Test Explorer) driving a `vendor/` payload of the
  built `exe/*` (gitignored, assembled by `npm run build-vscode` after
  `npm run build`).
- `docs/` provides documentation for contributors and users.
- `tasks/` holds the development scripts (`tasks/*.mjs`, run with `node`).

## Running tests
- `node tasks/test.mjs` (or `npm test`) runs every suite - the Node.js
  specs, the MSpec legs and the Minitest legs; ensure it passes before
  committing:
  - `parser`: the parser specs (`spec/lib/parser/*.test.mjs`, about 8,500 cases)
  - `compiler`: the compiler, builder and CLI specs (`spec/lib/compiler`)
  - `drill`: the exe/drill specs (`spec/lib/drill`)
  - `ruby`: the exe/ruby integration specs (`spec/lib/ruby`)
  - `irb`: the exe/irb session specs (`spec/lib/irb`)
  - `lsp`: the language-server specs and the stdio parity suite (`spec/lib/lsp`)
  - `up`: the exe/up server-command specs (`spec/lib/up`)
  - `gems`: the exe/gem and exe/bundler CLI specs (`spec/lib/gems`)
  - `vscode`: the extension's node --test specs (`vscode/test`)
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
  the parser, the compiler, drill and language server, the JS specs and tool
  scripts (`spec/lib`, `tasks`, `vscode/`), then builds the corelib and stdlib
  and lints the result.
- After editing `lib/opal/parser/parts/*.mjs`, regenerate `parser.mjs` with
  `node tasks/parser/assemble.mjs` (`node tasks/build-parser.mjs
  runs all three parser generators, from the vendored
  `lib/opal/parser/prism-2.1.0.config.yml`; the npm scripts are
  `parser-assemble`, `parser-gen-converter`, `parser-gen-field-order` and
  `build-parser`).
- The Ruby code style is described by `.rubocop.yml`; checking it needs a Ruby
  with `rubocop` and `rubocop-performance` (optional).

## Notes
- The `exe/opal`, `exe/drill`, `exe/ruby`, `exe/gem`, `exe/bundler`, `exe/irb`,
  `exe/lsp`, `exe/up` and `exe/opal-bundle` bundles are generated build
  outputs: gitignored, never committed, produced by `npm run build` (which
  `npm run setup` runs). Changes to `lib/` only reach an exe after rebuilding
  the exes that carry the changed source (`node tasks/{ruby,gem,bundler,drill,lsp,irb,up}.mjs`).
  The exe bundles embed the Ruby sources of `opal/` and `stdlib/` in a
  compressed payload, so corelib/stdlib edits need a rebuild before a probe
  run through an exe sees them (`exe/opal --no-cache` also skips the
  `~/.cache/opal-js` FileCache, which has served stale corelib before).
- `tmp/` is gitignored scratch space: some of it is created by the tasks
  (`tmp/performance`, `tmp/codesize`, `tmp/lint`, `tmp/coverage`); anything
  else is a leftover of past sessions - don't depend on it.
- Tests depend on initialized submodules (`spec/mspec`, `spec/ruby`);
  `node tasks/git-submodule-fast-install.mjs` (`npm run
  git-submodule-fast-install`) fetches them as archives.
- The compiler fixtures' expected `.js` are generated from the committed
  `.rb` inputs by `node tasks/compiler/update_fixtures.mjs` (`npm run
  compiler-gen-fixtures`) and are gitignored; review the regenerated diff
  before relying on it.
- The list of MSpec files is in `spec/selection/common` (with per-platform
  additions/exclusions in `spec/selection/<platform>` - chrome, edge,
  firefox, node, quickjs, safari - `!` lines exclude) and
  filters live in `spec/filters` (`npm run format-filters` sorts them, `npm run
  remove-filters` removes ones piped in on stdin from an inverted run). To
  find stale filters after a fix, run `SUITE=ruby INVERT_RUNNING_MODE=true
  node tasks/test.mjs mspec_ruby` and read its `Expected N examples to
  fail:` section. Never combine `INVERT_RUNNING_MODE` with `PATTERN`, and
  never run two mspec_ruby legs at once (they share `tmp/mspec_nodejs.rb`).
- The browser runners find the system browser in `PATH` (`chromium`,
  `google-chrome-stable`, `firefox`); `GOOGLE_CHROME_BINARY` /
  `MOZILLA_FIREFOX_BINARY` point them elsewhere. As root the Chrome runner
  needs `CHROME_OPTS=--no-sandbox`. A stray Firefox on the runner port (9333)
  later fails with "Maximum number of active sessions" - kill it.
- `-R bun` runs the Opal suites on Bun (the `bun` in `PATH`, or `BUN_EXE`;
  `BUN_OPTS` adds its flags). A bun leg inherits node's spec selection and
  platform filters, and bun-only filters go in `spec/filters/platform/bun`.
  Bun ignores `NODE_PATH` but resolves unfindable npm requires from its
  global install cache, so the runner passes `--no-install`
  (`BUN_OPTS=--install` restores Bun's default). The floor is Bun 1.5
  (MIN_BUN_VERSION, checked where `bunExecutable()` probes `--version`):
  an older Bun is refused with its version, not run with - the runner
  exits 72, `--compile-to-exe bun` prefers offering the (newer) download,
  exit 69, and Bun-hosted test tasks exit 69.
- `--compile-to-exe bun` finds its Bun with `BUN_EXE`, the `bun` in PATH or
  the Bun hosting the CLI; when none answers it offers the official GitHub
  release (SHASUMS256-verified) into `~/.cache/opal-bun` (`OPAL_BUN_CACHE`),
  under the `OPAL_BUN_DOWNLOAD=ask|always|never` policy - the same model as
  the SEA path's Node.js download (`OPAL_NODE_DOWNLOAD`), exit 69 when
  nobody can be asked.
- The tasks follow the engine that runs them: `bun tasks/test.mjs` runs
  the whole matrix on Bun (JS specs through `bun test` - bun's `--test`
  flag form breaks on `node:test` suites - program legs default to
  `-R bun`, and `vscode/test` is the one skip); the `*_exe` tasks build
  for their host engine (`bun build --compile` under Bun, Node SEA under
  Node.js), and drill defaults its runner to the engine hosting it
  (`HOST_RUNNER`; `BUN_EXE` names the Bun for the runner, a Bun-hosted
  drill also falls back to the host executable, which a bun-compiled
  exe is not). `node tasks/bun-test.mjs` remains the standalone JS-spec
  Bun leg; `coverage`/`performance`/`codesize` stay Node-side (V8
  coverage dumps, SEA comparisons).
- `node tasks/bun-test.mjs` (npm run bun-test) runs the JS specs under
  `spec/lib` on Bun (`bun test --timeout 20000`; the default 5s is too
  tight for the process-spawning specs). It exits 69 without a Bun
  (`BUN_EXE` picks one). `vscode/test` is excluded: its extension shims
  keep it Node-only. The parser fixtures need the WASI prototype shims in
  `spec/lib/parser/support/ref-envelope.mjs` (Bun's `node:wasi` lacks
  `getImportObject`/`initialize`); Bun's `--check` evaluates modules, so
  the compiler fixtures' syntax check skips it, and Bun reports a node-26
  `process.versions.node`, so the `--build-sea` spec guards on
  `process.versions.bun`.
- On machines with an rvm-exported shell, unset `IRBRC`, `GEM_HOME` and
  `GEM_PATH` before test runs - they make the Gem and IRB suites read the
  wrong homes.
- `npm run coverage` runs the matrix instrumented and gates per-group line
  coverage against a ref; `npm run performance -- <ref>` and `npm run
  codesize -- <ref>` compare benchmarks and bundle sizes (CI gates on both -
  the compiler total is noisy, so rerun a lone FAIL).
- The JavaScript target is ES2024: current Chrome, Firefox, Safari and
  Node.js 22. Generated code and the runtime may use `?.`, `??`, class
  fields, `Object.hasOwn`, `Array.at` and the RegExp `v` flag.
- If an agent discovers information that required significant setup time, condense
  the result into a short bullet in this file so later agents can skip the same
  work.
- Write commit messages in the `subsystem: summary` form so changes are easy to
  track.
- New features or bugfixes should come with tests. For parser, compiler,
  builder or CLI changes add specs under `spec/lib/{parser,compiler,drill}`;
  for runtime or stdlib consult the ruby/spec suite first and add new specs
  under `spec/opal` if needed.
- See `HACKING.md` and `CONTRIBUTING.md` for more detailed guides on
  collaborating on Opal.
- Do not commit changes to external submodules such as `spec/ruby` or
  `spec/mspec`. Instead add new files under `spec/opal` so they remain within
  the `opal` namespace.
