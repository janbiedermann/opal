// The extension's pure logic (no vscode API): which Node.js hosts the
// toolchain and what environment it gets (client/host.js). The editor-host
// branch is injected (versions.electron), so these run in plain node.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { nodeHost, toolchainEnv } = require("../client/host.js");

const existsAll = () => true;
const existsNone = () => false;

describe("the host Node.js", () => {
  test("opal.node.path wins when set", () => {
    const host = nodeHost({ setting: "/opt/node/bin/node", versions: { electron: "31" }, exists: existsAll });
    assert.deepEqual({ kind: host.kind, command: host.command }, { kind: "setting", command: "/opt/node/bin/node" });
  });

  test("a missing setting is reported, not replaced", () => {
    const host = nodeHost({ setting: "/nope/node", exists: existsNone, which: () => "/usr/bin/node" });
    assert.equal(host.kind, "setting-missing"); // the error must name the setting
    assert.equal(host.command, "/nope/node");
  });

  test("the editor's own Node comes second", () => {
    const host = nodeHost({ execPath: "/usr/share/code/code", versions: { electron: "37.7.0", node: "24.22.3" }, which: existsNone });
    assert.deepEqual({ kind: host.kind, command: host.command, env: host.env },
      { kind: "editor", command: "/usr/share/code/code", env: { ELECTRON_RUN_AS_NODE: "1" } });
  });

  test("the node on PATH comes third, and nothing answers null", () => {
    const host = nodeHost({ versions: { node: "24.22.3" }, which: () => "/usr/local/bin/node" });
    assert.deepEqual({ kind: host.kind, command: host.command }, { kind: "path", command: "/usr/local/bin/node" });
    assert.equal(nodeHost({ versions: { node: "24.22.3" }, which: () => null }), null);
  });
});

describe("the spawn environment (S12)", () => {
  const host = { kind: "editor", command: "/code/code", env: { ELECTRON_RUN_AS_NODE: "1" } };

  test("the inherited CRuby gem environment never rides in", () => {
    const base = { PATH: "/bin", GEM_HOME: "/usr/local/rvm/gems/ruby-4.0.9", GEM_PATH: "/usr/local/rvm/gems/ruby-4.0.9:/usr/local/rvm/gems/default", IRBRC: "/home/u/.irbrc" };
    const env = toolchainEnv(host, { base });
    assert.equal(env.GEM_HOME, undefined);
    assert.equal(env.GEM_PATH, undefined);
    assert.equal(env.IRBRC, undefined);
    assert.equal(env.PATH, "/bin"); // (the rest rides through)
  });

  test("opal.gemPaths answer GEM_PATH instead", () => {
    const env = toolchainEnv(host, { base: {}, gemPaths: ["~/.local/share/gem/opal/4.1.0", "/opt/gems"] });
    assert.equal(env.GEM_PATH, ["~/.local/share/gem/opal/4.1.0", "/opt/gems"].join(require("node:path").delimiter));
  });

  test("the host environment and the download policy apply to every spawn", () => {
    const env = toolchainEnv(host, { base: {}, nodeDownload: "always" });
    assert.equal(env.ELECTRON_RUN_AS_NODE, "1"); // (drill's program runs inherit it: M0)
    assert.equal(env.NODE_EXE, "/code/code"); // (runners/nodejs.mjs spawns NODE_EXE || "node")
    assert.equal(env.OPAL_NODE_DOWNLOAD, "always");
  });
});
