# VS Code support for Opal — findings and implementation plan

Working document, branch `embrace` at `8d9cb1112`, written 2026-12-05. It records
what already exists (measured, with citations), what a *full-featured* extension
means for Opal, how complete Opal ships inside a VSIX without shipping Node.js,
and the milestone order with the test gate for each. No code has been written for
it yet; the probe scripts are under `tmp/vsce_probe/` (scratch).

## 0. The short version

1. **The analysis half of the product is finished.** `exe/lsp` is a single
   relocatable 9.8 MB Node bundle answering 20 standard LSP features, four
   diagnostics gates (parse, Opal-API, x-string JavaScript, full compile) and two
   custom requests, backed by a baked corelib/stdlib index inlined into the
   bundle. It is covered by 78 tests (`spec/lib/lsp/`).
2. **A minimal client already exists**: `examples/vscode/` (v0.1.0, tracked,
   7 commits) launches `exe/lsp` over stdio and forwards three settings. It is a
   launcher, not a product: no toolchain access at all.
3. **"Full featured" means driving the whole toolchain**, not more IntelliSense:
   run programs (node/chrome/firefox runners), compile and bundle apps, produce
   single-file executables, gems and Bundler, the IRB REPL, the `exe/up` dev
   server, coverage, and test running. All of those already have a headless
   entry point (table in §3).
4. **Shipping complete Opal is a solved-size problem**: the seven `exe/*` bundles
   are 33 MB raw / **9.0 MB gzipped** and are relocatable build outputs. A VSIX
   carrying them is ordinary (the Marketplace documents no size limit).
5. **Two real gaps block "no checkout assumed"** — both are toolchain work, not
   extension work:
   - the compile CLI (`exe/opal`) is a 593-byte launcher that needs the checkout
     beside it, and a naive link of it bakes the build machine's path
     (`lib/opal/compiler/paths.mjs:7`);
   - `--compile-to-exe node` needs a fuse-bearing official Node (≥ 26 for the
     one-step build); today nothing but `nvm install 26` is offered, and no
     download logic exists anywhere.
6. **Node is not shipped** (decided). The extension host's own Node runs the
   bundles: VS Code 1.106 → Electron 37 → Node 22.20, VS Code 1.139+ → Node
   24.20, and the code's actual feature floor is Node 22 (`Promise.withResolvers`
   appears in 1 file, `Array#toSorted` 1, `process.getBuiltinModule` 2). Where a
   real Node is required (SEA builds) the compiler offers to download an official
   one (§6).
7. Seven milestones, each with a gate (§7). M0 is a one-day spike on the two
   load-bearing assumptions (editor-Node hosting, VSIX payload layout).

## 1. Findings — the language server

Plain JS (no Opal runtime), `lib/opal/language-server/`, linked into `exe/lsp` by
`tasks/lsp/bundle.mjs` (js_linker + mangle-only terser, "one relocatable file: no
checkout paths baked").

### 1.1 Handshake and advertised capabilities

`server.mjs:255-320` answers `initialize`: `positionEncoding: "utf-16"`,
`textDocumentSync {openClose, change: 2, save}`, and providers
(`server.mjs:271-307`):

| advertised | notes |
|---|---|
| documentSymbol, workspaceSymbol | hierarchical tree; fuzzy search capped at 100 (`workspace_symbol.mjs`) |
| definition, references, rename + prepareRename | receiver-typed methods, nesting-aware constants; rename edits live/open files only (`rename.mjs:1-8`) |
| hover, signatureHelp | declaration + baked doc comments; triggers `(` `,` |
| completion + completionItem/resolve | index-driven; triggers `. : @ " '`; `require "` names; resolve fills doc comments (`completion.mjs:52-59, 82, 99, 131-146, 167`) |
| typeHierarchy (prepare/supertypes/subtypes) | include/prepend/extend from the index |
| foldingRange, selectionRange, documentHighlight | comment/region/imports; node-chain selection; Read/Write kinds |
| semanticTokens/full | standard legend, delta-encoded; `range: false` |
| inlayHint | bare `rescue` binding, `{x:}` shorthand |
| onTypeFormatting | triggers `{`, `\n`, `|`, `d`: `end` completion, auto-indent, comment continuation |
| codeAction | kinds `quickfix`, `refactor.extract` |
| diagnosticProvider | per-document push **and** pull; `workspaceDiagnostics: false` |
| formatting | advertised **only** when a formatter is configured — the value `builtin` or a command (`server.mjs:312`) |
| `opalLspShowSyntaxTreeProvider`, `opalLspCompileToJsProvider` | custom (see §1.3) |

`initializationOptions` read by the server: `opalHome` (a checkout: navigation
lands there instead of dumped copies, and a drifted corelib re-indexes —
`indexer/global_state.mjs:26-34, 56-73`), `formatter` (or `OPAL_LSP_FORMATTER`),
`clientInfo.name`, `workspaceFolders`. Lifecycle: `initialized` is a no-op,
`$/cancelRequest` is accepted and **ignored** (`server.mjs:230-233`).

Not answered today (verified absent from the dispatch switch):
`workspace/didChangeConfiguration`, `workspace/executeCommand`, `codeLens`,
call hierarchy, `declaration`/`typeDefinition`/`implementation`, `documentLink`,
`linkedEditingRange`, `willSaveWaitUntil`, work-done progress, dynamic
registration, `semanticTokens/range`, workspace diagnostics. Most are irrelevant;
§6 lists the four worth adding.

### 1.2 The four diagnostics gates (`server.mjs:388-415`)

| gate | when | codes |
|---|---|---|
| parse | every open/change | Prism diagnostic types as codes (`unexpected_token_close_context`, `class_term`, `indentation_mismatch`, `unused_local_variable`, …) |
| Opal-API | every open/change | `unsupported.thread`, `.fiber`, `.data-define`, `.string-append`, `.string-mutation`, `.symbol-check`, `.require` |
| x-string JavaScript (acorn) | every open/change | `xstring-syntax`, `xstring-regexp`; only in `# backtick_javascript: true` files; both splice shapes; verdicts memoized per Document by body text (`xstring_lint.mjs:149, 186-190`) |
| full compile | **save** and pull | `compile`, `compile-warning` (`opal_gate.mjs:59-106`) |

Accompanying quickfixes/refactors (`code_actions.mjs`): *Use String#\<non-bang\>*,
*Use +=*, *Remove this require*, *Remove this call*, *Extract to local variable*,
*Extract to method*. This set — Opal-specific warnings with one-keystroke fixes —
is the extension's differentiator against the Ruby LSP family.

### 1.3 Custom requests, headless mode, transport

- `opalLsp/showSyntaxTree` → `{ast, errors}` stringified Prism envelope
  (`features/syntax_tree.mjs:9-15`).
- `opalLsp/compileToJs` → `{code}` or `{error:{message}}`, in-process Compiler
  (`features/compile_to_js.mjs:8-16`). Already the seed of a "compile" feature.
- Headless `exe/lsp --check DIR`: parse gate + x-string gate over a tree, human
  lines, exit 1 on errors (`check.mjs`). Measured from a directory with no
  checkout: it works, and prints `[xstring-syntax]` diagnostics.
- CLI is only `--stdio | --check DIR | --version | --help` (`main.mjs:26-49`).
- Transport is byte-exact stdio (`fs.readSync`, `fs.writeSync`, EAGAIN loops) —
  the >64 KB response deadlock is pinned at `lsp_cli.test.mjs:367`.

### 1.4 Index, and what it needs from disk

Baked (build-time-only bake, `indexer/bake.mjs`, regenerated by
`npm run lsp-gen-index-sources`, staleness-gated by `lsp_baked_index.test.mjs`)
is inlined into the exe, so **the server needs no checkout for corelib/stdlib
knowledge**. Without `opalHome`, navigation into corelib dumps sources to
`~/.cache/opal-lsp/sources` (`indexer/file_resolver.mjs:1-29`). Live indexing
covers the client's workspace: bounded walk (depth ≤ 6, 300 files,
`global_state.mjs:13, 78-98`), index-on-idle only for the 12 index-reading
methods (`server.mjs:45-58`). Formatter: the value `builtin` runs the
server's whitespace-only layouter (`features/formatter.mjs`, docs/LSP.md
§9 P9); any other non-empty value is a `spawnSync` of a user command
(`features/formatting.mjs`).

### 1.5 Tests

`spec/lib/lsp/`: `lsp_cli.test.mjs` 48 async stdio cases (the parity scoreboard,
`LSP_EXE` points it at another entry), `lsp_baked_index.test.mjs` 4 staleness
cases, `xstring_lint.test.mjs` 26 cases. The LSP suite is Node-only.

## 2. Findings — the existing example extension

`examples/vscode/` (tracked: `package.json`, `client/extension.js`,
`language-configuration.json`, `README.md`, `.vscode/launch.json`,
`.gitignore`; `vscode-languageclient` 9.0.1 installed locally). It:

- activates `onLanguage:ruby`, needs `opal.languageServer.command` (or
  `OPAL_LSP_COMMAND`) and warns with a "open settings" button when unset,
- passes `opalHome` / `formatter` as initializationOptions,
- forwards `**/*.rb` watcher events, sets trace levels, logs a `Connected:` line,
- contributes the `ruby` language id with `.rb .rake .gemspec .opal` and its own
  `language-configuration.json`.

Gaps to close in the promotion (§7 M2/M3): nothing is bundled (the user must
build and point at `exe/lsp`); no toolchain commands; no status bar / restart /
reconfigure (the server never reads `workspace/didChangeConfiguration`, so
settings changes need a restart); the `ruby` language contribution duplicates
VS Code's built-in Ruby basics (`vscode/extensions/ruby`, grammar from
Shopify/ruby-lsp) — whether a second registration of the same id wins for
`language-configuration.json` must be checked in M0, and the likely answer is to
drop the contribution; and the README cites `LSP.md`, which no longer exists
(removed in `2df68e512`) while 12+ source comments still cite it — §6 S8.

## 3. Findings — the toolchain surface an extension can drive

| capability | headless entry | bundle | raw bytes | gz | runs relocated? |
|---|---|---|---|---|---|
| analysis, compile gate, x-string lint | `exe/lsp --stdio`, `--check DIR` | `exe/lsp` | 9,798,292 | 1,883,983 | yes (measured) |
| run a program (`-e`, `-R nodejs/chrome/firefox/server/node`, coverage, `-g` gems) | `exe/drill` | `exe/drill` | 3,713,222 | 1,913,225 | yes (measured, 0.67 s) |
| Ruby-shaped runtime (`-e -c -I -r -w -n -p --`) | `exe/ruby` | `exe/ruby` | 4,202,343 | 1,118,330 | yes (measured; `eval`, `optparse` work) |
| compile to JS, `--map --minify --mangle --dce --library --no-opal --watch --sexp`, **`--compile-to-exe`** | `exe/opal` | *(launcher, 593 B)* | — | — | **no** (§4.1) |
| gems: build cleanup compile contents dependency environment fetch help info install list outdated search sources specification uninstall unpack update which | `exe/gem` | `exe/gem` | 2,855,570 | 769,714 | yes (payload + gem dirs) |
| Bundler: install check list lock clean show info platform update config exec init binstubs add | `exe/bundler` | `exe/bundler` | 4,178,792 | 1,113,446 | yes |
| REPL (vendored irb 1.18 + reline; cooked reader on pipes) | `exe/irb` | `exe/irb` | 4,194,315 | 1,116,274 | yes (`spec/lib/irb/irb_cli.test.mjs` drives it piped) |
| dev server, `config.ru`, rack handler, iodine-style WS upgrade | `exe/up -p PORT` | `exe/up` | 4,216,443 | 1,120,122 | yes (rack comes from `exe/bundler install`) |
| parse-only JSON envelope | `exe/potch` | launcher | 313 | — | needs tree (dev tool) |
| **all seven bundles** | | | **33,158,977** | **9,035,094** | |

Programmatic depth behind the CLIs, for anything the extension wants to do
in-process instead of by spawn: `compile()` and `new Compiler(source, options)`
with the whole option table (`lib/opal/compiler/compiler.mjs:46-115` — `arity_check`,
`enable_source_location`, `dce`, `coverage`/`coverage_path`, `await`, `esm`,
`eval`, `parse_comments`, …), `sourceMap` (`:298-300`), `Builder` with
`build/buildStr/compileToDirectory/dependentFiles/sourceMap`
(`builder/builder.mjs:106-131, 326-345`), the shared `Program` assembly
(`cli/program.mjs`), `minifyJs` (`cli/minify.mjs`), `compileExe`
(`cli/exe_compiler.mjs`). Ruby-space: `Opal::Compiler`, `Opal.compile`,
`Opal.eval` (`stdlib/opal-parser.rb`).

Adjacent seams already built, worth reusing rather than reinventing:

- **Source maps**: data-URI by default, `-P file.map`, per-file maps in directory
  mode, `source-map-support` shims required into every node run
  (`runners/nodejs.mjs:43`) and loaded into browser pages
  (`runners/browsers.mjs:243-256`); corelib's `correct_backtrace` consumes the
  mapped frames. A stack-trace/exception decoration in the editor is therefore
  already accurate.
- **Browser runners**: CDP for Chrome (`cdp_interface.mjs`, domains `Log`,
  `Page`, `Runtime` only) and BiDi for Firefox (`bidi_interface.mjs`), with a
  local HTTP server carrying `/File.write` (coverage dumps) and BiDi
  `/prompt /log /exit`. **There is no DAP, no `Debugger`-domain use and no
  breakpoint mapping anywhere in the repo** — debugging is a real new component,
  not a wrapper (§8).
- **Coverage**: `--coverage` instruments per line, `Opal.coverage` registry,
  `at_exit` dump writes `dump-<pid>.json` (`opal/runtime/coverage.js:119-152`),
  and `mergeDumps`/`report.json` show the merge format a UI can reuse
  (`tasks/coverage.mjs:57-81, 162-169`).
- **Tests**: `node tasks/test.mjs <files|dirs>` runs a single spec file —
  measured 11.5 s wall for one ruby/spec file, 0.137 s of it being the examples:
  the cost is bundle rebuilding, not execution. A Test Explorer integration
  should drive `exe/drill` directly with `-A --enable-source-location` (the shape
  `tasks/testing/mspec.mjs:150-158` uses).
- **Gem compile tree**: `gem compile` writes `<gem_dir>/compiled/<full_name>/<digest>/`
  keyed by `OPAL_COMPILER_KEY` (`stdlib/rubygems/compiled_tree.rb:7-127`) — an
  extension "warm the caches" action must not hand-write that directory.

## 4. Findings — packaging complete Opal inside the extension

### 4.1 The one blocker: the compile CLI is not relocatable

`lib/opal/compiler/paths.mjs:7` derives `OPAL_ROOT` from `import.meta.url`, and
js_linker bakes that URL at **build** time
(`lib/opal/compiler/builder/js_linker.mjs:17, 339`). Probe: linking
`lib/opal/compiler/cli/cli.mjs` yields a 718,547-byte mangle-minified file that
compiles and runs — but it resolved `opal/` and `stdlib/` at
`file:///root/workspace/opal/...`, i.e. the build machine's checkout (the probe
"passed" only because that tree still exists). `erb_runner.mjs:56` has the same
defect (`new URL("./erb_worker.mjs", import.meta.url)` + a `nodeModules` path
under `OPAL_ROOT`), which is why every exe bundle's stdlib sweep skips
`opal-builder` (`tasks/ruby/bundle.mjs:95-100`).

The fix already exists as a pattern: `exe/drill` embeds the Ruby sources of
`opal/` and `stdlib/` gzip→base64 (`tasks/drill/bundle.mjs:41-55, 79-92`) and
resolves them at run time (`lib/opal/drill/paths.mjs`: `drillHome()` disk-first
walk, else `unpackedSources()` into `~/.cache/opal-payload/sources-<key>`). Measured
relocated drill: 0.67 s cold, `Set`/stdlib autoloads fine. The AGENTS.md note
that a relocated drill cannot `require 'opal-parser'` **stands** (re-measured
2026-12-05 with a `/tmp` copy): payload mode's load paths are only the unpacked
`opal/`+`stdlib/`, and `stdlib/opal-parser.rb` asks for
`opal/compiler/index.mjs`, which lives under `lib/` — outside the payload. (An
in-checkout `exe/drill` finds `lib/` and answers fine, which is what hid this
earlier.) So the toolchain payload must be a bundle of its own — `exe/opal-
bundle` below, whose payload does carry `lib/`; §6 S9 keeps the AGENTS wording
and only re-attributes the mechanism.

So: an **`exe/opal-bundle`** (new task) that links the CLI, embeds the same
payload, and gives `compiler/paths.mjs` a payload-aware default. Payload =
`opal/` + `stdlib/` (the committed tree is ~5.4 MB — `stdlib/dependencies`' 139 MB
is an uncommitted local leftover: `/stdlib/dependencies/js-yaml/node_modules` is
gitignored).

### 4.2 What the VSIX carries

```
vscode/                       (the extension source, plain JS)
  client/…                    activation, commands, status bar, terminals
  vendor/opal-lsp.mjs         exe/lsp bundle          9.8 MB
  vendor/opal-run.mjs         exe/drill bundle        3.7 MB
  vendor/opal-build.mjs       exe/opal-bundle (new)   ~1 MB + payload
  vendor/opal-repl.mjs        exe/irb bundle          4.2 MB   (M6)
  vendor/opal-gem.mjs         exe/gem bundle          2.9 MB   (M6)
  vendor/opal-bundler.mjs     exe/bundler bundle      4.2 MB   (M6)
  vendor/opal-up.mjs          exe/up bundle           4.2 MB   (M6)
```

~33 MB uncompressed, ~9 MB in the VSIX zip. No documented VSIX limit
(microsoft/vsmarketplace#1541 was closed to the support alias, Jan 2026); ~9 MB
is ordinary. Platform-specific packaging (`extensionPack` + `targetPlatform`) is
**not** needed: the payload is portable JS, and the only per-OS concern is the
Node download (§6).

Two payload questions are deliberate deferrals, not oversights:

- **Deduplication.** The seven bundles overlap heavily (each carries opal +
  stdlib + rubygems). A single `vendor/opal.mjs` with a subcommand dispatcher
  would cut the VSIX to maybe 3-4 MB compressed, but the Ruby-side bundles boot
  Opal and run their program at load time, so a dispatcher entry must defer boot
  per subcommand. Measure after M6 (§7 M7 optimization); do not let it delay
  features.
- **`--compile-to-exe` output is not in the VSIX.** A SEA embeds ~155 MB of
  Node; those files are build outputs of the *user's* project (and are gitignored
  here, `/exe/*.exe`).

### 4.3 The host Node, and the download offer

No Node in the extension (decided). Resolution order, one module used by every
spawn (§7 M2):

1. `opal.node.path` setting (explicit).
2. **The editor's own Node**: `process.execPath` with `ELECTRON_RUN_AS_NODE=1`
   (`ELECTRON_RUN_AS_NODE` appears nowhere in this repo today, so this is new to
   the toolchain and must be proved in M0 for lsp, drill and irb, including
   drill's node runner, which spawns `NODE_EXE || "node"` for the *program*
   (`runners/nodejs.mjs:33-34`) with `--require …/source-map-support-node`).
   Version floor is safe: the shipped code needs Node 22 (`Promise.withResolvers`,
   `toSorted`, `getBuiltinModule`) and VS Code has shipped Electron/Node 22.20
   since 1.106, 24.20 since ~1.139.
3. `node` from `PATH` (a real Node also satisfies browser/SEA needs better).
4. Otherwise: offer to download an official build (§6 S2). This is also the path
   `--compile-to-exe` takes when the found Node has no SEA fuse.

Facts about the SEA path today: `seaUnsupported()` wants Node ≥ 20 **and** the
fuse in the binary (byte scan, `exe_compiler.mjs:31-55`); the one-step
`node --build-sea` wants ≥ 26 (`:72-74`); below 26 the fallback copies
`process.execPath`, strips the signature and runs `npx --yes postject` — the only
network step in the pipeline. `cli.mjs:43-49` answers exit 69; `tasks/sea_exe.mjs`
probes nvm (`findNvmNode26`, `:15-27`) and otherwise prints *"no nvm Node.js 26
found; install one with `nvm install 26`"* and returns 69. This box is the exact
case the design must serve: `/usr/bin/node-22` v22.23.4 without the fuse.
Official artifacts: `https://nodejs.org/dist/latest-v26.x/` →
`node-v26.14.0-<linux|darwin|win>-<x64|arm64>` (tar.gz 58-60 MB, tar.xz 31-33
MB, win zip) with `SHASUMS256.txt` (+ `.asc`/`.sig`).

### 4.4 License and notice picture

Repo is MIT (`LICENSE`). Vendored JS that ends up inside the bundles is MIT
except terser (BSD-2-Clause), source-map (BSD-3-Clause); `seedrandom`'s MIT text
is embedded in `opal/corelib/random/seedrandom.js.rb`, `bignumber.js` cites its
license by URL only, and `vendored-minitest/` carries **no LICENSE file**. An
extension that redistributes these bundles should ship a `NOTICE` file listing
them; adding the missing minitest license text is a repo hygiene item (§6 S10).

### 4.5 Marketplace reality

- VS Code's built-in `ruby` extension already registers the language id, the
  TextMate grammar and `language-configuration.json` — do not re-register, and do
  not plan to ship a grammar.
- The Ruby LSP family is installed widely (Ruby LSP 1.9M, Solargraph 1.3M,
  Sorbet 1.1M, rebornix.ruby 3.9M installs), so five servers can answer the same
  `ruby` file. VS Code merges their results; the extension must therefore (a) be
  quiet outside Opal projects and (b) not fight over features (§5 activation).
- The name "Opal" is not clean: `stofu1234.vscode-opal-vite` (47 installs) ships
  an unrelated `opal-language-server` npm package for Opal+Vite. Publisher/name
  is an open decision (§8 Q1).

## 5. What the extension offers, tier by tier

"T0" is already provided by the server and only needs client wiring.

**T0 — editor intelligence** (server done): diagnostics as you type, compile
gate on save, quickfixes, completion/hover/signature help, definition,
references, rename, type hierarchy, document/workspace symbols, selection and
folding ranges, semantic tokens, inlay hints, on-type `end` completion, formatting
via the configured external command, file-watcher sync, status-bar item (server
version, workspace file count, gate state), output channel + trace, restart,
`Opal: Show syntax tree` and `Opal: Compile to JavaScript` (custom requests →
peek/preview editors).

**T1 — run and compile**: Run File / Run Selection / Run Again (terminal with the
right `NODE_*` env and `$0`), Run in Chrome / Firefox (the drill runners, with a
found-browser check), Compile File / Compile App (`-o`, `-P`, `--map` data URI,
`--minify`, `--mangle`, `--dce`, `--library`, `--no-opal`, `--esm`), Watch mode
(`--watch` in a terminal), `--sexp` as an editor view, plus the compiler-option
settings (`-A`, `--await`, `--enable-source-location`, `-D`, `--missing-require`,
`-g`) mapped from `opal.compiler.*` to argv.

**T2 — package**: `Opal: Build executable` (`--compile-to-exe node`, plus macOS
`osascript`), with the Node resolution/download flow, progress, and an offer to
run the artifact afterwards.

**T3 — project**: gems (list/outdated/info/contents/which, install/uninstall with
progress, `gem compile` as "precompile gem"), Bundler (install/update/lock/exec),
REPL (`Opal: REPL` → terminal running `exe/irb`; the cooked-mode pipe reader is
the tested shape), `Opal: Serve` (`exe/up -p`, port pick, simple-browser preview,
`exe/bundler install` when rack is missing), Test Explorer (minitest under
`test/`, `spec/opal`; ruby/spec only when the submodule is present), Coverage
(run with `--coverage`, read `dump-*.json`, gutter/editor decoration + a summary
in a webview), and `Opal: Lint workspace` (the `--check` gate over the folder).

**Explicitly not promised** (documented limits): a debugger (§8 Q5 — no DAP
today), line-breaking reflow (the builtin formatter is whitespace + indent
only, VSFORMAT.md phase G), full ruby/spec runs (needs
submodules), browser legs without a browser, native extensions in gems.

## 6. Toolchain work the plan requires

Small, mostly additive, each with a spec gate. These are repo changes; the
extension sits on top.

| id | change | why | gate |
|---|---|---|---|
| S1 | **`exe/opal-bundle`**: `tasks/opal_bundle.mjs` links the CLI, embeds the `opal/`+`stdlib/` payload, and makes `compiler/paths.mjs` payload-aware (share one payload reader with drill: the runtime side lives compiler-side, drill may import it). Embed the erb worker (`new Worker(src, {eval:true})` or write it next to the unpacked payload). **Done 2026-12-05**, plus what measuring it demanded: `tasks/bundle/payload.mjs` collects the payload, every exe-bundle task passes `jsBundleUrl: true` so js_linker stamps one run-time `__bundleUrl` instead of baking the build machine's path (all eight `exe/*` bundles now answer 0 occurrences), and `npm run build-opal-bundle` joins `npm run build`. | the compile/exe path must work with no checkout | new `spec/lib/compiler/opal_bundle.test.mjs`: bundle contains no build-machine path; compiles and runs a program from `/tmp`; `--compile-to-exe` reaches the SEA stage |
| S2 | **official-Node resolution + download**: `lib/opal/compiler/cli/node_download.mjs` — candidates = `$OPAL_SEA_NODE` → nvm → `~/.cache/opal-node/<ver>-<platform-arch>/node` → download `nodejs.org/dist/index.json` + the platform artifact, verify `SHASUMS256.txt`, unpack, fuse-check. Policy knob `OPAL_NODE_DOWNLOAD=ask\|always\|never` (non-tty → refuse, today's exit 69 stays). The CLI re-runs itself whole under the found node (the SEA blob and binary must match); `tasks/sea_exe.mjs` reuses the resolver instead of nvm-only. **Done 2026-12-05.** | "the compiler should offer to download official node if it cannot find a SEA node" | unit tests for candidate order + checksum refusal (offline, fixture HTML); the existing `cli.test.mjs` sea case still returns early |
| S3 | `--check --json` (or a `--format json`) in `main.mjs`/`check.mjs` | one-source workspace lint for the editor instead of parsing human output | **Done 2026-12-05:** `--check DIR --json` answers `{files:[{path,diagnostics}],summary}` with LSP-shaped diagnostics; `lsp_cli.test.mjs` case pins it, `vscode/test/toolchain.test.mjs` drives it through the shipped payload |
| S4 | client-side restart on `opal.*` settings change (the server never reads `workspace/didChangeConfiguration`) | settings must apply without reloading the window | **Done 2026-12-05** (extension.js `onDidChangeConfiguration`, one restart per burst); the editor-level proof joins the M7 UI leg |
| S5 | honour `$/cancelRequest` for the index-reading handlers | rename/references on a big workspace must be interruptible | `lsp_cli.test.mjs` case (low priority) |
| S6 | workspace diagnostics (`workspace/diagnostic` pull) — optional alternative to S3 | one place for folder-wide findings | same |
| S7 | optional `workspace/executeCommand` for toolchain actions the server can do cheaply (compile-to-JS is already a custom request; keep it custom) | avoids inventing a command bus twice | n/a |
| S8 | write `docs/LSP.md` again (12+ comments cite it; the example README cites it) | the extension's feature spec should exist | **done 2026-12-06** (docs/LSP.md as built, keeping the plan's section numbering; the citing comments now name `docs/LSP.md`) |
| S9 | fix the AGENTS.md note that a relocated drill cannot `require 'opal-parser'` — and keep it: re-measured on the payload-mode drill, the claim stands (its unpacked paths are only `opal/`+`stdlib/`, the parser JS in `lib/` is absent; the old wording just attributed the answer to the wrong mechanism) | the extension plan depends on it | docs **done 2026-12-05** (the drill bullet now names the shared payload machinery and points at `exe/opal-bundle`, whose payload does carry `lib/`, for toolchain requires) |
| S10 | LICENSE hygiene: minitest license text, `NOTICE` for redistributed bundles | redistribution | **done 2026-12-06** (`vendored-minitest/LICENSE`, `stdlib/bigdecimal/LICENSE.md`, `vscode/NOTICE.md` shipped in the VSIX) |
| S11 | (opt) `npm run build` gains `build-opal-bundle`; CI builds it | keeps the extension payload from rotting | CI **done 2026-12-05** (`build-opal-bundle` is in `build`; the M7 `vscode-extension` matrix entry + the `vscode.yml` publishing workflow landed 2026-12-06) |
| S12 | one environment policy for every toolchain spawn (scrub `GEM_HOME`/`GEM_PATH`/`IRBRC`, set `NODE_EXE`/`ELECTRON_RUN_AS_NODE`/`OPAL_NODE_DOWNLOAD`) — the extension half shipped as `vscode/client/host.js#toolchainEnv` + its tests | the M0 pollution finding | **extension half done 2026-12-05**; the suites keep the `env -u …` convention |

## 7. Milestones

Each ends green: `npm test` for repo-side work, plus the extension's own tests
(§7.0) for client work. Payload artifacts are gitignored build outputs like the
other `exe/*` bundles.

**7.0 Test strategy for the extension.** Two levels: pure logic in plain
`node --test` (`vscode/test/*.test.mjs` — node resolution, argv builders, project
detection, dump parsing, checksum verification) registered as a new `vscode`
suite in `tasks/test.mjs`; integration through `@vscode/test-electron` under
xvfb (the CI already uses `xvfb-run` for the Firefox legs) asserting real
behaviour: server starts from `vendor/`, a parse error appears while typing,
`Thread.new` produces the quickfix, Run File prints, coverage decorations land.
The parity suite runs a third time against the shipped payload
(`LSP_EXE=vscode/vendor/opal-lsp.mjs`), which pins "bundled == built".

- **M0 — spike, one day.** Prove the two load-bearing assumptions: (1)
  `ELECTRON_RUN_AS_NODE=1 process.execPath` runs `exe/lsp` (initialize),
  `exe/drill` (program, incl. its node-runner spawn chain) and `exe/irb`
  (piped); (2) a packed VSIX whose `vendor/` bundles run from the extension
  install dir. Decide the `ruby`-language re-registration question. Exit:
  measurements appended here, no product code. **Done — results in §9.**
- **M1 — S1 + S2 (toolchain first).** `exe/opal-bundle` and the Node resolver,
  each with its spec. Exit: `npm test` green; `cd /tmp && <bundle> -o app.js
  app.rb && node app.js`; `--compile-to-exe node` on this box downloads official
  Node into the cache and produces a working app. **Done 2026-12-05 (results in
  §10), with one gate adjustment:** this box has nvm's Node 26, so the resolver
  finds it and the *download* branch stays unexercised here — `OPAL_SEA_NODE`
  and nvm discovery cover the same re-run chain end to end, and the download's
  pure parts (policy, index selection, naming, checksum compare) are pinned
  offline; the download itself needs a fuseless-box run (CI image or a VM).
- **M2 — the product skeleton.** Move `examples/vscode` → `vscode/`; `tasks/vscode.mjs`
  assembles `vendor/` and runs `vsce package`; node-host resolution module;
  activation gating + the first-run compatibility notice and its stored choice
  (§8.2), status bar, restart, `Opal: Enable/Disable` commands; `extensionKind`;
  `npm run build-vscode`. Exit: VSIX installs into a clean VS Code, the notice
  appears once on the first Ruby file, choosing *Enable here* starts the server
  and editing gives the gates, the choice survives a reload, and the parity suite
  is green against `vendor/opal-lsp.mjs`. **Done 2026-12-05 (results in §11) with
  one environment caveat:** this box has no X server (EL10 ships no Xvfb), so the
  *rendering* of the notice and its button clicks rest on the unit-tested state
  machine plus the headless evidence that the flow ran (the asked flag, no server
  until a choice exists); the click-through belongs to the M7 CI leg (xvfb +
  `@vscode/test-electron`) and the manual dev-host pass (F5).
- **M3 — T0 features.** Commands for the custom requests, `Opal: Lint
  workspace` (S3), settings→restart (S4), `opalHome` auto-set when the workspace
  is an Opal checkout, file-watcher sync, trace, on-type formatting already server
  side. Exit: integration tests per command. **Done 2026-12-05 (results in §12):**
  the per-command integration coverage is process-level (`lsp_cli.test.mjs`
  pins the `--check --json` contract, `vscode/test/toolchain.test.mjs` drives
  it through the *shipped* payload under the env policy, `features.test.mjs`
  pins each command's document/payload decisions); the commands' UI wiring is
  thin and joins the M7 `@vscode/test-electron` leg.
- **M4 — T1 run/compile.** Terminal plumbing (`opal.compiler.*` → argv, node
  env, `$0` via `OPAL_PROGRAM_NAME`), browser-presence checks, watch, compile to
  file/app with source maps and the minify/dce/esm switches, `--sexp` view.
  Exit: e2e on a `examples/` fixture app, run and compiled both ways. **Done
  2026-12-05 (results in §13):** the e2e leg drives the *vendored* payloads
  against `examples/exe/simple.rb` (run, run-with-ARGV/`$0`, `-e` selection,
  compile → run the JavaScript, external map, sexp); the two experimental
  switches (`--dce`, `--esm`) are pinned at the argv level only — their
  compiled output boots broken on node, a pre-existing toolchain gap (§13).
- **M5 — T2 executables.** `Opal: Build executable` over M1's resolver: progress,
  the download consent UI (size + platform + checksum shown), post-build "run it".
  Exit: e2e skipped offline; unit tests cover resolver order, checksum refusal,
  Windows `.exe` naming. **Done 2026-12-05 (results in §14):** the extension
  resolves the SEA-capable Node itself (the CLI never prompts a non-TTY and its
  re-run path skips `.mjs` entries); the download leg runs against a locally
  built fake archive offline, and the e2e built and ran a real standalone
  executable through the vendored bundle.
- **M6 — T3 project features.** gems, Bundler, REPL terminal, `exe/up` serve +
  preview, Test Explorer (minitest + spec/opal scope), coverage overlay +
  summary. Exit: e2e per feature; VSIX measured with the extra bundles (budget
  check §4.2). **Done 2026-12-06 (results in §15):** four more vendored
  bundles (all CommonJS, like `exe/drill`), five terminal commands, the
  Testing-view Test Explorer over minitest and the workspace's MSpec tree,
  and the `--coverage` run → `dump-*.json` → editor decoration + webview
  summary overlay.
- **M7 — polish, publish, optimize.** Icons/banner/README/CHANGELOG, `docs/`
  user page + S8/S9/S10, publishing CI (VSIX artifact → Marketplace and Open
  VSX, `--pre-release` for dailies), version policy (track Opal's `RUBY_VERSION`
  engine version the server reports), and only then the single-bundle
  deduplication experiment. **Done 2026-12-06 (results in §16):** the icon is
  the upstream Opal logo (no new artwork), the version gate + publishing
  workflow + editor UI leg landed, and the dedup experiment measured 0% for
  the VSIX's deflate - the seven bundles stay.

## 8. Decisions (settled 2026-12-05)

1. **Publisher: `opal`** for now (`opal.opal` internally, display name "Opal"),
   which is what `examples/vscode/package.json` already carries as a placeholder.
   vsce rejects it as a placeholder in `package.json`, so the real manifest keeps
   `"publisher": "opal"` and publishing uses the matching publisher pat. If the
   Marketplace id turns out to be taken or confusable with `stofu1234.vscode-opal-vite`,
   renaming later only breaks the install lineage — note it and decide at M7.
2. **Activation: on, with an informed first-run choice** — because *there is no
   reliable way to detect an Opal project*, auto-detection is dropped. Design:
   - the extension still activates `onLanguage:ruby`, but **does not start the
     language client until a choice is recorded** (`opal.server.enabled`,
     user-scope, plus an `…[workspace]` override written to the workspace file);
   - the first Ruby file open shows one non-modal notice with a
     *Compatibility* explanation: Opal answers a different Ruby than CRuby (its
     diagnostics and quickfixes — `String` is immutable, no `Thread`, no `fork` —
     will appear in every Ruby file), and the widely installed Ruby extensions
     (Ruby LSP 1.9M, rebornix Ruby 3.9M, Solargraph 1.3M, Sorbet 1.1M installs)
     can answer the same file with CRuby semantics while VS Code merges their
     results;
   - buttons: **Enable everywhere** / **Enable here** / **Not now**, plus a link
     to the docs page; the choice is remembered and never re-asked;
   - `Opal: Enable for this workspace`, `Opal: Disable` and the status-bar item
     let the user revisit it, and the README/marketplace page carry the same
     compatibility paragraph.
3. **The extension lives in `vscode/` at the repository root**, with its own
   `package.json`, sources, tests and `tasks/vscode.mjs` packaging step.
   `examples/vscode/` becomes a pointer README (or is dropped) so there is one
   extension in the tree.
4. **Debugger and formatter: both later.** Not in this plan's scope; each gets
   its own design document when scheduled. Until then the extension delegates
   formatting to the configured external command (the server's deliberate P7
   position) and offers no debugging.
5. **Node download policy** stays ours to design: interactive `ask` by default,
   `OPAL_NODE_DOWNLOAD=never` (and any non-tty run) refuses with the reason so CI
   behaviour is unchanged, `always` for the extension's consented flow.
6. **VSIX budget**: ship all seven bundles in the VSIX (~9 MB gz) — the payload
   dedup experiment is an M7 optimization, not a gate.
7. **No telemetry**, which the Marketplace listing must then state.

Reachability of the three hosts the design depends on (checked from this box on
2026-12-05): `registry.npmjs.org` 200 (331 ms), `nodejs.org/dist/index.json` 200
(107 ms, 339 KB), `update.code.visualstudio.com/api/releases/stable` 200 (latest
1.149.0) — so `@vscode/test-electron` can fetch VS Code in CI and S2's download
can be integration-tested rather than fixture-only.

## 9. M0 spike results (2026-12-05, `tmp/vsce_probe/`)

Host under test: VS Code 1.149.0 linux-x64 (downloaded from
`update.code.visualstudio.com`, 403 MB tarball), whose Electron is 43.8.13 with
**Node 24.22.3 / V8 15.0.245**. Plain-node comparison: the system
`/usr/bin/node-22` v22.23.4.

The editor's Node is a complete host for the toolchain:

| check | plain node 22.23.4 | `ELECTRON_RUN_AS_NODE=1 code` |
|---|---|---|
| `exe/lsp` `initialize` | 417 ms | **305 ms** (21 capabilities, `serverInfo` correct) |
| `didOpen` + `documentSymbol` (400 methods, 14 KB) | 39 ms | 30 ms |
| `exe/drill` runs a program (stdlib autoload, relocated copy) | 650 ms | 543 ms |
| `exe/lsp --check DIR` | ok, exit 1 on errors | ok, same output |
| `exe/irb` piped (`puts 6*7`) | ok | ok (`42`) |
| `exe/gem list` | ok | ok |
| server RSS after initialize + one file | 125 MB | 128 MB |
| same with `workspaceFolders` = this checkout (300-file cap) | 126 MB | 126 MB |

Also proved on that host:

- `process.getBuiltinModule`, `Object.groupBy`, `Array#toSorted` and
  `Promise.withResolvers` all exist, so nothing in the bundles is gated on a
  newer Node than the editor ships; the Node-22 floor in §0 is conservative.
- The stdio transport primitives behave identically (`fs.readSync` on a
  spawn-pipe stdin, `fs.writeSync` to a stdout pipe, EAGAIN retry).
- **Program backtraces stay Ruby-mapped** when the *program* runs under the
  editor binary: `exe/drill -R nodejs` with `NODE_EXE=<editor binary>` answers
  `spike_raise.rb:2:in 'boom': kaboom (RuntimeError)` — the runner's
  `--require …/source-map-support-node` seam works there, and `systemRunner`
  merges `{...process.env, …options.env}` (`runners/system.mjs:16`), so
  `ELECTRON_RUN_AS_NODE` reaches the program too.
- Extension-install shape (bundles copied to a directory with **no tree within
  four levels**) works for both `lsp` (initialize) and `drill` (payload unpack).

Two findings that change extension design:

1. **The editor process tree needs an environment policy.** With the shell's
   CRuby gem environment inherited, `exe/irb` dies: `Gem::MissingSpecError:
   Could not find 'io-console' (~> 0.5) … Checked in
   'GEM_PATH=/usr/local/rvm/gems/…'` (the vendored IRB resolves its `reline`
   gemspec against the CRuby gem dirs). Scrubbing `GEM_HOME`, `GEM_PATH`,
   `IRBRC` makes it answer `42` on both hosts. So every spawn goes through one
   env builder: Opal's own gem directory unless `opal.gemPaths` says otherwise,
   no inherited `IRBRC`, explicit `NODE_*`. This is the same pollution
   `AGENTS.md` warns about for the test suites, so the suites and the extension
   want the same helper (new work item **S12**).
2. **Server footprint is ~125 MB resident** for the baked corelib/stdlib index.
   Acceptable as a language server, but it should be a tracked number (M2 adds
   it to the extension's status bar tooltip? no — to a bench under
   `benchmark/`), and any index growth is a budget decision later.

Repro: `tmp/vsce_probe/m0_spike.sh`, `m0_measure.mjs`, `m0_memory.mjs`,
`stdio_probe.mjs`.

## 10. M1 results (2026-12-05)

**`exe/opal-bundle`** (`npm run build-opal-bundle`): one relocatable Node.js
program that compiles Ruby and builds executables, `node tasks/opal_bundle.mjs`
(4.65 MB, 2.1 s build). Payload = `opal/` + `stdlib/` + `lib/` (minus
`lib/opal/language-server/`) + `lib/opal/dependencies/node_modules`
(terser/acorn/@jridgewell), stamped as `OPAL_PAYLOAD_SOURCES` /
`OPAL_PAYLOAD_SOURCES_KEY` (the machinery is shared compiler-side:
`lib/opal/compiler/paths.mjs` finds a tree or unpacks the payload once into
`~/.cache/opal-payload/sources-<key>`; `drill/paths.mjs` now delegates to it).

Measured from `/tmp` copies with no tree within four levels: compile+run 1.05 s;
`--minify` answers through the payload's terser; `.rb.erb`/`.js.erb` render via
the embedded `OPAL_ERB_WORKER`; `require "opal-builder"` inside a compiled
program resolves from the payload's `lib/`; `--compile-to-exe node` builds a
working app (see below). Grep check: **all eight `exe/*` bundles now contain 0
occurrences of the build-machine path** — that needed a new linker option
(`linkModules(..., {bundleUrl: true})` → one `__bundleUrl` temp resolved at run
time) and a `jsBundleUrl: true` Builder flag set by every exe-bundle task;
before it, `exe/drill` baked three `import.meta.url` paths.

**Node.js resolver + download** (`lib/opal/compiler/cli/node_download.mjs`,
shared by `cli.mjs` and `tasks/sea_exe.mjs`): on a fuseless Node the CLI finds
`OPAL_SEA_NODE`/nvm/a cached download — or offers the official Node 26 build
(nodejs.org, SHASUMS256-verified, atomic unpack, `OPAL_NODE_DOWNLOAD=
ask|always|never`) — and re-runs the whole CLI under it (`OPAL_SEA_NODE_RERUN=1`
guards the loop; the blob and the embedded binary must come from one V8). The
non-interactive default keeps today's exit 69, so CI is unchanged. Measured:
`OPAL_SEA_NODE=<nvm 26> /tmp/.../opal-bundle --compile-to-exe node` on the
system's fuseless Node 22 → working app; `node tasks/drill_exe.mjs` under the
same Node 22 now resolves nvm's 26 by itself and builds `exe/drill.exe`. Two
traps pinned in AGENTS.md: a sleep-loop around an async fetch never completes
(the download runs in a child-Node fetch instead), and an imported CLI (argv[1]
ending `.mjs`) must not re-run — it has no command line to replay, and the spec
harness depends on the exit-69 answer.

Specs: `spec/lib/compiler/opal_bundle.test.mjs` (8 cases, all run from a temp
`vendor/` dir) and `spec/lib/compiler/node_download.test.mjs` (10 cases,
including the re-run chain through `OPAL_SEA_NODE`). `compiler`, `drill`, `irb`,
`up`, `ruby`, `lsp`, `gems`, `minitest_node`, `mspec_opal` legs green; lint green.

## 11. M2 results (2026-12-05)

`vscode/` (moved from `examples/vscode`, which keeps a pointer README): the
manifest (publisher `opal`, `extensionKind: [workspace]`, `onLanguage:ruby`,
seven settings incl. `opal.server.enabled` `["boolean","null"]`, commands
`Opal: Enable for this workspace` / `Opal: Disable` / menu / restart / output,
and a `.opal`-only `ruby` language contribution - no grammar, no
language-configuration fight, the built-in ruby extension keeps those),
`client/` (extension.js wiring + the pure host.js/state.js decisions), and
`test/` (16 cases: host order incl. the editor-Node branch, the S12 env policy,
the choice/override/once-only-notice machine, and a manifest-vs-wiring
consistency pin). Registered as the `vscode` suite in `tasks/test.mjs`
(`npm test`) and in the eslint scope.

`npm run build-vscode` (`tasks/vscode.mjs`): copies `exe/lsp|drill|opal-bundle`
into `vendor/opal-lsp.mjs|opal-run.mjs|opal-build.mjs` (gitignored, like the
bundles) and packages through `npx @vscode/vsce` - measured VSIX **7.25 MB,
327 files**, vendor payload 17.6 MB uncompressed, carrying LICENSE/README.

Headless gate on the M0 VS Code build (`--ozone-platform=headless` works for
1.149's Electron 43 - no Xvfb needed for the *process*, only for watching it),
`tmp/vsce_probe/m2_gate.sh`, fresh profile + extensions-dir:

- install of the VSIX: ok;
- **no choice recorded**: extension activates, the first-run flow runs
  (`opal.firstRunAsked: true` lands in globalState) and **no server starts** -
  the gating answer of §8.2, observed end to end;
- **choice recorded** (`opal.server.enabled: true` in user settings): the
  server runs as `…/VSCode-linux-x64/code …/opal.opal-0.1.0/vendor/opal-lsp.mjs
  --stdio` - the vendored payload on the editor's own Node, exactly the §4.3
  order, from the *installed extension directory* (no checkout, no PATH node);
- the lsp parity suite re-run green against the payload: 48/48 with
  `LSP_EXE=vscode/vendor/opal-lsp.mjs` ("bundled == built" pinned for M2).

Not exercised here (no display in this image): the notice's *rendering* and
clicks, the status bar, and the diagnostics-in-editor path as UI. The decisions
they depend on are the unit-tested state machine; UI legs join CI at M7 with
xvfb + `@vscode/test-electron`.

## 12. M3 results (2026-12-05)

**S3, server side:** `--check DIR --json` (`check.mjs` gained `collect(dir)` +
a json branch; `main.mjs` takes the flag and its usage names it). One JSON
document: `{files: [{path, diagnostics}], summary: {files, errors, warnings}}`
with untouched LSP shapes - 0-based positions, numeric severities, `source:
"opal"`, `code` - every scanned file listed (empty arrays clear stale
findings). Pinned in `lsp_cli.test.mjs`: summary counts, the shape of a parse
error and of an x-string diagnostic (`2:17` human == `[1,16]` LSP), and
"stdout is exactly one JSON document".

**Extension commands** (`vscode/`): `Opal: Show Syntax Tree` and `Opal:
Compile to JavaScript` ride the server's custom requests (already parity-
tested server-side) and open the answers as new `json`/`javascript` editors -
`features.js#syntaxTreeDocument` puts parse errors first, only when a parse
has any; `compileToJsDocument` splits `{code}` from `{error:{message}}`.
`Opal: Lint Workspace` spawns the *vendored* bundle over the picked folder
(`lintCheckArgs` -> `--check DIR --json`) through the same host + S12 env
policy as the server, publishes the payload to a `DiagnosticCollection`
(LSP severity − 1 = the VS Code enum) and reports the summary; exit 1 is the
payload, not a failure. Settings contributions: `commandPalette`/
`editor/context` menus gated on `editorLangId == ruby`.

`opalHome` auto-set: `state.js#detectOpalHome` answers the workspace folder
carrying `opal/corelib` **and** `lib/opal/language-server` (both markers or
nothing); an explicit `opal.server.opalHome` still wins.

Tests: 28 in the `vscode` leg (features + `detectOpalHome` unit pins, and
`toolchain.test.mjs` spawning `vendor/opal-lsp.mjs --check` end to end - it
skips with a hint when `vendor/` is not assembled); the `lsp` leg is 49 cases
now. VSIX re-packaged (7.26 MB) and the headless install gate re-passed
(install, no-server-without-choice, first-run asked, server-on-choice from
the installed vendor/).

## 13. M4 results (2026-12-05)

**The commands** (`vscode/`): Run File / Run Selection (`-e` chunk) / Run
Again / Run in Chrome / Run in Firefox / Compile File / Compile App / Watch
File / Show Compiler S-Expression. Every spawn is a dedicated terminal whose
`shell` is the resolved Node and whose `shellArgs` carry argv untouched - no
shell quoting layer between VS Code and the bundle; the env is the S12 policy
plus the `opal.browser.*` -> `GOOGLE_CHROME_BINARY`/`MOZILLA_FIREFOX_BINARY`
mapping. `-D`/`--missing-require` always ride (deterministic argv), program
arguments cross the CLI parser behind `--`, and Compile App mkdirs its output
directory (the CLI opens the path as given).

**Settings:** `opal.compiler.{arityCheck,await,sourceLocation,dynamicRequire,
missingRequire,gems}` for both run and compile (drill's table keeps what
changes the program), `opal.compile.{minify,mangle,dce,esm,library,noOpal,
outputDirectory}` for the output shaping, `opal.run.arguments`, and the two
browser paths. The mapping lives in a fourth vscode-API-free module
(`client/toolchain.js`), pinned by 19 argv/probe cases.

**The `.cjs` trap that cost a cycle:** `exe/drill` is CommonJS - it splices
runtime JavaScript with a raw `require`, and the extensionless `exe/*` parse
as CJS for want of a package.json `"type"`. Renaming the vendor copy
`opal-run.mjs` forced ESM and the bundle died at boot with "require is not
defined", masked (again) by `$uncaught_exception`'s `e instanceof
Opal.SystemExit`. `vendor/opal-run.cjs` now, extensions documented in
tasks/vscode.mjs and AGENTS.md; `exe/lsp`/`exe/opal-bundle` really are ESM.

**Toolchain findings (pre-existing, recorded in AGENTS.md):** the compiled
`--dce` program dies at boot (corelib/main reaches `Opal.rescue` on
undefined - DCE dropped boot-live methods), and `--esm` output hits the same
masked crash when run as an ES module (the spliced runtime keeps a raw
`require`). Neither shape runs in the repository's runtime matrix. The
extension offers the switches and pins their argv; fixing the toolchain is
its own work item.

**e2e (`vscode/test/e2e.test.mjs`, the milestone exit gate):** through the
vendored payloads with the extension's env policy - `examples/exe/simple.rb`
runs (exit 0, expected stdout); a probe app gets the right `$0` and
ARGV=["-n","x"]; `-e` answers `selected: 42`; Compile File writes runnable
JavaScript with the inline data-URI map; Compile App writes the sidecar map
too (`-P` keeps the inline footer - `--no-source-map` would drop *both*);
`--sexp` answers the tree. The `vscode` leg is 51 cases; the headless
install gate re-passed with the new manifest (17 commands, 21 settings).

## 14. M5 results (2026-12-05)

**`Opal: Build Executable`** compiles the active file with the vendored
opal-build bundle and builds a standalone program: the CLI's own seam is
`--compile-to-exe node` with `-o` naming the executable (the compiled JS is
written there, then replaced by the standalone program - there is no
`--compile-exe-output`). The build runs in a terminal whose **shell is the
resolved SEA-capable Node**, so the CLI's fuse gate passes immediately and
nothing resolves twice; `OPAL_NODE_DOWNLOAD=never` keeps the CLI from offering
a download behind the editor's back. On a clean terminal exit the finished
executable is offered for a run (Run -> a terminal whose shell is the exe).

**Why the extension resolves the Node itself** (`client/executables.js`,
the fifth vscode-API-free module): the CLI's resolver never prompts a
non-TTY (exit 69) and its re-run path deliberately skips a `.mjs` entry -
which the vendored `opal-build.mjs` always is. The search follows the CLI's
order and cache layout exactly (a parity test imports `node_download.mjs`
and compares: `distPlatform`, `archiveName`, `pickVersion`, `nodeCacheDir`,
the `<cache>/<version>-<distPlatform>/node` entry): `opal.node.seaPath` ->
`OPAL_SEA_NODE` -> the host Node -> the nvm installs (newest first) -> the
download cache. Capability is the CLI's rule restated: major >= 20 and the
SEA fuse sentinel inside the binary (assembled at run time, never a source
literal, so the split invariant carries).

**The download** follows `opal.node.download` (ask/always/never): the consent
message names the version, the ~size, the exact URL and the destination
*before* anything is fetched; `withProgress` covers fetch -> SHASUMS256
verify -> unpack; a digest mismatch or a missing SHASUMS entry refuses before
unpacking, and the entry lands in the CLI's cache directory (the next CLI run
finds it). The download leg is tested offline against a locally built
tar.gz served by a fake fetch - checksum refusal, cache layout, and the
no-refetch cache hit.

**The `.exe` seam:** `exeOutputPath` appends `.exe` on win32 (the CLI would
too; naming it keeps the displayed path exact), and the program arguments of
`opal.run.arguments` cross the parser behind `--` like Run File.

**e2e (the milestone exit gate):** with a real nvm Node.js 26 found by the
resolver, the vendored bundle builds `examples/exe/simple.rb` into a
standalone executable in ~4 s and the test runs *the executable itself* (no
node beside it) and sees the expected output; where no SEA-capable Node
exists the leg skips. The `vscode` leg is 70 cases.

## 15. M6 results (2026-12-06)

**T3 terminals (the `client/projects.js` half):** Gem Command and Bundle
Command quick-pick a subcommand or free arguments and run the vendored
`exe/gem` / `exe/bundler` in a terminal under the S12 env (the machine's
CRuby gem dirs stay out; `Opal: bundle install` lands rack in
`Gem.default_dir` for `Opal: Serve`). Open IRB Console puts the REPL in a
terminal - the editor pty is a TTY, so reline takes its raw-mode driver.
Serve runs `config.ru` (`opal.serve.port` / `opal.serve.configPath`) through
`exe/up`, one server at a time; exe/up prints no ready line, so the TCP
`waitForPort` probe is the signal for the Open-preview offer.

**The module-format trap, paid twice:** `exe/gem`, `exe/bundler`, `exe/irb`
and `exe/up` splice the runtime JavaScript with raw `require` like `exe/drill`
- as `.mjs` vendor copies they die at boot with `require is not defined`,
masked by `$uncaught_exception`'s `e instanceof Opal.SystemExit` crash (the
M4 unmasking probe caught it again). Only `exe/lsp` and `exe/opal-bundle` are
ESM; the vendor table keeps the six payloads `.cjs`.

**Test Explorer (Testing view, `client/tests.js`):** discovery scans
`opal.test.include` globs (`**/*_test.rb`, `**/test_*.rb`,
`spec/opal/**/*_spec.rb`) for `def test_*` (under `TestCase`/`Minitest::Test`
classes) and `describe`/`it` nesting; whole-file runs spawn once, single
tests go through minitest `-n` / MSpec `-e`. Minitest always runs with
`--verbose` - it hides skip details otherwise - and the parser folds the
`Class#test = 0.00 s = F` verdict lines with the `N) Failure/Error/Skip`
block messages and locations. MSpec runs the *workspace's* `spec/mspec` tree
(present in this checkout and ruby/spec checkouts) through `-fs` with the
same build-time stubs the repo's mspec task passes (`fiddle`, the launchable
formatter) plus `-ropal-parser`, since mspec loads spec files at run time;
without the tree the file reports as errored. The runner payload carries no
test framework, so `vendored-minitest/` rides into `vendor/minitest/` behind
an `-I` (the new TREES copy in `tasks/vscode.mjs`).

**Coverage overlay:** the "Run with coverage" profile adds `--coverage`
(after the bundle, before the file - a trailing one reaches minitest's
option parser instead) and `OPAL_COVERAGE_OUTPUT`; `mergeCoverage` folds the
`dump-<pid>.json` files (1-based line indices, per tasks/coverage.mjs's
model) and the overlay decorates open editors (green/red line backgrounds +
overview ruler), with a status-bar total and a `Opal: Show Coverage Summary`
webview table. Only workspace-internal paths decorate.

**e2e (the milestone exit gate):** through the vendored payloads -
`gem --version`/`list`, `bundler --version`, a piped IRB session answering
42, up's no-rackup-file answer; the minitest engine reporting all four
verdict kinds with the failure's file:line, `-n` single runs, the mspec
engine naming examples with FAILED marks, and a `--coverage` run whose dumps
merge to the fixture's covered line set. The `vscode` leg is 96 cases; the
VSIX is 11.3 MB / 336 files with seven bundles plus the minitest tree.

## 16. M7 results (2026-12-06)

**Icon and listing — no new artwork.** The extension icon is the upstream
Opal logo (the README's "Opal logo by Elia Schito", the gravatar at
`88298620949a6534d403da2e356c9339?s=420`, 420x420 RGBA PNG, sha256
`ad27d682…`): `vscode/images/icon.png` + a provenance/refresh note in
`vscode/images/README.md`, and the README's header reuses the same URL.
(An earlier generated separate logo is abandoned - the product is Opal, it
wears Opal's logo.) The gallery banner is a colour, not a second image:
the logo's dominant quantized colour is a dark gold, so `galleryBanner:
{color "#6b5d10", theme "dark"}`. `manifest.test.mjs` pins the icon field,
the PNG magic + >=128px square, the banner shape and the presence of
README/CHANGELOG/NOTICE. README gained the banner, a no-telemetry +
privacy section and the versions paragraph; `vscode/CHANGELOG.md` starts at
the 3.2.0 packaging (the 0.1.0 skeleton never shipped).

**Version policy, enforced.** The manifest's `version` is the *core* of the
engine's `OPAL_VERSION` (`opal/corelib/version.mjs`, §8's question 2):
`3.2.0dev` -> `3.2.0`. The Marketplace only accepts `major.minor.patch`
(verified against the publishing docs: no semver labels; a pre-release and
a release cannot share one number), so the `dev` cannot ride the number -
a development line packages as a **pre-release** of the core, and dropping
the `dev` marker is what makes the release. `tasks/vscode.mjs` exports
`engineVersionCore`/`engineIsDevelopment`/`checkVersion` and refuses to
package on drift (opt-out `--allow-version-drift`); `statusTooltip` shows
the server-reported engine version next to the extension's own;
`packaging.test.mjs` pins the manifest == engine core (the pairing cannot
rot silently).

**Publishing (S-table M7 item).** `tasks/vscode/publish.mjs` separates the
decisions (pure, offline-pinned in `packaging.test.mjs`) from the side
effects: one plan entry per store - `skip` when the store already carries
the version, `refuse` when it carries a higher one, else `publish`;
pre-release defaults from the engine's dev marker; Marketplace goes through
`vsce publish --oidc` (trusted publishing: `id-token: write`, the GitHub
OIDC token is exchanged at `marketplace.visualstudio.com/_apis/gallery/token`
for a publisher credential - **no org flag exists anymore**, global Azure
DevOps PATs were retired 2026-12-01; `VSCODE_MARKETPLACE_PAT` stays as the
fallback), Open VSX needs `OVSX_PAT` (no federated path). The stores'
"what do you have" endpoints were probed live (Marketplace extensionquery +
`open-vsx.org/api/<ns>/<name>`; `opal/opal` is 404 on both - nothing
published yet), and both parsers are pinned. CI: `.github/workflows/vscode.yml`
(tag `vscode-v*`, workflow_dispatch, daily schedule) builds, packages, runs
the editor leg, uploads the VSIX artifact and publishes it; the dailies are
idempotent by the plan above. `build.yml` gained the `vscode-extension`
matrix entry (`npm install --prefix vscode` + assemble-only + the `vscode`
leg). **Human one-time steps remain**: creating the `opal` publisher (the
§8 Q1 decision holds - `opal.opal` is free on both stores today), the
Marketplace trusted-identity config for this repo, and the `OVSX_PAT`
secret.

**The M7 editor UI leg.** `vscode/test/editor.test.mjs` (node side) drives
`@vscode/test-electron` 3.x (`runTests`, the renamed API) over
`vscode/test/integration/suite.cjs` (runs inside the extension host):
every contributed command registered; no-choice activation shows the once
notice and keeps the server down; `Opal: Enable for this workspace` starts
the vendored server and its reported engine version matches the manifest;
a typed parse error lands as a `source: "opal"` diagnostic; `Thread.new`
answers `unsupported.thread` with its quickfix through
`vscode.executeCodeActionProvider` (the bridge wants a CodeActionKind
*string*, a context object is rejected); an `opal.server.*` write restarts
the server once (S4 proven end to end); Compile to JavaScript and Lint
Workspace fill an editor / the Problems view. `activate()` now returns a
read-only API (`version`, `engineVersion()`, `serverRunning()`,
`serverReady()`, `restarts()`, `choice()`, `lastNotice()`,
`askedFirstRun()`) - the assertions read state, they don't poke at
notification UI internals. No Xvfb is needed: the launch adds
`--ozone-platform=headless --disable-gpu --no-sandbox` and VS Code 1.149
runs fully (8/8 flows, ~6 s); a fresh `--user-data-dir` is what makes the
no-choice notice testable. The leg skips with a hint when the dev deps or
`vendor/` are missing, so the plain matrix legs are unaffected;
`OPAL_VSCODE_BINARY` / `OPAL_VSCODE_CACHE` point it at an existing or
cached VS Code (the download parks in gitignored `vscode/.vscode-test/`).

**Docs (S8 + the user page).** `docs/LSP.md` is the as-built feature spec
of the server, keeping the original plan's section numbering - the 12+
comments across `lib/opal/language-server/`, `tasks/` and `spec/` that cite
`LSP.md §2/§5/§9 P7/§10.6/§13` now cite `docs/LSP.md` (mechanical sed,
same numbers). `docs/vscode.md` is the extension's user guide (install, the
first-run question, features, settings, versions, building, troubleshooting);
`docs/index.md` lists it under "Start here" and the LSP page under
"Digging Deeper"; the root README points at the extension.

**License hygiene (S10).** `vendored-minitest/LICENSE` (MIT, "Copyright (c)
Ryan Davis, seattle.rb" - taken from the published 5.5.1 gem's `README.txt`,
the upstream repo has no LICENSE file), `stdlib/bigdecimal/LICENSE.md`
(bignumber.js 2.1.4's MIT text, which the splice's own comment already
cited by URL), and `vscode/NOTICE.md` - the inventory of redistributed code
the bundles carry (minitest, IRB/Reline, bignumber.js, seedrandom, js-yaml;
acorn, terser, the source-map stack, ws, chrome-remote-interface, commander)
plus the logo provenance and the no-telemetry statement. NOTICE ships in
the VSIX (now 350 files, 11.34 MB).

**The single-bundle dedup experiment, measured (the §8 Q6 open question).**
Over the seven vendor payloads (33.9 MB): per-file gzip 11.35 MB vs
gzip-of-the-concatenation 11.35 MB - **zero** saving, because the VSIX's
deflate (32 KB window) cannot bridge the files; with a 1 MB+ dictionary the
redundancy is real: per-file xz 9.51 MB vs concatenation xz 5.38 MB, ~43%
of the compressed payload is shared toolchain code. Capturing that in the
VSIX means shipping one payload the extension unpacks on first run (like
drill's payload cache) - ~2 MB saved with node-decodable brotli, ~6 MB with
xz/zstd if a decoder is bundled - or rebuilding the seven bundles around a
shared static graph. Decision for now: **keep the seven bundles** - 11.34 MB
is a normal VSIX, the CJS/ESM split and the per-exe relocatability are load-
bearing (§15's module-format trap), and one boot-everything program trades
away what the split bought. Reopen if the stores make size a real
constraint; the xz numbers bound the prize.
