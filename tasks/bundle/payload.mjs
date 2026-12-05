// The source payload an exe bundle embeds, so the bundle runs without a
// checkout beside it: the load-path trees as a map of path -> source, which
// lib/opal/compiler/paths.mjs unpacks into the cache directory at run time
// (sources, not compiled JS: the Builder then does what it does in a checkout
// - autoloads, ERB templates and require trees keep their build-time
// handling). Shared by tasks/drill/bundle.mjs and
// tasks/opal_bundle/bundle.mjs, whose stamps name the map and its digest.
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

// The dev/bench/doc trees of the vendored packages are never in a required
// graph, so they stay out of the payload.
const PRUNE_DIRS = new Set(["test", "tests", "benchmark", "benchmarks", "doc", "docs", "example", "examples", "browser"]);

const SOURCE_EXTENSIONS = /\.(rb|mjs|cjs|js)$/;

// The map of payload path -> source. Options:
//  - dirs: the load-path trees to carry (opal/, stdlib/, and lib/ for a
//    bundle that also compiles toolchains - opal-parser, opal/builder);
//  - npm: a directory whose `node_modules` rides along, package.json files
//    included, so a run-time `require` of one of those packages resolves from
//    the unpacked payload (a compile bundle needs terser for --minify);
//  - exclude: payload paths to leave out entirely (a compile bundle carries
//    lib/ but not the language server, which ships in its own exe);
//  - pruneUnder: the payload subtrees whose package dev trees get dropped
//    (default: the vendored packages of stdlib).
export function collectSources(root, { dirs, npm = null, exclude = [], pruneUnder = ["stdlib/dependencies/"] } = {}) {
  const sources = {};

  const walk = (dir, rel, inNpm) => {
    if (exclude.some((path) => rel === path || rel.startsWith(path))) return;
    const entries = readdirSync(join(root, dir), { withFileTypes: true });
    entries.sort((a, b) => a.name.localeCompare(b.name));
    for (const entry of entries) {
      const entryIsNpm = inNpm || (entry.name === "node_modules" && dir === npm);
      if (entry.name === "node_modules" && !inNpm && dir !== npm) continue;
      if (pruneUnder.some((prefix) => rel.startsWith(prefix)) && PRUNE_DIRS.has(entry.name)) continue;
      if (entryIsNpm && (entry.name === ".bin" || /\.(md|map)$/.test(entry.name))) continue;
      if (entry.isDirectory()) {
        walk(`${dir}/${entry.name}`, `${rel}${entry.name}/`, entryIsNpm);
      } else if (SOURCE_EXTENSIONS.test(entry.name) || (entryIsNpm && entry.name.endsWith(".json"))) {
        sources[`${rel}${entry.name}`] = readFileSync(join(root, dir, entry.name), "utf8");
      }
    }
  };

  for (const dir of dirs) walk(dir, `${dir}/`, false);
  return sources;
}
