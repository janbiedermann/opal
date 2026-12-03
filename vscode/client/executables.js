// The pure half of `Opal: Build Executable` (VS CODE.md §5 T2): finding a
// Node.js that can build a single-file executable, the consent/download plan
// for the official Node.js, and the argv for the vendored opal-build bundle.
// The order mirrors lib/opal/compiler/cli/node_download.mjs (the CLI's own
// resolver): the extension resolves *first* because the CLI answers exit 69
// without a prompt when it is not a TTY, and its re-run path never fires for
// a `.mjs` entry - exactly what vendor/opal-build.mjs is. Everything here is
// vscode-API-free and injected, so `node --test` pins every decision; the
// parity test imports the CLI module and compares the shared shapes.
"use strict";

const { createHash } = require("node:crypto");
const { join } = require("node:path");
const os = require("node:os");

// The Node.js majors (exe_compiler.mjs): 20+ can carry a single executable
// application (it needs the fuse), 26+ builds it in one step (--build-sea,
// no postject/npx); the offered download is always 26.
const SEA_MIN_MAJOR = 20;
const SEA_BUILD_MAJOR = 26;
const SEA_NODE_MAJOR = 26;
const DIST_URL = "https://nodejs.org/dist";

// The SEA fuse sentinel, assembled at run time like the CLI's: keep the
// split, the same invariant exe_compiler.mjs states.
function seaFuse() {
  return "NODE_SEA_" + "FUSE_" + "fce680ab2cc467b6e072b8b5df1996b2";
}

// Whether the Node.js at `path` can become a single-file executable: null if
// it can, else why not (the seaUnsupported decision, over injected reads).
function seaCapable(path, { version, readFile = (p) => require("node:fs").readFileSync(p) } = {}) {
  if (typeof version !== "string" || parseInt(version.replace(/^v/, ""), 10) < SEA_MIN_MAJOR) {
    return `${path} is older than Node.js ${SEA_MIN_MAJOR} (single executable applications need it)`;
  }
  let bytes;
  try {
    bytes = readFile(path);
  } catch (e) {
    return `${path} can't be read (${e.message})`;
  }
  if (Buffer.from(bytes).includes(Buffer.from(seaFuse()))) return null;
  return `${path} has no single executable application fuse (some Linux distributions build Node.js without it)`;
}

// "v26.1.0" from `node --version`, or null when the candidate won't answer.
function nodeVersionOf(path, { execFileSync = require("node:child_process").execFileSync } = {}) {
  try {
    return String(execFileSync(path, ["--version"], { encoding: "utf8" })).trim();
  } catch {
    return null;
  }
}

// nodejs.org's platform name ("win", not "win32") - mirrors node_download.mjs.
function distPlatform(platform = process.platform, arch = process.arch) {
  return `${platform === "win32" ? "win" : platform}-${arch}`;
}

function archiveName(version, platform = process.platform, arch = process.arch) {
  const base = `node-${version}-${distPlatform(platform, arch)}`;
  return platform === "win32" ? `${base}.zip` : `${base}.tar.gz`;
}

// The newest `major` release line in a nodejs.org dist index.
function pickVersion(index, major = SEA_NODE_MAJOR) {
  const re = new RegExp(`^v${major}\\.\\d+\\.\\d+$`);
  for (const entry of Array.isArray(index) ? index : []) {
    if (re.test(entry.version)) return entry.version;
  }
  return null;
}

// Where downloaded Node.js builds live - the same directory the CLI reads
// (~/.cache/opal-node, OPAL_NODE_CACHE overrides).
function nodeCacheDir(env = process.env, homedir = os.homedir) {
  return env.OPAL_NODE_CACHE || join(env.XDG_CACHE_HOME || join(homedir(), ".cache"), "opal-node");
}

// nvm's installs (newest first), then the download cache - both newest first,
// as node_download.mjs enumerates them. The injected readdir may throw for a
// missing directory (fs.readdirSync does); that reads as "no candidates".
function listDir(dir, readdir) {
  try {
    return readdir(dir);
  } catch {
    return [];
  }
}

function nvmNodePaths({ env = {}, readdir = () => [], platform = process.platform, homedir = os.homedir } = {}) {
  const nvmDir = env.NVM_DIR || join(env.HOME || homedir(), ".nvm");
  const dir = join(nvmDir, "versions", "node");
  const binary = platform === "win32" ? "node.exe" : "node";
  return listDir(dir, readdir).filter((v) => /^v\d+\./.test(v)).sort().reverse().map((v) => join(dir, v, "bin", binary));
}

function cachedNodePaths({ env = {}, readdir = () => [], platform = process.platform, homedir = os.homedir } = {}) {
  const dir = nodeCacheDir(env, homedir);
  const binary = platform === "win32" ? "node.exe" : "node";
  return listDir(dir, readdir).filter((name) => /^v\d/.test(name)).sort().reverse().map((name) => join(dir, name, binary));
}

// The whole search, in the CLI's order: the explicit setting, OPAL_SEA_NODE,
// the host's own Node.js (the editor's, or node on PATH), the nvm installs,
// the download cache. Answers { node, version, source } or { node: null,
// searched, cacheDir } - the message then names what was tried.
function resolveSeaNode({
  seaPath = "", env = {}, execPath = process.execPath, execPathVersion = process.versions.node,
  probe = (path) => nodeVersionOf(path), capable = seaCapable, exists = (p) => require("node:fs").existsSync(p),
  readdir = (d) => require("node:fs").readdirSync(d), readFile, platform = process.platform, homedir = os.homedir,
} = {}) {
  const cacheDir = nodeCacheDir(env, homedir);
  const candidates = [
    [seaPath || null, "opal.node.seaPath"],
    [env.OPAL_SEA_NODE || null, "OPAL_SEA_NODE"],
    [execPath, "the editor's Node.js"],
    ...nvmNodePaths({ env, readdir, platform, homedir }).map((p) => [p, "an nvm install"]),
    ...cachedNodePaths({ env, readdir, platform, homedir }).map((p) => [p, `${cacheDir}/<version>`]),
  ];
  const searched = [];
  for (const [path, source] of candidates) {
    if (!path) continue;
    if (!exists(path)) {
      searched.push(`${source}: ${path} (not found)`);
      continue;
    }
    const version = path === execPath ? execPathVersion : probe(path);
    const why = capable(path, { version, readFile });
    if (why === null) return { node: path, version, source, searched, cacheDir };
    searched.push(why);
  }
  return { node: null, searched, cacheDir };
}

// The download plan the consent box shows and the download follows: what
// version, from where, into where.
function downloadPlan(index, { platform = process.platform, arch = process.arch, cacheDir, major = SEA_NODE_MAJOR } = {}) {
  const version = pickVersion(index, major);
  if (!version) return null;
  const archive = archiveName(version, platform, arch);
  const cache = cacheDir || nodeCacheDir();
  return {
    version,
    archive,
    cacheDir: cache,
    url: `${DIST_URL}/${version}/${archive}`,
    shasumsUrl: `${DIST_URL}/${version}/SHASUMS256.txt`,
    target: join(cache, `${version}-${distPlatform(platform, arch)}`),
    oneStep: parseInt(version.replace(/^v/, ""), 10) >= SEA_BUILD_MAJOR,
  };
}

// SHASUMS256.txt lines are "<sha>  <name>".
function expectedSha(shasumsText, archive) {
  for (const line of String(shasumsText).split("\n")) {
    const parts = line.trim().split(/\s+/);
    if (parts[1] === archive) return parts[0];
  }
  return null;
}

// The verify before anything is unpacked: a digest mismatch or a missing
// entry both refuse ("did not match SHASUMS256.txt", the CLI's wording).
function verifyDigest(bytes, shasumsText, archive) {
  const digest = createHash("sha256").update(bytes).digest("hex");
  const expected = expectedSha(shasumsText, archive);
  return { ok: Boolean(expected) && digest === expected, digest, expected };
}

// The unpack commands (the CLI's extract, as argv so tests pin them).
function unpackArgv(archivePath, into, platform = process.platform) {
  if (platform === "win32") {
    return ["powershell", ["-NoProfile", "-Command", `Expand-Archive -LiteralPath '${archivePath}' -DestinationPath '${into}'`]];
  }
  return ["tar", ["xzf", archivePath, "-C", into]];
}

// The archive's top directory inside the unpack dir, and the cache entry the
// rename lands (downloadNode's layout: <cache>/<version>-<distPlatform>/node).
function innerDirName(archive) {
  return archive.replace(/\.(zip|tar\.gz)$/, "");
}

function cacheEntry(version, { cacheDir, platform = process.platform } = {}) {
  const dir = join(cacheDir, `${version}-${distPlatform(platform)}`);
  return { dir, node: join(dir, platform === "win32" ? "node.exe" : "node") };
}

// The download, as the CLI's downloadNode but async (progress reporting):
// fetch the archive, verify against SHASUMS256.txt *before* unpacking,
// unpack into a temporary directory, and only move the whole entry into the
// cache. Refuses on a digest mismatch or a missing SHASUMS entry. fetch and
// the process spawn are injectable so the whole path is testable offline.
async function downloadSeaNode(plan, {
  fetchFn = fetch, run = require("node:child_process").spawnSync,
  fs = require("node:fs"), onProgress = () => {}, tmpRoot = os.tmpdir(),
} = {}) {
  // the plan's target directory, exactly as downloadPlan named it
  const entry = { dir: plan.target, node: join(plan.target, process.platform === "win32" ? "node.exe" : "node") };
  if (fs.existsSync(entry.node)) return entry.node;
  fs.mkdirSync(plan.cacheDir, { recursive: true });
  const work = fs.mkdtempSync(join(tmpRoot, "opal-node-dl-"));
  try {
    const archiveRes = await fetchFn(plan.url);
    if (!archiveRes.ok) throw new Error(`${plan.url} answered ${archiveRes.status}`);
    const total = Number(archiveRes.headers.get("content-length")) || 0;
    const bytes = Buffer.from(await archiveRes.arrayBuffer());
    onProgress({ stage: "downloaded", bytes: bytes.length, total });
    const shasumsRes = await fetchFn(plan.shasumsUrl);
    if (!shasumsRes.ok) throw new Error(`${plan.shasumsUrl} answered ${shasumsRes.status}`);
    const verdict = verifyDigest(bytes, await shasumsRes.text(), plan.archive);
    if (!verdict.ok) {
      throw new Error(`the download of ${plan.archive} did not match SHASUMS256.txt${verdict.expected ? ` (${verdict.digest} != ${verdict.expected})` : " (no entry for it)"}`);
    }
    const archivePath = join(work, plan.archive);
    fs.writeFileSync(archivePath, bytes);
    const [cmd, args] = unpackArgv(archivePath, work, process.platform);
    if (run(cmd, args, { stdio: "inherit" }).status !== 0) throw new Error(`the archive could not be unpacked (${cmd} failed)`);
    const inner = join(work, innerDirName(plan.archive));
    const binary = process.platform === "win32" ? "node.exe" : "node";
    if (!fs.existsSync(join(inner, binary))) throw new Error(`the archive has no node binary where expected (${inner})`);
    try {
      fs.renameSync(inner, entry.dir);
    } catch (e) {
      if (!fs.existsSync(entry.node)) throw e; // a concurrent download won; its copy is just as good
    }
    return fs.existsSync(entry.node) ? entry.node : null;
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
}

// The executable's path: the CLI appends .exe on Windows itself, so the
// extension asks for the name it wants to see and displays the same.
function exeOutputPath(file, { dir = null, platform = process.platform } = {}) {
  const path = require("node:path");
  const base = path.basename(file).replace(/\.rb$/, "") + (platform === "win32" ? ".exe" : "");
  return path.join(dir || path.dirname(file), base);
}

// The build argv for the vendored opal-build bundle: exe flags plus the
// shared compiler options. -o names the executable (the CLI writes the
// compiled JS there, then compileExe replaces it with the standalone
// program - and drops the source map on this path itself). Program
// arguments cross the parser behind `--` as in Run File.
function buildExeArgv({ bundle, file, out, args = [], settings = {} }) {
  const { compileFlags } = require("./toolchain.js");
  const argv = [bundle, ...compileFlags(settings), "--compile-to-exe", "node", "-o", out, file];
  return argv.concat(args.length ? ["--", ...args] : []);
}

module.exports = {
  SEA_MIN_MAJOR, SEA_BUILD_MAJOR, SEA_NODE_MAJOR, DIST_URL, seaFuse,
  seaCapable, nodeVersionOf, distPlatform, archiveName, pickVersion, nodeCacheDir,
  nvmNodePaths, cachedNodePaths, resolveSeaNode, downloadPlan, expectedSha,
  verifyDigest, unpackArgv, innerDirName, cacheEntry, downloadSeaNode,
  exeOutputPath, buildExeArgv,
};
