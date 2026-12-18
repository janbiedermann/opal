<h1 align="center">
  <img src="https://secure.gravatar.com/avatar/88298620949a6534d403da2e356c9339?s=256"
  align="center" title="Opal logo by Elia Schito" width="96" height="96" alt="The Opal logo" />
  <br/>Opal for VS Code
</h1>

The [Opal](https://opalrb.com) toolchain in your editor: Ruby analysis with
Opal's own semantics (diagnostics with one-keystroke quickfixes, completion,
hover, navigation), running programs, compiling to JavaScript and building
single-file executables. The language server, the compiler and the runner ship
inside the extension - nothing to install, nothing to point at.

## Compatibility - read this first

Opal analyzes Ruby with **Opal's semantics, not CRuby's**: its diagnostics and
quickfixes (`String` is immutable, there is no `Thread`, no `fork`) appear in
every Ruby file. The widely installed Ruby extensions - Ruby LSP, rebornix
Ruby, Solargraph, Sorbet - can answer the same file with CRuby semantics at the
same time, and VS Code merges their results. Enable Opal where the project
builds with Opal; leave it off elsewhere.

Because there is no reliable way to tell an Opal project from any other Ruby
project, the extension asks once: the first Ruby file you open shows a notice
with **Enable everywhere** / **Enable here** / **Not now**. The choice is
stored in `opal.server.enabled` (user scope, with a workspace override) and
never re-asked; `Opal: Enable for this workspace`, `Opal: Disable` and the
status-bar item let you revisit it.

## How it runs

Every toolchain process - the language server today, the compiler and the
runner next - runs on a Node.js chosen in this order:

1. `opal.node.path`,
2. the editor's own Node.js (VS Code's Electron, `ELECTRON_RUN_AS_NODE=1`),
3. the `node` on `PATH`,
4. otherwise the extension offers to download an official Node.js build
   (nodejs.org, checksum-verified) - `opal.node.download` controls that.

The machine's CRuby gem environment (`GEM_HOME`, `GEM_PATH`, `IRBRC`) is never
inherited by toolchain processes; `opal.gemPaths` sets what Opal searches.

## Commands

`Opal: Show Syntax Tree` and `Opal: Compile to JavaScript` answer for the
active Ruby file (editor context menu too); `Opal: Lint Workspace` runs the
same parse + x-string JavaScript gate the editor uses over a whole folder and
fills the Problems view. `Opal: Run File`, `Run Selection`, `Run Again`, `Run
in Chrome`, `Run in Firefox`, `Compile File`, `Compile App`, `Watch File` and
`Show Compiler S-Expression` drive the bundled toolchain in editor terminals
with the right environment and `$0`; `Opal: Build Executable` turns the
active file into a standalone program (finding or downloading a suitable
Node.js first, as in "How it runs") and offers to run it when the build
terminal closes. `Opal: Gem Command` and `Opal: Bundle Command` drive the
bundled `gem` and `bundler` in a terminal (pick a subcommand or type your
own arguments), `Opal: Open IRB Console` starts the REPL, and `Opal: Serve`
runs the workspace's `config.ru` through the dev server - when the port
answers, `Opal: Open preview` opens it in the editor browser. `Opal: Debug
File` and `Opal: Debug Again` run the program under the debugger (below). The
**Testing** view runs discovered tests (below); `Opal: Show Coverage Summary`
shows the coverage table. `Opal: Enable for this workspace`,
`Opal: Disable`, `Opal: Restart Language Server` and `Opal: Menu` (the
status-bar item) manage the choice.

## Debugging

`Opal: Debug File` builds the active Ruby file in directory mode (with its
source maps) under `.opal-debug/<file>/` and launches a Node.js debug
session on the artifact. You debug your sources, not the output: set
breakpoints in the Ruby file as usual, and the call stack names that file.
One session covers both halves of Opal's Ruby - the JavaScript inside
`%x{}` x-strings breaks and steps at its own JavaScript lines through the
x-string *mirror* sources (open `.opal-debug/<file>/opal/src/…/
<file>.rb.x<N>.js` to set those breakpoints; JS locals and the debug
console read them as JavaScript). Corelib/runtime frames are stepped over
by default. `opal.debug.*` controls the entry pause, the mirror sources,
that step-over and the output directory; the **Node.js: Create launch.json**
snippets carry an `Opal: Debug directory build` entry for a hand-written
configuration.

`Opal: Debug File (Ruby Adapter)` builds the same artifact but runs it under
the extension's own `opal` debug adapter instead of js-debug: call-stack
frames come positioned in your Ruby (the Opal dispatch machinery is hidden),
variables show Ruby values - locals rendered by `#inspect`, with Array,
Hash and Struct trees expanding as you click them - while a `%x{}` body
still reads as JavaScript. The debug console, hover and watch evaluate
Ruby (a `%x{}` body's frame evaluates JavaScript). Exception breakpoints
offer a "Ruby raises" filter (all raises, before `rescue`) and per-class
breakpoints: a Ruby class name (`KeyError`, or `StandardError` to cover
its subclasses) stops like a `rescue` would, and `!` before a name
(`!KeyError`) excludes that class from the pause. Stepping never stops
inside Opal's own machinery -
step in/over/out hop the dispatch chain and land in your Ruby (or in the
x-string body). The **Loaded Sources** pane lists the Ruby files and
mirror sources the session was built from, and the status bar shows an
`Opal: debugging` entry while such a session runs.
The **Opal: Create launch.json** snippets carry an
`Opal: Ruby debugger on a directory build` entry for a hand-written
`"type": "opal"` configuration.

## Testing and coverage

The **Testing** view (beaker icon) scans the `opal.test.include` globs for
minitest files (`class X < Test::Unit::TestCase` with `def test_*` - the
minitest framework ships inside the extension) and MSpec files (`describe` /
`it`; running those needs the workspace's own `spec/mspec` tree, as in a
ruby/spec checkout). Run a whole file or a single test - failures show with
the file:line from the test report. The **Run with coverage** profile
additionally decorates open files (green covered / red uncovered statement
lines, overview ruler marks), puts the total in the status bar, and
`Opal: Show Coverage Summary` opens the per-file table.

## Settings

| key | meaning |
|---|---|
| `opal.server.enabled` | run the language server (`null` = not chosen yet) |
| `opal.server.opalHome` | an Opal checkout, so navigation into corelib/stdlib lands there |
| `opal.server.formatter` | external formatter command (empty = no formatter advertised) |
| `opal.server.trace` | `off` / `messages` / `verbose` JSON-RPC logging in the Opal output channel |
| `opal.node.path` | the Node.js that runs the toolchain |
| `opal.node.download` | `ask` / `always` / `never` for the official-Node offer |
| `opal.node.seaPath` | the Node.js used to build single-file executables (empty searches the host, nvm and the download cache) |
| `opal.gemPaths` | gem directories searched (`GEM_PATH`) |
| `opal.compiler.*` | run/compile options: `arityCheck`, `await`, `sourceLocation`, `dynamicRequire`, `missingRequire`, `gems` |
| `opal.compile.*` | output shaping: `minify`, `mangle`, `dce`, `esm`, `library`, `noOpal`, `outputDirectory` (Compile App) |
| `opal.run.arguments` | ARGV for Run File |
| `opal.debug.stopOnEntry` / `.xstringSourceMaps` / `.skipCorelib` / `.outputDir` | the debug build and launch (see Debugging) |
| `opal.serve.port` / `opal.serve.configPath` | the port and rackup file for Opal: Serve |
| `opal.test.include` / `opal.test.exclude` | globs the Testing view scans / skips |
| `opal.browser.chrome` / `.firefox` | browser binaries for the `-R` runners (empty searches PATH, as the runners do) |

## Privacy, licensing and versions

The extension collects **no telemetry** and sends nothing anywhere on its own:
the only network traffic in a session is one you start - a gem or Bundler
command talking to its gem source, or the Node.js download you consent to
(`opal.node.download`).

MIT licensed like the rest of Opal; `NOTICE.md` lists the third-party code the
bundled toolchain carries (terser, source-map, acorn, ws, js-yaml, seedrandom,
bignumber.js, minitest, the vendored IRB/Reline).

The extension's `version` tracks the Opal version the bundled server reports
(`RUBY_ENGINE_VERSION`): `4.1.0` here means "the toolchain of the Opal 4.1.0
line". `npm run build-vscode` refuses to package when the two drift apart.

## Building and running from the repository

The payload under `vendor/` and the `.vsix` are generated build outputs, like
the `exe/*` bundles they copy:

```sh
npm install --prefix vscode       # the client's vscode-languageclient (and the editor leg's test tools)
npm run build                     # the exe bundles first
npm run build-vscode              # assembles vscode/vendor/ and packages the VSIX (needs npx)
npm run build-vscode -- --assemble-only   # vendor/ only (F5 development host)
```

Then `F5` (Run Extension) or install the produced `.vsix`. The pure logic is
unit-tested with the repository suite (`npm test`, the `vscode` leg); that same
leg also drives a real editor through `@vscode/test-electron` - it runs when the
dev dependencies above are installed and a display is available (`xvfb-run -a
npm test`, as CI does), and skips with a hint otherwise.
