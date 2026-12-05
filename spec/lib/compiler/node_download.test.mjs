// Finding or fetching a SEA-capable Node.js (lib/opal/compiler/cli/
// node_download.mjs): the resolver `opal --compile-to-exe node` and the
// *_exe tasks run when the current Node.js has no application fuse. The
// nodejs.org download is network work, so only its pure parts are pinned
// here; the re-run through a found Node.js is pinned in cli.test.mjs.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";
import { seaUnsupported } from "../../../lib/opal/compiler/cli/exe_compiler.mjs";
import {
  downloadPolicy, policyRefusedMessage, pickSeaNode, pickVersion, archiveName, distPlatform,
  nvmNodePaths, nodeCacheDir, cachedNodePath, seaNode,
} from "../../../lib/opal/compiler/cli/node_download.mjs";

const EXE = join(OPAL_ROOT, "exe", "opal");

describe("the download's policy", () => {
  const sandbox = { ...process.env };
  delete sandbox.OPAL_NODE_DOWNLOAD; // (a developer's own setting must not steer the spec)

  test("OPAL_NODE_DOWNLOAD decides, and asks only where a human can answer", () => {
    assert.equal(downloadPolicy({ env: sandbox, tty: true }), "ask");
    // CI, pipes: nobody can answer the prompt, so the old refusal (exit 69) stays
    assert.equal(downloadPolicy({ env: sandbox, tty: false }), "never");
    assert.equal(downloadPolicy({ env: { OPAL_NODE_DOWNLOAD: "always" }, tty: false }), "always");
    assert.equal(downloadPolicy({ env: { OPAL_NODE_DOWNLOAD: "NEVER" }, tty: true }), "never");
    assert.equal(downloadPolicy({ env: { OPAL_NODE_DOWNLOAD: "ask" }, tty: true }), "ask");
    // an unknown value falls back to the default ask (which a non-TTY run
    // still refuses)
    assert.equal(downloadPolicy({ env: { OPAL_NODE_DOWNLOAD: "maybe" }, tty: false }), "never");
    assert.equal(downloadPolicy({ env: { OPAL_NODE_DOWNLOAD: "maybe" }, tty: true }), "ask");
  });

  test("a refusal says what to set", () => {
    assert.match(policyRefusedMessage("never"), /OPAL_NODE_DOWNLOAD=never/);
    assert.match(policyRefusedMessage("ask"), /cannot answer a prompt/);
  });
});

describe("finding a Node.js nearby", () => {
  const dir = join(tmpdir(), `opal-node-download-${process.pid}`);

  test("a fuse-capable Node.js answers pickSeaNode, in order", () => {
    mkdirSync(dir, { recursive: true });
    try {
      const fused = join(dir, "node-fused");
      const plain = join(dir, "node-plain");
      writeFileSync(fused, Buffer.concat([Buffer.alloc(4096), Buffer.from("NODE_SEA_FUSE_fce680ab2cc467b6e072b8b5df1996b2"), Buffer.alloc(64)]));
      writeFileSync(plain, Buffer.alloc(4096));
      assert.equal(pickSeaNode([null, plain, fused]), fused); // the first usable one
      assert.equal(pickSeaNode([plain, join(dir, "missing")]), null);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("seaNode answers the running Node.js when it is capable, else OPAL_SEA_NODE", async () => {
    if (seaUnsupported() === null) {
      assert.equal(await seaNode(), process.execPath);
      return;
    }
    const nvm = nvmNodePaths().find((path) => existsSync(path) && seaUnsupported(path) === null);
    if (nvm) assert.equal(await seaNode({ env: { OPAL_NODE_DOWNLOAD: "never" } }), nvm);
    mkdirSync(dir, { recursive: true });
    try {
      const fused = join(dir, "node-fused");
      writeFileSync(fused, Buffer.concat([Buffer.alloc(4096), Buffer.from("NODE_SEA_FUSE_fce680ab2cc467b6e072b8b5df1996b2"), Buffer.alloc(64)]));
      assert.equal(await seaNode({ env: { OPAL_NODE_DOWNLOAD: "never", OPAL_SEA_NODE: fused } }), fused);
      // with nothing to find and the download refused, null (the callers keep exit 69)
      const errors = [];
      assert.equal(await seaNode({ env: { OPAL_NODE_DOWNLOAD: "never", OPAL_SEA_NODE: join(dir, "missing"), NVM_DIR: join(dir, "no-nvm") }, err: (s) => errors.push(s) }), null);
      assert.match(errors.join(""), /OPAL_NODE_DOWNLOAD=never/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("the nvm search reads the versions directory newest first", () => {
    mkdirSync(join(dir, "versions", "node", "v22.1.0"), { recursive: true });
    mkdirSync(join(dir, "versions", "node", "v26.12.1"), { recursive: true });
    try {
      const paths = nvmNodePaths({ NVM_DIR: dir });
      assert.match(paths[0], /v26\.12\.1/);
      assert.equal(paths.length, 2);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("a downloaded copy in the cache is found as a plain path", () => {
    mkdirSync(dir, { recursive: true });
    try {
      const version = "v99.0.0";
      const node = join(dir, `node-download-${process.pid}`, `${version}-${distPlatform()}`);
      mkdirSync(node, { recursive: true });
      writeFileSync(join(node, process.platform === "win32" ? "node.exe" : "node"), "");
      assert.equal(cachedNodePath(version, { cacheDir: join(dir, `node-download-${process.pid}`) }), join(node, process.platform === "win32" ? "node.exe" : "node"));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("the official download", () => {
  test("nodejs.org's naming, per platform", () => {
    assert.equal(distPlatform("linux", "x64"), "linux-x64");
    assert.equal(archiveName("v26.12.1", "darwin", "arm64"), "node-v26.12.1-darwin-arm64.tar.gz");
    assert.equal(archiveName("v26.12.1", "win32", "x64"), "node-v26.12.1-win-x64.zip");
  });

  test("the dist index answers the newest release of the SEA line", () => {
    const index = [
      { version: "v27.0.0-nightly20260101" },
      { version: "v26.12.1" },
      { version: "v26.11.0" },
      { version: "v24.9.0" },
    ];
    assert.equal(pickVersion(index), "v26.12.1");
    assert.equal(pickVersion(index, 24), "v24.9.0");
    assert.equal(pickVersion(index, 21), null);
  });

  test("the cache lives under OPAL_NODE_CACHE", () => {
    assert.equal(nodeCacheDir({ OPAL_NODE_CACHE: "/tmp/node-cache" }), "/tmp/node-cache");
    assert.match(nodeCacheDir({ HOME: "/home/u" }), /\/\.cache\/opal-node$/);
  });
});

describe("the CLI hands the executable to a capable Node.js", () => {
  // (the nvm case only: the download itself is the same chain through
  // OPAL_SEA_NODE above, and the spec must not fetch 50 MB)
  const capable = nvmNodePaths().find((path) => existsSync(path) && seaUnsupported(path) === null);

  test("--compile-to-exe node builds through OPAL_SEA_NODE and the answer runs", (t) => {
    if (seaUnsupported() === null) t.skip(); // the running Node.js builds it directly
    if (!capable) t.skip(); // no SEA-capable Node.js beside nvm to point at
    const dir = join(tmpdir(), `opal-sea-rerun-${process.pid}`);
    mkdirSync(dir, { recursive: true });
    try {
      const script = join(dir, "app.rb");
      writeFileSync(script, 'puts "sea rerun ok"\n');
      const app = join(dir, "app");
      const build = spawnSync(process.execPath, [EXE, "--compile-to-exe", "node", "-o", app, script], {
        encoding: "utf8", timeout: 300000,
        env: { ...process.env, OPAL_SEA_NODE: capable, OPAL_NODE_DOWNLOAD: "never" },
      });
      assert.equal(build.status, 0, build.stderr);
      assert.match(build.stdout, /Done\.\n/);
      const run = spawnSync(app, [], { encoding: "utf8", timeout: 60000 });
      assert.match(run.stdout, /sea rerun ok\n/, run.stderr);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
