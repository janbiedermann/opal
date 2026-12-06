# Opal for VS Code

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
answers, `Opal: Open preview` opens it in the editor browser. `Opal: Enable for this workspace`,
`Opal: Disable`, `Opal: Restart Language Server` and `Opal: Menu` (the
status-bar item) manage the choice.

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
| `opal.serve.port` / `opal.serve.configPath` | the port and rackup file for Opal: Serve |
| `opal.browser.chrome` / `.firefox` | browser binaries for the `-R` runners (empty searches PATH, as the runners do) |

## Building and running from the repository

The payload under `vendor/` and the `.vsix` are generated build outputs, like
the `exe/*` bundles they copy:

```sh
npm run build                     # the exe bundles first
npm run build-vscode              # assembles vscode/vendor/ and packages the VSIX (needs npx)
npm run build-vscode -- --assemble-only   # vendor/ only (F5 development host)
```

Then `F5` (Run Extension) or install the produced `.vsix`. The pure logic is
unit-tested with the repository suite (`npm test`, the `vscode` leg).
