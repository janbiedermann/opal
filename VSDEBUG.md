# VSDEBUG.md — visual debugging of Opal programs in VS Code (working document)

Status: **shipped**, Dec 2026. Branch `embrace_and_debug`. This is the
design doc promised by `VS CODE.md` §8 decision 4 (debugger half; the formatter
doc is still pending). Both milestones implemented: **M-A** (js-debug flow:
the compiler option `--xstring-source-maps`, the extension command
`Opal: Debug File`, the dir-mode map bridge in `builder.mjs`) and **M-B**
(the `opal` DAP adapter: `vscode/adapter/` bundled to `vendor/opal-dap.mjs`,
contributed as debug type `"opal"`, command `Opal: Debug File (Ruby
Adapter)`). §10 and §11 carry the as-built state; §7/§8 read as the decided
history. Every leg runs in CI: the `vscode` suite's e2e (`vscode/test/
adapter.test.mjs`) plus the headless editor leg (`vscode/test/editor.test.mjs`
driving `vscode/test/integration/suite.cjs`).

Everything below marked **VERIFIED** was probed end-to-end in this repository
(VS Code 1.149 headless, bundled js-debug 1.140.1, Node.js 22/24, Opal tree at
`d92a3f890`); probe harnesses under `tmp/dbg/` are scratch and can be
regenerated (see Appendix A).

## 0. Goal

Debug Opal programs from the VS Code debugging UI — breakpoints, step, call
stack, variables, exception handling, debug console — for all three shapes of
"Opal code":

1. **pure Ruby** (app code, corelib/stdlib),
2. **pure JavaScript** (x-string bodies, `opal/runtime/*.js`, vendored npm JS
   under `stdlib/dependencies/`),
3. **mixed Ruby with embedded JS x-strings** (one method containing both).

## 1. Executive summary

* **A run-compiled-artifact-under-node model works today.** Compile with
  source maps (the default), launch the artifact with js-debug, and VS Code's
  standard JS debugger gives Ruby-file breakpoints, Ruby-line stops, stepping,
  and Ruby-named locals — **VERIFIED end-to-end in both artifact shapes**
  (directory build and the single-file bundle).
* **Source maps are the entire mechanism.** V8 itself never resolves
  original-source URLs: a raw `Debugger.setBreakpointByUrl` for a `.rb` URL
  answers `locations: []` (**VERIFIED**, raw-CDP probe). All Ruby-side
  binding is client-side source-map arithmetic, which js-debug already does.
* The debugger must target **`node <artifact>`**, not `exe/drill` or
  `exe/ruby`. exe/drill's own child process attaches by auto-attach but
  js-debug does not bind Ruby breakpoints to it (**VERIFIED**, see §6.4);
  exe/ruby and the SEA exes run everything in-process through `eval` — no
  script, no map, no debug surface.
* Mixed x-string code has to be debugged from **both sides**: the source-map
  Ruby view shows the body as Ruby text (not enough to debug the JS — §5a),
  while a **JS view** of the same session — native breakpoints/steps/REPL in
  the generated file with maps off — debugs the body as real JavaScript
  (**VERIFIED**, suite 5). The polished form — x-string **mirror sources** in
  the map (§5a(ii)) — is now **implemented** (`--xstring-source-maps`) and
  **VERIFIED** end-to-end (suite 6): one session breaks in the `.rb` *and*
  in the body as JavaScript.
* What js-debug does **not** give us is Ruby *semantics* in the UI: Ruby value
  rendering, a Ruby REPL, Ruby-aware exception filters. That is the axis on
  which the two real options differ (§7): **Option A** = generate js-debug
  launch configs from the extension (cheap, ~all mechanics work); **Option B**
  = a small custom DAP adapter over CDP that adds the Ruby layer (full story,
  weeks of work). **Option C** (TracePoint / instrumentation-based pausing) is
  rejected with evidence (§8).
* Recommended sequence: **A first, then B's features folded into an inline
  adapter** — the extension can ship A's launch-config generation immediately
  without any new debugger code. **Done in that order**: M-A shipped first
  (§10), then M-B's inline adapter (§11); both are pinned by the editor leg
  under their own commands.

## 2. How VS Code debugging composes

VS Code speaks DAP (Debug Adapter Protocol) to a debug adapter; for Node.js
that is **js-debug** (`ms-vscode.js-debug`, bundled, `type: "node"` /
`pwa-node`), which speaks CDP (Chrome DevTools Protocol) to V8. The layering
that matters here:

* V8/CDP knows only *generated* JavaScript: script URLs, `(line, column)` in
  generated code, raw JS scopes.
* js-debug owns **all** source-map work: it fetches the map for each script
  (`//# sourceMappingURL`, file, sidecar or `data:` URI; plain and `sections`
  **index** maps are both handled — **VERIFIED**), computes
  `generatedPositionFor` to bind breakpoints, and rewrites stack frames,
  scopes and locations back to original coordinates.
* js-debug also handles child processes (**auto-attach**: it injects a
  bootloader through `NODE_OPTIONS`, which every descendant inherits), file
  watching, skipFiles/blackboxing, and the UI contract (inline values,
  exception menus, restart, etc.).

Consequence: any Opal debugging story that ends with V8 pausing gets the whole
VS Code UI "for free"; only *semantics above the pause* (what a Hash looks
like, what `total.length` means in the console) need custom work.

## 3. What Opal already provides

* **Source maps, on by default.** Every compile emits maps; `docs/source_maps.md`
  documents `-P`/`--no-source-map` and the Builder API. Two shapes
  (`lib/opal/compiler/source_map/{file,index}.mjs`):
  * **directory mode** (`node exe/opal --directory -o OUT app.rb`): one
    `index.js` boot file plus per-require `.js` + `.map` files; the `.rb`
    sources are **copied** to `OUT/opal/src/<requirable name>` with
    `sourceRoot` pointing there (maps carry **no** `sourcesContent`);
  * **single-file mode** (the default): one `index.js` whose
    `//# sourceMappingURL` is a **data: URI holding an index map**
    (`sections` per required file, `sourceRoot ""`, full `sourcesContent`
    embedded — corelib/runtime Ruby included). **VERIFIED**: 95 sections for a
    trivial probe app.
* **Ruby-name preservation in generated code.** The compiler keeps Ruby locals
  as JS variable names and names block/method functions
  (`greet`, `block (2 levels) in <main>`, …), so js-debug's scope display and
  call stack read as Ruby without any extra work — **VERIFIED**.
* **x-string mappings.** Each x-string body line maps back to its Ruby line;
  a breakpoint inside a multiline `%x{}` hits and reports the Ruby line —
  **VERIFIED** (dir mode and bundle mode). Note this is the **Ruby view** of
  the body only; debugging the body *as JavaScript* needs the JS view (§5a).
* **drill runner seams**: `exe/drill`'s system runner honors runner options —
  `drill --runner-options '{"debug":true}'` keeps the built
  `opal-system-runner.js` **in the current directory** instead of a temp dir,
  and `{"directory":true}` makes it a directory build (`lib/opal/drill/runners/system.mjs`).

## 4. Artifact shapes and their debug profiles

| shape | produced by | map | original sources | debug verdict |
|---|---|---|---|---|
| dir build `OUT/index.js` | `exe/opal --directory`, drill `directory:true` | per-file `.map` sidecars | copied under `OUT/opal/src/` | best for stepping into corelib with real files |
| single-file `index.js` | `exe/opal`, drill default (tempdir) or `debug:true` (cwd) | data-URI index map | embedded `sourcesContent` | works; needs `resolveSourceMapLocations` care (§6.3) |
| `node exe/drill app.rb` (default flow) | drill system runner | same maps, but in a **spawnSync child** | as above | breakpoints stay unbound (§6.4) — not the debug entry point |
| `exe/ruby`, `exe/gem`, SEA `.exe` | in-process runtime + `eval`'d script | none usable | script text only | not a debug target |
| browser artifacts (`-R chrome`/`-R firefox`) | drill browser runners | same maps | as above | see §9; `--esm --directory` currently boots broken |

## 5. Verified end-to-end behavior in VS Code

Headless VS Code 1.149 driving real js-debug with an inline config over a
`# backtick_javascript: true` probe app (method + block + one-line backtick +
multiline `%x{}` + Hash/nil/Symbol values):

**Directory build, launched as `type:node program:OUT/index.js`:**

* `setBreakpoints` on the **original workspace `.rb`** file: first response is
  "Unbound breakpoint", then the adapter emits `breakpoint` events with
  `verified: true, line: 7/15, column: 21/3` once the script+map load — the
  columns land on the exact x-string statement.
* Both stops report `stackFrames` whose top frame is `probe.rb` at the Ruby
  line (7 inside the `%x{}`, 15 in the block).
* Call stack below the app frames shows **real Ruby corelib frames** —
  `Array(3).$$each` at `corelib/array.rb:1107`, `Opal.yield1` at
  `runtime/proc.rb:147` — source-mapped to corelib `.rb` (from copied sources;
  bundle mode covers them via embedded `sourcesContent`).
* `scopes`/`variables` on the top frame: `Local` scope with the Ruby locals
  (`doubled`, `msg`, `total`, `i`) and Ruby values rendered as JS (strings as
  `'hello n1'`).
* `next`/`stepIn`/`stepOut` walk Ruby lines: stepping into `greet` lands on
  line 3, `next` visits 5, 8, and returns to the caller's line — **VERIFIED**.
* `evaluate` (hover context) on `i + 1` answers `3`.

**Single-file bundle, launched directly (`node opal-system-runner.js`, kept in
the repo root via drill `debug:true`, `resolveSourceMapLocations: null`):**

* breakpoints **verified immediately** on the original file, at Ruby lines
  with columns (`line 17 col 16`, `line 7 col 21`); first hit lands on the
  `.each` line; clean terminate. Reproduced twice.

**Known gaps inside the working flow** (these are the js-debug semantics gap,
not plumbing):

* `stackFrames` come with **no `variablesReference`** shortcut — VS Code's
  `scopes` request works fine; a naive client reading the frame field gets
  nothing (**VERIFIED**; matters for Option B design, not for VS Code).
* The Variables tree shows JS internals: Ruby `nil` appears as the `nil`
  class object, Hashes as `Map`-shaped objects, boxed `$dstr` Strings as
  `[String: …] { encoding… }` wrappers; scope lists leak helper entries
  (`$dstr`, `$$1` block functions, `this`) — cosmetic in dir mode, but a real
  UX wall for Ruby users.
* The debug console evaluates **JavaScript**, not Ruby (hover/watch
  expressions are JS).
* "Pause on caught exceptions" fires on **every Ruby `rescue`** — rescue is
  compiled to JS `try/catch`, so corelib's constant rescues flood the UI; the
  filter must default to uncaught-only.

### 5a. Debugging the JavaScript *inside* x-strings

With the maps ON (the Ruby view), an x-string body is *displayed as Ruby text*:
the stop lands on the Ruby line, locals carry Ruby names, and interpolated
values appear — but the body is **not debugged as JavaScript**:

* a **single-line backtick body** splices inline into one generated JS
  expression and shows as one Ruby line — its JS statements are not
  individually reachable;
* a **multiline `%x{}` body** shows its source lines (they *are* JS text in
  the Ruby file), but `#{…}` regions are Ruby text while the running code is
  compiled JS (`$dstr("hello ",name)`), so what you read ≠ what executes;
* stepping, column-level breakpoints and watch expressions inside the body
  are limited to what the Ruby-line mappings expose.

Two ways to get a real **JS view** of the body:

**(i) Works today — debug the generated file (VERIFIED end-to-end, suite 5).**
In directory mode each Ruby file becomes its own on-disk script
(`OUT/opal/3.2/<name>.js`) with the x-string bodies spliced **verbatim**
(one-line backticks and multiline bodies alike), and a sibling `.map`.
js-debug can debug that script natively: launch with
`"resolveSourceMapLocations": ["!**/out/**"]` to turn maps off for generated
files, then breakpoints on the body's *JS* lines bind directly. Verified
behavior: stop in the one-line backtick body at its JS line, locals show
`msg` = `'hello n1'` (Ruby locals compile to plain JS locals, so the JS view
reads them natively), `next` advances **JS** lines, and the debug console
evaluates **real JavaScript** in that frame (`msg.length + msg.length` →
`16`). Pairing a "Ruby view" config and a "JS view" config covers both sides
of the same code with zero new code.

**(ii) The right shape — x-string *mirror sources* in the source map
(IMPLEMENTED + VERIFIED end-to-end, suite 6, 13/13).** The body becomes a
first-class debuggable JS document instead of being read out of the generated
soup. Compiler option `xstring_source_maps` (CLI `--xstring-source-maps`, off
by default):

* `lib/opal/compiler/source_map/xstring.mjs` records an `XstrRegion` per
  body (built in `nodes/x_string.mjs` while fragments compile);
* each x-string gains a map source `<file>.rb.x<N>.js` holding the body
  verbatim inside a two-line `function opal_xstr_N() { … }` shell; body
  fragments map to it at **body-local coordinates** (line = 2 + body-line
  index, column = body-relative), while `#{…}` interpolation spans keep
  mapping to their Ruby span in the `.rb` — stepping through an interpolation
  shows Ruby;
* directory mode **materializes** the mirrors next to the copied sources
  (`out/opal/src/.../probe.rb.x0.js`) and lists them in the `.map`'s
  `sources`; bundle mode adds them to the index map's
  `sources`/`sourcesContent`. Generated JavaScript is **byte-identical** to
  the flag-off output — mirrors are map sources, not executed code;
* result (suite 6, maps ON, one launch): Ruby statements break in the `.rb`,
  one-line backtick *and* multiline bodies break in their mirror at JS lines,
  mirror frames show the body's JS locals (`doubled='hello n1hello…'`), the
  debug console evaluates JavaScript (`doubled.length` → `16`), and `next`
  steps over the mirror's lines. Verified with `resolveSourceMapLocations:
  null` so both views coexist.
* Caveats: a *single-line* body maps as one segment, so breakpoints inside
  it snap to the body start (write substantial bodies as multiline `%x{}`);
  the mirror's body keeps `#{…}` verbatim, so the mirror file is *not*
  parseable standalone JS (editor lint may complain — cosmetic);
  the dir-mode artifact grows (5.0 MB → 18 MB on the probe: mirrors +
  bigger maps); and the option stays OFF by default because mapped
  x-string frames would change Ruby backtraces, which the runtime matrix
  pins (probed with `--enable-source-maps`: the frame
  `runtime/misc.rb:104:in 'klass.run_end_procs_and_exit'` — that method
  tops an x-string — reads `runtime/misc.rb.x10.js:3` with the flag on;
  drill formats its Ruby backtraces from the same maps via
  source-map-support).

An extension-only variant was possible (a virtual document plus a
DebugAdapterTracker rewriting breakpoints from a build-time manifest — the
`xstring_lint.mjs` walk already extracts bodies), but the compiler change was
the smaller total cost and benefits every adapter (Option B included).

## 6. Traps found (each cost a probe cycle)

1. **V8 never resolves original-source URLs.** Raw CDP `setBreakpointByUrl`
   with any `.rb` URL answers `locations: []` in *every* artifact shape. The
   client must map Ruby line → generated position; js-debug does this, so the
   "it just works" cases are js-debug doing source-map math, not V8.
2. **A breakpoint set before the script loads answers "Unbound"** and only
   flips to verified via `breakpoint` events after `scriptParsed` + map
   resolution (~1–3 s for the 5.4 MB / 95-section map). A short program
   finishes first: a *stopped-at-entry* pause (`stopOnEntry`, `--inspect-brk`)
   or a slow app is needed for reliable early breakpoints.
3. **js-debug's `resolveSourceMapLocations` defaults to the workspace
   folder.** An artifact outside the workspace (drill's `/tmp/opal-system-runner-*`)
   silently gets **no map resolution** — the trace shows the map URL seen but
   never parsed. Fix: artifact inside the workspace (drill `debug:true` keeps
   `opal-system-runner.js` in cwd), or `"resolveSourceMapLocations": null`.
4. **Debugging *through* drill (auto-attach grandchild) does not bind Ruby
   breakpoints.** The grandchild attaches (bootloader, `Debugger.enable`,
   `scriptParsed`, even map-parsing + source creation for `probe.rb` all
   appear in js-debug's trace) but js-debug never issues the CDP
   `Debugger.setBreakpointByUrl` for the pending Ruby breakpoints — they stay
   unbound, and a `stopOnEntry` variant of the same config wedged the session.
   Treat `node <artifact>` as the launch target; leave drill as the *builder*
   (`--runner-options '{"debug":true}'` writes the artifact next to it).
   (Not root-caused in js-debug; re-probe if attempted again.)
5. **A `"sourceMapPathOverrides": {"*": "…"}` wildcard rewrites *every*
   source URL** including `node:` internals and the generated script itself
   (producing `/root/.../file:///...` garbage paths). It happened to work for
   the dir-mode app file but is fragile: prefer making the map's sources
   *already correct* (dir mode's `sourceRoot`, or running the bundle from the
   repo root so section sources — bare requirable names — resolve against the
   script's directory, which js-debug logs as
   "no sourceRoot specified, using script dirname").
6. **Bundle-mode section sources with `sourceRoot: ""` resolve relative to the
   *script's directory*.** This is what makes repo-root bundle debugging bind
   exactly: `tmp/dbg/probe.rb` → `<root>/tmp/dbg/probe.rb`. Corelib sections
   resolve to nonexistent `<root>/corelib/array.rb`, but the embedded
   `sourcesContent` still renders them.
7. **`sleep`/timing**: the map for a full bundle takes seconds to parse;
   automate with entry-pause rather than racing it.
8. **Absolute-entry dir builds mis-bridged their maps (FIXED, §10 status):**
   `writeDirectory` counted the phantom leading segment of the module name
   into `sourceRoot` (one `../` too many) and named the x-string mirrors with
   absolute paths, so mirror sources resolved beside the ENTRY file (where
   nothing is written) and js-debug bound nothing. `sourceMapPathOverrides`
   does not rescue this: keys spelled as the raw map sources or as the
   resolved copied paths are both ignored (suite 17). The map must be right
   at build time — absolute Ruby source, mirrors relative to `sourceRoot`,
   honest segment count.
9. **`session.customRequest` on the parent session is inert** when
   `console: integratedTerminal` makes js-debug auto-attach: VS Code exposes
   a proxy session plus the target child (`"<program> [pid] « <name>"`); the
   proxy answers `loadedSources` with `[]` and its `setBreakpoints`/
   `continue` go nowhere. Drive the session whose `loadedSources` is
   non-empty.
10. **DAP `continue` responds at the NEXT pause.** Harness code that
    `await`s `session.customRequest("continue")` on a program that never
    stops hangs the whole suite (it looks like "startDebugging stalls").
    Fire the request without awaiting it.
11. **`timeout`-killed editor harnesses leave zombies**: a js-debug adapter
    and its debug target can survive (a Dec-6 pair kept an inspect port and
    confused the next day's sessions — every breakpoint answered Unbound
    even on a plain JS control). After a runner times out, kill stray
    `code`/`node --inspect`/`index.js` processes before trusting a failure.

## 7. Options

### Option A — js-debug + extension-generated launch configs (recommended first)

The extension (or plain `launch.json`) runs **build → debug**:

1. Build: `node exe/opal --directory -o <out> <app.rb>` (or the vendored
   `opal-build` bundle in the extension; drill's
   `--runner-options '{"directory":true,"debug":true}'` also works but lands
   the directory build in a *preserved* tempdir, which then needs
   `resolveSourceMapLocations: null` — trap 3).
2. Launch with the standard Node config, e.g. dir mode:

```jsonc
{
  "type": "node",
  "request": "launch",
  "name": "Opal app",
  "program": "${workspaceFolder}/out/index.js",
  "cwd": "${workspaceFolder}/out",
  "resolveSourceMapLocations": ["${workspaceFolder}/**", "!**/node_modules/**"],
  "skipFiles": ["<node_internals>/**", "${workspaceFolder}/out/opal/src/corelib/**"]
}
```

   or bundle mode (artifact built into the workspace root):

```jsonc
{
  "type": "node",
  "request": "launch",
  "name": "Opal app (bundle)",
  "program": "${workspaceFolder}/opal-system-runner.js",
  "cwd": "${workspaceFolder}",
  "resolveSourceMapLocations": null,
  "skipFiles": ["<node_internals>/**"]
}
```

Extension work items (all cheap, no new protocol code):

* `DebugConfigurationProvider` for `type: "node"` + an `opal` sub-object:
  fills program/cwd/outFiles, or a `Opal: Debug` command that compiles the
  entry then `startDebugging` with an inline config.
* A `preLaunchTask`-style build task (the extension already vendors
  `opal-build.mjs` for `Opal: Build Executable` — same plumbing, `--directory`).
* Optionally add corelib `skipFiles` automatically (step-over corelib by
  default, click through to step into it).
* Cover the three shapes: pure Ruby and the Ruby side of mixed code share the
  flow above; for **pure JS** work (npm JS, runtime js) just launch `node` on
  the file — js-debug natively; for the **JS side of x-strings** one maps-ON
  config built with `--xstring-source-maps` now covers both sides (§5a(ii),
  implemented). The JS-view config (maps excluding the generated files,
  §5a(i)) stays useful for reading the *generated* code itself — corelib
  internals, compile-shape bugs.

What A does **not** solve: Ruby value rendering, Ruby REPL/watch expressions,
Ruby exception filters, hiding the JS dispatch frames in the call stack. Those
become Option B features — and A's launch/task plumbing is reused by B.

### Option B — custom `opal` DAP adapter over CDP (the full Ruby UX)

A small adapter, `type: "opal"`, that:

* spawns `node --inspect <artifact>` (or attaches to the Chrome runner's CDP
  port for browser targets) — CDP client code already exists in the repo
  (`lib/opal/drill/runners/cdp_interface.mjs`, and the vendored
  `chrome-remote-interface`);
* keeps its own source-map index (the compiler's `source_map/{file,index}.mjs`
  + a vendored `source-map` consumer, both already in-tree) for
  bp-binding/frames — the exact math js-debug proved necessary;
* renders **Ruby values** by calling `#inspect`/`#class` on the debuggee
  object through `Debugger.callFunctionOn`/`evaluateOnCallFrame` (ids passed
  via variable references), producing Hash/Array/Symbol/boxed-String trees
  instead of JS internals;
* runs the **debug console / watch / hover in Ruby**: compile the expression
  with the in-repo compiler and evaluate it in the paused frame
  (`$compile` + eval, the same eval bridge exe/ruby uses);
* filters exceptions by Ruby class (`rescue`-aware), skipping the
  corelib-internal `try/catch` noise, and blackboxes runtime dispatch
  (`Opal.send`, `yield`, iclass trampolines) out of the call stack;
* labels frames with Ruby names (`Array#each`, `block in main`) using the
  function names the compiler already emits.

Prior art worth citing to reviewers: ruby/debug's `rdbg --dap` (DAP over a
Ruby VM debugger), Deno's official VS Code integration (custom adapter over
V8 inspector). Cost: this is the "proper" answer — weeks, not hours; the DAP
surface needed (initialize, launch, setBreakpoints, stackTrace, scopes,
variables, continue/next/stepIn/stepOut, evaluate, exceptionInfo, terminated)
is tractable because it maps 1:1 onto CDP domains plus Opal's own
compiler/runtime.

An inline adapter (a JS file inside the extension, spawned as DAP stdio
server) fits the existing vendor-bundle pattern (`tasks/vscode.mjs`).

### Option C — rejected: TracePoint / compile-time instrumentation

Debugging "inside" the Opal runtime (drill in-process, exe/ruby) with a Ruby
TracePoint + a debug-transport pause was examined and rejected:

* `corelib/trace_point.rb` is partial (`:class`/`:end` events only) — no
  line/call/return/binding coverage;
* even with full instrumentation, *pausing* means blocking the main JS thread
  while the DAP transport (which runs on that same thread for in-process
  runtimes) must answer requests: main-thread `Atomics.wait` would freeze the
  adapter; a worker-thread transport is a large new subsystem;
* V8's inspector already provides pause, scopes and async-aware frames for
  free; duplicating that on the Ruby side is strictly worse.

## 8. Recommended path

The two open milestones have file-level plans: **§10 (M-A)** and **§11 (M-B)**.

1. **M-A (small, NEXT): extension commands + launch-config generation for the
   build→debug flow (§7 A, detailed in §10)** for `node <artifact>`, dir mode
   primary, bundle mode secondary; auto `skipFiles` for corelib; document the
   traps in §6. Since M-A2 shipped, ONE launch config covers both views of
   mixed code (the Ruby view + x-string mirrors at JS granularity) — the old
   "two configs paired" design is obsolete.
2. **M-A2 (compiler): DONE** — x-string **mirror sources** in the generated
   maps (§5a(ii), `--xstring-source-maps`): bodies are first-class debuggable
   JS documents, interpolations still mapped to their Ruby spans; verified
   end-to-end in VS Code (suite 6, 13/13).
3. **M-B (large): inline `opal` DAP adapter reusing the M-A artifacts,
   adding Ruby values/REPL/exception filters — staged plan in §11.**
4. Fix `--esm --directory` output boot before promising any browser/esm story.

## 9. Browser targets (sketch)

drill's Chrome runner opens CDP on 9222 and the Firefox runner speaks BiDi on
9333 (`lib/opal/drill/runners/browsers.mjs`). With those ports, js-debug's
`type: "chrome"`/`"firefox"` attach configs are the natural path — same maps,
same verified math — but they additionally require the **esm/directory browser
output to boot** (currently broken, known: `--esm` answers the masked
`Opal.SystemExit` crash) and browser-tightened pause-on-exception filters
(Firefox BiDi runner quirks already documented in AGENTS.md). Parked behind
M-A/M-B.

## 10. Implementation plan — M-A: editor debug integration (js-debug)

Status: **M-A complete (M-A.1–M-A.5)**, verified end-to-end (the scenario
now lives in `vscode/test/integration/suite.cjs`: `Opal: Debug File` builds,
the entry pauses, a gutter breakpoint in the EDITOR `.rb` stops with the
frame naming the editor file, an x-string mirror breakpoint stops with JS
locals live in `evaluate`, the frames below bridge to the editor file and
the copied `opal/src` tree, clean terminate; the scratch smoke was 11/11).
The smoke caught a toolchain gap
that the drill-side suites could not see: a dir-mode build of an ABSOLUTE
entry (what the extension passes) used to bury `sourceRoot` one directory
deep and name the mirrors with absolute paths, so no source resolved and
every breakpoint answered "Unbound breakpoint". `builder.mjs writeDirectory`
now counts real segments for the climb and names mirrors relative to
`sourceRoot`; the map of an absolute entry then bridges both languages with
no `sourceMapPathOverrides`: the Ruby source IS the editor file's path and
the mirrors resolve onto `opal/src/` (pinned by
`spec/lib/compiler/xstring_source_maps.test.mjs`). `sourceMapPathOverrides`
was probed as the workaround (raw-source and resolved-path keys, exact and
per-file) and does NOT redirect these map sources - the map fix is the only
thing that worked (suites 12/17, Appendix A).
A full debug build mirrors EVERY corelib/stdlib x-string too (thousands of
mirror files under `opal/src/`) — that is the 18 MB artifact size, and it is
why `opal.debug.xstringSourceMaps` can be switched off for big builds.

Inputs: M-A2 is DONE (mirror sources, `--xstring-source-maps`); the flow is
VERIFIED by hand (suites 1/2/4/6, Appendix A); the extension already vendors
`opal-build.mjs` (exe/opal-bundle) and has the command/argv/settings
machinery (`vscode/client/toolchain.js` `compileArgv`,
`projects.js` command tables, `executables.js` node resolution). M-A wires
that into a one-command debug story.

### M-A.0 Locked design decisions

* **One view, one config.** Since M-A2 a single maps-ON launch with
  `--xstring-source-maps` gives the Ruby view *and* JS-granularity x-string
  debugging (suite 6 proved both coexist). The §5a "pair two configs" idea
  is dropped; a JS-view snippet is documented but not shipped as a command.
* **Artifact inside the workspace**, built by the **vendored** payload, never
  a checkout or `exe/drill` (§6.4): the default `resolveSourceMapLocations`
  (workspace-scoped) then works without overrides. And since the map-bridge
  fix, `sourceRoot` + the absolute-entry source resolve the EDITOR file
  (breakpoints on it bind, frames name it) while the mirrors climb onto the
  copied `opal/src/` tree — §6.3 and §6.5 never fire.
* The artifact is disposable output: `<workspace>/.opal-debug/<entry-basename>/`
  — dir mode (`index.js` launcher, `opal/<version>/**.js` + `.map`,
  `opal/src/**` sources and mirror files).

### M-A.1 `vscode/client/debug.js` — pure decisions, pinned by `node --test`

Same split as `toolchain.js`/`executables.js` (the vscode API stays out):

* `debugBuildArgv({ bundle, file, out, settings })` →
  `[bundle, "--directory", "--xstring-source-maps", ...compilerFlags(settings),
  "-o", out, file]` (the flag is an ENTRY option of the CLI table, so it
  belongs before `-o`; `--no-source-map` must never reach this argv —
  a unit test pins the absence, and `settings.debugXstringSourceMaps ===
  false` drops only the mirror flag).
* `debugArtifactLayout({ out, opalEntries })` → `{ entry: <out>/index.js,
  modulesDir: <out>/opal/<ver>, sourcesDir: <out>/opal/src, version }` —
  the version directory comes from the caller's `readdir` of `<out>/opal`
  (kept out of the module), never hardcoded; `SKIP_FILES` →
  `["**/opal/*/corelib/**", "**/opal/*/runtime/**", "**/opal/*/opal.js"]`
  (the `*` slot matches `opal/<ver>/` and `opal/src/` at once; step-over
  corelib by default, click-through with the VS Code "skipFiles"
  affordance; mirror sources are deliberately NOT skipped).
* `launchConfig({ name, out, stopOnEntry, skipCorelib })` → the inline
  js-debug config: `{ type: "node", request: "launch", name, program:
  "<out>/index.js", cwd: "<out>", console: "integratedTerminal",
  stopOnEntry, skipFiles }` — **no** `resolveSourceMapLocations`, no
  `sourceMapPathOverrides` (traps 3 and 5 avoided by construction).
* `vscode/test/debug.test.mjs` pins argv ordering, the flag pair, the layout
  paths and the config shape.

### M-A.2 Commands, settings, contributions (`extension.js`, `package.json`)

* `Opal: Debug File` (`opal.debugFile`, palette + editor context menu, next
  to `Opal: Run File`): active Ruby document → build (M-A.3) →
  `vscode.debug.startDebugging(folder, launchConfig(...))`; a build failure
  reports through the Output channel with the CLI's own error text and keeps
  the previous artifact (mirrors `compileApp`'s error handling).
* `Opal: Debug Again` (`opal.debugAgain`): rebuild + relaunch the last entry
  (extends the existing `lastRun` pattern — the VS Code "restart" button
  alone does *not* rebuild).
* `contributes.debuggers` under `type: "node"`: **configurationSnippets** for
  a hand-written launch.json — program `${workspaceFolder}/.opal-debug/<name>/index.js`,
  `stopOnEntry: true`, skipFiles — so F5 users get the right shape; snippets
  merge fine alongside js-debug's own contributions.
* Settings (`opal.debug.*`): `stopOnEntry` (default **true** — §6.2/§6.7:
  the entry pause is what makes early breakpoints bind while maps parse),
  `xstringSourceMaps` (default true), `skipCorelib` (default true),
  `outputDir` (default `.opal-debug`). No `.gitignore` meddling;
  `docs/vscode.md` tells users to ignore the output dir.
* Node runtime: js-debug resolves `node` from PATH on its own. If PATH has
  none, the launch fails with js-debug's own message; M-A does **not** wire
  `runtimeExecutable` to `executables.js` (that resolver is SEA-specific) —
  document PATH-node as the requirement.

### M-A.3 Build step (headless, not a terminal)

Unlike `compileApp` (visible terminal), the debug build runs via
`child_process.execFile` with a progress notification, so the debugger
launch isn't racing a typed terminal:

* on failure: Output-channel channel `Opal Debug` with stdout/stderr, and a
  warning notification — no artifact swap;
* on success: `startDebugging`; keep the session's `name` pointing at the
  entry file so repeated runs group;
* entry = active document; if the entry is required by others, the user
  picks the entry file — a quick-pick over `*.rb` with `require` statements
  is overkill for MVP: entry = active document, full stop.
* Stretch (M-A+): rebuild-on-save loop for the last debug entry.

### M-A.4 Test plan (the editor leg grows a debug scenario) — DONE

`vscode/test/integration/suite.cjs` grew the scenario ("Opal: Debug File
breaks in the Ruby file and the x-string mirror", 9/9 flows green), modeled
directly on `tmp/dbg/editor_debug_smoke.cjs`. The fixture is written
inline by the scenario (the `write` helper) rather than a
`test/fixtures/debug_app.rb` file — one consumer, and the source text is
the assertion. The scenario demonstrates:

1. fixture app `test/fixtures/debug_app.rb` — a one-line backtick x-string,
   a multiline `%x{}` with an interpolation, and a `Kernel.sleep` line;
2. invoke `Opal: Debug File` programmatically; await the entry stop;
3. **find the target session first**: with `console: integratedTerminal`
   js-debug runs as a parent PROXY session plus the auto-attached child
   (`"<program> [pid] « <name>"`), and the parent answers `loadedSources`
   with an empty list and ignores `setBreakpoints`/`continue` (suites 13/15,
   Appendix A). The scenario (and any later M-B test) must probe every
   started session with `loadedSources` and drive the one that answers;
4. DAP assertions: a `vscode.SourceBreakpoint` (the gutter-click path) on
   the editor `.rb` stops with the frame naming the editor file; the
   multiline body's mirror breakpoint (path from `debugArtifactLayout`) hits
   **in the mirror source**; `evaluate` in the mirror frame answers a JS
   value; clean terminate. `continue` must be FIRED, not awaited — its DAP
   response only arrives at the next pause, so awaiting it deadlocks a
   looping program (suite 9);
5. gate: skips without `vendor/` (like the other T3 legs); generous timeouts
   (map parsing §6.7); runs headless under the existing `--ozone-platform=
   headless` setup (verified: debugging needs no Xvfb).

Acceptance: scenario green locally + on the `vscode-extension` CI entry.
Implemented as designed: `EXPECTED_FLOWS` grew to 9; the target-session
probe + fired-`continue` shape are in the scenario, and the stack
assertion pins BOTH bridges at once (a frame below the mirror names the
EDITOR file — the absolute-entry map bridge — and a deeper frame resolves
onto the copied `opal/src` tree).

### M-A.5 Docs and rollout — DONE

* `docs/vscode.md`: a "Debug" block — the one command, what the
  artifact is, the mirror-source story and the `opal.debug.*` settings
  (the §5a(ii) caveats stay here rather than in the user docs: single-line
  bodies snap to the body start; mirror files contain `#{}` verbatim so
  editors may flag them — cosmetic; not supported: debugging *through*
  `exe/drill`, `exe/ruby`, SEA exes; browser targets parked, §9).
* `vscode/CHANGELOG.md` + `vscode/README.md` Debugging section + settings
  row; the root `README.md` line. The `--pre-release` story already
  covers distribution.

### M-A sizing

M-A.1 ~½ day · M-A.2 ~1 day · M-A.3 ~½ day · M-A.4 ~1 day (electron flakes
dominate) · M-A.5 ~½ day → **~3-4 days total**, plus the small dir-mode map
bridge in `builder.mjs` that the editor leg forced (§10 status).

## 11. Implementation plan — M-B: the `opal` DAP adapter

Status: **M-B.0 + B1 + B2 + B3 + B4 + B5 + B6 COMPLETE** (Dec 8): the productized adapter lives in
`vscode/adapter/` (`framing`, `source_index`, `cdp`, `session`, `main`),
bundled to `vendor/opal-dap.mjs` at vendor-assembly time
(`npm run build-vscode` / `npm run build-vscode-adapter`), contributed as
`debuggers` type `"opal"`. Pinned by `vscode/test/adapter.test.mjs`
(codec + SourceIndex + relocatability + full e2e against the built
bundle). B1 wired the product command: `Opal: Debug File (Ruby Adapter)`
(`opal.debugFileRuby`) reuses the M-A build (`debugBuildArgv`/
`debugOutPath` unchanged) and launches `opalLaunchConfig` (`type: "opal"`,
program = the artifact DIRECTORY; `Debug Again` remembers the adapter).
The editor leg (`test/integration/suite.cjs`) drives that command and
replays the M-A.4 assertions under `type: "opal"`: single session (no
auto-attached child), entry stop, editor-file gutter breakpoint stopping
with the frame naming the editor file, x-string mirror gutter breakpoint
stopping as JS on the mirror line, scopes, terminate.
Both prerequisite spikes stay green in `tmp/dbg/` as reference: the B0
spine (`tmp/dbg/opal_dap.mjs` adapter + `tmp/dbg/dap_client_probe.mjs`
client, 12/12: entry stop, Ruby-line + mirror breakpoints bound through
`decodeMappings`, frames mapped to Ruby/mirror paths, scopes/variables JS
pass-through, bp replace/clear, `next` stepping, stdout→DAP output,
terminate) and the B5 feasibility probe (`b5_probe.mjs`, `b5_probe2.mjs` —
verdict below).

Scope: everything js-debug cannot do (§1, §5a): Ruby value rendering, Ruby
REPL/watch/hover, Ruby-class exception filters, cleaned call stacks. The
adapter consumes exactly what M-A produces (dir artifact + mirror sources),
so none of M-A is throwaway.

### M-B.0 Shape

* `vscode/adapter/` — plain-JS ESM tree, bundled to `vendor/opal-dap.mjs` by
  `tasks/vscode.mjs` (same `js_linker` + mangle-only-terser pattern as the
  seven existing bundles; remember the js_linker traps: `node:` builtins by
  name, no shebang in the entry).
* `contributes.debuggers`: `type: "opal"`, stdio adapter spawned as
  `node ${extensionPath}/vendor/opal-dap.mjs`; M-A's commands gain a
  "Ruby debugger" variant once B1 is green.
* CDP client: the raw global `WebSocket` (`vscode/adapter/cdp.mjs`) -
  NOT the vendored `chrome-remote-interface`: that tree is embedded in
  the drill/ruby/gem payloads and its browser-runner machinery is dead
  weight here. Attach is `--inspect-brk <out>/index.js` launched by the
  adapter - with `ELECTRON_RUN_AS_NODE=1` in the child env, since VS
  Code spawns stdio adapters from its own Electron binary
  (`process.execPath` is then the GUI executable; real Node.js ignores
  the variable).
* Source-map math: no new dependency — decode the dir-mode `.map`s with the
  compiler's own `source_map/vlq.mjs` (`decodeMappings`) + line tables;
  mirror sources are first-class entries in the same tables.

### M-B.1 Stages (each demoable, each with an editor-leg scenario)

* **B0 — plumbing spike — DONE** (spike 12/12 + M-B.0 productized): adapter
  boots, CDP handshake, entry pause, continue/step/terminate, one
  hardcoded breakpoint binding via precomputed positions. Proves the
  DAP↔CDP spine before any real work.
* **B1 — Ruby breakpoints + frames — DONE:** `setBreakpoints` for `.rb`
  and mirror paths: line → generated positions via the map (take the
  segments whose source line matches; the exact math js-debug verified for
  us in §6.1); `stackTrace/scopes/variables` pass JS values through.
  Acceptance: suites 1/2/6 assertions replayed with `type: "opal"` - the
  editor leg drives `Opal: Debug File (Ruby Adapter)` and replays the
  M-A.4 gutter-breakpoint/frames/scopes assertions end to end.
* **B2 — call-stack Ruby-ification — DONE:** hide dispatch frames
  (`send2`, `yield*`, `$$<n>`, `Opal.send`) from `stackTrace`, label frames
  `Array#each` / `block in main` from the compiler's function names, keep
  x-string frames attributed to their mirror source. Acceptance: a loop
  through corelib `each` shows 2 frames, not 6. Implementation (probe:
  `tmp/dbg/b2_frames.mjs`, 30 raw CDP frames inside `each`): machinery is
  judged on the SCRIPT URL (`opal/<v>/runtime/`, `opal.js`, `node:*`, the
  dir-mode launcher) before any map lookup - runtime x-string bodies map
  to `.rb.x<N>.js` mirrors, so the map can never tell them from app code -
  plus a name net for bare `$send2`/`yieldX` shapes; consecutive frames on
  one Ruby line (the break/return IIFEs) collapse. Labels: `$$N` ->
  "block in X" with X the nearest non-block ancestor in the SAME source
  (a block belongs lexically: the program's loop block is "block in
  <main>", not "block in Kernel#loop"); `$$each`-style compiled defs (the
  compiler names a def's function only when its body uses its identity,
  AGENTS.md) get "Klass#name" with the class from one value-returning
  `evaluateOnCallFrame` on the receiver's `$$class`; anonymous app defs are
  read back by scanning the mapped Ruby line up for its enclosing `def`.
  Pinned in the session e2e (top frame "block in <main>", a `#loop`
  frame, <=6 frames, no machinery names) and in the editor leg.
* **B3 — Ruby values — DONE:** `variables` runs an Opal-aware serializer
  *inside the debuggee* (`vscode/adapter/debug_helpers.mjs`, injected once
  through CDP as `Opal.dbg`): leaves render through Ruby's own `#inspect`
  (capped at 400 chars), and containers answer lazy entry lists
  (`name`/`repr`/`expandable`) that the adapter expands by path - a 10k
  Array costs one bounded call until it is clicked. Hash pairs go through
  `#to_a` (corelib keeps object keys in a side `$$keys` map, so JS
  iteration would show what the Ruby Hash does not); Struct members come
  from the class's `$$struct_members` (corelib has no `$$is_struct`
  instance flag); plain-object expansion reads ivars as *plain* JS
  properties and names them `@ivar`. A Ruby frame answers ONE "Ruby
  locals" scope (local + closure scope properties, minus the compiler's
  bindings: `$`-prefixed temps, `Opal`, `nil`); a JavaScript frame (the
  x-string mirror, unmapped JS) keeps the raw CDP pass-through - the M-A
  model of a `%x{}` body debugged as JavaScript. Two V8 facts pinned by
  probes (`tmp/dbg/b3_*.mjs`): a compiled app frame CANNOT see the bare
  `Opal` (it is the `Opal.queue` callback's parameter, out of the block's
  closure context) so every injected expression goes through
  `globalThis.Opal`; and a top-level local is invisible in a block frame
  unless the block READS it (V8 context slots) - the same limit js-debug
  has. Acceptance met: `{ "a" => [1, 2, 3] }` renders as Ruby text,
  expands pair by pair, while the mirror frame still shows `doubled`
  as a JavaScript string.
* **B4 — Ruby REPL / hover / watch — DONE:** `evaluate` (any context) on a
  Ruby frame compiles the input with the vendored Compiler over CDP
  (`{ eval: true, scope_variables: <the frame's Ruby locals from B3> }` -
  the same eval bridge `exe/ruby` rides) and runs the program inside the
  paused frame as `globalThis.Opal.dbg.run(function (Opal) { return … })`
  - the wrapper parameter supplies the unreachable bare `Opal` (B3 trap),
  `self` and the locals stay free variables of the frame (probe
  `tmp/dbg/b4_eval_probe.mjs`: `n * 2`, `self.class`, `raise` all read the
  frame). `Opal.dbg.run` renders the value through `#inspect`, flushes
  `$stdout` so `puts` lands in the console NOW (the IO buffer would hold
  it, AGENTS.md), and its JavaScript catch pairs the swallowed Ruby raise
  with `Opal.pop_exception` (discriminator: a raw V8 error answers the
  bare bridged `Opal.Exception` as `$$class` with a native constructor;
  an Opal raise carries its own class or the `klass` constructor - probe
  `tmp/dbg/b4_exc_probe.rb`) so `$!` does not leak. The raise/syntax
  error answer as DAP error responses; `$!.nil?` after `raise "boom"` is
  the no-leak pin. A JavaScript frame keeps the console as JavaScript
  (the mirror body). The Compiler graph joins the adapter bundle
  (15 kB -> 668 kB, build 1.3 s). Documented gaps (accepted): kwargs are
  invisible to eval (AGENTS.md); a local the frame never READS has no V8
  slot (the B3 limit - the console reports it as a name error); console
  code assigning new locals scopes them to that one evaluation;
  `return`/`next` from the console raise LocalJumpError (CRuby's own
  answer for a return with nothing to return from).
* **B5 — exception filters: DONE.** Shipped model (a revision of the
  feasibility verdict below, forced by the first B5 leg): V8
  pause-on-exceptions is unusable end-to-end. State "all" pauses once per
  THROW, so one UNCAUGHT raise re-pauses at every async-unwind hop (the
  loop/queue frames rethrow the same object), and after the last hop the
  process never finishes exiting — `terminated` never arrives. State
  "uncaught" stays dead (the queue boundary catches everything). The
  filter is instead a plain CDP breakpoint on the artifact's compiled
  `Kernel#raise` (`opal/<v>/corelib/kernel.js`,
  `$def(self, '$raise', function`): every Ruby raise form — bare raise,
  `raise Klass`, `raise Klass, msg`, and the runtime's own `$raise`
  helper — funnels through that one body, rethrows never re-enter it, and
  the uncaught death runs free. At the body-entry pause the adapter
  evaluates `Opal.dbg.raiseInfo(arguments)` in the frame: CRuby's raise
  normalization (bare raise repeats `$!`, a string argument →
  RuntimeError, a class raises itself) plus the class's ancestor-NAME
  chain, so `setExceptionOptions` names match like a rescue
  (`StandardError` catches a `KeyError`); `breakMode:"never"` and a
  negated name segment (the `!Name` exception input) exclude a class, and
  the always-denied `SystemExit` (the queue's exit hop) excludes. The
  `raised` filter = stop on any non-denied raise. One more exit-path trap:
  after an uncaught exception node holds the process
  ("Waiting for the debugger to disconnect...") — the adapter watches the
  child's stderr for that line and closes the CDP socket, which lets node
  exit and `exited`/`terminated` land. Pins: three B5 sessions in
  `vscode/test/adapter.test.mjs` (raised filter + exceptionInfo + the
  SystemExit hop staying silent; rescue-shaped class match; the
  never-break exclusion) and the editor flow "the raised filter stops a
  Ruby raise in the editor".
* **B6 — polish: DONE.** Stepping is verb-repeat: `next`/`stepIn`/`stepOut`
  fire one CDP step, and while the pause lands in code the Ruby view
  hides (the `$send2`/`yieldX` chain, skipped corelib/runtime, the
  launcher, node internals) the adapter re-fires the SAME verb and hops
  over it - the stop that surfaces is app code (or the x-string mirror),
  capped at 500 hops, with the pause button as the escape hatch (it ends
  the hop and stops where the runtime stands, hidden frame and all). V8
  reports reason `"ambiguous"` when the step handler and a live breakpoint
  match at one position (stepping back onto the line stepped from) - it
  belongs to the step. CDP steps can only be issued while paused, so the
  repeat lives in the pause handler (a probe that fires step-after-step
  at runtime answers "Can only perform operation while paused"). The
  visibility test is the cheap form of the framesFor filter (no evaluate,
  no source reads). `loadedSources` answers the artifact's own map tables
  as the registry: the Ruby files, the x-string mirrors, and the
  corelib/runtime Ruby sources deemphasized like their frames
  (`supportsLoadedSourcesRequest`). The extension shows an "Opal:
  debugging" status-bar entry while an `opal`-type session runs (the pure
  decision `debugStatus` in client/state.js; js-debug sessions never
  trigger it). Pins: the B6 e2e in `adapter.test.mjs` (loadedSources +
  stepIn/next/stepOut surfacing only in visible code, one stop per verb)
  and the editor flow's stepIn leg.

### M-B.2 Risks

* **B5 feasibility — SPIKED, FEASIBLE** (spike done inside the B0 session):
  * `Debugger.setPauseOnExceptions {state:"all"}` pauses every JS throw;
    an app with 8 Ruby raises (2 per loop iteration) produced 11 pauses —
    ~1.4x noise (block `break`/return/throw-flow exceptions ride the same
    channel), so filtering is mandatory but bounded.
  * **The class name arrives for free**: `Debugger.paused.params.data`
    carries `{className:"Error", description:"MyError: noise 0\n at
    Opal.$send2..."}` — the first line is `<Ruby class>: <message>`, no
    `evaluateOnCallFrame` round trip needed (and the raising frame's
    scope often cannot see `Opal.exceptions` anyway).
  * `state:"uncaught"` is DEAD for Opal: its queue/at-exit boundary catches
    everything, so a truly uncaught Ruby raise never registers as V8
    uncaught (probe: 0 pauses). "Raised-uncaught" filtering must be an
    adapter-level rule (reached `Opal.queue`'s handler frame), not a V8 state.
  * Cost: a bare filter-out `Debugger.resume` round trip is ~0-3 ms; an
    inspect round trip ~23 ms. With the filter OFF (the default) the cost
    is zero; ON, every throw pays a pause+resume.
  * Verdict: ship class-prefix filtering over `data.description`; keep the
    allow-list default = no pauses. **REVISED by the B5 leg** — the
    state-"all" channel re-pauses one uncaught raise per unwind hop and
    wedges node's exit; what shipped is the compiled-`Kernel#raise`
    breakpoint model (see the B5 bullet above).
* Dual maintenance of source-map math vs js-debug — accepted: the map
  format is stable, the consumer is ~200 lines, and Ruby semantics force a
  separate adapter anyway.
* Bundle weight: the adapter carries the compiler (for B4) — vendor size
  grows; acceptable (deflate numbers in the AGENTS.md bullet).
* Async-poisoned programs (`# await:`): stepped frames include
  Promise-continuation jumps; document, don't fight.
* Browser targets stay parked behind `--esm --directory` (§9).

### M-B.3 Decision gate

Build M-A first; open M-B when (a) real use hits the value/REPL/exception
wall, or (b) the "Ruby debugger for Opal" product story is picked up. Sizing
if opened: **~3-4 weeks** (B0-B6), staged so each merged stage is usable.
Two one-day spikes (B0 spine, B5 feasibility) must land before the rest is
scheduled. **Both landed green** — scheduling from B1 is open.

B0/B5 CDP traps the real adapter must keep (each cost a probe cycle):

1. **`--inspect-brk` order is fixed**: `Debugger.enable` alone does not
   deliver the entry pause, and `Debugger.resume` cannot release the start
   wait. The sequence is `configurationDone` → `Runtime.runIfWaitingFor-
   Debugger` → `Debugger.paused reason:"Break on start"` (the DAP entry
   stop) → the first `Debugger.resume` runs the program
   (`tmp/dbg/cdp_enable_probe.mjs` proves each leg).
2. **node CJS callFrames carry `url:""`** — resolve scripts only through
   `location.scriptId` against the `Debugger.scriptParsed` table.
3. **CDP step pauses report `reason:"step"`**, breakpoint pauses `"other"`,
   and pending `setBreakpointByUrl` against not-yet-parsed scripts answers
   `locations: []` yet IS the verified state (the entry hold parses only
   `index.js`; app modules parse after release).
4. **source-map resolution is URL math**: resolve `sourceRoot` against the
   map file's own directory *as a directory* (`new URL(rel, dirURL+"/")`) —
   a base URL without the trailing slash drops the last segment and buries
   every mirror one level off (js-debug gets this right; a hand-rolled
   adapter gets it wrong exactly once).

## Appendix A — probe harnesses (scratch, recreate as needed)

All under `tmp/dbg/` (throwaway per AGENTS.md):

* `probe.rb` — the mixed Ruby/x-string probe app;
* `node exe/opal --directory -o tmp/dbg/out tmp/dbg/probe.rb` — dir artifact;
* `node exe/drill --runner-options '{"debug":true}' tmp/dbg/probe.rb` —
  bundle artifact kept at repo root as `opal-system-runner.js`;
* `cdp_jsdebug_emul.mjs` — raw CDP client (proves trap 1 and js-debug's math);
* `debug_suite.cjs` (dir mode: verified/hit/frames/scopes),
  `debug_suite2.cjs` (step in/next/out + value rendering),
  `debug_suite4.cjs` (bundle mode direct launch),
  `debug_suite3.cjs` (drill auto-attach — the failing §6.4 case),
  `debug_suite5.cjs` (x-string JS view: native bp/step/locals/REPL in the
  generated `probe.js` with maps excluded — §5a(i), 8/8 green);
  `debug_suite6.cjs` (the M-A2 mirror sources: dir artifact built with
  `node exe/opal --xstring-source-maps --directory -o tmp/dbg/out2
  tmp/dbg/probe.rb`, maps ON, Ruby bp + mirror bps + JS locals + JS REPL +
  stepping over mirror lines — §5a(ii), 13/13 green);
* `run_debug_vscode.mjs` — test-electron runner
  (`OPAL_DBG_SUITE=<abs .cjs> OPAL_DBG_WS=<workspace> OPAL_VSCODE_BINARY=vscode/.vscode-test/vscode-linux-x64-1.149.0/bin/code node tmp/dbg/run_debug_vscode.mjs`,
  cachePath `vscode/.vscode-test`);
* the M-A binding arc (all via that runner):
  `debug_suite9.cjs` (A/B/C launch shapes; deadlocked on trap 10 — kept as
  the cautionary shape), `debug_suite11.cjs` (absolute-entry artifact, no
  config bound — the trap-8 map), `debug_suite12.cjs` (relative-entry
  artifact + exact `sourceMapPathOverrides`, still unbound),
  `debug_suite13.cjs` (gutter-API breakpoints + the `loadedSources=0` tell),
  `debug_suite14.cjs` (plain-JS CONTROL — also unbound, proving a
  toolchain-side cause), `debug_suite15.cjs` (session discovery: the child
  answers `loadedSources: 155` and verifies the bp — trap 9),
  `debug_suite16.cjs` (relative artifact: mirror stop + JS locals; the
  editor-path rb bp needed an override that never matched),
  `debug_suite17.cjs` (the three Ruby-bp spellings: only the copied artifact
  path binds; overrides are dead), `debug_suite18.cjs` (**after the
  builder.mjs map bridge**: editor gutter bp binds with NO overrides, mirror
  binds, `evaluate msg` answers);
* `editor_debug_smoke.cjs` + `run_editor_debug_smoke.mjs` — the 11/11 M-A
  end-to-end smoke through the real extension (`opal.debugFile`, gutter-API
  breakpoints, mirror stop, `evaluate doubled`, clean terminate);
* the M-B spike arc (raw DAP/CDP, no VS Code):
  `opal_dap.mjs` (minimal "opal" DAP adapter: launch `--inspect-brk`,
  entry stop, `decodeMappings`-based Ruby-line + mirror breakpoints,
  scriptId→url frame mapping, scopes/variables JS pass-through, bp
  replace/clear, step-over, stdout→output, terminate) driven by
  `dap_client_probe.mjs` (12/12 green, `node tmp/dbg/dap_client_probe.mjs`
  after `node exe/opal --directory --xstring-source-maps -o
  tmp/dbg/b0_out tmp/dbg/b0_app.rb`);
  `cdp_enable_probe.mjs` (the `runIfWaitingForDebugger`→"Break on start"→
  resume order); `b5_app.rb`/`b5_probe.mjs` + `b5b_app.rb`/`b5_probe2.mjs`
  (the B5 exception-filter verdict: state=all + `data.description`
  class-name filter; state=uncaught is dead under Opal).
* the M-B.1 shipping arc used further throwaway probes in the same
  directory (`b2_frames.mjs`, `b3_*.mjs`, `b4_*.rb/.mjs`,
  `b5_funnel_probe.mjs`/`b5_rawbp.mjs`/`b5_mapcheck.mjs` + the `b5_out`
  raise fixture, `b6_step_probe.mjs`, `b5_negate_probe.mjs`): every
  semantics they pinned now lives in `vscode/test/adapter.test.mjs` and
  the editor suite, so they are recreate-on-demand, not required state.

## Appendix B — versions used

VS Code 1.149 (headless, `--ozone-platform=headless`), js-debug 1.140.1
(bundled), Node.js 22 (drill node runner) / Node 24 (js-debug's own),
Opal `3.2.0dev` @ `d92a3f890`.
