// The packaging contract of @opal/parser (PP.md P1). These tests run against the
// staged package and the tarball it packs, not the working tree: they pin the
// manifest, the shipped file list, the version policy, and the browser/Node split
// so an install cannot break in a way the parser suite cannot see.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

import {
  checkManifestVersion, LICENSE, reachableModules, readManifest, stage, STAGED,
} from "../../../tasks/parser/package.mjs";

const manifest = readManifest();
const { files } = stage();

// The four build outputs the parser needs (gitignored, rebuilt by
// npm run build-parser): they ship only because `files` names them, which is why
// the package uses an allowlist instead of an ignore file.
const GENERATED = ["parser.mjs", "convert.mjs", "field_order.mjs", "version.mjs"];

// The modules a browser loads: everything except the Node-only CLI layer.
const NODE_ONLY = ["cli.mjs", "bin/opal-parse.mjs"];

function packedFiles() {
  const run = spawnSync("npm", ["pack", "--dry-run", "--json"], { cwd: STAGED, encoding: "utf-8" });
  if (run.status !== 0) throw new Error(`npm pack --dry-run failed: ${run.stderr}`);
  const [info] = JSON.parse(run.stdout);
  return new Set(info.files.map((file) => file.path));
}

test("the manifest is publishable", () => {
  assert.equal(manifest.name, "@opal/parser");
  assert.ok(manifest.description.length > 40, "the description is what npm search shows");
  assert.equal(manifest.type, "module", "the tree is pure ESM");
  assert.equal(manifest.license, "MIT");
  assert.equal(manifest.sideEffects, false, "bundlers may drop unused modules");
  assert.equal(manifest.engines.node, ">=22", "the ES2024 target of the repo");
  assert.equal(manifest.repository.directory, "lib/opal/parser");
  assert.ok(manifest.files.length > 0, "the tarball needs an explicit file list");
  assert.ok(manifest.publishConfig.provenance, "publishes with provenance attestation");
  for (const [name, path] of Object.entries(manifest.bin)) {
    assert.match(name, /^[a-z][a-z0-9-]*$/, `bin name ${name} is a shell command word`);
    const target = readFileSync(join(STAGED, path), "utf-8");
    assert.ok(target.startsWith("#!/usr/bin/env node"),
      `bin/${name} needs the shebang (cli.mjs itself must not carry one)`);
  }
});

test("the package version is the Opal version", () => {
  const check = checkManifestVersion(manifest.version);
  assert.ok(check.ok, check.message);
});

test("the package carries the repository's license", () => {
  // The parser's license is Opal's license: the staged LICENSE is the repository
  // root's own bytes, not a copy that can drift, and the SPDX field agrees.
  assert.equal(files.get("LICENSE"), LICENSE, "the license must come from the repository root");
  assert.equal(readFileSync(join(STAGED, "LICENSE"), "utf-8"), readFileSync(LICENSE, "utf-8"));
  assert.match(readFileSync(LICENSE, "utf-8"), /Permission is hereby granted, free of charge/);
  assert.equal(manifest.license, "MIT");
});

test("every export target ships", () => {
  for (const [subpath, target] of Object.entries(manifest.exports)) {
    if (subpath === "./*") {
      assert.equal(target, "./*.mjs", "deeper imports stay possible, as docs/parser.md promises");
      continue;
    }
    assert.ok(files.has(target.replace(/^\.\//, "")), `exports["${subpath}"] -> ${target} is not shipped`);
  }
  assert.equal(manifest.exports["."], "./index.mjs");
  // The documented options entry point: parseWithMetadata takes the POJO these
  // setters fill, and index.mjs does not re-export them.
  const options = readFileSync(join(STAGED, manifest.exports["./options"]), "utf-8");
  assert.match(options, /export function pm_options_filepath_set/);
});

test("the files list names files, not glob patterns", () => {
  // Measured: a glob entry ("*.mjs") packs nothing but package.json and the
  // README, because npm resolves `files` entries as paths, not shell globs.
  for (const entry of manifest.files) {
    assert.doesNotMatch(entry, /[*?[\]{}]/, `files entry ${entry} is a glob, not a path`);
  }
});

test("the tarball carries exactly the staged package", () => {
  const actual = packedFiles();
  assert.deepEqual([...actual].sort(), [...files.keys()].sort());
  for (const generated of GENERATED) {
    assert.ok(manifest.files.includes(generated), `${generated} must be listed by name`);
    assert.ok(actual.has(generated), `${generated} is missing from the tarball`);
  }
});

test("the package ships everything the entry points import", () => {
  const entries = new Set(["index.mjs", "cli.mjs",
    ...Object.values(manifest.bin).map((path) => path.replace(/^\.\//, ""))]);
  const graph = reachableModules(STAGED, entries);
  // The graph must actually reach the generated modules, or a broken import scan
  // would pass this test by finding nothing.
  for (const generated of GENERATED) assert.ok(graph.has(generated), `import scan missed ${generated}`);
  const missing = [...graph].filter((file) => !files.has(file));
  assert.deepEqual(missing, [], "a module the entry points import but the package does not ship");
});

test("the browser path stays free of Node.js APIs", () => {
  // The parser loads as plain ESM in a browser; only the CLI layer may touch
  // Node. (index.mjs uses performance.now(), which browsers have too.)
  const banned = [
    [/from\s+["']node:/, "a node: builtin import"],
    [/import\(\s*["']node:/, "a node: builtin import"],
    [/\brequire\s*\(/, "require()"],
    [/\bprocess\.[a-zA-Z_]/, "the process global"],
    [/__dirname|__filename/, "a CJS file path"],
    [/\bBuffer[.a-zA-Z_]/, "the Buffer global"],
    [/import\.meta/, "import.meta"],
  ];
  for (const file of files.keys()) {
    if (!file.endsWith(".mjs") || NODE_ONLY.includes(file)) continue;
    const source = readFileSync(join(STAGED, file), "utf-8");
    for (const [pattern, what] of banned) {
      assert.ok(!pattern.test(source), `${file} uses ${what}`);
    }
  }
});
