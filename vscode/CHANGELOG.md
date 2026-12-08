# Opal for VS Code - release notes

The extension's version follows the Opal toolchain it bundles (see "versions" in
`README.md`): `3.2.0` carries the language server, compiler, runner, REPL, gems
and dev server of the **Opal 3.2.0** line. While the engine version still ends
in `dev`, the VSIX is packaged as a pre-release.

## 3.2.0

Everything below ships in the extension - the toolchain is bundled, there is
nothing to install or point at.

**Editor intelligence** (the bundled `exe/lsp`)

- Parse diagnostics while typing, plus the Opal-API gate with one-keystroke
  quickfixes: *Use String#\<non-bang\>*, *Use +=*, *Remove this require*,
  *Remove this call*, *Extract to local variable*, *Extract to method*.
- The x-string JavaScript gate: a broken ` %x{}` body in a
  `# backtick_javascript: true` file is flagged at its Ruby position.
- The full-compile gate on save (`compile`, `compile-warning`).
- Completion with documentation resolve, hover, signature help, definition,
  references, rename, type hierarchy, document and workspace symbols, folding
  and selection ranges, semantic tokens, inlay hints, on-type `end` completion,
  formatting through the configured external command.

**Run and compile** - Run File / Run Selection / Run Again / Run in Chrome /
Run in Firefox, Compile File / Compile App (source maps, `--minify`,
`--mangle`, `--library`), Watch File, Show Compiler S-Expression, all in editor
terminals with the right Node.js environment and `$0`, driven by the
`opal.compiler.*` / `opal.compile.*` settings.

**Executables** - `Opal: Build Executable` builds a standalone program
(`--compile-to-exe node`), finding a suitable Node.js or - with your consent -
downloading an official, checksum-verified one, then offering to run the result.

**Debugging** - `Opal: Debug File` / `Opal: Debug Again` build the active file
as a debuggable directory artifact (under `.opal-debug/`) and run it under the
VS Code debugger: breakpoints and call-stack frames bridge back to the Ruby
sources you edit, and the JavaScript inside `%x{}` x-strings breaks and steps
at its own lines in the same session (x-string mirror sources). `opal.debug.*`
settings plus an `Opal: Debug directory build` launch snippet. `Opal: Debug
File (Ruby Adapter)` runs the same artifact under the extension's built-in
`opal` debug adapter: Ruby-positioned frames (the dispatch machinery hidden),
Ruby values - locals through `#inspect`, Array/Hash/Struct trees expanding on
click - a Ruby debug console (hover and watch included; a `%x{}` body's frame
evaluates JavaScript), a "Ruby raises" exception filter plus per-class
exception breakpoints (a Ruby class name stops its raises and its
subclasses', like `rescue`; `!Name` excludes a class), machinery-transparent
stepping (the Opal
internals are hopped, never stopped in), a Loaded Sources list and an
`Opal: debugging` status-bar entry, with an
`Opal: Ruby debugger on a directory build` launch snippet.

**Projects** - `Opal: Gem Command`, `Opal: Bundle Command`,
`Opal: Open IRB Console`, `Opal: Serve` (+ `Opal: Open Preview`),
`Opal: Lint Workspace`, and a **Testing**-view Test Explorer over minitest and
MSpec files with a `--coverage` profile that decorates the editors and fills the
`Opal: Show Coverage Summary` table.

**Activation** - the extension asks once (with the compatibility explanation)
before analyzing any Ruby file, so it stays quiet in projects that are not
built with Opal; `opal.server.enabled` and the status-bar menu revisit that
choice.

## 0.1.0 (never published)

The starting point: a language-server launcher that pointed at a `exe/lsp` built
from a checkout, with no toolchain commands and nothing bundled. Replaced by the
`3.2.0` packaging, which bundles the toolchain and runs it on the editor's own
Node.js.
