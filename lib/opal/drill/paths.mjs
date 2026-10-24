// Where a running drill finds Opal's tree. exe/drill and exe/drill.exe are
// bundles: their linked graph bakes no checkout path (import.meta.url inside
// a bundle names the machine that built it - AGENTS), so the runners and the
// builder ask this module instead: the checkout *next to the running exe*
// (found by walking up from argv[1]/execPath looking for a directory with
// both opal/ and stdlib/), else OPAL_ROOT (the import-based root: correct
// when drill's modules are imported from the tree itself - dev runs and
// specs), else nothing - and a standalone exe/drill.exe falls back to the
// source tree the bundle embeds, unpacked to a cache directory.
//
// The finding and the unpacking live compiler-side (lib/opal/compiler/paths.mjs
// - the compile CLI needs the same answers); this module is drill's view of
// them: which paths the Builder gets, and the NODE_PATH home the runners use.
import { join } from "node:path";
import { treeHome, payloadPaths } from "../compiler/paths.mjs";

export function drillHome() {
  return treeHome();
}

// The Builder's load paths for a program drill builds: the tree next to the
// exe (so harness runs and probes compile the *working tree*, edits and all,
// without rebuilding drill), else the unpacked copy of the sources the
// bundle embeds. null leaves the Builder's own defaults (the tree the tool
// was imported from). The lib/ tree rides only with a real checkout: a
// relocatable drill builds programs, not toolchains.
export function builderPaths() {
  const tree = drillHome();
  if (tree) return [join(tree, "opal"), join(tree, "stdlib"), join(tree, "lib")];
  return unpackedSources();
}

// The Builder's file-cache key override: bundles stamp OPAL_COMPILER_KEY (a
// content digest of the compiler and parser, the one tasks/ruby/bundle.mjs
// stamps too); outside a bundle the FileCache digests those files' mtimes
// itself.
export function compilerKey() {
  return globalThis.OPAL_COMPILER_KEY || null;
}

// Relocatable mode: the bundle embeds Opal's Ruby sources as gzip'd JSON
// (see tasks/drill/bundle.mjs); with no tree beside it, drill unpacks them
// once into the cache directory and builds from there. Sources, not compiled
// JS: the Builder then sees the same .rb/.mjs files it sees in a checkout -
// the autoloads, ERB templates and require trees keep their build-time
// handling. The unpacked copy lives under a key of its own, so a rebuilt
// drill writes a fresh directory; it is as fresh as the build that embedded
// it (the contract exe/ruby's baked stdlib already lives by).
export function unpackedSources() {
  return payloadPaths();
}
