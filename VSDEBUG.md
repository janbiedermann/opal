# VSDEBUG.md — visual debugging of Opal programs in VS Code (working document)

Status: research findings, Dec 2026. Branch `embrace_and_debug`. This is the
design doc promised by `VS CODE.md` §8 decision 4 (debugger half; the formatter
doc is still pending). Nothing here is implemented yet.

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
  without any new debugger code.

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
  pins.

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
  the file — js-debug natively; for the **JS side of x-strings** use the
  JS-view config (`resolveSourceMapLocations` excluding the generated files —
  verified, §5a(i)) or the mirror-source proposal §5a(ii).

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

1. **M-A (small):** extension commands + launch-config generation for the
   build→debug flow (§7 A) for `node <artifact>`, dir mode primary, bundle
   mode secondary; auto `skipFiles` for corelib; document the traps in §6.
   Ship both views of mixed code — "Opal (Ruby)" and "Opal (JS)" configs per
   §5a(i), no compiler change needed.
2. **M-A2 (compiler): DONE.** x-string **mirror sources** in the generated
   maps (§5a(ii), `--xstring-source-maps`) — bodies are first-class
   debuggable JS documents, interpolations still mapped to their Ruby spans;
   verified end-to-end in VS Code (suite 6, 13/13).
3. **M-B (large):** inline `opal` DAP adapter reusing the M-A artifacts,
   adding Ruby values/REPL/exception filters.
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
  (`OPAL_VSCODE_BINARY=vscode/.vscode-test/vscode-linux-x64-1.149.0/bin/code node tmp/dbg/run_debug_vscode.mjs`,
  cachePath `vscode/.vscode-test`).

## Appendix B — versions used

VS Code 1.149 (headless, `--ozone-platform=headless`), js-debug 1.140.1
(bundled), Node.js 22 (drill node runner) / Node 24 (js-debug's own),
Opal `3.2.0dev` @ `d92a3f890`.
