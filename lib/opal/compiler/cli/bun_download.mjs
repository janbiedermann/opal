// Finding (or fetching) a Bun to build single-file executables.
// `--compile-to-exe bun` and the *_exe tasks need a runnable Bun;
// bunExecutable (./exe_compiler.mjs) answers BUN_EXE, bun in the PATH or the
// Bun hosting this process. When nothing answers, this module - following the
// same policy as ./node_download.mjs (OPAL_BUN_DOWNLOAD=ask|always|never) -
// offers the official GitHub release, verifies it against the release's
// SHASUMS256.txt, and unpacks it into a cached directory (~/.cache/opal-bun,
// OPAL_BUN_CACHE overrides). Nothing is installed or linked: the copy just
// runs from the cache (the same model as the Node.js downloads).
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { inflateRawSync } from "node:zlib";
import { homedir } from "node:os";
import { join, dirname } from "node:path";
import { bunExecutable, bunTooOld, bunVersionOk, MIN_BUN_VERSION } from "./exe_compiler.mjs";
import { askUser, downloadPolicy, downloadSync, fetchText, mkdirSyncSafe, mktempSafe, sleepMs } from "./node_download.mjs";

export const RELEASE_API = "https://api.github.com/repos/oven-sh/bun/releases/latest";

// Where downloaded Buns live (OPAL_BUN_CACHE overrides).
export function bunCacheDir(env = process.env) {
  return env.OPAL_BUN_CACHE || join(env.XDG_CACHE_HOME || join(homedir(), ".cache"), "opal-bun");
}

// "linux-x64" / "darwin-aarch64" / "windows-x64": the release asset naming
// (Bun names the arm64 slice aarch64). The glibc build is picked for linux;
// musl systems (Alpine) point BUN_EXE at their own Bun. null: no release.
export function bunPlatform(platform = process.platform, arch = process.arch) {
  const os = { win32: "windows", darwin: "darwin", linux: "linux", freebsd: "freebsd" }[platform];
  const cpu = { x64: "x64", arm64: "aarch64" }[arch];
  return os && cpu ? `${os}-${cpu}` : null;
}

export function bunArchiveName(platform = process.platform, arch = process.arch) {
  const plat = bunPlatform(platform, arch);
  return plat && `bun-${plat}.zip`;
}

// The whole search: a Bun reachable the way the runners find one (BUN_EXE,
// the PATH, the Bun hosting this process), then a copy downloaded before,
// then - under the policy - an offer to fetch the official release. Answers
// the executable to run `bun build --compile` with, or null after having
// written the reason.
export async function bunForExe({
  env = process.env,
  err = (s) => process.stderr.write(s),
  stdin = process.stdin,
  stdout = process.stdout,
} = {}) {
  const cacheTooOld = [];
  const found = bunExecutable() || pickBun(cachedBuns(env), cacheTooOld);
  if (found) return found;

  // a Bun that answers but sits below the floor deserves naming: the
  // refusal is about its version, not about Bun being absent
  const old = bunTooOld() || cacheTooOld[0];
  const tooOldLine = old && `opal: found ${old.exe} (Bun ${old.version}), but Bun ${MIN_BUN_VERSION} or newer is required\n`;

  const policy = downloadPolicy({ env, tty: Boolean(stdin && stdin.isTTY), flag: "OPAL_BUN_DOWNLOAD" });
  if (policy === "never") {
    if (tooOldLine) err(tooOldLine);
    err("opal: no runnable Bun was found, and OPAL_BUN_DOWNLOAD=never refuses to fetch one. " +
      "Install Bun or run without that setting (OPAL_BUN_DOWNLOAD=ask downloads an official build).\n");
    return null;
  }
  const archive = bunArchiveName();
  if (!archive) {
    if (tooOldLine) err(tooOldLine);
    err(`opal: no official Bun release exists for ${process.platform}-${process.arch}\n`);
    return null;
  }
  let release;
  try {
    release = JSON.parse(downloadSync(RELEASE_API, { maxBytes: 16 * 1024 * 1024 }).toString("utf8"));
  } catch (e) {
    err(`opal: ${RELEASE_API} could not be read (${e.message})\n`);
    return null;
  }
  const asset = (release.assets || []).find((a) => a.name === archive);
  if (!asset) {
    err(`opal: the latest Bun release has no ${archive} asset\n`);
    return null;
  }
  const version = String(release.tag_name || "").replace(/^bun-v/, "");
  const cacheDir = bunCacheDir(env);
  const cached = cachedBunPath(version, { cacheDir });
  if (cached && pickBun([cached])) return cached;
  const size = asset.size ? `about ${Math.round(asset.size / (1024 * 1024))} MB` : "a few tens of MB";
  if (policy === "ask" && !askUser(`opal: download the official Bun ${version} (${size}) into ${cacheDir} to build the executable?`, { stdin, stdout })) {
    if (tooOldLine) err(tooOldLine);
    err("opal: the download was declined, and no other runnable Bun was found\n");
    return null;
  }
  const bun = downloadBun(release, asset, { cacheDir, err });
  if (bun) {
    if (pickBun([bun], cacheTooOld)) return bun;
    const got = bunTooOld() || cacheTooOld[cacheTooOld.length - 1];
    if (got) err(`opal: the Bun at ${got.exe} answers ${got.version}, below the required ${MIN_BUN_VERSION}\n`);
    else err("opal: the downloaded Bun could not be used to build the executable\n");
  }
  return null;
}

// The first of `paths` that runs and clears the floor. A --version answer
// without a readable version is taken at face value; a too old one is
// recorded in `tooOld` ({ exe, version }) for the caller's message.
export function pickBun(paths, tooOld = []) {
  for (const path of paths) {
    if (!path || !existsSync(path)) continue;
    const probe = spawnSync(path, ["--version"], { encoding: "utf8" });
    if (probe.status !== 0) continue;
    const version = (probe.stdout.match(/\d+\.\d+(\.\d+)?/) || [])[0];
    if (version && !bunVersionOk(version)) tooOld.push({ exe: path, version });
    else return path;
  }
  return null;
}

// The copies this module downloaded before, newest version first.
function cachedBuns(env = process.env) {
  const dir = bunCacheDir(env);
  if (!existsSync(dir)) return [];
  const binary = process.platform === "win32" ? "bun.exe" : "bun";
  return readdirSync(dir).filter((name) => /^\d+\./.test(name)).sort().reverse()
    .map((name) => join(dir, name, binary));
}

function cachedBunPath(version, { cacheDir = bunCacheDir(), platform = process.platform, arch = process.arch } = {}) {
  const dir = join(cacheDir, `${version}-${bunPlatform(platform, arch)}`);
  const bun = join(dir, platform === "win32" ? "bun.exe" : "bun");
  return existsSync(bun) ? bun : null;
}

// Downloads and unpacks the release asset into the cache, atomically (the
// lock dance and the move-into-place follow ./node_download.mjs): the bytes
// are verified against the release's SHASUMS256.txt, unpacked into a
// temporary directory, and only the whole directory is moved into place. A
// concurrent download of the same version waits for the winner.
function downloadBun(release, asset, { cacheDir, err }) {
  const version = String(release.tag_name || "").replace(/^bun-v/, "");
  const target = join(cacheDir, `${version}-${bunPlatform()}`);
  const binary = process.platform === "win32" ? "bun.exe" : "bun";
  const bun = join(target, binary);
  if (existsSync(bun)) return bun;
  mkdirSync(cacheDir, { recursive: true });
  const lock = `${target}.lock`;
  if (!mkdirSyncSafe(lock)) {
    for (let waited = 0; waited < 300_000; waited += 500) {
      if (existsSync(bun)) return bun;
      if (!existsSync(lock)) break;
      sleepMs(500);
    }
    rmSync(lock, { recursive: true, force: true }); // a dead process's lock
    if (!mkdirSyncSafe(lock)) return null;
  }
  const work = mktempSafe();
  try {
    err(`opal: downloading ${asset.name} from ${release.html_url}\n`);
    let bytes;
    try {
      bytes = downloadSync(asset.browser_download_url);
    } catch (e) {
      err(`opal: ${e.message}\n`);
      return null;
    }
    const digest = createHash("sha256").update(bytes).digest("hex");
    const shasumsAsset = (release.assets || []).find((a) => a.name === "SHASUMS256.txt");
    if (shasumsAsset) {
      const shasums = fetchText(shasumsAsset.browser_download_url, err);
      if (shasums === null) return null;
      const expected = shasums.split("\n")
        .map((line) => line.trim().split(/\s+/))
        .filter((parts) => parts[1] === asset.name)
        .map((parts) => parts[0])[0];
      if (!expected || digest !== expected) {
        err(`opal: the download of ${asset.name} did not match SHASUMS256.txt${expected ? ` (${digest} != ${expected})` : " (no entry for it)"}\n`);
        return null;
      }
    } else if (!asset.digest || digest !== asset.digest.replace(/^sha256:/, "")) {
      // the release's own asset digest is the fallback verifier
      err(`opal: the download of ${asset.name} could not be verified (no SHASUMS256.txt and no matching asset digest)\n`);
      return null;
    }
    if (!extractZip(bytes, work, err)) return null;
    const inner = join(work, asset.name.replace(/\.zip$/, ""));
    if (!existsSync(join(inner, binary))) {
      err(`opal: the downloaded archive has no bun executable where expected (${inner})\n`);
      return null;
    }
    if (process.platform !== "win32") chmodSync(join(inner, binary), 0o755);
    try {
      renameSync(inner, target);
    } catch (e) {
      // another process won the rename race; its copy is just as good
      if (!existsSync(bun)) throw e;
    }
    return existsSync(bun) ? bun : null;
  } finally {
    rmSync(work, { recursive: true, force: true });
    rmSync(lock, { recursive: true, force: true });
  }
}

// The zip reader the archive needs (Bun ships .zip on every platform, and
// tar can't unpack those): the central directory answers the entries, the
// local headers the data, node:zlib the deflated ones. Entries stay under
// `into` (the archive layout is a single top directory, but a hostile zip's
// "../" or absolute path would not).
function extractZip(bytes, into, err) {
  let eocd = -1;
  for (let i = bytes.length - 22; i >= Math.max(0, bytes.length - 65557); i--) {
    if (bytes.readUInt32LE(i) === 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) {
    err("opal: the downloaded archive is not a readable zip\n");
    return false;
  }
  const count = bytes.readUInt16LE(eocd + 10);
  let off = bytes.readUInt32LE(eocd + 16);
  for (let n = 0; n < count; n++) {
    if (bytes.readUInt32LE(off) !== 0x02014b50) {
      err("opal: the downloaded archive's zip central directory is malformed\n");
      return false;
    }
    const method = bytes.readUInt16LE(off + 10);
    const compressed = bytes.readUInt32LE(off + 20);
    const nameLen = bytes.readUInt16LE(off + 28);
    const extraLen = bytes.readUInt16LE(off + 30);
    const commentLen = bytes.readUInt16LE(off + 32);
    const entryOff = bytes.readUInt32LE(off + 42);
    const name = bytes.toString("utf8", off + 46, off + 46 + nameLen);
    off += 46 + nameLen + extraLen + commentLen;
    const path = join(into, name);
    if (!path.startsWith(join(into, ""))) continue; // a hostile entry
    if (name.endsWith("/")) {
      mkdirSync(path, { recursive: true });
      continue;
    }
    // (the local header repeats the name/extra lengths; the data follows it)
    const dataAt = entryOff + 30 + bytes.readUInt16LE(entryOff + 26) + bytes.readUInt16LE(entryOff + 28);
    const data = bytes.subarray(dataAt, dataAt + compressed);
    mkdirSync(dirname(path), { recursive: true });
    if (method === 0) writeFileSync(path, data);
    else if (method === 8) writeFileSync(path, inflateRawSync(data));
    else {
      err(`opal: the downloaded archive uses unsupported zip compression (${method})\n`);
      return false;
    }
  }
  return true;
}
