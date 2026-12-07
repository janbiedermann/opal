// The M-A.1 gate (VSDEBUG.md §10): the debug build's argv through the
// vendored opal-build.mjs, the dir-mode artifact layout, and the js-debug
// launch config - including the two keys the §6 traps make forbidden.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { join } from "node:path";

const require = createRequire(import.meta.url);
const { debugBuildArgv, debugOutPath, debugArtifactLayout, launchConfig, opalLaunchConfig, SKIP_FILES } = require("../client/debug.js");

describe("the debug build argv", () => {
  test("dir mode + mirror sources, the compiler options, then -o and the file", () => {
    const argv = debugBuildArgv({
      bundle: "/ext/vendor/opal-build.mjs",
      file: "/ws/app.rb",
      out: "/ws/.opal-debug/app",
      settings: { arityCheck: true, gems: ["rake"] },
    });
    assert.deepEqual(argv, [
      "/ext/vendor/opal-build.mjs", "--directory", "--xstring-source-maps",
      "-A", "-D", "error", "--missing-require", "error", "-g", "rake",
      "-o", "/ws/.opal-debug/app", "/ws/app.rb",
    ]);
  });

  test("opal.debug.xstringSourceMaps=false drops only the mirror flag", () => {
    const argv = debugBuildArgv({ bundle: "b", file: "a.rb", out: "o", settings: { debugXstringSourceMaps: false } });
    assert.ok(argv.includes("--directory"));
    assert.ok(!argv.includes("--xstring-source-maps"));
  });

  test("output-shaping settings never reach it: the artifact must boot and carry its map", () => {
    const argv = debugBuildArgv({
      bundle: "b", file: "a.rb", out: "o",
      settings: { minify: true, mangle: true, esm: true, library: true, noOpal: true },
    });
    for (const forbidden of ["--minify", "--mangle", "--esm", "--library", "--no-opal", "-P", "--no-source-map"]) {
      assert.ok(!argv.includes(forbidden), `${forbidden} must not reach the debug build`);
    }
  });
});

describe("the artifact directory", () => {
  test("one directory per entry under the output dir", () => {
    assert.equal(debugOutPath({ workspaceFolder: "/ws", outputDir: ".opal-debug", file: "/ws/app.rb" }), join("/ws", ".opal-debug", "app"));
    assert.equal(debugOutPath({ workspaceFolder: "/ws", file: "/outside/deep/entry.rb" }), join("/ws", ".opal-debug", "entry"));
  });

  test("an absolute outputDir is used as given", () => {
    assert.equal(debugOutPath({ workspaceFolder: "/ws", outputDir: "/tmp/opal-dbg", file: "/ws/app.rb" }), join("/tmp/opal-dbg", "app"));
  });
});

describe("the artifact layout", () => {
  test("entry, version dir and copied-source tree come from the listing", () => {
    const layout = debugArtifactLayout({ out: "/ws/.opal-debug/app", opalEntries: ["3.2", "src"] });
    assert.deepEqual(layout, {
      entry: join("/ws/.opal-debug/app", "index.js"),
      modulesDir: join("/ws/.opal-debug/app", "opal", "3.2"),
      sourcesDir: join("/ws/.opal-debug/app", "opal", "src"),
      version: "3.2",
    });
  });

  test("no version directory answers version: null, entry and sources stay", () => {
    const layout = debugArtifactLayout({ out: "/ws/.opal-debug/app", opalEntries: [] });
    assert.equal(layout.version, null);
    assert.equal(layout.modulesDir, null);
    assert.equal(layout.entry, join("/ws/.opal-debug/app", "index.js"));
  });

  test("dot entries never become the version", () => {
    assert.equal(debugArtifactLayout({ out: "o", opalEntries: [".hidden", "3.2", "src"] }).version, "3.2");
  });
});

describe("the js-debug launch config", () => {
  test("program is the artifact entry, cwd the artifact root, entry pause by default", () => {
    const out = "/ws/.opal-debug/app";
    const config = launchConfig({ name: "Opal: app.rb", out });
    assert.deepEqual(config, {
      type: "node",
      request: "launch",
      name: "Opal: app.rb",
      program: join(out, "index.js"),
      cwd: out,
      console: "integratedTerminal",
      stopOnEntry: true,
      skipFiles: SKIP_FILES,
    });
  });

  test("the trap keys are never emitted (VSDEBUG.md §6.3, §6.5)", () => {
    const config = launchConfig({ name: "n", out: "o", stopOnEntry: false, skipCorelib: false });
    assert.equal(config.stopOnEntry, false);
    assert.deepEqual(config.skipFiles, []);
    assert.ok(!("resolveSourceMapLocations" in config));
    assert.ok(!("sourceMapPathOverrides" in config));
    assert.ok(!("resolveSourceMapLocations" in launchConfig({ name: "n", out: "o" })));
  });

  test("corelib/runtime are the default skipFiles, mirrors are not", () => {
    assert.deepEqual(SKIP_FILES, ["**/opal/*/corelib/**", "**/opal/*/runtime/**", "**/opal/*/opal.js"]);
  });
});

describe("the opal adapter launch config (M-B.1 B1)", () => {
  test("type opal, program is the artifact DIRECTORY, entry pause by default", () => {
    const config = opalLaunchConfig({ name: "Opal Ruby: app.rb", out: "/ws/.opal-debug/app" });
    assert.deepEqual(config, {
      type: "opal",
      request: "launch",
      name: "Opal Ruby: app.rb",
      program: "/ws/.opal-debug/app",
      cwd: "/ws/.opal-debug/app",
      stopOnEntry: true,
      skipFiles: SKIP_FILES,
    });
    // The adapter resolves index.js and the maps itself; it has no console
    // key (stdout streams through its DAP output events).
    assert.ok(!("console" in config));
    const off = opalLaunchConfig({ name: "n", out: "o", stopOnEntry: false, skipCorelib: false });
    assert.equal(off.stopOnEntry, false);
    assert.deepEqual(off.skipFiles, []);
  });
});
