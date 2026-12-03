// The T3 project commands (client/projects.js): the vendored gem/bundler/
// irb/up argv, and the preview port probe. Offline throughout - the port
// probe runs against injected connect functions and a real listener.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { createServer } from "node:net";

const require = createRequire(import.meta.url);
const {
  GEM_COMMANDS, BUNDLER_COMMANDS, gemArgv, bundlerArgv, irbArgv, serveArgv,
  serveUrl, portOpen, waitForPort, resolveConfigPath,
} = require("../client/projects.js");

describe("the T3 argv", () => {
  test("gem and bundler pass the words through untouched", () => {
    assert.deepEqual(gemArgv({ bundle: "/v/opal-gem.cjs", args: ["install", "rake"] }),
      ["/v/opal-gem.cjs", "install", "rake"]);
    assert.deepEqual(bundlerArgv({ bundle: "/v/opal-bundler.cjs", args: ["update", "--binstubs"] }),
      ["/v/opal-bundler.cjs", "update", "--binstubs"]);
    assert.deepEqual(gemArgv({ bundle: "g", args: [] }), ["g"]);
  });

  test("the console is the bare bundle", () => {
    assert.deepEqual(irbArgv({ bundle: "/v/opal-irb.cjs" }), ["/v/opal-irb.cjs"]);
  });

  test("serve names the port with exe/up's -p, config.ru positional", () => {
    assert.deepEqual(serveArgv({ bundle: "u", port: 3000, configPath: "/app/config.ru" }),
      ["u", "-p", "3000", "/app/config.ru"]);
    assert.deepEqual(serveArgv({ bundle: "u", port: 9292, configPath: "" }), ["u", "-p", "9292"]);
  });

  test("the command tables stay at CLI subcommand words", () => {
    for (const c of [...GEM_COMMANDS, ...BUNDLER_COMMANDS]) {
      assert.match(c, /^[a-z][a-z -]*$/, `quick-pick entry ${JSON.stringify(c)} is words only`);
    }
    assert.ok(GEM_COMMANDS.includes("install") && GEM_COMMANDS.includes("compile"));
    assert.ok(BUNDLER_COMMANDS.includes("install") && BUNDLER_COMMANDS.includes("exec"));
  });
});

describe("the preview port probe", () => {
  test("an open port answers true", async () => {
    const server = createServer();
    await new Promise((r) => server.listen(0, "127.0.0.1", r));
    try {
      assert.equal(await portOpen(server.address().port), true);
      assert.equal(await waitForPort(server.address().port, { timeoutMs: 2000 }), true);
    } finally {
      server.close();
    }
  });

  test("a closed port answers false, and the poll gives up at the deadline", async () => {
    // port 1: connect fails fast with ECONNREFUSED as a non-root user
    assert.equal(await portOpen(1), false);
    let probes = 0;
    let virtual = 0;
    const up = await waitForPort(1, {
      probe: async () => { probes += 1; return false; },
      now: () => virtual,
      sleep: async (ms) => { virtual += ms; },
      timeoutMs: 1500, intervalMs: 300,
    });
    assert.equal(up, false);
    assert.equal(probes, 6); // 0,300,600,900,1200,1500 - then the deadline
  });

  test("the url is the plain loopback one", () => {
    assert.equal(serveUrl(3000), "http://localhost:3000");
  });

  test("a relative config path joins the workspace, an absolute stays", () => {
    assert.equal(resolveConfigPath("config.ru", { cwd: "/app" }), "/app/config.ru");
    assert.equal(resolveConfigPath("/else/config.ru", { cwd: "/app" }), "/else/config.ru");
    assert.equal(resolveConfigPath("config.ru", { cwd: null }), "config.ru");
  });
});
