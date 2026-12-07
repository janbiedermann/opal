#!/usr/bin/env node
// Publishes the packaged VSIX (VS CODE.md §7 M7): the Visual Studio Marketplace
// and Open VSX, from the artifact `npm run build-vscode` wrote in vscode/.
//
//   npm run build-vscode                       # the VSIX first
//   node tasks/vscode/publish.mjs              # both stores, newest VSIX
//   node tasks/vscode/publish.mjs --pre-release --dry-run
//
// Both stores keep one version number published once, and the extension's
// version tracks the engine (tasks/vscode.mjs), so a daily run on an unchanged
// engine version has nothing new to upload: the plan below says so instead of
// letting the store answer an error. Credentials:
//   Marketplace - preferred: GitHub Actions trusted publishing (`--oidc`, no
//                 secret; global PATs were retired 2026-12-01). Fallback:
//                 VSCODE_MARKETPLACE_PAT.
//   Open VSX    - OVSX_PAT (an open-vsx.org publisher token; no federated path).
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { spawnSync } from "node:child_process";
import { ROOT } from "../testing/common.mjs";
import { engineIsDevelopment } from "../vscode.mjs";

const EXT = join(ROOT, "vscode");

// The two stores, in the order the CI tries them.
const TARGETS = ["marketplace", "openvsx"];

function compareVersions(a, b) {
  const pa = String(a).split(".").map(Number);
  const pb = String(b).split(".").map(Number);
  for (let i = 0; i < 3; i++) {
    const x = pa[i] || 0;
    const y = pb[i] || 0;
    if (x !== y) return x < y ? -1 : 1;
  }
  return 0;
}

// One decision per store: publish / already-published / older-than-the-store.
// `remote` is what that store currently offers (null when unknown or empty).
function publishPlan({ version, remote = {}, force = false } = {}) {
  return TARGETS.map((target) => {
    const current = remote[target] ?? null;
    if (!force && current === version) return { target, action: "skip", reason: `${target} already carries ${version}` };
    if (!force && current && compareVersions(version, current) < 0) {
      return { target, action: "refuse", reason: `${target} already carries the higher ${current}` };
    }
    return { target, action: "publish", reason: current ? `${target} has ${current}, publishing ${version}` : `${target} has nothing at ${version} yet` };
  });
}

// The Marketplace query API (POST /_apis/public/gallery/extensionquery, flags
// IncludeVersions): its newest listed version.
function marketplaceLatest(body) {
  const versions = body?.results?.[0]?.extensions?.[0]?.versions;
  return Array.isArray(versions) && versions.length ? versions[0].version : null;
}

// Open VSX: /api/<publisher>/<name> answers the latest version, 404 when the
// extension is unknown there.
function openVsxLatest(body) {
  return typeof body?.version === "string" ? body.version : null;
}

async function remoteVersions({ publisher, name, fetchImpl = fetch } = {}) {
  const remote = {};
  try {
    const res = await fetchImpl("https://marketplace.visualstudio.com/_apis/public/gallery/extensionquery", {
      method: "POST",
      headers: { "Content-Type": "application/json", Accept: "application/json;api-version=3.0-preview.1" },
      body: JSON.stringify({ filters: [{ criteria: [{ filterType: 7, value: `${publisher}.${name}` }] }], flags: 2 }),
    });
    remote.marketplace = res.ok ? marketplaceLatest(await res.json()) : null;
  } catch {
    remote.marketplace = null;
  }
  try {
    const res = await fetchImpl(`https://open-vsx.org/api/${publisher}/${name}`);
    remote.openvsx = res.ok ? openVsxLatest(await res.json()) : null;
  } catch {
    remote.openvsx = null;
  }
  return remote;
}

// The VSIX the packaging step just wrote (several can sit in vscode/).
function findVsix(dir = EXT, names = readdirSync(dir)) {
  const vsix = names.filter((n) => n.endsWith(".vsix"));
  if (!vsix.length) return null;
  const newest = vsix
    .map((n) => ({ n, mtime: statSync(join(dir, n)).mtimeMs }))
    .sort((a, b) => b.mtime - a.mtime)[0];
  return newest.n;
}

async function main(argv) {
  const vsixName = argv.includes("--vsix") ? argv[argv.indexOf("--vsix") + 1] : findVsix();
  if (!vsixName || !existsSync(join(EXT, vsixName))) {
    console.error("opal: no VSIX to publish - run `npm run build-vscode` first (or pass --vsix <name>)");
    return 1;
  }
  const manifest = JSON.parse(readFileSync(join(EXT, "package.json"), "utf8"));
  const { version, publisher } = manifest;
  const dryRun = argv.includes("--dry-run");
  const only = argv.includes("--only") ? argv[argv.indexOf("--only") + 1] : null;
  // A development engine line packages as a pre-release (the version policy of
  // tasks/vscode.mjs); the flag pins either way for an explicit run.
  const preRelease = argv.includes("--pre-release") ? true
    : argv.includes("--no-pre-release") ? false
      : engineIsDevelopment();
  const pat = process.env.VSCODE_MARKETPLACE_PAT || "";
  const oidc = argv.includes("--oidc") || !pat;

  const remote = await remoteVersions({ publisher, name: manifest.name });
  const plan = publishPlan({ version, remote, force: argv.includes("--force") })
    .filter((p) => !only || p.target === only);
  console.log(`opal: ${publisher}.${manifest.name} ${version}${preRelease ? " (pre-release)" : ""} -> ${vsixName}`);
  for (const step of plan) console.log(`  ${step.action.padEnd(7)} ${step.target}: ${step.reason}`);
  if (dryRun) return 0;

  let status = 0;
  for (const step of plan) {
    if (step.action !== "publish") continue;
    const argv2 = step.target === "marketplace"
      ? ["--yes", "@vscode/vsce", "publish", "--no-yarn", "--packagePath", join(EXT, vsixName), ...(preRelease ? ["--pre-release"] : []), ...(oidc ? ["--oidc"] : ["--pat", pat])]
      : ["--yes", "ovsx", "publish", join(EXT, vsixName), "-p", process.env.OVSX_PAT || ""];
    if (step.target === "openvsx" && !process.env.OVSX_PAT) {
      console.log("  skip    openvsx: OVSX_PAT is not set");
      continue;
    }
    const res = spawnSync("npx", argv2, { cwd: EXT, stdio: "inherit" });
    if (res.status !== 0) status = res.status || 1;
  }
  return status;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  process.exitCode = await main(process.argv.slice(2));
}

export { compareVersions, publishPlan, marketplaceLatest, openVsxLatest, remoteVersions, findVsix, TARGETS };
