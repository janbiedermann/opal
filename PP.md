# PP.md — shipping the parser as a consumable npm package

Plan of record for publishing `lib/opal/parser/` (the JS port of Prism 2.1) as an
installable npm package with a first-class README. Nothing here is implemented
yet; each phase is a commit-sized step with its own gate.

---

## 1. The current situation (measured 2026-12-16)

### What is there

| | |
|---|---|
| Tree | `lib/opal/parser/` — 13 top-level `.mjs` (10 hand-written + 3 generated) + `util/` (6) + `parts/` (8 fragments) |
| Public entry | `index.mjs` → `parse`, `parseWithMetadata`, `lexWithMetadata`, `getLastParseMs`, `inspect`, `envelopeOffsetsToBytes`, `version`, plus 7 curated low-level `pm_*` re-exports |
| Options | `options.mjs` → 13 `pm_options_*` setters (filepath, encoding, line, frozen_string_literal, version, main_script, partial_script, command_line, scopes + scope forwarding) |
| Runtime deps | **none**. Every import is relative; the only `node:` import is `node:fs` in `cli.mjs` |
| Generated files | `parser.mjs` (952 kB, the concatenation of `parts/`), `convert.mjs` (84 kB), `field_order.mjs` (10 kB) — all **gitignored**, rebuilt by `npm run build-parser` |
| CLI | `lib/opal/parser/cli.mjs` (no shebang) run through the `exe/potch` wrapper |
| Tests | `spec/lib/parser/*.test.mjs` — 38 files, ~8,500 cases, `node --test`, run by the `parser` matrix leg (`tasks/test.mjs:29`); 5.2 MB of fixtures under `spec/lib/fixtures/parser{,_errors}` |
| Docs | `docs/parser.md` (the library guide this package's README will grow from), `docs/parser_performance.md` |
| In-repo consumers | `lib/opal/compiler/compiler.mjs`, `lib/opal/language-server/{parse_result,features/formatter}.mjs`, `stdlib/prism.rb` (`require 'opal/parser/index.mjs'` → `Opal.esm["opal/parser/index"]`), `exe/potch` |
| Size | 2.4 MB unpacked as-is; **1.1 MB** for the runtime set alone (measured with `npm pack --dry-run`) |

### Verified behaviour (probes, not assumptions)

*Headless chromium, parser served as plain ESM over HTTP — no bundler, no
polyfills* (`/tmp/opencode/pp/{server,browser_probe}.mjs`):

```json
{ "prism": "1.9.0", "nodes": 2, "utf16SliceRoundTrips": true,
  "offsetsLineTable": [0, 7, 13], "startLine": 1, "encoding": "UTF-8",
  "bytesAfterConvert": [0, 4], "tokens": 4,
  "workerSays": { "inWorker": "ClassNode" },
  "nodeGlobals": ["undefined", "undefined", "undefined", "undefined"],
  "performanceGlobal": "object" }
```

So the core is already browser-clean: it parses, lexes, runs inside an ESM
module **worker**, needs no `process`/`require`/`module`/`global`, and only uses
`performance.now()` (`index.mjs:594,635`). Standing in-repo proof: the Prism
Ruby API specs run in the browser matrix —
`SUITE=opal PATTERN='spec/opal/stdlib/prism/*_spec.rb' node tasks/test.mjs mspec_opal -R chrome`
→ **470 examples, 0 failures**.

*Exact public shapes* (verified in node, to be documented verbatim in the README):

```
parse(code)                       → { value, errors, warnings }
parseWithMetadata(code, options?, wantTokens?)
   → { ast, comments, magic_comments, errors, warnings, data_loc,
       offsets, start_line, encoding, tokens? }
lexWithMetadata(code, options?)   → { tokens, errors, warnings, offsets, start_line, encoding }
error  → { type: "def_params_term_paren", message: "unexpected end-of-input; expected a `)`…",
           level: "syntax", start: 6, end: 6 }
comment→ { type: "inline" | "embdoc", start, end }
magic  → { key, value, key_start, key_end, value_start, value_end }
big integer literal → a JS `bigint` (123456789012345678901234567890n)
`line:` option → envelope.start_line; offsets = per-line start offsets
```

### The two problems to fix before publishing

1. **`version()` answered `"1.9.0"`** (`parts/parser_part1.mjs:47`,
   `PRISM_VERSION`), a faithful copy of the ported C `version.h` (ruby
   4.1-preview1 labels itself 1.9.0) — and no claim a package could publish.
   **Resolved 2026-12-17 the other way round:** `version()` reports the Opal
   version (P0 below), and `pm_version` — which has **no consumers** outside
   `lib/opal/parser/{parser,index}.mjs` — keeps the C tree's string as a low-level
   detail.
2. **No packaging exists**: no `package.json` in the tree, no README for the
   parser as a standalone artifact, no way to install it. The root
   `package.json` is `"opal-dev", "private": true`.

### npm name situation (registry checked 2026-12-16)

| name | state |
|---|---|
| `@ruby/prism` | the official WASM Prism, **2.3.0** (our port tracks 2.1.0 — reference drift to document) |
| `opal` | taken, `0.6.4` (unrelated/ancient) |
| `opal-parser` | **free** (404) |
| `@opal/parser` | free (404) |
| `@opal/prism` | free (404) |
| npm **org `opal`** | **exists** and owns `@opal/corelib`, `@opal/stdlib` (both `0.0.1-alpha.*`, ~6 years stale, publisher `elia`) |

So the `@opal` scope belongs to Opal already — publishing there needs org access
(or a scope grant), which is a person question, not a code one. **Open question
Q1** in §7.

### Two packaging mechanics, measured rather than assumed

* `files` **does** override the gitignore-based exclusion: with an explicit
  allowlist, the gitignored `parser.mjs`/`convert.mjs`/`field_order.mjs` ship
  (1.1 MB, 12 files). Without any `files` field npm ships the whole tree
  (2.4 MB).
* A glob-style entry (`"*.mjs"`) shipped **nothing** — only `package.json` and
  `README.md`. The `files` list must name files/directories explicitly, and a
  spec must pin the list (see P1 gate G3).

---

## 2. The package contract (pin these, each avoids a trap)

| Field | Decision | Why |
|---|---|---|
| name | **`@opal/parser`** (decided 2026-12-16) | Scoped under Opal, one clear noun. It does read close to Opal's *compiler bridge* stdlib (`require "opal-parser"`, which turns Ruby into JavaScript), so the description and README §1 must say plainly what this is: a Ruby **parser** for JavaScript consumers, not Opal's compiler. `opal-parser` (unscoped) and `@opal/prism` stay free; if squatting becomes a concern, reserve `opal-parser` and redirect |
| prereq | npm org access for `opal` | the scope exists (it holds `@opal/corelib`, `@opal/stdlib` — 6-year-old alphas by `elia`), so this is a person question: get added as a maintainer of the org, or have the release published by someone who is. Nothing in P0–P2 blocks on it |
| version | **the Opal version**, in npm's syntax (`OPAL_VERSION = "4.1.0dev"` publishes `4.1.0-dev`) — decided 2026-12-16, replacing an independent `0.1.0` | the parser has no release of its own: it is built from this checkout and its `version()` answers `OPAL_VERSION`. A separate number would be a third version nobody maintains. `tasks/parser/package.mjs checkManifestVersion` refuses a manifest that drifts, the way `tasks/vscode.mjs checkVersion` pairs the extension with the engine. A Prism grammar change that moves parse-result shapes is still a breaking change for consumers, so it forces a version bump and gets a line in the release commit's message |
| license | the **repository `LICENSE`**, copied into the package at pack time as `LICENSE` | one license for the project; a `npm/LICENSE.md` would be a second text to keep honest (and an invented one was wrong: the grammar-config attribution it carried was false). `prism-2.1.0-LICENSE.md` still ships beside it as the license of the vendored config file |
| changelog | none shipped | the repository has no root `CHANGELOG.md` (dropped in `d07598c1b`), so a package-only changelog would be the project's only one — a decision for the release process, not the parser. Release notes live in the release commit |
| layout | parser modules in `lib/opal/parser/`, packaging files in **`lib/opal/parser/npm/**`** (`package.json`, `bin/`, later `README.md`) | a nested `package.json` in the parser dir would ride into every payload-carrying bundle (`exe/opal-bundle` ships `lib/`) and make npm treat the tree as a workspace. A package cannot pack where its manifest is not the root, so `tasks/parser/package.mjs` **stages** the union of the two roots in `tmp/parser-package/pkg/` and packs there; `files` names each entry and it resolves under the parser tree first, `npm/` second |
| `type` | `"module"`, ESM-only | the tree is already pure `.mjs`; no CJS build to maintain |
| consumers from CJS | documented, not built: `require(pkg)` works on Node ≥ 22.12 (verified on 22.23.5: `require` of the ESM entry answers the live namespace), otherwise `await import(pkg)` | no dual-shape to keep in sync |
| `engines.node` | `">=22"` | ES2024 target of the repo (`?.`/`??` already in `parser.mjs`); browsers: current + previous Chrome/Firefox/Safari |
| `exports` | `"."`, `"./options"`, `"./token-type"`, `"./package.json"`, plus `"./*": "./*.mjs"` | curated stable surface + the escape hatch `docs/parser.md` already promises ("deeper internals remain importable"); without the wildcard a documented habit breaks |
| `files` | explicit names + `util/` (measured 1.1 MB) | see the `files` trap above |
| ship / not ship | ship: `index.mjs`, `version.mjs`, `parser.mjs`, `convert.mjs`, `field_order.mjs`, `ast.mjs`, `diagnostic.mjs`, `encoding.mjs`, `node.mjs`, `options.mjs`, `regexp.mjs`, `static_literals.mjs`, `token_type.mjs`, `util/`, `cli.mjs`, `bin/`, `README.md` (P3), `LICENSE` (from the repo root), `prism-2.1.0-LICENSE.md`. Skip: `parts/` (+924 kB of duplication of `parser.mjs`), `prism-2.1.0.config.yml` (generator input, 129 kB), fixtures/specs. Measured: 24 files, 233 kB unpacked 1.34 MB | `parser.mjs` is the artifact; the repo is the source and `repository:` points at it |
| `bin` | `bin/opal-parse.mjs` — a 3-line wrapper with the shebang that imports `../cli.mjs` | `cli.mjs` must stay shebang-free (AGENTS: a shebang inside a js_linker-linked module breaks terser); this mirrors how `exe/potch` wraps it |
| `sideEffects` | `false` | bundlers can drop unused modules |
| types | P4, generated | no `.d.ts` today; hand-writing 150 node types is unmaintainable |

**Non-decisions (deliberate):** in-repo consumers keep importing
`../parser/index.mjs` relatively. Making the compiler depend on the published
package would add a bootstrap cycle for zero benefit; the package is an *export*,
not a dependency.

---

## 3. Phases

**v1 = P0 + P1 + P2 + P3 + P4 + P6** (decided 2026-12-16): the parser ships with
generated types and a CDN bundle. P5 (publish automation) is the release
mechanism and lands with v1; the npm-org access question (§2) is the only thing
that can hold the actual publish.

### P0 — tell the truth about the version *(revised: `version()` is the Opal version)*
Original plan (make `PRISM_VERSION` name the grammar) is **replaced**: the parser
has no release of its own, so `version()` answers Opal's. Landed as:

* `release: version 4.1.0dev` — `opal/corelib/version.mjs` (the single source) was
  still labelled `3.2.0dev` while `::RUBY_VERSION` is `4.1.0`; the bump moves
  `::RUBY_ENGINE_VERSION`, `::RUBY_DESCRIPTION`, the generated-code banner, the LSP
  serverInfo and the VS Code extension's `4.1.0` manifest (its version is the core
  of the engine's, gated by `checkVersion`).
* `tasks/parser/copy_version.mjs` copies that file to
  `lib/opal/parser/version.mjs` (gitignored, generated: the package root *is* the
  parser dir, so `../../../opal/corelib/version.mjs` is outside it); added to
  `tasks/build-parser.mjs` and to `npm run lint` as a `--check` step.
* `index.mjs`: `export function version() { return OPAL_VERSION }`; `pm_version`
  stays exported low-level as the version string of the C tree the port was cut
  from, and the **grammar** release is documented as the vendored
  `prism-<version>.config.yml` name rather than a function answer.
* `spec/lib/parser/version.test.mjs` imports the canonical file and compares: a
  stale copy fails the parser suite.

### P1 — the manifest, staged from two roots
* `lib/opal/parser/npm/package.json` (§2 fields, `files` allowlist,
  `version: "4.1.0-dev"`) and `lib/opal/parser/npm/bin/opal-parse.mjs` (the
  shebang wrapper over `../cli.mjs`).
* `tasks/parser/package.mjs` (`npm run parser-pack`): version gate → stage the
  package (manifest + repo `LICENSE` + every `files` entry, resolved from
  `lib/opal/parser/` then `npm/`) → import-graph check → `npm pack` in the staged
  dir → compare the tarball listing with the staged set.
* `spec/lib/parser/package.test.mjs` runs those gates in the matrix:
  **G1** manifest publishable (name, semver, `type`, `license`, `sideEffects`,
  `engines`, `repository.directory`, bin shebangs); **G1b** the package version is
  `OPAL_VERSION` in npm syntax; **G1c** the shipped `LICENSE` is the repository
  root's bytes and `license: "MIT"` agrees; **G2** every export target ships and
  every module reachable by `import` from `index.mjs`/`cli.mjs`/`bin/` is in
  `files` (run over the *staged* layout, so `bin`'s `"../cli.mjs"` means what it
  means after install); **G3** the `npm pack --dry-run` set equals the staged set
  (the `"*.mjs"` glob trap); **G4** no `node:`/`require(`/`process.`/`Buffer`/
  `import.meta` outside `cli.mjs` and `bin/`.
* Gate: G1–G4 green, `npm run lint` clean.

### P2 — the packed artifact is the thing under test *(landed)*
`spec/lib/parser/package_install.test.mjs`: `npm pack` → `npm install <tarball>`
into a throwaway project (its own `package.json`, or npm walks up and installs
into the repo — that happened, and left `node_modules/@opal/parser` in the
checkout) → a contract script run **inside** that project:

* the root exports: `parse`/`parseWithMetadata`/`lexWithMetadata`/`getLastParseMs`/
  `inspect`/`envelopeOffsetsToBytes`/`version`, one assertion each, plus the
  `@opal/parser/options` setters (`pm_options_line_set`, the scope setters),
  `@opal/parser/ast` + `@opal/parser/token_type` constants and a deep
  `@opal/parser/util/pm_char` import through the `"./*"` export;
* the envelope shapes a README will promise: `offsets` line table,
  `magic_comments` (`key`/`value` + spans), `data_loc` for `__END__`, error
  recovery (`parse("def x(")` answers a tree **and** a `def_params_term_paren`
  syntax error, never a throw), UTF-16 offsets vs `envelopeOffsetsToBytes`;
* `node_modules/.bin/opal-parse` printing the envelope and `--lex`, and its usage
  line naming `opal-parse` (not `exe/potch`);
* **G5** the contract runs against the tarball, never the working tree, and
  `version()` equals `OPAL_VERSION` while the manifest equals
  `npmVersionFromOpal(OPAL_VERSION)`; **G5b** the lockfile after install names
  exactly one package (zero runtime deps is a claim, so it gets a gate).

Facts these assertions pinned (README §4 material): envelope tokens carry the
**name** (`"PM_TOKEN_PLUS"`), `pm_token_type_name(136)` answers `"PLUS"`, and
`pm_token_type_human` answers prism's quoted human form (`"'+'`).

### P3 — `lib/opal/parser/npm/README.md` (the deliverable) *(landed 2026-12-17)*
Written from `docs/parser.md` plus the verified shapes of §1; it lives beside the
manifest in `npm/` and is listed in `files`. Section order is §4 below, with two
honesty notes settled during writing: a POJO `version` must be the numeric enum
(a string there is silently ignored — the README shows both doors and the
`pm_options_version_set` false answer), and `main_script` only affects
shebang/`-x` handling (top-level `return` parses without it).
* Gate G6 *(landed)*: `tasks/parser/check_readme.mjs` (`npm run parser-readme-check`)
  extracts every ` ```js ` block, stages a throwaway **consumer** project
  (its own `package.json`, the staged package copied into `node_modules/`) and
  runs each block with plain node — 17 blocks, every assertion an executed
  fact. Blocks that must fail use ` ```js expect-fail ` (the BigInt/JSON one).
  `npm run parser-pack` runs the same check after packing, and
  `spec/lib/parser/readme.test.mjs` is the matrix leg (it stages into its own
  `readme-stage/` directory — the parser spec files run concurrently and must
  not pull `pkg/` out from under `package.test.mjs`/`package_install.test.mjs`;
  `stage(dest)` takes an optional destination for that).

### P4 — types (in v1) *(landed 2026-12-17)*
`tasks/parser/gen_types.mjs` (the fourth step of `npm run build-parser`, same
vendored `prism-2.1.0.config.yml` as `gen_convert`/`gen_field_order`, `--check`
wired into the lint) generates three gitignored modules, all in `files`:
* `nodes.d.ts` — one interface per grammar node (152), config field order, the
  concrete interface whenever `kind:` names one (`statements: StatementsNode |
  null`), `PrismNode` union + `PrismNodeType`; `integer` fields are
  `number | bigint` (the converters emit BigInt past 2^53).
* `index.d.ts` — the public API (envelope/diagnostic/token interfaces, the
  `wantTokens` overload pair) plus a curated low-level `pm_*` surface; it
  re-exports the node types through `export * from "./nodes.js"` — the `.js`
  spelling is required (TS `nodenext` refuses extensionless relative imports,
  and `.mjs` finds no declaration; only `.js` maps onto both).
* `ast.d.ts` — ast.mjs's numeric constants as literal types.
`options.d.ts` and `token_type.d.ts` are hand-maintained beside their committed
.mjs. The manifest gained `"types"` and per-subpath `exports` conditions
(`{types, default}` maps).
* Gate G7 *(landed)*: `spec/lib/parser/types.test.mjs` re-derives the config's
  node list and per-node field order independently and compares the emitted
  interfaces (count, names, field sets, type tags, union membership), compares
  `ast.d.ts` to `ast.mjs` constant-by-constant, requires the hand-written .d.ts
  to declare every export of their .mjs, and runs an optional `TSC_BIN=<tsc>`
  leg that compiles a typed consumer under **both** `bundler` and `nodenext`
  resolution (with a `@ts-expect-error` negative control) — skipped without
  the binary, like the rubocop lint without Ruby. Verified once against a
  throwaway typescript install: green.

### P5 — release automation
* `tasks/parser/publish.mjs`, modelled on `tasks/vscode/publish.mjs`: pure plan
  helpers over a live registry read (`GET /_apis`-style for npm:
  `https://registry.npmjs.org/<name>` → skip when the version exists, refuse a
  downgrade), then `npm publish --provenance`.
* `.github/workflows/parser-publish.yml`: tag `parser-v*` (and
  `workflow_dispatch`), runs `npm run build-parser`, the parser suite, the
  packed-artifact gate, `npm publish` with `NPM_TOKEN` + `permissions: id-token: write`.
* Gate G8: a dry-run of the plan against the live registry for an
  already-published version answers "skip".

### P6 — CDN build (in v1) *(landed 2026-12-17)*
`dist/opal-parser.esm.js` (terser, the repo already vendors it) for
`<script type="module">`/esm.sh use, plus the README note.
* Built by `tasks/parser/cdn_bundle.mjs`, called by `package.mjs`'s `stage()`
  before every pack/stage (a stale bundle is the drift AGENTS.md warns about),
  gitignored under `lib/opal/parser/dist/`, and listed in `files` via `dist/`.
  `exports["./esm"]` is the subpath (types: `index.d.ts`), so the installed
  package resolves `@opal/parser/esm` like a CDN resolves the URL.
* Flattens the **shipped graph**: `js_linker` (`linkModules` +
  `assembleLinked`) wraps the package's own modules, and the file is a
  one-line `export const { ... } = <IIFE>;` facade whose names come from the
  entry's export pairs — plus a `/*! @opal/parser <version> */` banner terser
  keeps.
* Terser **mangle-only** (`{mangle: true}`), the repo's standing policy for
  shipped bundles (the exe tasks, AGENTS.md) - not full compress. Probed on
  this graph: linked 1385 kB (239 kB gz) → mangle-only 442 kB (94 kB gz) →
  compress+mangle 410 kB (89 kB gz) but that booted EMPTY: compress DCEs the
  linker's `__exports[...] =` assignments. (With the export facade in place,
  terser's module-mode usage analysis keeps the needed assignments, so the
  shipped file is 410 kB and boots clean.)
* Gate G9 *(landed)*: `spec/lib/parser/browser.test.mjs` serves the **staged
  bundle** (never the source tree) from its own `browser-stage/` over
  `http://127.0.0.1` to a headless chromium (found like drill's runner,
  `GOOGLE_CHROME_BINARY` override, `--remote-debugging-port=0` + parse the
  announced CDP URL, vendored `chrome-remote-interface`); the page parses with
  the module, with the options POJO and error recovery, and *again from a
  module worker importing the same URL* — the blob-worker resolution trap from
  the P0 probe stays covered. Skipped when no chromium is in PATH. The
  installed-tarball contract runs `@opal/parser/esm` on Node (`inspect()`
  output byte-equal to the modules'), and `package.test.mjs` pins the
  artifact: banner, named exports, zero remaining imports, size < 700 kB.

---

## 4. The README, section by section

Must read as an introduction, not a changelog. Target ~350 lines.

1. **Header** — `@opal/parser`: a Ruby parser for JavaScript. A port of Ruby's
   Prism 2.1 parser to plain ES2024 modules — no WASM, no native build, no
   dependencies, one ~1.3 MB package, Node 22+ and current browsers.
2. **Install** — `npm i @opal/parser`; ESM import; the CJS note (Node ≥ 22.12
   `require()` works, otherwise `await import()`).
3. **Sixty-second tour** — parse, check `errors`, walk to a node, and get its
   source back with `code.slice(loc.start, loc.end)`. The point of the whole
   library in one 12-line block.
4. **The offset model** — every location is a UTF-16 code-unit index into the
   string you passed, so `slice` is exact and no decoding step exists. Worked
   non-BMP example with the probe's real numbers: `😀` occupies offsets 0–2 as
   UTF-16, and `envelopeOffsetsToBytes` turns that into 0–4 UTF-8 bytes. When you
   *do* want bytes (a wire format, a byte-oriented backend).
5. **API reference** — one block per export, signature → shape → example → gotcha:
   `parse`, `parseWithMetadata` (envelope keys, `wantTokens`), `lexWithMetadata`,
   token objects, `getLastParseMs`, `inspect`, `envelopeOffsetsToBytes`,
   `version`; then the **options** section: the POJO plus the `pm_options_*`
   setters, table of all 13, worked examples for `filepath`, `line`,
   `frozen_string_literal`, `version`, `partial_script` and `scopes` (the
   forwarding flags included, since they're documented in `cli.mjs`).
6. **Reading the AST** — POJOs (no classes, no `instanceof`), the common keys
   (`type`, `location`, `node_id`, `locals`), and the trap this plan hit while
   probing: a field like `name` holds the **value** (`"😀"`) while its span lives
   in `name_loc`; document the whole `*_loc` family. `bigint` for integers past
   2^53, `Float`/`Integer` otherwise, and JSON caveats (`BigInt` needs the
   wire-form of `envelopeOffsetsToBytes`).
7. **Recipes** — recursive walk, `findNode` by type, breadth-first (mirrors
   `spec/lib/parser/breadth-first-search.test.mjs`), a lint-style error pass, and
   driving it from a subprocess through the `opal-parse` CLI (its JSON envelope,
   `--lex`, `--json-in`, `--time`).
8. **Error recovery** — `def x(` yields a partial tree **and** a structured
   error (`type`, `message`, `level`, `start`, `end`); never a throw. This is
   what makes it usable in an editor, and the README should show it.
9. **In the browser** — plain ESM over `http(s)` (file:// is CORS-blocked),
   works in a module **worker** provided the worker is a served URL (a blob-URL
   worker cannot resolve `import "/index.mjs"` — a real trap, found in the probe),
   no polyfills, engines list, and that the repo's own browser legs exercise it.
10. **What it is not** — no encoding tables (source is a JS string; a non-UTF-8
    `# encoding:` magic comment is not re-decoded), no binary
    `dump`/`load`, no CRuby runtime. Then the honest comparison with
    `@ruby/prism`: WASM, official, currently 2.3.0 vs our 2.1.0 grammar; pick
    WASM for byte offsets/serialize parity out of the box, pick this for zero-dep
    in-process parsing. Where they differ today (`version()`, node-id fields).
11. **Performance** — what `getLastParseMs` covers, `npm run performance`,
    pointer to `docs/parser_performance.md`.
12. **Versioning, license, links** — semver policy: `version()` and the package
    version are **Opal's** version (a development tree publishes as a
    pre-release), the grammar release named in prose (the vendored
    `prism-<v>.config.yml`); the license is the repository's MIT ("Adam Beynon and
    the Opal contributors" — the shipped `LICENSE`) plus the vendored config's own
    MIT (`prism-2.1.0-LICENSE.md`); `docs/parser.md`'s closing line credits a
    single author and must be reconciled with the shipped license when P3 writes
    this; links to `docs/parser.md`, the suite location, the CLI.

---

## 5. Standing gates

`npm run test-parser` (8,500 cases + the package specs), `npm run lint`,
and the full `node tasks/test.mjs` matrix for any commit that touches the parser
tree (the compiler, LSP and `stdlib/prism.rb` read the same files). The version
arc costs more than it looks: `OPAL_VERSION` is the banner of every generated
file, the compiler fixtures' expected `.js`, the LSP `serverInfo` and the VS Code
manifest's partner, so a bump needs `npm run build-parser`,
`npm run compiler-gen-fixtures`, the exes rebuilt and
`npm run build-vscode -- --assemble-only` — the editor leg compares the extension
manifest against the **vendored** server, and a stale `vscode/vendor/` answers the
old version (that is how the version bump first failed the `vscode` suite).
`npm run parser-pack` is the packaging gate outside the matrix (the specs run the
same checks in it).

---

## 6. Traps this plan already paid for

* npm's `files` accepts explicit names; the glob `"*.mjs"` form shipped a tarball
  with **only** `README.md` and `package.json`. Pin the file list with G3.
* `files` does override the gitignore fallback, so the generated trio ships —
  but only if listed (G2/G3 keep that honest).
* `ProgramNode` has `statements`, not `body`; a node's `name` is a **value** and
  `name_loc` is the span. Probe code that guesses this fails confusingly.
* A blob-URL module worker cannot import the package — document the served-URL
  worker pattern instead of "it works in workers".
* Don't add a shebang to `cli.mjs`; js_linker links shebang-bearing entries and
  terser then chokes. Wrap it in `bin/` like `exe/potch` does.
* `pkill -f <pattern>` matches the invoking shell when the same command later
  names that path — kills go in their own invocation (AGENTS).

## 7. Decisions taken (2026-12-16, revised 2026-12-17) and what is still open

**Decided**

* **Name: `@opal/parser`.** The README/description own the job of separating it
  from Opal's compiler-bridge stdlib (`require "opal-parser"`).
* **v1 content: P0–P4 + P6** — the version seam, manifest, packed-artifact gate,
  README, generated types, CDN bundle. P5 is the release path, not a feature.
* **`version()` is the Opal version** (decided 2026-12-17, after an earlier P0
  that had it name the Prism grammar: it is our parser, not Prism, so a Prism
  number is the wrong answer). The package version is the same number in npm
  syntax; the grammar release stays a documented fact (the vendored config's
  file name). Bumping the engine's version therefore re-derives the package's.
* **One license, one changelog: the repository's.** The packager copies the root
  `LICENSE`; no package-only `CHANGELOG.md` (the repo has none since
  `d07598c1b`). Both copies happen at pack time, so neither can drift.
* **Packaging files live in `lib/opal/parser/npm/`**, staged into
  `tmp/parser-package/pkg/` — no nested `package.json` inside the parser tree.
* **CLI binary: `opal-parse`** (not `potch`): the installed command should say
  what it does; `exe/potch` keeps the repo's name locally, and `cli.mjs`'s usage
  line derives the invoked name from `process.argv[1]`.
* **`parts/` stays out of the tarball** (+924 kB of near-duplicate of
  `parser.mjs`); `repository.directory` points at the source.

**Still open**

* **Org access (blocking the publish, not the code).** `@opal/*` belongs to the
  npm org `opal` — get added as an org maintainer, or the release goes out
  through someone who already is. Until then P0–P4 run fully.
* **Grammar drift policy.** `@ruby/prism` is at 2.3.0, this port tracks 2.1.0.
  With `version()` now Opal's own, a grammar bump that moves node/envelope shapes
  can only be signalled by the Opal release number — is that enough for consumers,
  or should the package expose the grammar version separately (a second export,
  e.g. `grammarVersion()`)? Undecided; the README will state the grammar release
  either way.
