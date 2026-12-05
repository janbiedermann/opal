// The JS bundle of the packaged `opal` compile command (exe/opal-bundle): the
// compiler CLI (lib/opal/compiler/cli, entered through cli/exe.mjs) linked into
// one classic script by the builder's js_linker, mangle-minified with terser,
// plus the payload that lets it work with **no checkout beside it**:
//
//  - OPAL_PAYLOAD_SOURCES: opal/, stdlib/ and lib/ as gzip'd JSON, unpacked by
//    lib/opal/compiler/paths.mjs into the cache directory, where the Builder
//    finds them as load paths (the same .rb/.mjs files it reads in a checkout,
//    so autoloads, ERB and require trees keep their build-time handling);
//  - the vendored npm packages under lib/opal/dependencies (terser, for
//    --minify/--mangle) with their package.json files, so require resolves
//    them from that unpacked tree too;
//  - OPAL_ERB_WORKER: the source of builder/erb_worker.mjs, which a bundle can
//    never read back from its own baked import.meta.url;
//  - OPAL_COMPILER_KEY: the compiler digest that keys the Builder's FileCache
//    without the compiler files on disk (the one tasks/ruby/bundle.mjs stamps,
//    so a gem's compiled tree means the same compiler to both).
//
// The lib/ tree rides here and not in drill's payload because this tool builds
// toolchains: a program it compiles can `require "opal-parser"` or
// "opal/builder", and those reach lib/opal/compiler/index.mjs by name.
// lib/opal/language-server stays out: that is exe/lsp's own payload.
//
// No checkout path is baked (js_linker rewrites import.meta.url), which the
// opal_bundle spec pins.
import { createHash } from "node:crypto";
import { gzipSync } from "node:zlib";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { link } from "../../lib/opal/compiler/builder/js_linker.mjs";
import { minifyJs } from "../../lib/opal/compiler/cli/minify.mjs";
import { ROOT } from "../testing/common.mjs";
import { compilerKey } from "../ruby/bundle.mjs";
import { collectSources } from "../bundle/payload.mjs";

export function compilePayload() {
  return JSON.stringify(collectSources(ROOT, {
    dirs: ["opal", "stdlib", "lib"],
    npm: "lib/opal/dependencies",
    exclude: ["lib/opal/language-server/"],
  }));
}

export async function buildCompileBundle() {
  const entry = join(ROOT, "lib", "opal", "compiler", "cli", "exe.mjs");
  // bundleUrl: the graph's import.meta.url answers the bundle's own path at
  // run time, so the file names no build machine (the spec pins that).
  const script = link(entry, { root: ROOT, bundleUrl: true });

  const sources = compilePayload();
  const sourcesKey = createHash("sha256").update(sources).digest("base64url").slice(0, 32);
  const stamps = [
    `globalThis.OPAL_PROGRAM=${JSON.stringify("opal")};`,
    `globalThis.OPAL_COMPILER_KEY=${JSON.stringify(compilerKey())};`,
    `globalThis.OPAL_PAYLOAD_SOURCES_KEY=${JSON.stringify(sourcesKey)};`,
    `globalThis.OPAL_PAYLOAD_SOURCES=${JSON.stringify(gzipSync(Buffer.from(sources, "utf8")).toString("base64"))};`,
    `globalThis.OPAL_ERB_WORKER=${JSON.stringify(readFileSync(join(ROOT, "lib", "opal", "compiler", "builder", "erb_worker.mjs"), "utf8"))};`,
  ].join("");

  // terser mangle-only, as in the other exe bundles: the compress pass doubles
  // the build for ~5% of size.
  return minifyJs(`${stamps}${script}`, { mangle: true });
}
