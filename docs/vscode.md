# Opal for VS Code

The editor guide: what the **Opal for VS Code** extension does and how to
use it. The extension is maintained in this repository (`vscode/`), and the
toolchain it uses is **bundled** — installing the extension is the only
step; nothing to point at, no checkout needed.

## Installing

Install `opal.opal` from the Visual Studio Marketplace or from Open VSX
(the `Opal` entry in the editor's Extensions view). Both stores carry the
same package; the extension's version is the Opal version of the toolchain
it bundles (see "Versions" below). Pre-release builds of development lines
are published as pre-releases — enable "Auto Update Pre-Release" on the
extension's page to take them.

## First run: the one question

The extension analyzes Ruby files, and Opal's Ruby is not CRuby's: the
analysis flags things Opal cannot run (a bang String method, `Thread.new`)
and misses nothing about Opal's own API. So the first time you open a Ruby
file, it asks once — **Enable everywhere**, **Enable here**, or **Not
now**. Until you choose, the extension stays quiet. The choice is
`opal.server.enabled` (user or workspace scope); the status-bar item
(`Opal`, `Opal: analyzing`, or `Opal: off`) opens a menu that revisits it,
restarts the server, or runs Lint Workspace.

## What you get

**While typing** (the bundled language server — see
[the language server guide](LSP.html)):

- Parse diagnostics at exact ranges, including the x-string JavaScript
  gate: a broken `` %x{ }`` body in a `# backtick_javascript: true` file
  is flagged at its Ruby position.
- The Opal-API gate with one-keystroke quickfixes: *Use String#\<non-bang\>*,
  *Use +=* (no mutable `String#<<`), *Remove this require* (a stdlib Opal
  lacks), *Remove this call* (`Thread.new`/`Fiber`/`Data.define`),
  *Extract to local variable*, *Extract to method*.
- The full-compile gate on save: what the parser accepts but the compiler
  refuses, plus Opal's own compile warnings (`code: compile-warning`).
- Completion (with documentation), hover, signature help, go-to-definition
  into Opal's own corelib/stdlib, references, rename, type hierarchy,
  document and workspace symbols, folding, selection ranges, semantic
  tokens, inlay hints, on-type `end` completion, and formatting with the
  built-in layouter or the command you configure
  (`opal.server.formatter` = `"builtin"` or a command). The built-in
  layouter follows the file's editor `tabSize`/`insertSpaces` for its
  indents, and breaks over-long lines at `opal.server.formatterWidth`
  (default 120).

**Run and compile** — commands (`Ctrl/Cmd+Shift+P`, "Opal: …") and keybinding
`Shift+F6` for Run File; all run in editor terminals with the right
environment:

- Run File / Run Selection / Run Again / Run in Chrome / Run in Firefox.
- Compile File / Compile App (source maps, `--minify`, `--mangle`,
  `--library`) — the `opal.compile.*` settings are the command line.
- Watch File; Show Compiler S-Expression.
- `Opal: Build Executable` builds a standalone program
  (`--compile-to-exe node`); it finds a suitable Node.js or — asking you
  first — downloads an official checksum-verified one.

**Debug**:

- `Opal: Debug File` dir-builds the active file into
  `.opal-debug/<name>/` (disposable output — gitignore it) and starts a
  Node.js debug session over the artifact's source maps. Breakpoints go
  where they always go: in the Ruby file you edit — frames name that
  file. `Opal: Debug Again` rebuilds and restarts the last entry.
- One session covers both languages: the JavaScript inside x-strings
  breaks and steps at its own lines through the x-string *mirror*
  sources (open `<name>.rb.x<N>.js` under
  `.opal-debug/<name>/opal/src/…` to set those breakpoints or read JS
  locals).
- `opal.debug.stopOnEntry` (pause at the entry so early breakpoints
  bind), `opal.debug.xstringSourceMaps`, `opal.debug.skipCorelib`
  (step over runtime frames) and `opal.debug.outputDir` control it; the
  contributed *launch snippets* show the same config for a hand-written
  `launch.json`.

**Projects**:

- `Opal: Gem Command` and `Opal: Bundle Command` (quick pick or free
  arguments) drive the bundled `gem`/`bundle` exes.
- `Opal: Open IRB Console` opens the bundled REPL in an editor terminal.
- `Opal: Serve` + `Opal: Open Preview` run `exe/up` and open the browser
  preview once the port answers.
- `Opal: Lint Workspace` runs the parse gate headlessly over a folder and
  fills the Problems view.
- A **Testing**-view Test Explorer over minitest and MSpec files, with a
  `--coverage` profile that decorates the editors and fills the
  `Opal: Show Coverage Summary` table.

## Settings

Everything is under `opal.*` and documented in the Settings editor:
`opal.server.*` (enablement, trace, formatter), `opal.compiler.*` /
`opal.compile.*` (the run/compile command lines), `opal.run.*`,
`opal.debug.*` (the debug build and launch), `opal.gem.*`,
`opal.up.*`, `opal.node.*` (which Node.js runs the toolchain, and the
download consent), `opal.test.*`, `opal.coverage.*`, `opal.trace`.

Two worth knowing:

- `opal.node.download` — the toolchain runs on a Node.js it ships decisions
  for: a Node 22+ in `PATH` is used; a single-file executable build may ask
  to download an official one, and nothing is downloaded without your OK.
- The extension sends no telemetry; the only network traffic in a session
  is one you start (a gem source, or the consented download).

## Versions

The extension's version is the core of the Opal version its bundled server
reports: `4.1.0` means "the toolchain of the Opal 4.1.0 line" — the pairing
is enforced at packaging time (`npm run build-vscode` refuses to package
when the manifest and the engine version drift apart) and shown in the
status-item tooltip (`… - Server: Opal 4.1.0dev`). While the engine version
carries `dev`, published packages are pre-releases of that number.

## Building from the repository

```sh
npm run build                        # the exe bundles first
npm install --prefix vscode          # the client dependency + editor-leg tools
npm run build-vscode                 # vendor/ payload + the .vsix
npm run build-vscode -- --assemble-only   # vendor/ only (F5 development host)
npm run build-vscode -- --pre-release     # pack explicitly as a pre-release
```

`F5` in a `vscode/` window runs the development host; the produced `.vsix`
installs like the store package. The tests ride the repository suite —
the `vscode` leg (`npm test`) unit-tests the pure client logic and, when
the dev dependencies are installed, drives a real VS Code headlessly
through the notice, the gates, the diagnostics, the quickfix, the
restart and the debug (breakpoints in the Ruby file and the x-string
mirrors) flows (no display needed; CI caches the editor binary).

Publishing (`tasks/vscode/publish.mjs`, run by the `vscode` CI workflow)
sends the packaged VSIX to the Marketplace (via GitHub trusted publishing,
no secret) and Open VSX (`OVSX_PAT`), skipping any store that already
carries the version. See `VS CODE.md` §7 M7 for the release pipeline.

## Troubleshooting

- **Nothing analyzes**: the choice was "Not now" — click the status-bar
  item and pick an Enable entry.
- **A toolchain command says it cannot find Node.js**: set
  `opal.node.path` to a Node.js 22+.
- **The server died**: the status item shows the failure; its menu
  restarts it. The `Opal Language Server` output channel has the protocol
  log (`opal.trace`).
- Licensing: `vscode/NOTICE.md` lists the third-party code the bundles
  carry.
