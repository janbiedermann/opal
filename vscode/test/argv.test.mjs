// The T1 settings -> argv mapping (client/toolchain.js) and the
// browser-presence probe. Pure module, so the CLI spellings every command
// spawns with are pinned without terminals.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { join } from "node:path";

const require = createRequire(import.meta.url);
const {
  compilerFlags, compileFlags, runArgv, compileArgv, sexpArgv, compiledPath, browserFound, BROWSER_ENV,
} = require("../client/toolchain.js");

const OFF = { dynamicRequire: "error", missingRequire: "error" };

describe("the compiler options -> argv", () => {
  test("defaults carry the two severity flags", () => {
    assert.deepEqual(compilerFlags(OFF), ["-D", "error", "--missing-require", "error"]);
  });

  test("toggles and gems follow the CLI spellings", () => {
    assert.deepEqual(
      compilerFlags({ ...OFF, arityCheck: true, await: true, sourceLocation: true, gems: ["rack", "sinatra"] }),
      ["-A", "-D", "error", "--missing-require", "error", "--enable-source-location", "--await", "-g", "rack", "-g", "sinatra"]);
  });

  test("a bad severity names the setting", () => {
    assert.throws(() => compilerFlags({ dynamicRequire: "loud" }), /opal\.compiler\.dynamicRequire/);
    assert.throws(() => compilerFlags({ ...OFF, missingRequire: "loud" }), /opal\.compiler\.missingRequire/);
  });

  test("the output switches extend the compiler flags (opal's table only)", () => {
    assert.deepEqual(
      compileFlags({ ...OFF, minify: true, mangle: true, dce: true, esm: true, library: true, noOpal: true }),
      ["-D", "error", "--missing-require", "error", "--minify", "--mangle", "--dce", "--esm", "--library", "--no-opal"]);
  });
});

describe("run argv (the vendored exe/drill)", () => {
  test("run file: bundle, flags, file", () => {
    assert.deepEqual(runArgv({ bundle: "/v/opal-run.cjs", file: "/p/app.rb", settings: OFF }),
      ["/v/opal-run.cjs", "-D", "error", "--missing-require", "error", "/p/app.rb"]);
  });

  test("program arguments cross the parser behind --", () => {
    assert.deepEqual(runArgv({ bundle: "b", file: "f.rb", args: ["-n", "x"], settings: OFF }).slice(-4),
      ["f.rb", "--", "-n", "x"]);
    assert.ok(!runArgv({ bundle: "b", file: "f.rb", settings: OFF }).includes("--")); // no empty separator
  });

  test("the browser runners arrive as -R", () => {
    assert.deepEqual(runArgv({ bundle: "b", runner: "chrome", file: "f.rb", settings: OFF }).slice(0, 3),
      ["b", "-R", "chrome"]);
    // nodejs is the default: no -R noise
    assert.ok(!runArgv({ bundle: "b", runner: "nodejs", file: "f.rb", settings: OFF }).includes("-R"));
  });

  test("run selection is one raw -e chunk", () => {
    assert.deepEqual(runArgv({ bundle: "b", code: "puts 1\nputs 2", settings: OFF }).slice(-2),
      ["-e", "puts 1\nputs 2"]);
  });
});

describe("compile argv (the vendored exe/opal-bundle)", () => {
  test("Compile File keeps the inline source-map default", () => {
    assert.deepEqual(compileArgv({ bundle: "b", file: "/p/a.rb", out: "/p/a.js", settings: OFF }),
      ["b", "-D", "error", "--missing-require", "error", "-o", "/p/a.js", "/p/a.rb"]);
  });

  test("Compile App adds the external map", () => {
    const argv = compileArgv({ bundle: "b", file: "/p/a.rb", out: "/ws/build/a.js", mapFile: "/ws/build/a.js.map", settings: OFF });
    assert.deepEqual(argv.slice(-5), ["-o", "/ws/build/a.js", "-P", "/ws/build/a.js.map", "/p/a.rb"]);
  });

  test("minify/mangle drop the -P: those runs cannot carry a map", () => {
    for (const shape of [{ minify: true }, { mangle: true }]) {
      const argv = compileArgv({ bundle: "b", file: "a.rb", out: "a.js", mapFile: "a.js.map", settings: { ...OFF, ...shape } });
      assert.ok(!argv.includes("-P"));
    }
  });

  test("watch precedes the output flags", () => {
    const argv = compileArgv({ bundle: "b", file: "a.rb", out: "a.js", watch: true, settings: OFF });
    assert.ok(argv.indexOf("--watch") < argv.indexOf("-o"));
  });

  test("the s-expression view is just --sexp plus the file", () => {
    assert.deepEqual(sexpArgv({ bundle: "b", file: "a.rb" }), ["b", "--sexp", "a.rb"]);
  });

  test("output paths: beside the source, or in the app directory", () => {
    assert.equal(compiledPath("/p/a.rb"), "/p/a.js");
    assert.equal(compiledPath("/p/a.rb", { dir: "/ws/build" }), join("/ws/build", "a.js"));
    assert.equal(compiledPath("/p/a.rb", { dir: "/b", extension: ".js.map" }), join("/b", "a.js.map"));
  });
});

describe("the browser presence probe", () => {
  test("the env override comes first", () => {
    assert.equal(browserFound("chrome", { env: { [BROWSER_ENV.chrome]: "/opt/chrome" }, which: () => "/usr/bin/chromium" }), "/opt/chrome");
  });

  test("the PATH search follows the runner's name order", () => {
    const which = (n) => (n === "chromium" ? "/usr/bin/chromium" : null);
    assert.equal(browserFound("chrome", { which }), "/usr/bin/chromium");
    assert.equal(browserFound("firefox", { which: (n) => (n === "firefox-esr" ? "/usr/bin/firefox-esr" : null) }), "/usr/bin/firefox-esr");
  });

  test("nothing found answers null - the command reports before spawning", () => {
    assert.equal(browserFound("chrome", { which: () => null }), null);
  });
});
