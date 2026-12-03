// The T2 executable-building decisions (client/executables.js): the SEA Node
// search order, the fuse/version gates, the download plan and checksum
// refusal, and the build argv. All injected and offline; the download path is
// exercised against a locally built fake archive, never nodejs.org. A parity
// case imports the CLI's own node_download.mjs and compares the shared
// shapes, so the two resolvers cannot drift silently.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { mkdtempSync, mkdirSync, writeFileSync, rmSync, existsSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";

const require = createRequire(import.meta.url);
const E = require("../client/executables.js");

const FUSE = "NODE_SEA_FUSE_fce680ab2cc467b6e072b8b5df1996b2";

function tmp(pattern) {
  return mkdtempSync(join(tmpdir(), pattern));
}

describe("the SEA capability gate", () => {
  test("the fuse is assembled at run time, never a source literal", () => {
    assert.equal(E.seaFuse(), FUSE);
    const source = require("node:fs").readFileSync(join(import.meta.dirname, "..", "client", "executables.js"), "utf8");
    assert.ok(!source.includes(FUSE), "the sentinel stays split in the source, as in exe_compiler.mjs");
  });

  test("20+ with the fuse answers null; without it, the reason", () => {
    const withFuse = () => Buffer.from(`${FUSE} padding`);
    assert.equal(E.seaCapable("/n", { version: "v26.1.0", readFile: withFuse }), null);
    assert.equal(E.seaCapable("/n", { version: "20.0.0", readFile: withFuse }), null);
    assert.match(E.seaCapable("/n", { version: "v18.19.0", readFile: withFuse }), /older than Node\.js 20/);
    assert.match(E.seaCapable("/n", { version: "v22.23.4", readFile: () => Buffer.from("plain distro build") }), /no single executable application fuse/);
    assert.match(E.seaCapable("/gone", { version: "v26.1.0", readFile: () => { throw new Error("ENOENT"); } }), /can't be read/);
    assert.match(E.seaCapable("/n", { version: null, readFile: withFuse }), /older than Node\.js 20/);
  });
});

describe("the search order", () => {
  const capable = (path) => (path.includes("bad") ? "no fuse here" : null);
  const probe = () => "v26.0.0";
  const all = () => true;
  const list = (dir) => {
    if (dir.startsWith("/absent")) throw new Error(`ENOENT ${dir}`);
    if (dir.endsWith("/versions/node")) return ["v20.1.0", "v26.2.0"];
    if (dir.endsWith("opal-node")) return ["v26.1.5-linux-x64", "v26.2.0-linux-x64"];
    throw new Error(`ENOENT ${dir}`);
  };
  const env = { NVM_DIR: "/nvm", OPAL_NODE_CACHE: "/cache/opal-node" };

  test("the setting wins over an already-capable host", () => {
    const r = E.resolveSeaNode({ seaPath: "/chosen/node", execPath: "/editor/node", execPathVersion: "v26.0.0", probe, capable, exists: all, readdir: list, env });
    assert.deepEqual({ node: r.node, source: r.source }, { node: "/chosen/node", source: "opal.node.seaPath" });
  });

  test("a missing setting falls through, and says so in searched", () => {
    const existsMissing = (p) => !p.startsWith("/absent");
    const r = E.resolveSeaNode({ seaPath: "/absent/node", execPath: "/editor/node", execPathVersion: "v26.0.0", probe, capable, exists: existsMissing, readdir: list, env });
    assert.equal(r.node, "/editor/node");
    assert.match(r.searched.join("; "), /opal\.node\.seaPath: \/absent\/node \(not found\)/);
  });

  test("OPAL_SEA_NODE comes after the setting and before the host", () => {
    const r = E.resolveSeaNode({ seaPath: "", execPath: "/editor/node", execPathVersion: "v26.0.0", probe, capable, exists: all, readdir: list, env: { ...env, OPAL_SEA_NODE: "/from/env/node" } });
    assert.equal(r.node, "/from/env/node");
    assert.equal(r.source, "OPAL_SEA_NODE");
  });

  test("an incapable host falls to the newest nvm install, then the cache", () => {
    const r = E.resolveSeaNode({ execPath: "/bad/editor/node", execPathVersion: "v22.23.4", probe, capable, exists: all, readdir: list, env });
    assert.equal(r.node, join("/nvm", "versions", "node", "v26.2.0", "bin", "node"));
    assert.equal(r.source, "an nvm install");
    const r2 = E.resolveSeaNode({ execPath: "/bad/editor/node", execPathVersion: "v22.23.4", probe, capable, exists: all, readdir: list, env: { ...env, NVM_DIR: "/absent" } });
    assert.equal(r2.node, join("/cache/opal-node", "v26.2.0-linux-x64", "node"));
  });

  test("nothing capable answers null with what was tried", () => {
    const r = E.resolveSeaNode({ execPath: "/bad/editor/node", execPathVersion: "v22.23.4", probe: () => "v22.0.0", capable: () => "no fuse", exists: all, env: { NVM_DIR: "/absent", OPAL_NODE_CACHE: "/absent" } });
    assert.equal(r.node, null);
    assert.equal(r.searched.length, 1); // only the host existed to try
    assert.equal(r.cacheDir, "/absent");
  });
});

describe("the download plan and the verify", () => {
  const INDEX = [
    { version: "v27.0.0-rc1" }, { version: "v26.12.1" }, { version: "v26.9.0" },
    { version: "v25.3.0" }, { version: "v26.13.0-nightly20260101abc123" },
  ];

  test("the newest stable of the offered major, with the nodejs.org names", () => {
    const plan = E.downloadPlan(INDEX, { platform: "linux", arch: "x64", cacheDir: "/c" });
    assert.equal(plan.version, "v26.12.1");
    assert.equal(plan.archive, "node-v26.12.1-linux-x64.tar.gz");
    assert.equal(plan.url, "https://nodejs.org/dist/v26.12.1/node-v26.12.1-linux-x64.tar.gz");
    assert.equal(plan.target, join("/c", "v26.12.1-linux-x64"));
    assert.equal(plan.oneStep, true);
  });

  test("windows names its dist win and zips the archive", () => {
    assert.equal(E.archiveName("v26.1.0", "win32", "x64"), "node-v26.1.0-win-x64.zip");
    assert.equal(E.distPlatform("win32", "arm64"), "win-arm64");
  });

  test("no 26 line answers null", () => {
    assert.equal(E.downloadPlan([{ version: "v24.2.0" }], { cacheDir: "/c" }), null);
  });

  test("a digest mismatch or a missing entry both refuse", () => {
    const bytes = Buffer.from("the archive bytes");
    const sha = createHash("sha256").update(bytes).digest("hex");
    const good = `${sha}  node.tar.gz\n${"0".repeat(64)}  other.tar.gz`;
    assert.equal(E.verifyDigest(bytes, good, "node.tar.gz").ok, true);
    assert.equal(E.verifyDigest(Buffer.from("tampered"), good, "node.tar.gz").ok, false);
    assert.equal(E.verifyDigest(bytes, good, "absent.tar.gz").ok, false);
    assert.equal(E.expectedSha(good, "node.tar.gz"), sha);
  });

  test("the unpack commands mirror the CLI's extract", () => {
    assert.deepEqual(E.unpackArgv("/w/a.tar.gz", "/w", "linux"), ["tar", ["xzf", "/w/a.tar.gz", "-C", "/w"]]);
    assert.deepEqual(E.unpackArgv("/w/a.zip", "/w", "win32")[0], "powershell");
    assert.equal(E.innerDirName("node-v26.1.0-linux-x64.tar.gz"), "node-v26.1.0-linux-x64");
  });
});

describe("the download path, against a locally built archive", () => {
  function fakeArchive() {
    const stage = tmp("opal-fake-stage-");
    const inner = `node-v99.99.99-${E.distPlatform()}`;
    mkdirSync(join(stage, inner));
    const bin = join(stage, inner, process.platform === "win32" ? "node.exe" : "node");
    writeFileSync(bin, `#!/bin/sh\necho ${FUSE}\n`);
    chmodSync(bin, 0o755);
    const archive = join(stage, `${inner}.tar.gz`);
    execFileSync("tar", ["czf", archive, "-C", stage, inner]);
    const bytes = require("node:fs").readFileSync(archive);
    rmSync(stage, { recursive: true, force: true });
    return { inner, bytes };
  }

  function fakeFetch(routes) {
    return async (url) => {
      const body = routes[url];
      if (body === undefined) return { ok: false, status: 404 };
      return {
        ok: true,
        headers: { get: () => null },
        arrayBuffer: async () => body,
        text: async () => String(body),
      };
    };
  }

  const skipOnWindows = process.platform === "win32" && "the fake archive is a tar.gz; the powershell zip leg belongs to CI's windows run";

  test("verify, unpack, and land in the CLI's cache layout", { skip: skipOnWindows }, async () => {
    const { inner, bytes } = fakeArchive();
    const sha = createHash("sha256").update(bytes).digest("hex");
    const cacheDir = tmp("opal-node-cache-");
    try {
      const plan = {
        version: "v99.99.99", archive: `${inner}.tar.gz`, cacheDir,
        url: "fake:///a.tar.gz", shasumsUrl: "fake:///SHASUMS256.txt",
        target: join(cacheDir, `v99.99.99-${E.distPlatform()}`),
      };
      const fetchFn = fakeFetch({ "fake:///a.tar.gz": bytes, "fake:///SHASUMS256.txt": `${sha}  ${plan.archive}` });
      const seen = [];
      const node = await E.downloadSeaNode(plan, { fetchFn, onProgress: (p) => seen.push(p.stage) });
      assert.equal(node, join(plan.target, process.platform === "win32" ? "node.exe" : "node"));
      assert.ok(existsSync(node));
      assert.deepEqual(seen, ["downloaded"]);
      // the cache entry is fuse-capable by the reader's own gate
      assert.equal(E.seaCapable(node, { version: "v99.99.99" }), null);
      // a second call answers the cache, fetching nothing
      const again = await E.downloadSeaNode(plan, { fetchFn: async () => { throw new Error("must not fetch"); } });
      assert.equal(again, node);
    } finally {
      rmSync(cacheDir, { recursive: true, force: true });
    }
  });

  test("a SHASUMS mismatch refuses before unpacking", { skip: skipOnWindows }, async () => {
    const { inner, bytes } = fakeArchive();
    const cacheDir = tmp("opal-node-cache-");
    try {
      const plan = {
        version: "v99.99.99", archive: `${inner}.tar.gz`, cacheDir,
        url: "fake:///a.tar.gz", shasumsUrl: "fake:///SHASUMS256.txt",
        target: join(cacheDir, `v99.99.99-${E.distPlatform()}`),
      };
      const fetchFn = fakeFetch({ "fake:///a.tar.gz": bytes, "fake:///SHASUMS256.txt": `${"f".repeat(64)}  ${plan.archive}` });
      await assert.rejects(() => E.downloadSeaNode(plan, { fetchFn }), /did not match SHASUMS256\.txt/);
      assert.ok(!existsSync(plan.target));
    } finally {
      rmSync(cacheDir, { recursive: true, force: true });
    }
  });
});

describe("the build argv and paths", () => {
  const OFF = { dynamicRequire: "error", missingRequire: "error" };

  test("exe flags ride with the shared compiler options; -o names the executable", () => {
    assert.deepEqual(
      E.buildExeArgv({ bundle: "/v/opal-build.mjs", file: "/p/app.rb", out: "/ws/build/app", settings: OFF }),
      ["/v/opal-build.mjs", "-D", "error", "--missing-require", "error", "--compile-to-exe", "node", "-o", "/ws/build/app", "/p/app.rb"],
    );
  });

  test("program arguments cross the parser behind --", () => {
    const argv = E.buildExeArgv({ bundle: "b", file: "a.rb", out: "o", args: ["-x", "two"], settings: OFF });
    assert.deepEqual(argv.slice(-4), ["a.rb", "--", "-x", "two"]);
  });

  test("the executable name: plain on unix, .exe on windows", () => {
    assert.equal(E.exeOutputPath("/p/app.rb", { dir: "/ws/build", platform: "linux" }), join("/ws/build", "app"));
    assert.equal(E.exeOutputPath("/p/app.rb", { dir: "/ws/build", platform: "win32" }), join("/ws/build", "app.exe"));
  });
});

describe("the CLI parity", () => {
  test("the shared shapes agree with node_download.mjs", async () => {
    const cli = await import("../../lib/opal/compiler/cli/node_download.mjs");
    for (const [platform, arch] of [["linux", "x64"], ["darwin", "arm64"], ["win32", "x64"]]) {
      assert.equal(E.distPlatform(platform, arch), cli.distPlatform(platform, arch));
      assert.equal(E.archiveName("v26.1.0", platform, arch), cli.archiveName("v26.1.0", platform, arch));
    }
    const index = [{ version: "v26.12.1" }, { version: "v26.9.0" }, { version: "v25.0.0" }];
    assert.equal(E.pickVersion(index), cli.pickVersion(index));
    assert.equal(E.SEA_NODE_MAJOR, cli.SEA_NODE_MAJOR);
    const env = { OPAL_NODE_CACHE: "/explicit/cache" };
    assert.equal(E.nodeCacheDir(env), cli.nodeCacheDir(env));
    const cacheDir = tmp("opal-parity-");
    try {
      // land a cache entry, then both readers must name it identically
      const entry = E.cacheEntry("v26.12.1", { cacheDir });
      mkdirSync(entry.dir, { recursive: true });
      writeFileSync(entry.node, "");
      assert.equal(cli.cachedNodePath("v26.12.1", { cacheDir }), entry.node);
    } finally {
      rmSync(cacheDir, { recursive: true, force: true });
    }
  });
});
