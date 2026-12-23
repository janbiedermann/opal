#!/usr/bin/env node
// Build the single-file CDN bundle of @opal/parser (PP.md P6):
//
//   node tasks/parser/cdn_bundle.mjs [--out=<path>]
//
// The package is a dozen flat ESM modules with relative imports; a CDN page
// wants ONE file. This flattens the same graph npm ships: js_linker (the
// repo's ESM linker, build-time only - the bundle carries no machinery)
// wraps each module as a __modules entry and answers the entry's exports
// object, and the export-facade line re-splits that object into named ESM
// exports. Terser (vendored in lib/opal/dependencies) mangles it: MANGLE
// ONLY, the standing policy for shipped bundles (AGENTS.md). Full compress
// was probed on this graph and boots EMPTY - it DCEs the linker's
// __exports[...] = assignments and the library surface disappears (the
// linker's __require/__cache indirection is not side-effect-transparent to
// terser). Mangle-only: 1385 kB raw -> 442 kB (239 -> 94 kB gz), boots, and
// spec/lib/parser/browser.test.mjs (gate G9) proves it in a real chromium,
// as a module and as a module-worker import.
//
// The output lands at lib/opal/parser/dist/opal-parser.esm.js: gitignored,
// built by stage() before each pack, and shipped because `files` names it
// (exports["./esm"] is the subpath).

import { createRequire } from "node:module";
import { mkdirSync } from "node:fs";
import { writeFileAtomic } from "./write_atomic.mjs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { linkModules, assembleLinked } from "../../lib/opal/compiler/builder/js_linker.mjs";
import { OPAL_VERSION } from "../../opal/corelib/version.mjs";

const ROOT = resolve(fileURLToPath(new URL("../..", import.meta.url)));
// Deliberately not imported from package.mjs: package.mjs imports this module,
// and a cycle would put PKG in TDZ while CDN_BUNDLE evaluates.
const PKG = join(ROOT, "lib", "opal", "parser");
export const CDN_BUNDLE = join(PKG, "dist", "opal-parser.esm.js");

// terser, from the tree (the same vendored copy cli/minify.mjs loads; the
// parser package itself carries no dependency).
function loadTerser() {
  const requireFromDeps = createRequire(join(ROOT, "lib", "opal", "dependencies", "index.mjs"));
  return requireFromDeps("terser");
}

export function buildCdnBundle({ entry = join(PKG, "index.mjs"), out = CDN_BUNDLE } = {}) {
  const graph = linkModules(entry, { root: PKG });
  const entryModule = graph.modules.find((m) => m.id === graph.entry);
  if (entryModule.stars.length > 0) {
    // A star export would make the facade's export names unknowable at build
    // time (the linker copies them at run time). index.mjs exports by name.
    throw new Error("the entry exports with `export *`: name the exports for the facade");
  }
  const names = entryModule.exports.map(([name]) => name).sort();

  // The banner survives terser (/*! ... */) and names the artifact.
  const source = [
    `/*! @opal/parser ${OPAL_VERSION} - MIT, see the package LICENSE.`,
    `    Generated single-file build (tasks/parser/cdn_bundle.mjs): the package`,
    `    modules, js_linker-flattened and terser-mangled. Do not edit. */`,
    `export const { ${names.join(", ")} } = ${assembleLinked(graph)};`,
    "",
  ].join("\n");

  const terser = loadTerser();
  const result = terser.minify_sync(source, { module: true, mangle: true });
  if (result.error) throw result.error;

  mkdirSync(dirname(out), { recursive: true });
  writeFileAtomic(out, result.code);
  return { out, names, sourceBytes: source.length, outBytes: result.code.length };
}

if (process.argv[1] && process.argv[1].endsWith(join("tasks", "parser", "cdn_bundle.mjs"))) {
  const outArg = process.argv.find((a) => a.startsWith("--out="));
  const built = buildCdnBundle(outArg ? { out: resolve(outArg.slice("--out=".length)) } : {});
  console.log(`opal: cdn bundle ${built.out.slice(ROOT.length + 1)} `
    + `${(built.outBytes / 1024).toFixed(0)} kB from ${(built.sourceBytes / 1024).toFixed(0)} kB linked, `
    + `${built.names.length} exports`);
}
