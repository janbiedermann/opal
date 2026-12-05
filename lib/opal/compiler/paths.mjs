// Opal's own location and default load paths (lib/opal/paths.rb).
//
// "Where Opal is" has three answers, and a tool must ask rather than assume:
//
//  - the toolchain *imported* from a checkout (dev runs, specs): OPAL_ROOT,
//    the root its own module URL names;
//  - a bundle run *beside* a checkout (exe/drill inside the tree): the tree
//    next to the running exe, so a probe or the test harness compiles the
//    working tree - edits included, with no rebuild;
//  - a lone bundle (an extension's vendor/ directory, a single-file
//    executable): the Ruby and JavaScript sources the bundle embeds, unpacked
//    once into the cache directory (see tasks/drill/bundle.mjs and
//    tasks/opal_bundle/bundle.mjs).
//
// Only the first two are a *tree*: an exe bundle links its own toolchain, so
// what it needs from disk is the load-path side (opal/, stdlib/, sometimes
// lib/), and it must never resolve a path through OPAL_ROOT - js_linker
// replaces import.meta.url at build time, so inside a bundle that constant
// names the checkout of the machine that built it.
import { fileURLToPath } from "node:url";
import { dirname, join, resolve } from "node:path";
import { existsSync, mkdirSync, realpathSync, renameSync, statSync, writeFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { homedir } from "node:os";

// The root of the Opal checkout (Opal.gem_dir) this module was imported from.
export const OPAL_ROOT = resolve(fileURLToPath(new URL(".", import.meta.url)), "..", "..", "..");

// A directory Opal can load from: it carries both opal/ and stdlib/.
export function looksLikeTree(dir) {
  try {
    return statSync(join(dir, "opal")).isDirectory() && statSync(join(dir, "stdlib")).isDirectory();
  } catch {
    return false;
  }
}

let home; // undefined: not asked yet; null: no checkout for this process
// The checkout this process should load from: the one beside the running exe
// (found by walking up from argv[1]/execPath), else OPAL_ROOT when that really
// is a tree, else null - the lone-bundle case, where payloadHome() answers.
export function treeHome() {
  if (home !== undefined) return home;
  // execPath first: in a single-file executable it is the exe (argv[1] is the
  // first program argument, and a user argument that happens to sit in some
  // other checkout must not pick that tree). A node-launched bundle walks up
  // from node's own directory, finds nothing, and answers from argv[1].
  for (const start of [process.execPath, process.argv[1]]) {
    if (!start) continue;
    let dir = start;
    for (let up = 0; up < 4; up++) {
      dir = dirname(dir);
      if (looksLikeTree(dir)) {
        home = dir;
        return home;
      }
    }
  }
  home = looksLikeTree(OPAL_ROOT) ? OPAL_ROOT : null;
  return home;
}

// Relocatable mode: a bundle embeds Opal's sources as gzip'd JSON
// (OPAL_PAYLOAD_SOURCES, with OPAL_PAYLOAD_SOURCES_KEY naming its content) and
// this module unpacks them once into the cache directory. Sources, not
// compiled JS: the Builder then sees the same .rb/.mjs files it sees in a
// checkout - the autoloads, ERB templates and require trees keep their
// build-time handling. The unpacked copy lives under a key of its own, so a
// rebuilt bundle writes a fresh directory and an old one is stale by name, not
// by surprise; two bundles whose payloads are identical share the directory.
let payload; // undefined: not asked yet; null: this bundle embeds nothing
export function payloadHome() {
  if (payload !== undefined) return payload;
  const packed = globalThis.OPAL_PAYLOAD_SOURCES ?? globalThis.OPAL_DRILL_SOURCES;
  if (!packed) {
    payload = null;
    return payload;
  }
  const sources = JSON.parse(gunzipSync(Buffer.from(packed, "base64")).toString("utf8"));
  const key = globalThis.OPAL_PAYLOAD_SOURCES_KEY || globalThis.OPAL_DRILL_SOURCES_KEY || "unknown";
  const cacheDir = process.env.OPAL_CACHE_DIR || join(homedir(), ".cache");
  const dir = join(cacheDir, "opal-payload", `sources-${key}`);
  const marker = join(dir, ".complete");
  if (!existsSync(marker)) {
    for (const [name, source] of Object.entries(sources)) {
      const out = join(dir, name);
      mkdirSync(dirname(out), { recursive: true });
      const tmp = `${out}.${process.pid}.tmp`;
      writeFileSync(tmp, source);
      renameSync(tmp, out);
    }
    writeFileSync(marker, "");
  }
  payload = dir;
  return payload;
}

// The payload's load paths, in the Builder's order, for the trees the payload
// really carries (a drill payload has opal/ and stdlib/, a compile bundle also
// carries lib/). null when this process has no payload.
export function payloadPaths() {
  const dir = payloadHome();
  if (!dir) return null;
  return ["opal", "stdlib", "lib"].filter((sub) => existsSync(join(dir, sub))).map((sub) => join(dir, sub));
}

// The root the Builder's FileCache can digest the compiler from: the tree this
// process loads from, or the unpacked payload. null means "no files on disk" -
// a bundle must then stamp OPAL_COMPILER_KEY (tasks/ruby/bundle.mjs).
export function compilerHome() {
  return treeHome() ?? payloadHome();
}

// The root linked JavaScript modules are keyed by (processors.mjs keeps their
// ids in Opal.$$esm_registry relative to it), so it has to be the directory
// the .mjs files being linked were read from.
export function linkRoot() {
  return treeHome() ?? payloadHome() ?? OPAL_ROOT;
}

// The builder's load paths when the caller names none: Opal's own opal/ and
// stdlib/ directories (the gem port lives in stdlib/), plus lib/ -
// stdlib/opal-parser.rb and friends `require "opal/compiler/index.mjs"` by
// name and find the toolchain there.
export function defaultPaths() {
  const tree = treeHome();
  if (tree) return rootedAt(tree);
  const payload = payloadPaths();
  if (payload) return payload;
  // Neither a tree nor a payload (a toolchain imported from somewhere odd, or
  // a bundle that embeds nothing): the import-based root, as before the
  // payload existed.
  return rootedAt(OPAL_ROOT);
}

function rootedAt(root) {
  return ["opal", "stdlib", "lib"].map((dir) => {
    const path = resolve(root, dir);
    try {
      return realpathSync(path);
    } catch {
      return path;
    }
  });
}
