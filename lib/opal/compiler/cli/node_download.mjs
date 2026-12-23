// Finding (or fetching) a Node.js that can build single-file executables.
// `--compile-to-exe node` and the *_exe tasks need a Node.js with the SEA
// fuse (seaUnsupported in ./exe_compiler.mjs), and Node.js 26 or later for
// the one-step --build-sea path; many distribution packages fail that check.
// Rather than telling the user to install one, the CLI (cli.mjs) and
// tasks/sea_exe.mjs ask this module: it looks for a capable Node.js nearby
// (OPAL_SEA_NODE, the nvm installs, a copy this module downloaded before) and,
// when the policy allows, downloads the official Node.js 26 build from
// nodejs.org, verified against the published SHASUMS256.txt, into a cached
// directory. Nothing is installed or linked: the copy just runs from the cache
// (the same model as the exe payloads' unpacked sources).
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, readSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { seaUnsupported, bunExecutable } from "./exe_compiler.mjs";

// The Node.js line a download follows: the one-step --build-sea path.
export const SEA_NODE_MAJOR = 26;

export const DIST_URL = "https://nodejs.org/dist";

// The download's policy: OPAL_NODE_DOWNLOAD=ask|always|never (other engines
// pass their own FLAG - OPAL_BUN_DOWNLOAD). Default "ask": ask on a terminal,
// refuse where nobody can answer (CI, pipes) with exit 69 kept, and say why.
export function downloadPolicy({ env = process.env, tty = Boolean(process.stdin && process.stdin.isTTY), flag = "OPAL_NODE_DOWNLOAD" } = {}) {
  const asked = (env[flag] || "ask").toLowerCase();
  if (asked === "always") return "always";
  if (asked === "never") return "never";
  // "ask" (or an unknown value): a prompt only makes sense on a terminal
  return tty ? "ask" : "never";
}

export function policyRefusedMessage(policy) {
  if (policy === "never") {
    return "opal: no Node.js with the single-executable-application fuse was found, and OPAL_NODE_DOWNLOAD=never refuses to fetch one. " +
      "Install Node.js 26 or run without that setting (OPAL_NODE_DOWNLOAD=ask downloads an official build).";
  }
  return "opal: no Node.js with the single-executable-application fuse was found; this run cannot answer a prompt " +
    "(OPAL_NODE_DOWNLOAD=always fetches an official Node.js build, =never refuses).";
}

// A usable SEA Node.js among `paths`: the first that answers seaUnsupported
// with null, else null.
export function pickSeaNode(paths) {
  for (const path of paths) {
    if (path && existsSync(path) && seaUnsupported(path) === null) return path;
  }
  return null;
}

// nvm's Node.js installs, newest first (nvm is a shell function, not a
// program, so its versions directory is read directly).
export function nvmNodePaths(env = process.env) {
  const nvmDir = env.NVM_DIR || join(env.HOME || homedir(), ".nvm");
  const dir = join(nvmDir, "versions", "node");
  if (!existsSync(dir)) return [];
  const binary = process.platform === "win32" ? "node.exe" : "node";
  return readdirSync(dir).filter((v) => /^v\d+\./.test(v)).sort().reverse()
    .map((v) => join(dir, v, "bin", binary));
}

// Where downloaded Node.js builds live (OPAL_NODE_CACHE overrides).
export function nodeCacheDir(env = process.env) {
  return env.OPAL_NODE_CACHE || join(env.XDG_CACHE_HOME || join(homedir(), ".cache"), "opal-node");
}

// "linux-x64" / "darwin-arm64" / "win-x64"...: nodejs.org's naming (their
// Windows name is "win", not process.platform's "win32").
export function distPlatform(platform = process.platform, arch = process.arch) {
  return `${platform === "win32" ? "win" : platform}-${arch}`;
}

// The archive nodejs.org publishes for a version ("v26.12.1").
export function archiveName(version, platform = process.platform, arch = process.arch) {
  const base = `node-${version}-${distPlatform(platform, arch)}`;
  return platform === "win32" ? `${base}.zip` : `${base}.tar.gz`;
}

// The newest release of `major` in a nodejs.org dist index (the JSON array;
// pre-releases and lines other than `major` are skipped).
export function pickVersion(index, major = SEA_NODE_MAJOR) {
  const re = new RegExp(`^v${major}\\.\\d+\\.\\d+$`);
  for (const entry of index) {
    if (re.test(entry.version)) return entry.version;
  }
  return null;
}

// Where the binary sits inside the unpacked archive: the win zip carries
// node.exe at the top, the tar.gz keeps it in bin/.
export function nodeBinaryRel(platform = process.platform) {
  return platform === "win32" ? "node.exe" : join("bin", "node");
}

// Whether a version is already in the cache, as a usable node path.
export function cachedNodePath(version, { cacheDir = nodeCacheDir(), platform = process.platform } = {}) {
  const dir = join(cacheDir, `${version}-${distPlatform(platform)}`);
  const node = join(dir, nodeBinaryRel(platform));
  return existsSync(node) ? node : null;
}

export function sleepMs(ms) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
}

export function mkdirSyncSafe(path) {
  try {
    mkdirSync(path);
    return true;
  } catch (e) {
    return e.code === "EEXIST";
  }
}

let mktempCounter = 0;
export function mktempSafe() {
  for (;;) {
    const path = join(tmpdir(), `opal-node-dl-${process.pid}-${(mktempCounter = (mktempCounter + 1) & 0xffff).toString(16)}`);
    if (existsSync(path)) continue;
    try {
      mkdirSync(path);
      return path;
    } catch (e) {
      if (e.code !== "EEXIST") throw e;
    }
  }
}

// GETs a url to a buffer, synchronously. fetch is asynchronous and this code
// runs inside a synchronous CLI/task run (it cannot await the event loop: an
// Opal queue may own it), so the transfer runs in a child Node.js process,
// whose fetch answers https, redirects and certificates. `maxBytes` bounds a
// broken answer; `headers` carries what the endpoint demands (GitHub wants a
// user-agent).
export function downloadSync(url, { maxBytes = 256 * 1024 * 1024, timeout = 900_000, headers } = {}) {
  const worker = [
    "const fs = require('node:fs');",
    `fetch(${JSON.stringify(url)}, { redirect: "follow", headers: ${JSON.stringify(Object.assign({ "user-agent": "opal-js" }, headers || {}))} }).then(async (r) => {`,
    `if (!r.ok) { console.error(${JSON.stringify(url)} + " answered " + r.status); process.exit(2); }`,
    "const b = Buffer.from(await r.arrayBuffer());",
    `if (b.length > ${maxBytes}) { console.error("too large: " + b.length); process.exit(3); }`,
    `fs.writeFileSync("@@OUT@@", b);`,
    "}).catch((e) => { console.error(String(e && e.message || e)); process.exit(1); });",
  ].join(" ");
  const host = process.versions.bun ? bunExecutable() : process.execPath;
  // (a Bun-compiled executable's execPath is the program, not a JS host:
  // bunExecutable's probe answers one or null)
  if (!host) throw new Error("downloading needs a Node.js or Bun that answers -e, and none was found");
  const out = mktempSafe();
  const file = join(out, "body");
  try {
    const run = spawnSync(host, ["-e", worker.replace(/@@OUT@@/g, file)],
      { encoding: "utf8", timeout });
    if (run.status !== 0) {
      const why = (run.stderr || "").trim() || `${url} could not be fetched (exit ${run.status ?? "timeout"})`;
      throw new Error(why);
    }
    return readFileSync(file);
  } finally {
    rmSync(out, { recursive: true, force: true });
  }
}

export function fetchText(url, err) {
  try {
    return downloadSync(url, { maxBytes: 16 * 1024 * 1024 }).toString("utf8");
  } catch (e) {
    err(`opal: ${e.message}\n`);
    return null;
  }
}

function extract(archivePath, into, err) {
  let ok;
  if (process.platform === "win32") {
    ok = spawnSync("powershell", ["-NoProfile", "-Command",
      `Expand-Archive -LiteralPath '${archivePath}' -DestinationPath '${into}'`], { stdio: "inherit" }).status === 0;
    if (!ok) err("opal: the downloaded archive could not be unpacked (Expand-Archive failed)\n");
  } else {
    ok = spawnSync("tar", ["xzf", archivePath, "-C", into], { stdio: "inherit" }).status === 0;
    if (!ok) err("opal: the downloaded archive could not be unpacked (tar failed)\n");
  }
  return ok;
}

// A blocking yes/no on the terminal (the "ask" policy only prompts a TTY).
// readSync, not readline: the question is asked from synchronous code, and
// readline's question answers a promise nobody can await here.
export function askUser(question, { stdin = process.stdin, stdout = process.stdout } = {}) {
  if (!stdin || !stdin.isTTY) return false;
  stdout.write(`${question} [y/N] `);
  const buffer = Buffer.alloc(256);
  let text = "";
  try {
    for (;;) {
      const fd = typeof stdin.fd === "number" ? stdin.fd : 0;
      const read = readSync(fd, buffer, 0, buffer.length, null);
      if (read === 0) break;
      text += buffer.toString("utf8", 0, read);
      if (text.includes("\n")) break;
    }
  } catch {
    return false;
  }
  return /^y(es)?$/i.test(text.split("\n")[0].trim());
}

// Downloads and extracts `version` into the cache, atomically: the archive is
// verified against the published SHASUMS256.txt, unpacked into a temporary
// directory, and only the whole directory is moved into place (a reader that
// finds it complete can trust it). A concurrent download of the same version
// waits for the winner instead of racing it.
function downloadNode(version, { cacheDir, err }) {
  const target = join(cacheDir, `${version}-${distPlatform()}`);
  const node = join(target, nodeBinaryRel());
  if (existsSync(node)) return node;
  mkdirSync(cacheDir, { recursive: true });
  const lock = `${target}.lock`;
  if (!mkdirSyncSafe(lock)) {
    for (let waited = 0; waited < 300_000; waited += 500) {
      if (existsSync(node)) return node;
      if (!existsSync(lock)) break;
      sleepMs(500);
    }
    rmSync(lock, { recursive: true, force: true }); // a dead process's lock
    if (!mkdirSyncSafe(lock)) return null;
  }
  const work = mktempSafe();
  try {
    const archive = archiveName(version);
    err(`opal: downloading ${archive} from ${DIST_URL}/${version}/\n`);
    let bytes;
    try {
      bytes = downloadSync(`${DIST_URL}/${version}/${archive}`);
    } catch (e) {
      err(`opal: ${e.message}\n`);
      return null;
    }
    const shasums = fetchText(`${DIST_URL}/${version}/SHASUMS256.txt`, err);
    if (shasums === null) return null;
    const expected = shasums.split("\n")
      .map((line) => line.trim().split(/\s+/))
      .filter((parts) => parts[1] === archive)
      .map((parts) => parts[0])[0];
    const digest = createHash("sha256").update(bytes).digest("hex");
    if (!expected || digest !== expected) {
      err(`opal: the download of ${archive} did not match SHASUMS256.txt${expected ? ` (${digest} != ${expected})` : " (no entry for it)"}\n`);
      return null;
    }
    const archivePath = join(work, archive);
    writeFileSync(archivePath, bytes);
    if (!extract(archivePath, work, err)) return null;
    const inner = join(work, archive.replace(/\.(zip|tar\.gz)$/, ""));
    if (!existsSync(join(inner, nodeBinaryRel()))) {
      err(`opal: the downloaded archive has no node binary where expected (${inner})\n`);
      return null;
    }
    try {
      renameSync(inner, target);
    } catch (e) {
      // another process won the rename race; its copy is just as good
      if (!existsSync(node)) throw e;
    }
    return existsSync(node) ? node : null;
  } finally {
    rmSync(work, { recursive: true, force: true });
    rmSync(lock, { recursive: true, force: true });
  }
}

// The whole search: the running Node.js, OPAL_SEA_NODE, nvm's installs and the
// download cache; then, under the policy, an offer to fetch the official
// Node.js 26 build. Answers the node path to build the executable with -
// process.execPath when the running Node.js is capable, another binary when
// found or downloaded (the caller then re-runs itself under it, because the
// blob must be built by the Node.js that gets copied into the executable).
export async function seaNode({
  env = process.env,
  err = (s) => process.stderr.write(s),
  stdin = process.stdin,
  stdout = process.stdout,
  major = SEA_NODE_MAJOR,
} = {}) {
  if (seaUnsupported() === null) return process.execPath;
  const candidates = [env.OPAL_SEA_NODE, ...nvmNodePaths(env), ...cachedNodes(env)];
  const found = pickSeaNode(candidates);
  if (found) return found;

  const policy = downloadPolicy({ env, tty: Boolean(stdin && stdin.isTTY) });
  if (policy === "never") {
    err(policyRefusedMessage("never") + "\n");
    return null;
  }
  let latest = null;
  try {
    const index = JSON.parse(fetchText(`${DIST_URL}/index.json`, err));
    latest = pickVersion(Array.isArray(index) ? index : [], major);
  } catch (e) {
    err(`opal: ${DIST_URL}/index.json could not be read (${e.message})\n`);
  }
  if (!latest) {
    err(`opal: no Node.js ${major} release could be found at ${DIST_URL}\n`);
    return null;
  }
  const cacheDir = nodeCacheDir(env);
  const cached = cachedNodePath(latest, { cacheDir });
  if (cached && pickSeaNode([cached])) return cached;
  if (policy === "ask" && !askUser(`opal: download the official Node.js ${latest} (about 50 MB) into ${cacheDir} to build the executable?`, { stdin, stdout })) {
    err("opal: the download was declined, and no other Node.js with the single-executable-application fuse was found\n");
    return null;
  }
  const node = downloadNode(latest, { cacheDir, err });
  if (node && pickSeaNode([node])) return node;
  if (node) err("opal: the downloaded Node.js could not be used for the executable\n");
  return null;
}

function cachedNodes(env = process.env) {
  const dir = nodeCacheDir(env);
  if (!existsSync(dir)) return [];
  return readdirSync(dir).filter((name) => /^v\d/.test(name)).sort().reverse()
    .map((name) => join(dir, name, nodeBinaryRel()));
}
