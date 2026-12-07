# Spinel → Opal: feasibility of porting Matz's Ruby AOT compiler into the Opal toolchain

*Prepared 2026-11-09. Spinel clone: `/root/workspace/spinel` (master @ `582df465`, tags `2026.09.12`, `2026.10.25`). The Opal tree is referenced read-only (Opal 3.2.0dev, Prism 1.9.0 vendored).*

---

## 1. Executive summary

**What Spinel is.** A Ruby→C ahead-of-time compiler: it parses Ruby with libprism **1.9.0** (the same Prism series Opal's JS parser is a port of), runs whole-program type inference to a fixpoint, emits one C file, and links with `cc`. It is MIT-licensed, authored by Yukihiro Matsumoto. Measured on its own benchmark suite it is **geometric-mean ~8.5× faster than Ruby 4.0.4 + YJIT** (up to 53× on mandelbrot/fib), see `spinel/README.md:180-226`.

**Scale (this is the dominant fact):**

| Component | File(s) | Lines of C |
|---|---|---|
| Front end (prism→node table) | `src/spinel_parse.c`, `src/node_table.c`, `src/compiler.c`, `src/main.c` | ~18k |
| Whole-program analysis | `src/analyze*.c` (21 files) | **168,908** |
| Builtin-method model tables | `src/builtin_*.inc`, `src/core_*.inc` (14 files) | 34,667 |
| C code generation | `src/codegen*.c` (24 files) | **185,413** |
| Runtime library | `lib/sp_*.c/.h` (77 files, 52k of them `.c`) | 52,050 |
| **Total `src/*.c`** | (plus the `.inc` tables and headers on top) | **404,241** |
| Test suite | `test/*.rb` + `.rb.expected` snapshots (CRuby is the oracle) | ~27,000 files |
| Stdlib packages | `packages/` (48 gems) | source Ruby + some C |

**The key discovery for a JS port.** Spinel was *originally written in Ruby* and is preserved on the **`origin/self-host` branch**. There the analyzer and codegen are two plain-Ruby files — `spinel_analyze.rb` (37,556 lines) and `spinel_codegen.rb` (54,288 lines) — chained through **documented text formats** (`.ast` → `.ir` → `.c`), driven by a 2,296-line C parser. The branch's Makefile bootstraps them on stock CRuby. So there exist two analyzers: a 169k-line C one (master) and a ~40k-line Ruby one (self-host, feature-older). This matters mainly as *leverage*, not as a destination: it proves the analysis half is separable, it hands us a plain-Ruby reference implementation to read and mine, and it makes an all-Opal precision-mode pipeline (Option C) technically possible — since Opal is itself a Ruby engine.

**Verdict.** Porting *the whole compiler* is not sensible and not necessary. The valuable, portable asset is the **analysis half** — whole-program type inference and dispatch resolution. Four integration models exist (Section 5, described A–D); the recommended ordering is **B to measure, D to ship, Spinel kept as an opt-in precision mode, never A**:

- **B. Black box (cheapest spike):** build the existing C `spinel` binary once, call it with `--emit-types` (already implemented: emits JSON with a type for every node, per-method signatures, widening diagnostics, and per-call *dispatch* records), feed that JSON into a new Opal compiler transform. Spike-able in weeks; advisory-only, and Spinel's compile-time *refusals* of dynamic Ruby are a real friction against Opal apps.
- **D. Self-made Opal-native type tracking (the product path):** a 3–6k-line JS analysis (per-file facts in `PASSES` + whole-program class/nil/redefinition tables at the Builder) emitting the guard ladder of §4.4; corelib-signature knowledge *generated from Opal's own corelib and spec-validated*. **Mine Spinel's MIT-licensed data and documented algorithms — don't port its engine.** Details and the head-to-head with C in Section 5.
- **C. Run/port the self-host Ruby analyzer (precision mode):** bridge Opal's Prism 1.9 JS parser to Spinel's `.ast` node-table text (the parser bridge is small), run `spinel_analyze.rb` *under Opal*, load the `.ir` back. Self-contained but inherits a 37k-line Ruby fork with a CRuby-modeled corelib lattice that is subtly *unsound for Opal's own divergences* (Symbol≡String) unless forked hard; kept viable as an opt-in closed-world "static mode", not the default.
- **A. Port master's C analyzer to JS** — 169k lines; multi-engineer-year; not recommended as an entry point.

**What type guarantees actually buy in JS — and what they don't (Section 4).** Spinel's headline speedups come mostly from things **V8 already gives Opal for free**: unboxed numbers (Opal Integer *is* a JS number), packed-small-integer arrays, generational GC, inline caches behind Opal's already-direct `recv.$m()` calls, value-type/escape optimizations. Those wins **do not transfer**. What *does* transfer is everything Opal pays for because its dispatch is deliberately dynamic, and that is where a type layer helps:

1. **Block calls.** Every call with a block compiles through `Opal.send` + `$$p` juggling + `Function.apply` (`opal/lib/opal/compiler/nodes/call.mjs:124-140`; `opal/opal/runtime/send.rb:55-60`). Spinel *inlines statically-known blocks* (`--emit-types` records `inlined: true`). Block inlining / direct block-parameter passing is the single biggest JS-side win.
2. **`super`** is always `$send2(self, $find_super(...), ...)` — a runtime ancestor walk (`opal/lib/opal/compiler/nodes/super.mjs`); with receiver-class facts it becomes a direct call.
3. **`$send` splat/writer sites** → direct calls when arity and receiver type are known.
4. **Whole-program reachability / dead-method elimination** — Opal already has a `dce` option (`opal/lib/opal/compiler/compiler.mjs:185`); a whole-program version shrinks bundles (the `codesize` gates would reward it).
5. **Predicate/branch elimination** (`is_a?`, `case/when`, nil guards on proven-non-nil slots) and method_missing *stub* pruning (`Opal.add_stubs` pollution on `BasicObject.$$prototype`).

Realistic expectation: **single-digit to low-double-digit % gains on dispatch-heavy Opal programs, plus bundle-size wins — not an 8.5×**. The 8.5× is a C-vs-CRuby gap; Opal-vs-Opal-optimized is a much narrower gap because V8 is itself a JIT already doing the speculative half of Spinel's job.

**Runtime changes:** the advisory-type design needs **no Opal runtime changes** (all optimizations live in the emitted call shape, which already has multiple variants). Deeper wins (block-passing as a plain argument, direct `super`) are *per-site opt-ins enabled by types* and also runtime-free, because the callee keeps the existing `$$p` convention; a universal calling-convention change would be a large, incompatible project and is not required.

**Biggest risks.** On the Spinel-consuming paths (B/C): (i) its analysis is *all-or-nothing* — it refuses `eval`, non-literal `define_method`/`send` in reachable code (`spinel/docs/limitations.md`) — while Opal apps ship `opal-parser`, `opal-router`, gem monkey patches; any driver consuming those facts must convert refusals into "widen to `poly` / mark unsafe" (Spinel's own `--defer-refusals` shows the seam). (ii) It encodes *Spinel's own* corelib model (typed `sp_IntArray`s, intptr Integers, typed-store TypeErrors) — Opal's semantics differ at the edges (JS doubles, boxed encoded strings, Hash-is-Map); its facts may be consumed as *advisory class/shape hints*, never as new runtime guarantees. (iii) The self-host analyzer is a fork on a non-mainline branch — matz's energy is on the C master. On the self-made path (D): coarser facts leave upside on the table, and the generated corelib-signature table must track a corelib that moves weekly — the mitigations are spec-test validation of every table entry and mspec failure-name diffs gating every rung-2 deletion (guard removals are where Opal's divergence bugs breed, per AGENTS.md's own bullets).

---

## 2. What Spinel is, and how it works

### 2.1 Pipeline (master, C)

From `spinel/README.md` and `spinel/docs/internals/architecture.md`:

```
Ruby (.rb)
  → parse (libprism 1.9.0, linked C)         fills a flat NodeTable (arena of
  → NodeTable                                 typed records, int ids; docs/internals/AST.md)
  → analyze (src/analyze*.c)                  whole-program type inference to a fixpoint
  → codegen (src/codegen*.c)                  reads the in-memory Compiler struct, emits one .c
  → cc -O2 + lib/ runtime                     → standalone native binary
```

Analyze and codegen share one process and one `Compiler` struct — *"codegen reads the types analyze just inferred directly, with no serialization step"* — but the self-host branch shows the two halves are cleanly separable through the `.ir` text contract (Section 2.5).

### 2.2 The type lattice (`src/types.h:118-190`)

A flat enum `TyKind`, ~60 built-in kinds plus index-offset families:

- **Scalars:** `TY_INT` (intptr!), `TY_BIGINT`, `TY_FLOAT`, `TY_STRING` (+`STRBUF` mutable-string refinement), `TY_SYMBOL`, `TY_BOOL`, `TY_NIL`, `TY_COMPLEX`, `TY_RATIONAL`, `TY_REGEX`, `TY_MATCHDATA`, ranges specialized per endpoint kind (`RANGE`, `FLOAT_RANGE`, `STR_RANGE`, `TIME_RANGE`, `OBJ_RANGE`).
- **Containers specialized by shape:** `INT_ARRAY`, `FLOAT_ARRAY`, `STR_ARRAY`, `POLY_ARRAY`, `INT_ARRAY_ARRAY`, `FLOAT_ARRAY_ARRAY`; seven hash kinds (`STR_INT_HASH`, `STR_STR_HASH`, `INT_INT_HASH`, `INT_STR_HASH`, `SYM_POLY_HASH`, `STR_POLY_HASH`, `POLY_POLY_HASH`). *"Ruby has one Array; spinel has several… Inference picks the storage kind from evidence"* (`docs/rbs-extract.md`) — and a mis-pinned container "reads its own data back as garbage", so stores of the wrong element raise TypeError (a deliberate deviation from CRuby, `docs/limitations.md` "By design").
- **User objects:** `TY_OBJECT_BASE + class_index`, homogeneous arrays `TY_OBJ_ARRAY_BASE + i`; nil-nullable object slots (`T?`) are a first-class shape for self-referential structures.
- **Top:** `TY_POLY` — the boxed tagged union `sp_RbVal`; *"a call that widened here is the boxed slow path"* (`docs/emit-types.md` warns: *"widened to untyped (boxed poly slow path)"*).
- Nullable-vs-untyped is deliberate: *"nil meeting a String is a nullable String, not untyped"*, while nil+Integer also stays unboxed (`sp_oint` = word + nil flag).

### 2.3 How inference works

`docs/internals/analyze-ir.md` + `README.md` "What analyze does":

1. **Registration**: all classes/modules/methods/ivars/constants/FFI; parents, includes, prepends, attrs.
2. **Call-site widening**: each call site feeds arg types into the callee's param slots; the unifier widens to `poly` only when sites disagree.
3. **Iterative refinement to a fixpoint** (two 128-round loops in master: the type fixpoint and a poly-local re-narrowing pass; `SP_FIXPOINT_LOG=1` prints `rounds=N`; convergence is bimodal — 2–11 rounds or the cap, `docs/internals/fixpoint-convergence.md`). Rules are strict: *"a pass must be idempotent on its own output"*, narrowing is bounded by a reset window.
4. **Feature detection**: value-type detection (classes ≤8 scalar fields become stack structs), GC-need, proc-capture, reachability, dead-code marking.
5. **Annotation**: a final post-order walk fills `ntype[node_id]` — *"a per-node inferred-type cache that codegen reads directly… avoiding any re-inference at emit time."*

Method redefinition and load-order semantics have carefully documented rules (last-def wins except calls made during load; core-class reopens apply program-wide, `docs/limitations.md`).

**The substrate behind the lattice** (the pieces a port must actually carry):

- **`value_pos.c` (1,073 lines) — the value-flow spine.** A pure-syntax walker over the node table answering "which nodes can an expression's value come from / where does it go", with the edges *declared per Prism node kind* (`tools/value_edges.yml` → `value_pos_arms.inc`/`value_pos_edges.inc`) and a truthiness **reach** bit (`VPR_TRUTHY/VPR_FALSY`) carried along. This is the shared narrowing substrate feeding type inference, nil facts, share analysis, call plans *and* codegen (`vp_climb`/`for_each_value_position`). Its Prism-keyed edge table is a gift to the JS port: Opal already holds the same Prism 1.9 node vocabulary.
- **Class facts (`analyze_cls.c`) — the arm-narrowing engine.** A Steensgaard-style union-find *may-hold* set of user classes per node, flow-insensitive, unresolvable points → `CF_ALL`, bounded rounds. It answers "which classes can this receiver hold", so a boxed call's dispatch arms bind only to those classes (`comp_poly_candidates_at` subtracts the classes the receiver *never* holds — *"[History.new, Empty.new][0].output need not box Seq#output's parameters"*, `analyze_cls.c:6-9`). This is the fact that licenses Opal's rung-1 poly-arm switches.
- **Nil facts (`analyze_nil.c`) — a separate may-be-nil fixpoint** over nodes and slots, with one flow-sensitive refinement (reads inside a truthiness guard of the same local are known non-nil). Feeds `may_nil` in the Repr layer and the call plan's nil target. Directly portable: it is what elides `??= nil` / nil guards on proven slots.
- **Repr (`repr.h`) — the *layout* axis, cleanly separable from the type axis.** `TyKind` says *what Ruby value*; `ReprKind` (`RK_SCALAR/OPT/STRUCT/VOBJ/PTR/STRBUF/BOXED` + ~20 flags, sealed by `repr_seal` at analysis end) says *how it's laid out in C*. **For an Opal port this whole axis is droppable**: JS has one layout. Port the type/nil/class-fact axes, discard Repr — evidence that the analysis half really does separate from the C backend.
- **`ct_eval.c`/`ct_value.c` — a compile-time interpreter for class-body metaprogramming.** Class-body loops over constant tables and macro `define_method` shapes are *run* at compile time; their effects (const_set, `Class.new`, method definitions) are replayed as ordinary registrations ("nothing of the loop is left for the generated program to run", `analyze_ct.c:24-27`), guarded by checks that nothing redefines the methods it uses. This is how Spinel eats StaticTable-style Ruby without refusing it — and it is directly relevant to Opal, whose corelib and gems lean on exactly this shape.
- **Refusals are machinery, not vibes**: `unsupported_feature` (noreturn) plus plan-side `CP_REFUSE`/`CRF_*` codes, collectible under `--emit-types`, deferrable to runtime `NotImplementedError` via `--defer-refusals`. Note the clean policy split: **widening to `poly` is the semantics-preserving fallback; a refusal only fires when the construct is outside the AOT model itself** (`docs/limitations.md:20-24`). A port to Opal converts refusals to widenings; this seam already exists in the code.

Core-method semantics are **hardcoded model tables**, not RBS: `src/builtin_ops.c` + 34,667 lines of `.inc` tables (arity, return types, block yield protocols `ty_block_yield`, iterator shapes, the "poly face" table of which kinds own which names, `src/types.h:41-115`). RBS is only a **pin for user code** (`--rbs DIR`, inline RBS comments; `--emit-rbs` goes the other way) — and a pin *outranks* inference, not seeds it: `analyze.c:7827-7833` *"Before the fixpoint we pin the named params / returns / ivars to the seeded type; guards at the inference write sites then keep the fixpoint from widening a pinned slot (legacy 'RBS wins' semantics)"*; *"Seeds are trusted, never verified"*, and a disagreement the compiler cannot disprove statically makes codegen **reinterpret** the value (a String pointer printed as an Integer), not re-widen it (`docs/rbs-extract.md:36-74`).

### 2.4 Dispatch decisions (what codegen gets)

`src/call_plan.h:17-24` — per call node, resolved from class tables + settled types:

```
CP_DIRECT   one method, whatever the receiver's runtime class → direct C call
CP_SWITCH   switch over the runtime classes the receiver can hold (class facts)
CP_PER_ARM  switch whose arms lay out args differently
CP_REFUSE   the call is refused at compile time (feature / proved NoMethodError / gap)
```

`--emit-types` exposes exactly this (`dispatch: "direct" | "switch" | "boxed"`, plus `candidates`, `inlined` block flags) — the JSON shape is under Option B in Section 5.

Dynamic-Ruby policy (all in `docs/limitations.md`): `eval`/string-`*_eval` refused (block forms fine); `method_missing` never dispatched implicitly; non-literal `define_method`/`send` refused in reachable code; literal `define_method` builder patterns are statically expanded ("the compiled method table is fixed before the program runs"); `--defer-refusals` turns eligible refusals into runtime `NotImplementedError`.

### 2.5 The self-host branch — the Ruby reference: mine it, run it only in the opt-in mode

`origin/self-host` (kept per master README "History"): the same compiler, backend in Ruby.

```
.rb → spinel_parse (C, 2,296 lines + libprism) → .ast text
    → spinel_analyze.rb (37,556 lines, runs on stock CRuby per its Makefile)
    → .ir text (documented line-oriented contract, "SPINEL-IR v1")
    → spinel_codegen.rb (54,288 lines) → .c
```

- The `.ir` is trivially parseable: `T <nid> <type>` per-node types, `SN/ST` scope decls, `SA/IA/INT/STR` ivar arrays, percent-encoded payloads (`docs/internals/ANALYZE-IR.md` — the self-host copy quotes the full pipeline contract including its ≤4-round fixpoint and `annotate_all_node_types` final walk).
- `node_table_loader.rb` (150 lines) reads the `.ast` into parallel Ruby arrays. The Ruby is deliberately plain (parallel arrays of scalars, no arrays of objects — a style chosen so *Spinel* can compile it) and contains no self-eval/define_method metaprogramming — the dynamic-feature grep hits are comments about the *input* language. It is Ruby that CRuby 3.3 runs today, which is exactly what Opal runs too.
- Caveat: the branch lags master (narrower stdlib/builtins, simpler fixpoint, no call-plan refactor). It is a starting corpus, not a drop-in equal to master's analysis quality.

---

## 3. What Opal does today (relevant mechanics)

- **Pipeline** (`opal/lib/opal/compiler/`): Prism 1.9 JS (hand-maintained port, `lib/opal/parser/`) → Opal node tree (`transform()`) → ordered AST passes (`transforms/index.mjs:22-40`: coverage, normalize, forRewriter, targetedPatches, dotJsSyntax, patternMatching, returnableLogic, throwerFinder, …) → fragment-based codegen (`nodes/*.mjs`). A whole-program analysis pass has an obvious home: after normalize, with per-node type data hung on the compiler object exactly like `compiler.coverageData` is today (`nodes/top.mjs`, `transforms/coverage.mjs` are the working template — the coverage feature is a complete precedent for an option-gated, per-node, whole-file instrument).
- **Dispatch shapes** (`nodes/call.mjs`): plain calls compile to `recv.$method(args)` — a real V8 property access on the assembled prototype chain (iclasses spliced in, `opal/opal/corelib/module.rb:270-388`). Only splat/writer/**block** calls take the `Opal.send(recv,'mid',[args],block)` path; blocks attach via `body.$$p = block; body.apply(...)` (`opal/opal/runtime/send.rb:55-60`). `super` is always `$send2`+`$find_super` (runtime ancestor walk). `method_missing` support = `Opal.add_stubs('names')` stub functions per file.
- **Value model**: Integer/Float **are JS numbers** (`corelib/number.rb` `Opal.bridge(Number, …)`, `$$is_number` markers); Strings are primitives, boxed `$str` only when encoded/non-UTF8; Arrays **are JS Arrays**; Hashes **are JS Maps** with a string-key fast path. Operators go through `$rb_plus`-style helpers with `typeof === 'number'` fast paths (`opal/runtime/op_helpers.rb`).
- **Existing precedent for exactly the kind of work this is**: literal method shortcuts (`$return_ivar`), `case/when`→JS switch, `$hash_new` literal specialization, large-array unpacking (`targeted_patches.mjs`), regexp compile-time transpiling, `--dce` dead-code option (`compiler.mjs:185`), and the coverage instrumentation pass. The toolchain *already* specializes emitted code on syntactic shape; Spinel's types would make it specialize on *semantic* shape.
- **Measurement machinery exists**: `npm run performance`, `npm run codesize`, `benchmark/corelib/*-performance.rb`, plus the mspec gates an optimization must not break.

---

## 4. Where Spinel's guarantees would (and would not) pay in JS

### 4.1 Wins that do NOT transfer (V8 already gives Opal these)

| Spinel win | Opal/JS status |
|---|---|
| Unboxed Int64/Float, `sp_oint` | JS numbers are unboxed doubles already |
| Typed arrays (`sp_IntArray`) | V8 `PACKED_SMI_ELEMENTS` on the bridged JS Array does this speculatively |
| Value types / stack allocation, arena GC, GC-need analysis | V8 allocation + generational GC (+ escape analysis) |
| C-level inlining across the whole program | V8 JIT inlines monomorphic sends |
| Null-check elision via machine-word nil | Opal `nil` is a frozen object; JS engines handle it cheaply |

This is the single most sobering fact for this project: **most of Spinel's 8.5× is exactly the part a JS target gets free**, and its spec suite's own profile (`docs/internals/` benchmark tables) credits unboxed containers + dispatch + value types roughly equally.

### 4.2 Wins that DO transfer (Opal pays dynamic-dispatch costs V8 can't always undo)

1. **Block inlining / static blocks.** Opal allocates a Proc + `$$p` juggling + `apply` for every block call — the `Opal.send` path — and V8 sees an unstable closure shape there. Spinel marks `inlined: true` on blocks whose capture analysis proves safety. An Opal transform can splice known-captures-free blocks (like JS arrow functions) at each call site of `each/map/select/times.step/loop`, avoiding Proc allocation entirely. Biggest expected win; matches known Opal performance folklore.
2. **`super` devirtualization.** With whole-program class facts, `super` in a method whose receiver class set is known resolves at compile time to the direct `$$prototype`-chain target — replacing the runtime `find_super` scan.
3. **`$send` → direct for splat/writer sites** when arity/type is proven; writer calls with `=` names currently take `Opal.send` for spec-mandated return values.
4. **Predicate elimination**: `x.is_a?(String)` / `case` / respond_to? on statically-typed receivers fold to constants (`analyze_infer.c` does exactly static `is_a?` evaluation); nil-guard elision for nullable-typed slots; frozen-string literal dedup.
5. **Dead-method / dead-module elimination across the require graph** → bundle `codesize` wins (the repo gates codesize at ±1%/5%); also prunes `add_stubs` pollution that makes `method_missing` reachable for names never raised.
6. **Poly-arm switches** (CP_SWITCH): Opal could emit `if ($x.$$is_string) … else …` chains over the proven receiver-kind set instead of a prototype walk — modest, but it's how spinel's boxed path works and maps onto `$$is_*` markers.
7. **Type-informed core-call specialization**: `Array#size` on an int-array-typed receiver → `.length`; `String#downcase` on a primitive-String-typed receiver → direct helper call. Small per site, adds up in hot loops — and note Opal's own AGENTS.md warns `Object#<=>`-style generic helpers are *slower* than specialized comparisons; types let the compiler pick the specialized form *provably*.

Honest sizing: items 1–3 are dispatch-shape rewrites in codegen that types merely *license*; expect a low-double-digit % run-time improvement on block/dispatch-heavy programs and a few % bundle shrink. No measured Opal numbers exist yet — the P0 spike (Section 8) is designed to produce them cheaply on `benchmark/corelib` + optcarrot-style corpus before any porting commitment.

### 4.3 Semantic mismatches to police (why types must be advisory)

| Fact about Spinel | Consequence for Opal consumption |
|---|---|
| `TY_INT` is intptr + overflow raise/wrap modes | never use an "int" fact to justify unchecked arithmetic that changes Opal's JS-number semantics; use it only for dispatch |
| Typed containers raise TypeError on wrong stores; `nil`+String stays nullable-String | Opal's Array/Hash must keep CRuby-compatible stores; ignore container *storage* pinning, take only element-kind hints |
| Corelib modeled by Spinel's builtin tables (Spinel's own semantics) | treat `ty_recv_builtin_result` answers as *expected CRuby behavior*, then re-check against Opal's known divergences (`opal/docs/unsupported_features.md`, `spec/filters`) |
| Refusal model: `eval`, dynamic `define_method`/`send`, `method_missing` are compile errors | Opal apps legitimately do all of these; the analysis driver must degrade to `poly` + "unsafe site" (fork change, small but everywhere) |
| RBS/inline pins are **trusted, never verified** — a wrong pin is reinterpreted, not re-widened; a static contradiction stops the build | As an Opal *hint* channel this is dangerous as-is: pins must be downgraded to "assert + spec-check" (or guarded), never the reinterpret-cast semantics Spinel gives them |
| Whole-program closed world; "compiled method table is fixed before the program runs" | Opal's runtime include/monkey-patch/refinements must poison relevant call sites — Opal already knows about refinements (`invokeUsingRefinement`, `call.mjs`) |

### 4.4 The assertion question: can Spinel guarantee the types *always* fit?

A large share of Opal's corelib call overhead is exactly this: **runtime type assertions implemented as protocol calls** — `Opal.coerce_to(x, String, :to_str)` (respond_to? + call + TypeError machinery per argument slot), `$$is_string`/`$$is_array` tag checks inside method bodies, the `Opal.send` lookup-and-apply path. Turning those into compile-time assertions is precisely Spinel's design thesis. Whether the guarantee "types ALWAYS fit" holds needs three separate questions untangled:

1. **Soundness — can the analysis be wrong?** No, and that part *is* portable. Spinel's unifier only widens (disagreeing sites → `poly`; a slot read before its write falls back to the previous round, `types.h:241-246`), the fixpoint cap costs precision but never correctness, and inference + emitter read *one* table ("the result slot and the emission agree by construction", `types.h:41-65`). A Spinel program is never *mis*typed: unknown ⇒ boxed runtime dispatch stays. Opal can inherit exactly this discipline: a per-node type cache that only ever says "provably X" or "poly".
2. **Completeness — does the analysis always know?** No, by construction. `eval` of a runtime string, gem activation, runtime `include`/redefinition put facts outside the program text. Spinel answers by *shrinking the language* — those features are refusals (`docs/limitations.md`), so within a compiled Spinel program the closed world holds and types do always fit **for the programs that compile at all**. Opal cannot refuse `eval`/`opal-parser`/gems, so it must keep the open-world sites and let them poison only the affected names/call sites (widen to poly), never the whole program.
3. **Equivalence — does deleting the check change observable behavior?** This is where Spinel itself *breaks* its own promise and it is the part Opal must not copy: Spinel keeps type facts true partly by **adding new runtime assertions CRuby doesn't have** — typed containers raise `TypeError` on stores CRuby would happily accept ("the one answer that never lies about what the array holds"), int overflow raises by default, `method_missing` is never dispatched implicitly, redefinition follows last-def-wins globally. So "the types always fit" is partly *enforced*, not merely *proven*. An Opal compile-time assertion may only replace a runtime check when the analysis proves the check **would never fire** in the CRuby-faithful semantics — `coerce_to`-raising boundaries, frozen-object raises, `respond_to?` answers, method redefinition — or the optimization silently rewrites what the program is allowed to do.

Practical consequence — a **guarantee ladder per call site**, each rung semantics-preserving on its own:

| Rung | Emitted shape | Needs proven | Saves |
|---|---|---|---|
| 0 (today) | protocol check (`coerce_to`, tag checks, `$send`) | nothing | — |
| 1 | **inline guard**: `typeof a === 'string' && b.$$is_string ? FAST : <today's checked form>` | only that receiver/arg kinds *usually* fit — guard keeps full semantics | the protocol call disappears; fallback branch is the current code, so TypeError/`method_missing` behavior is preserved exactly |
| 2 | **guard-free fast path** | closed-world over that name: arg type proven, method never redefined anywhere reachable, no `eval`/`send` can reach the name (or a version guard on the method entry, V8-deopt-style) | the comparison itself |

Rung 1 is where most of the realistic performance lives and it **cannot be wrong** — it is just Opal's own `$rb_plus` idea (`op_helpers.rb`) generalized from operators to every typed corelib call site, with the analysis deciding which guard, not a `typeof` guess. Rung 2 is the compile-time-assertion endgame; it is sound only inside the closed-world island of the program, and its honest size depends on how much of a given app's call graph the `opal-parser`/gem/dynamic-require boundary poisons. One caution from the repo's own history: Opal's runtime checks are simultaneously expensive *and* sometimes unfaithful (Symbol≡String makes some CRuby conversion TypeErrors unraisable — AGENTS.md), so a typed fast path can incidentally *fix* behavior while speeding it up; each rung change must be gated by mspec, not by benchmark deltas alone.

Bottom line: Spinel guarantees "types always fit" via (1)+(2)+(3) as a package — sound widening **plus** a refused language **plus** new enforcement points. Opal can keep (1) whole, approximate (2) with poisoning, and must refuse (3). So: compile-time assertions, yes — *conditional* ones, rung by rung, with the checked form retained as the fallback everywhere the closed world doesn't reach.

---

## 5. Integration architectures

### Option A — port master's analyzer (169k C lines) to JS

Faithful to current Spinel quality (fixpoint polish, class facts, call plans). Effort: at a (optimistic) 15–25 net JS-lines/ported-C-line with tests, that is **10–20 engineer-years**. Rejected as an entry strategy; useful only as a long-horizon note. (Opal's own precedent — the full Prism port — was one parser at ~40k lines and took the multi-year P-series; this is 4× that, with a moving upstream.)

### Option B — black-box C analyzer + `--emit-types` JSON (weeks)

Spinel's `--emit-types` (`docs/emit-types.md`) already emits everything a JS backend needs *without* needing `cc` at runtime: it "runs the whole compile (parse, analyze, codegen to a discarded buffer) and writes what the compiler knew as JSON":

- `types[]`: per-node `{file,line,col,kind,name,type,rbs}` + `signature`, `widened`, `nullable` per def/param;
- `diagnostics[]`: widening chains ("why is this slot untyped" with one `note:` per hop) and every refusal;
- `codegen[]`: per-call `dispatch: direct|switch|boxed` with `callee`/`candidates`, per-block `inlined`.

Integration: a new Opal compiler/builder step shells out to `spinel <file> --emit-types --rbs <dir>` (or a vendored binary; no WASM needed for a Node toolchain — and emscripten-ing a 400k-line C compiler is avoidable effort), maps `(file,line,col,kind)` back onto Opal's AST nodes (Opal's Prism envelope already gives UTF-16 offsets per node; Spinel's JSON offsets are 0-based columns — mechanical), then an Opal PASSES entry stores the per-node type map on the compiler (the coverage-pass pattern) and codegen consults it behind existing safety guards.

Effort: glue + transform + 1–2 specializations ≈ **1.5–3k JS lines, 2–6 weeks** for a measured spike; production-hardening (offset mapping across encodings, cache invalidation à la `OPAL_COMPILER_KEY`, refusal triage per app) **several months**.

Limits: needs Spinel to accept the *app* as input (refusals!), models Spinel's corelib not Opal's, and keeps an external binary dependency in a pure-JS toolchain that deliberately deleted its Ruby helpers (`exe/opal`'s history). Treat types as advisory hints validated against Opal's own conditions, not as licenses to emit unchecked code.

### Option C — self-host Ruby analyzer *run by Opal* (opt-in precision mode only)

The elegant fit: **Opal is a Ruby engine; Spinel's analyzer is Ruby.** Pipeline becomes:

```
Opal Prism 1.9 (JS, already in the tree)
  → NodeTable bridge (port spinel_parse.c's nt_put_* walk, ~2.3k lines,
      or a converter listener over Opal's Prism envelope) → .ast text
  → spinel_analyze.rb, executed under Opal itself (zero porting;
      plain parallel-array Ruby, ~37.5k lines) → .ir text
  → .ir loader in the Opal Compiler (~500 lines) + per-node type map
  → Opal codegen specializations (Section 4.2)
```

Everything stays in-process, pure Ruby/JS, no external binaries, reusing the documented `.ast`/`.ir` contracts verbatim (`docs/internals/AST.md`, `ANALYZE-IR.md` — record tags `N/S/I/F/R/A`, `T <nid> <type>`, `SN/ST`, `SA/IA/INT/STR`). Compile-time speed of the analyzer under Opal is acceptable for a batch analysis (it's one pass per build, cacheable with the existing FileCache/`OPAL_COMPILER_KEY` machinery).

Unknowns to test first (they gate the route): Opal-vs-CRuby semantics that `spinel_analyze.rb` depends on (it targets a restricted subset *for its own compilation*, so it should be conservative — but run it on CRuby first, then on Opal, and diff `.ir` byte-for-byte; the byte-identical-output check is Opal's own established refactor gate); and the analyzer's builtin knowledge covering Opal apps' corelib usage well enough to beat `--warn-widen` noise.

Effort: bridge 2–4k lines, loader+transform 2–3k, specializations 3–6k, plus the fork maintenance of the analyzer (converting refusals to widenings, keeping up with upstream self-host changes if any). **Prototype in 1–2 months; production-grade with spec gates 1.5–3 engineer-years.** The payoff is the same set as Option B but self-contained and forkable.

### Option D — self-made Opal-native type tracking (the product path)

A homegrown, Opal-shaped analysis instead of inheriting Spinel's engine: per-file facts inside `PASSES` (receiver-kind sets from literals/assignments, block-literal and arity facts, the refinement check `call.mjs` already does) plus builder-level whole-program tables (class hierarchy, method-redefinition census, may-hold class sets, may-be-nil — the DCE CallTree is already half the call graph). Emits the §4.4 **rung-1 guard ladder** first, rung-2 elision only where its own tables prove closedness.

Engine-vs-Spinel comparison:

| Dimension | Spinel analyzer (B/C) | Self-made (D) |
|---|---|---|
| Code you own | 37.5k-line Ruby fork (self-host) / 169k C | ~3–6k JS (Steensgaard may-hold + per-file literal/arity facts + tables) |
| Facts needed | computes a superset tuned for C codegen (Repr, value types, GC need, typed-container pinning) — Opal consumes ~20% | exactly the rung-1 set; imprecision is *free* because the guard keeps the checked fallback |
| Correctness at Opal's CRuby divergences | **hazard**: the 34.6k-line builtin tables encode CRuby+Spinel semantics — Symbol≡String makes Spinel's disjoint Symbol/String lattice wrong for Opal in both directions (it licenses deleting conversion checks Opal *needs*, and misses ones Opal can't raise — the AGENTS.md bug class) | natively models Opal's object model; the corelib-signature table is **generated from Opal's own corelib and validated by spec tests**, entries that don't hold in Opal are dropped |
| Build-flow fit | whole-program fixpoint → forces two-phase Builder from day 1 | starts per-file (coverage template), graduates to whole-program (DCE template) |
| Maintenance | analyzer runs *under Opal* → every Opal corelib bug becomes an analysis bug; adds a Ruby component to a toolchain that deliberately deleted Ruby; upstream master moves weekly | pure JS under the normal lint/fixtures gates; no upstream to chase |
| Facts already free in Opal | must re-derive from source text | def arity, `$$pristine`, `add_stubs` sets, refinement sites, DCE call-tree — all already compiler-side |
| Precision ceiling | high (fixpoint + pins) — matters only for rung 2 closed-world | lower by design — sufficient for rung 1, where the honest money is |
| Effort | B: several months; C: 1.5–3 eng-yrs production | MVP 2–3 mo; ~6–12 eng-mo with spec gates |

When the Spinel engine is the *right* answer: if the goal becomes an opinionated **static/closed-world mode** for Opal apps (chasing Spinel-class speedups, apps refusing eval/gems) — there, only a real whole-program engine reaches rung 2 at scale, and riding matz's ecosystem (spin-index, rubocop_spinel) has community gravity. That is a different product from "make default Opal faster", and it should stay separable.

### Recommended: **B to measure, D to ship, Spinel kept as an opt-in precision mode — never A.**

- **B (spike, 2–6 weeks):** `--emit-types` JSON into a hand-hacked transform measures the ceiling cheaply; if dispatch-heavy benchmarks don't move, the project dies at near-zero cost.
- **D (product):** self-made tracker + the guard ladder owns the default pipeline — Opal-native sound, incremental, no fork drift. **Mine Spinel's data, don't run its engine:** mechanically convert the MIT-licensed `builtin_arity.inc`/`builtin_method_tables.inc`/`poly face` rows into a JS signature seed that a spec-driven validation pass filters against Opal's actual corelib (the Symbol≡String-class traps self-cancel); reuse the *documented algorithms* (class facts, nil facts, the Prism-keyed value-edges YAML `tools/value_edges.yml`) as blueprints; use `docs/limitations.md` and the 27k-test snapshot corpus as a free differential oracle.
- **C (only if a static-mode product materializes):** the self-host analyzer run under Opal, behind an opt-in compile mode, with refusals converted to widenings.
- The codegen-specialization work (§4.2) is shared by B, C and D — it is the real deliverable regardless of who computes the facts.

---

## 6. Runtime changes required

**None for the core advisory design.** All Section 4.2 wins are emitted-code changes; callees keep their current shapes (`$$p` blocks, `$rb_*` helpers, prototype chains). Optional, larger-step runtime cooperations — each *enabled per site by types*, not required for the MVP:

- Block-pass-as-argument convention for known-arity callees (skips `$$p` mutation; V8 likes stable signatures) — opt-in at def granularity, backward compatible via the existing blockopt handling (`$apply_blockopts`).
- Pruned `method_missing` stubs and `add_stubs` lists from reachability data (runtime untouched, bundle smaller).
- String accumulation slots (`TY_STRBUF` analogue) via an Opal-side rope builder helper — small new runtime helper, not a change to String.
- NOT needed: any change to Integer/Array/Hash representations — Opal's toll-free bridging already puts it where Spinel is going.

What would be *harmful*: importing Spinel's container-type TypeError semantics or intptr-overflow semantics as new Opal guarantees — that's a CRuby-compatibility break the spec suite would reject.

## 7. Legal / upstream

MIT (both projects). Matz's Spinel README explicitly frames `spin` packages and compile-time gem compilation as the packaging story; nothing restricts porting. Upstream-tracking note: master is C-only and moving fast (weekly PRs); the self-host branch is a snapshot — a port of C would chase the C train; a fork of the Ruby analyzer is static and can be mined for cherry-pickable semantics documented in master's tests (`test/*.rb.expected` snapshots are also a free cross-check corpus for Opal's own semantics of the constructs spinel compiles).

## 8. Proposed roadmap

- **P0 — Measure the ceiling (2–6 weeks, throwaway).** Build spinel (`make deps && make` — needs `cc` + rubygems fetch; works in this environment). Pick 3 Opal-side dispatch-heavy workloads (from `benchmark/corelib`, an optcarrot-ish corpus, a Rails-ish render loop). Run `spinel --emit-types` on equivalents; hand-write the top-3 specializations (block inlining, super devirt, direct-call-for-$send) by hand-feeding the JSON into a hacked Opal transform. Gate: `npm test`, `npm run performance`, `npm run codesize`. Go/no-go.
- **P1 — Analysis-in-the-toolchain prototype (1–2 months, Option D core).** Self-made pass: per-file receiver-kind/arity/block facts in `PASSES` + builder-level tables (class facts à la `analyze_cls.c`, may-be-nil à la `analyze_nil.c`, redefinition census off the DCE call-tree); type-map hung on `Compiler` (coverage pattern); one rung-1 specialization wired behind a new compiler option (`analyze:`/`types:` following the `coverage` option plumbing incl. magic comment + CLI flag in `compiler/cli/program.mjs`). Seed the core-signature table by converting Spinel's `builtin_arity.inc`/`builtin_method_tables.inc` rows, filtered by a spec-validation pass against Opal's corelib.
- **P2 — Specialization program (rolling).** Land each of 4.2 items with fixtures under `spec/lib/compiler` (byte-exact when off, specialized when on) + mspec_ruby runs with the flag on; add differential harnesses per AGENTS.md practice.
- **P3 — Whole-program DCE + bundle-size pass** (uses the same class/reachability facts; feeds the `codesize` gates).
- **P4 — optional: closed-world static mode (Option C).** Only if P1–P3 show the facts-driven wins are real and apps want rung-2 guarantees; then the self-host analyzer as an opt-in, refusals converted to widenings.

## 9. One-line answers to the brief

- *Is it feasible?* Yes — as a **type-analysis layer feeding Opal's JS codegen**, not as a ported whole compiler.
- *What would it take?* Spike: ~2–6 weeks (Option B black-box). Product (Option D): a self-made ~3–6k-line JS analysis + ~5–10k lines of specializations and table plumbing, 6–12 engineer-months with spec gating — mining Spinel's MIT data (builtin tables, documented algorithms) instead of porting its engine. Inheriting the self-host analyzer (Option C, 1.5–3 eng-yrs) is reserved for an optional closed-world static mode.
- *Runtime changes?* None required; Opal's primitive value model already matches Spinel's end-state; block/`super` dispatch shapes are the target, and those are compiler-side.
- *Payoff?* Realistic single-digit→low-double-digit % on dispatch-heavy code + bundle shrink; **not** Spinel's 8.5×, because V8 already donates most of it.
