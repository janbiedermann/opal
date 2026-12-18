#!/usr/bin/env node
// tasks/parser/package.mjs — assemble and pack the @opal/parser tarball (PP.md P1).
//
//   npm run parser-pack                # tmp/parser-package/opal-parser-<version>.tgz
//   npm run parser-pack -- --list      # only print what the package would carry
//   npm run parser-pack -- --stage     # stage the package dir, skip the pack
//
// Layout: the parser modules live in lib/opal/parser/ and the packaging files
// (manifest, README, bin) live in lib/opal/parser/npm/, so the parser tree stays
// free of a nested package.json. A package cannot be packed where its manifest
// is not the root, so this task stages the package in tmp/parser-package/pkg/:
// the manifest and the repository LICENSE (the parser's license is Opal's, so it
// is copied from the root rather than duplicated here), then every `files` entry,
// each resolved from lib/opal/parser/ first and lib/opal/parser/npm/ second
// (`bin/` and the doc files come from npm/; the modules and version.mjs come
// from the parser tree). `files` is therefore the one selection both the staging
// and the tarball are checked against.
//
// The parser suite runs against the working tree, so it cannot see the classic
// packaging break: a module that imports fine in the checkout and is missing
// from the installed package. spec/lib/parser/package.test.mjs pins the same
// rules for the matrix.

import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync } from "node:fs";
import { dirname, join, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { OPAL_VERSION } from "../../opal/corelib/version.mjs";
import { checkReadme } from "./check_readme.mjs";
import { buildCdnBundle } from "./cdn_bundle.mjs";

const ROOT = resolve(fileURLToPath(new URL("../..", import.meta.url)));
export const PKG = join(ROOT, "lib", "opal", "parser");
export const NPM = join(PKG, "npm");
// The package's license is Opal's license, shipped from the repository root
// verbatim: a copy under npm/ would drift from the file that governs the repo.
export const LICENSE = join(ROOT, "LICENSE");
const WORK = join(ROOT, "tmp", "parser-package");
export const STAGED = join(WORK, "pkg");

const asPackagePath = (absolute) => relative(PKG, absolute).split(sep).join("/");

// The manifest, with its two roots documented: it is authored in npm/.
export function readManifest() {
  return JSON.parse(readFileSync(join(NPM, "package.json"), "utf-8"));
}

// The package version is the Opal version, in npm's syntax: a development tree
// (3.2.0dev) publishes as the pre-release 3.2.0-dev, the way the VS Code
// extension packages a dev engine (tasks/vscode.mjs checkVersion).
export function npmVersionFromOpal(opalVersion) {
  const dev = /^(\d+\.\d+\.\d+)dev$/.exec(opalVersion);
  if (dev) return `${dev[1]}-dev`;
  if (/^\d+\.\d+\.\d+([-+].*)?$/.test(opalVersion)) return opalVersion;
  return null;
}

export function checkManifestVersion(manifestVersion, opalVersion = OPAL_VERSION) {
  const want = npmVersionFromOpal(opalVersion);
  if (want === null) {
    return { ok: false, message: `opal: cannot read a package version out of OPAL_VERSION "${opalVersion}"` };
  }
  if (manifestVersion !== want) {
    return {
      ok: false,
      message: `opal: npm/package.json version "${manifestVersion}" must match OPAL_VERSION "${opalVersion}" as "${want}"`,
    };
  }
  return { ok: true, message: `opal: @opal/parser ${manifestVersion} matches OPAL_VERSION ${opalVersion}` };
}

// Every shipped file, as package-relative path -> file in the checkout. The
// manifest and the repository LICENSE ride along unconditionally; every `files`
// entry then names one file or, ending in "/", its whole subtree. Each name
// resolves under lib/opal/parser/ first, then lib/opal/parser/npm/, which is
// what lets one list cover both the modules and the packaging files.
export function packageFiles(manifest) {
  const selected = new Map([
    ["package.json", join(NPM, "package.json")],
    ["LICENSE", LICENSE],
  ]);
  const addFile = (packagePath, source) => {
    if (selected.has(packagePath)) throw new Error(`files selects ${packagePath} twice`);
    selected.set(packagePath, source);
  };
  const walkDir = (sourceDir, packageDir) => {
    for (const entry of readdirSync(sourceDir, { withFileTypes: true })) {
      const source = join(sourceDir, entry.name);
      const packagePath = packageDir ? `${packageDir}/${entry.name}` : entry.name;
      if (entry.isDirectory()) walkDir(source, packagePath);
      else addFile(packagePath, source);
    }
  };
  for (const entry of manifest.files) {
    if (entry.startsWith("../") || entry.startsWith("/")) {
      throw new Error(`files entry ${entry} must be package-relative`);
    }
    const root = [PKG, NPM].find((root) => existsSync(join(root, entry)));
    if (!root) {
      throw new Error(`files entry names no such file in lib/opal/parser or its npm/: ${entry}`);
    }
    if (entry.endsWith("/")) walkDir(join(root, entry), entry.slice(0, -1));
    else addFile(entry, join(root, entry));
  }
  return selected;
}

// The relative modules a module file imports, static or dynamic.
export function importedModules(source) {
  const found = new Set();
  const patterns = [
    /\bfrom\s+["'](\.\.?\/[^"']+)["']/g, // import ... from "./x.mjs"
    /\bimport\s+["'](\.\.?\/[^"']+)["']/g, // import "./x.mjs"
    /\bimport\(\s*["'](\.\.?\/[^"']+)["']\s*\)/g, // import("./x.mjs")
  ];
  for (const pattern of patterns) {
    for (const match of source.matchAll(pattern)) found.add(match[1]);
  }
  return found;
}

// Every module reachable from the entry points, over a directory laid out like
// the package (so bin/opal-parse.mjs's "../cli.mjs" resolves as it does after
// installation). Package-relative paths, sorted.
export function reachableModules(dir, entries) {
  const seen = new Set();
  const queue = [...entries];
  while (queue.length) {
    const file = queue.shift();
    const source = join(dir, file);
    if (seen.has(file) || !existsSync(source)) continue;
    seen.add(file);
    for (const spec of importedModules(readFileSync(source, "utf-8"))) {
      queue.push(relative(dir, join(dirname(source), spec)).split(sep).join("/"));
    }
  }
  return seen;
}

export function stage(dest = STAGED) {
  // The CDN bundle is a generated file under lib/opal/parser/dist/ (the
  // `files` entry "dist/" resolves from there), so it must exist before the
  // file selection runs. Rebuilt every stage: a stale bundle is exactly the
  // drift AGENTS.md warns about for vendored payloads.
  const bundle = buildCdnBundle();
  console.log(`opal: cdn bundle ${(bundle.outBytes / 1024).toFixed(0)} kB from `
    + `${(bundle.sourceBytes / 1024).toFixed(0)} kB linked, ${bundle.names.length} exports`);
  const manifest = readManifest();
  const files = packageFiles(manifest);
  rmSync(dest, { recursive: true, force: true });
  mkdirSync(dest, { recursive: true });
  for (const [packagePath, source] of files) {
    const target = join(dest, packagePath);
    mkdirSync(dirname(target), { recursive: true });
    cpSync(source, target);
  }
  return { manifest, files };
}

export function pack() {
  // The package must carry the generated modules, so generate them first.
  const build = spawnSync(process.execPath, [join(ROOT, "tasks", "build-parser.mjs")],
    { encoding: "utf-8" });
  if (build.status !== 0) {
    process.stderr.write(`${build.stdout}${build.stderr}`);
    throw new Error("npm run build-parser failed");
  }
  const run = spawnSync("npm", ["pack", "--pack-destination", WORK], { cwd: STAGED, encoding: "utf-8" });
  if (run.status !== 0) {
    process.stderr.write(`${run.stdout}${run.stderr}`);
    throw new Error("npm pack failed");
  }
  const name = run.stdout.split("\n").map((line) => line.trim()).find((line) => line.endsWith(".tgz"));
  if (!name) throw new Error(`npm pack printed no tarball name: ${run.stdout}`);
  return join(WORK, name);
}

function tarballListing(tgz) {
  const run = spawnSync("tar", ["tzf", tgz], { encoding: "utf-8" });
  if (run.status !== 0) throw new Error(`tar tzf ${tgz} failed: ${run.stderr}`);
  return new Set(run.stdout.split("\n").filter(Boolean).map((line) => line.replace(/^package\//, "")));
}

function main(argv) {
  const version = checkManifestVersion(readManifest().version);
  if (!version.ok) throw new Error(version.message);

  const { manifest, files } = stage();
  const entryPoints = new Set(["index.mjs", "cli.mjs",
    ...Object.values(manifest.bin || {}).map((path) => path.replace(/^\.\//, ""))]);
  const graph = reachableModules(STAGED, entryPoints);
  // The graph must reach the generated modules, or a broken import scan would
  // pass by finding nothing.
  for (const generated of ["parser.mjs", "convert.mjs", "field_order.mjs", "version.mjs"]) {
    if (!graph.has(generated)) throw new Error(`the entry points do not reach ${generated}`);
  }
  const missing = [...graph].filter((file) => !files.has(file));
  if (missing.length) {
    throw new Error(`modules the entry points import but the package does not ship: ${missing.join(", ")}`);
  }

  if (!argv.includes("--list") && !argv.includes("--stage")) {
    const tgz = pack();
    const actual = tarballListing(tgz);
    const expected = new Set(files.keys());
    const gone = [...expected].filter((file) => !actual.has(file));
    const extra = [...actual].filter((file) => !expected.has(file));
    console.log(`${tgz}: ${actual.size} files, ${(statSync(tgz).size / 1024).toFixed(0)} kB packed`);
    if (gone.length) throw new Error(`tarball is missing: ${gone.join(", ")}`);
    if (extra.length) throw new Error(`tarball carries unlisted files: ${extra.join(", ")}`);

    // Gate G6 (PP.md): every ```js block of the shipped README runs, against
    // the staged package, so the documentation cannot rot.
    const readme = checkReadme({ staged: STAGED });
    for (const failure of readme.failures) {
      process.stderr.write(`opal: README block ${failure.number}${failure.expectFail ? " (expect-fail)" : ""}: ${failure.detail}\n`);
    }
    if (readme.failures.length > 0) {
      throw new Error(`the README does not run: ${readme.passed}/${readme.total} blocks passed`);
    }
  }

  console.log(`${version.message}`);
  console.log(`${manifest.name}@${manifest.version} stages ${files.size} files in ${STAGED}:`);
  for (const file of [...files.keys()].sort()) console.log(`  ${file}  <-  ${asPackagePath(files.get(file))}`);
}

if (process.argv[1] && process.argv[1].endsWith(join("tasks", "parser", "package.mjs"))) {
  main(process.argv.slice(2));
}
