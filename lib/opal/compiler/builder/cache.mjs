// A file cache for compiled files (lib/opal/cache.rb), in OPAL_CACHE_DIR
// or ~/.cache/opal-js. Entries are keyed by a digest of the inputs and of
// the compiler's own files, so a changed compiler doesn't reuse them.
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync, readdirSync, statSync, existsSync, renameSync, unlinkSync } from "node:fs";
import { gzipSync, gunzipSync } from "node:zlib";
import { homedir } from "node:os";
import { join } from "node:path";
import { compilerHome } from "../paths.mjs";

export class NullCache {
  fetch(_key, fn) {
    return fn();
  }
}

function digest(str) {
  return createHash("sha256").update(str).digest("base64url").slice(0, 32);
}

// Files of the compiler and parser (their sizes and mtimes key the cache).
function runtimeKey() {
  const home = compilerHome();
  if (!home) return bundleKey();
  const files = [];
  const walk = (dir) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const path = join(dir, entry.name);
      if (entry.isDirectory()) walk(path);
      else if (path.endsWith(".mjs")) files.push(path);
    }
  };
  for (const dir of ["lib/opal/compiler", "lib/opal/parser", "opal/runtime"]) {
    const path = join(home, dir);
    if (existsSync(path)) walk(path);
  }
  return digest(files.sort().map((f) => {
    const st = statSync(f);
    return `${f}:${st.size}:${st.mtimeMs}`;
  }).join("/"));
}

// A bundle run away from any tree (and without the OPAL_COMPILER_KEY stamp):
// the bundle file *is* the compiler, so its size and mtime answer for it.
function bundleKey() {
  const parts = [];
  for (const file of [process.execPath, process.argv[1]]) {
    if (!file) continue;
    try {
      const st = statSync(file);
      parts.push(`${file}:${st.size}:${st.mtimeMs}`);
    } catch { /* nothing to digest for this path */ }
  }
  return parts.length ? digest(parts.join("/")) : "no-compiler-key";
}

export class FileCache {
  // compilerKey: the digest a bundle stamps for the compiler it embeds
  // (tasks/ruby/bundle.mjs's compilerKey): inside a bundle the compiler's
  // files aren't on disk to digest, and the baked OPAL_ROOT names the
  // machine that built it.
  constructor({ dir = null, maxSize = 32 * 1024 * 1024, compilerKey = null } = {}) {
    this.dir = dir || FileCache.findDir();
    this.maxSize = maxSize;
    this.runtimeKey = compilerKey || runtimeKey();
    mkdirSync(this.dir, { recursive: true, mode: 0o700 });
    this.tidyUp();
  }

  static findDir() {
    if (process.env.OPAL_CACHE_DIR) return process.env.OPAL_CACHE_DIR;
    return join(homedir(), ".cache", "opal-js");
  }

  // The cached value for the key (an array of strings/objects), or the
  // result of fn(), which is stored unless it is marked dynamic.
  fetch(key, fn) {
    const file = join(this.dir, `${digest(JSON.stringify(key))}-${this.runtimeKey}.json.gz`);
    if (existsSync(file)) {
      try {
        return JSON.parse(gunzipSync(readFileSync(file)).toString("utf8"));
      } catch {
        // a broken entry: recompile
      }
    }
    const value = fn();
    if (!value.dynamicCacheResult) {
      const tmp = `${file}.${process.pid}.tmp`;
      writeFileSync(tmp, gzipSync(JSON.stringify(value)));
      renameSync(tmp, file);
    }
    return value;
  }

  // Keeps the cache at most maxSize bytes, removing the oldest entries.
  tidyUp() {
    let entries;
    try {
      entries = readdirSync(this.dir).filter((e) => e.endsWith(".json.gz")).map((e) => {
        const path = join(this.dir, e);
        const st = statSync(path);
        return { path, size: st.size, atime: st.atimeMs };
      });
    } catch {
      return;
    }
    let total = entries.reduce((sum, e) => sum + e.size, 0);
    if (total <= this.maxSize) return;
    entries.sort((a, b) => a.atime - b.atime);
    for (const e of entries) {
      if (total <= this.maxSize * 0.75) break;
      try {
        unlinkSync(e.path);
        total -= e.size;
      } catch {
        // already gone
      }
    }
  }
}
