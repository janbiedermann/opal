// Builds a standalone executable from a compiled program (--compile-to-exe).
// Port of the former Ruby lib/opal/exe_compiler.rb.
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, writeFileSync, unlinkSync, chmodSync, copyFileSync, rmSync, openSync, readSync, closeSync } from "node:fs";
import { tmpdir, platform } from "node:os";
import { join, basename } from "node:path";
import { bundleNpmPackages } from "./npm_bundler.mjs";

// Runtimes for --compile-to-exe (opal's option; drill has none). All are
// always offered, like Node.js without the SEA fuse: the runtime is found
// (or its download offered) at compile time - seaNode in ./node_download.mjs
// for node, bunForExe in ./bun_download.mjs for bun.
const isMacos = platform() === "darwin";
export const EXE_RUNTIMES = ["node", ...(isMacos ? ["osascript"] : []), "bun"];

// The Bun support floor. Opal's Bun support was measured on 1.5 (bun test,
// `bun build --compile`, the runner's flags), and older Buns differ in ways
// that fail confusingly, so a Bun below the floor is refused, not used: the
// bun runner reports the version, and --compile-to-exe bun skips it in
// favour of the official download (which is always current).
export const MIN_BUN_VERSION = "1.5";

// "1.4.99" false, "1.5" / "1.5.0" / "1.5.1-canary.2" / "2.0" true: compare
// the leading number segments (a canary suffix reads as one more release).
export function bunVersionOk(version) {
  const want = MIN_BUN_VERSION.split(".").map(Number);
  const got = (String(version).match(/\d+(\.\d+)*/) || ["0"])[0].split(".").map(Number);
  for (let i = 0; i < want.length; i++) {
    if ((got[i] || 0) > want[i]) return true;
    if ((got[i] || 0) < want[i]) return false;
  }
  return true;
}

// The Bun executable when one is reachable: BUN_EXE (the drill runner's
// spelling, decisive when set: a wrong one is reported, not papered over),
// then bun in the PATH, then - when this very process is Bun - the host
// executable itself, so an engine-hosted runner or task finds the Bun that
// runs it without a PATH hunt. That last candidate must answer --version
// with the host Bun's own version: inside a bun-compiled executable the
// execPath is the program, not the bun CLI (its --version would be the
// program's). A candidate answering MIN_BUN_VERSION or newer wins; a too
// old one is remembered for bunTooOld instead. Cached, so the runners and
// the builds agree on one answer.
let bunFound;
let bunOld;
export function bunExecutable() {
  if (bunFound === undefined) {
    const candidates = process.env.BUN_EXE
      ? [process.env.BUN_EXE]
      : ["bun", ...(process.versions.bun ? [process.execPath] : [])];
    bunFound = candidates.find((exe) => {
      const probe = spawnSync(exe, ["--version"], { encoding: "utf8" });
      if (probe.status !== 0) return false;
      const version = (probe.stdout.match(/\d+\.\d+(\.\d+)?/) || [])[0];
      // a bun-compiled executable's execPath is the program, not the bun
      // CLI: its --version answers the program's, never the host's
      if (exe === process.execPath && version !== process.versions.bun) return false;
      // an answer without a readable version is taken at face value (the
      // floor rejects the versions it can actually read)
      if (version && !bunVersionOk(version)) {
        bunOld ||= { exe, version };
        return false;
      }
      return true;
    }) || false;
  }
  return bunFound;
}

// A Bun that answered --version but sits below MIN_BUN_VERSION: answers
// { exe, version } so callers can report the version they found rather than
// claiming none exists (a Bun-compiled executable's own --version, the
// program's, never counts here - it is not the bun CLI).
export function bunTooOld() {
  if (bunFound === undefined) bunExecutable();
  return bunOld || null;
}

const isWindows = platform() === "win32";

function system(cmd, args, opts = {}) {
  return spawnSync(cmd, args, { stdio: "inherit", ...opts }).status === 0;
}

// The Node.js fuse sentinel, assembled at run time: a bundle that carries
// this module (exe/drill links it through the CLI) must not contain the
// literal - `--build-sea` requires the fuse to occur exactly once in the
// executable, and a copy in the JS payload would make it two. The
// concatenation survives terser mangle-only (no compress pass to fold it).
const SEA_FUSE = "NODE_SEA_" + "FUSE_" + "fce680ab2cc467b6e072b8b5df1996b2";

// Whether the Node.js binary at `path` can be made into a single executable
// application: null if it can, else why not. It needs Node.js 20 or later
// and the application fuse (a sentinel string postject flips), which the
// official builds have and some Linux distributions' builds (a small
// launcher with a shared libnode) don't.
export function seaUnsupported(path = process.execPath, version = process.versions.node) {
  const why = (reason) => `opal: --compile-to-exe node needs a Node.js that supports single executable applications, but ${path} (v${version}) ${reason}. ` +
    "Run opal with an official Node.js build (https://nodejs.org/en/download), for example: /path/to/node exe/opal --compile-to-exe node ...";
  if (parseInt(version, 10) < 20) return why("is older than Node.js 20");
  let fd;
  try {
    fd = openSync(path, "r");
    const sentinel = Buffer.from(SEA_FUSE);
    const chunk = Buffer.alloc(1 << 20);
    let carry = Buffer.alloc(0);
    for (let position = 0; ;) {
      const read = readSync(fd, chunk, 0, chunk.length, position);
      if (read === 0) break;
      const data = Buffer.concat([carry, chunk.subarray(0, read)]);
      if (data.includes(sentinel)) return null;
      carry = data.subarray(Math.max(0, data.length - sentinel.length + 1));
      position += read;
    }
  } catch (e) {
    return why(`can't be read (${e.message})`);
  } finally {
    if (fd !== undefined) closeSync(fd);
  }
  return why("has no single executable application fuse (some Linux distributions build Node.js without it)");
}

// The configuration of a Node.js single executable application: with a
// startup snapshot (see snapshotEntry), else with the V8 code cache of
// the program; no "experimental feature" warning on every start. With
// --build-sea (Node.js 26+) `output` names the executable, not a blob.
export function seaConfig(main, { snapshot = false, output = "sea-prep.blob" } = {}) {
  const config = { main, output, disableExperimentalSEAWarning: true };
  if (snapshot) config.useSnapshot = true;
  else config.useCodeCache = true;
  return config;
}

// Whether this Node.js builds the whole executable in one step. Node.js 26
// added --build-sea, which reads the config, copies the running binary and
// injects the blob itself: no separate --experimental-sea-config run, no
// postject (so no npx and its download), and no codesign/signtool around it.
export function seaBuildSupported(version = process.versions.node) {
  return parseInt(version, 10) >= 26;
}

// The cut of a compiled program for a startup snapshot: after the opal
// boot (which already carries the Node.js platform). Its modules and the
// corelib's are booted when the executable is built; the libraries required
// after it and the program run at start (they could read the process's
// state when they load).
const SNAPSHOT_CUT = 'Opal.queue(()=>{ Opal.load_normalized("opal") });\n';

// The main script of an executable with a startup snapshot (made of the
// compiled program `source`), or null if the program has no place to cut.
// At start it runs Opal.process_start_hooks (ARGV), then the rest.
export function snapshotEntry(source) {
  const cut = source.indexOf(SNAPSHOT_CUT);
  if (cut === -1) return null;
  const boot = source.slice(0, cut + SNAPSHOT_CUT.length);
  const rest = source.slice(cut + SNAPSHOT_CUT.length).replace(/\n\/\/# sourceMappingURL=\S*\s*$/, "\n");
  return [
    boot,
    // (corelib's Error.stackTraceLimit is skipped during the snapshot build,
    // see corelib/error.rb; the main function sets it, so --stack-trace-limit
    // is not kept over by the snapshot itself)
    "delete Error.stackTraceLimit;",
    'require("v8").startupSnapshot.setDeserializeMainFunction(function() {',
    "Error.stackTraceLimit = 100;",
    "(Opal.process_start_hooks || []).forEach(function(hook) { hook(); });",
    rest,
    "});",
    "",
  ].join("\n");
}

// srcPath: the compiled program (removed afterwards); returns an exit status.
// options.bunExe names the Bun for the bun runtime (bunForExe found it);
// without it, bunExecutable's plain hunt decides.
export function compileExe(type, srcPath, out = (s) => process.stdout.write(s), { bunExe } = {}) {
  if (!EXE_RUNTIMES.includes(type)) throw new Error(`Cannot compile exe: unsupported runtime type '${type}'`);
  let outPath = srcPath;
  out(`Creating ${outPath}:\n`);
  const dir = mkdtempSync(join(tmpdir(), "opal-compile-exe-"));
  let res;
  try {
    const src = join(dir, `${basename(outPath)}.js`);
    writeFileSync(src, readFileSync(srcPath));
    unlinkSync(srcPath);
    const winExe = () => { if (isWindows && !outPath.toLowerCase().endsWith(".exe")) outPath += ".exe"; };
    switch (type) {
      case "node": {
        // (each step must succeed; the blob is made by the Node.js that is
        // copied into the executable, as they must match)
        const run = (cmd, args) => system(cmd, args, { cwd: dir });
        const node = join(dir, "node_copy.exe");
        // (a startup snapshot of the booted corelib and platform, when the
        // program has them; the npm packages it requires bundled in)
        const program = readFileSync(src, "utf8");
        const entry = snapshotEntry(program);
        const npm = bundleNpmPackages(program);
        for (const name of npm.missing) out(`opal: warning: the npm package ${name}, which the program requires, wasn't found; the executable can't load it\n`);
        writeFileSync(src, npm.prelude + npm.wrap(entry || program));
        if (seaBuildSupported()) {
          // one step, and the config's output is the executable itself
          winExe();
          const exe = basename(outPath);
          writeFileSync(join(dir, "sea-config.json"), JSON.stringify(seaConfig(src, { snapshot: !!entry, output: exe })));
          res = run(process.execPath, ["--build-sea=sea-config.json"]);
          if (res) copyFileSync(join(dir, exe), outPath);
          break;
        }
        writeFileSync(join(dir, "sea-config.json"), JSON.stringify(seaConfig(src, { snapshot: !!entry })));
        res = run(process.execPath, ["--experimental-sea-config", "sea-config.json"]);
        if (res) {
          copyFileSync(process.execPath, node);
          chmodSync(node, 0o775);
          if (isMacos) res = run("codesign", ["--remove-signature", "node_copy.exe"]);
          else if (isWindows) res = run("signtool", ["remove", "/s", "node_copy.exe"]);
        }
        if (res) {
          const postject = ["postject", "node_copy.exe", "NODE_SEA_BLOB", "sea-prep.blob", "--sentinel-fuse", SEA_FUSE];
          if (isMacos) postject.push("--macho-segment-name", "NODE_SEA");
          res = run("npx", ["--yes", ...postject]);
          if (!res) out(`${seaUnsupported() || `opal: postject couldn't inject the application into a copy of ${process.execPath}`}\n`);
        }
        if (res) {
          if (isMacos) res = run("codesign", ["--sign", "-", "node_copy.exe"]);
          else if (isWindows) res = run("signtool", ["sign", "/fd", "SHA256", "node_copy.exe"]);
        }
        if (res) {
          winExe();
          copyFileSync(node, outPath);
        }
        break;
      }
      case "bun": {
        // bun build --compile bundles the node: requires and the npm
        // packages the program imports itself - no prelude, no fuse, no
        // signing step
        const exe = bunExe || bunExecutable();
        if (!exe) {
          out("opal: --compile-to-exe bun needs a runnable Bun (the BUN_EXE executable, bun in the PATH, or a download - see bun_download.mjs)\n");
          res = 1;
          break;
        }
        winExe();
        res = system(exe, ["build", "--compile", src, "--outfile", outPath]);
        break;
      }
      case "osascript":
        if (!outPath.endsWith(".app")) outPath += ".app";
        res = system("osacompile", ["-l", "JavaScript", "-o", outPath, "-s", src]);
        break;
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  out(res ? "Done.\n" : "Failed.\n");
  return res ? 0 : 1;
}
