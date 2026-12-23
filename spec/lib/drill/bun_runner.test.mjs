// The Bun runner (lib/opal/drill/runners/bun.mjs): the BUN_EXE handling
// with a stub executable (as the NODE_EXE case in cli.test.mjs), and a
// real end-to-end run when a Bun is available.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, chmodSync, rmSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";

const FIXTURES = join(OPAL_ROOT, "spec", "lib", "fixtures");
const FILE = join(FIXTURES, "opal_file.rb");

// exe/drill is a build output: rebuild it for this run (the per-pid OUT
// keeps parallel spec files from truncating one tracked exe).
const DRILL_OUT = `tmp/opal-drill-bun-spec-${process.pid}`;
function buildDrill() {
  const build = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "drill.mjs")], { encoding: "utf8", env: { ...process.env, OUT: DRILL_OUT } });
  assert.equal(build.status, 0, build.stderr);
  return join(OPAL_ROOT, DRILL_OUT);
}

// A bun to run the e2e case with: BUN_EXE from the environment, or bun in
// PATH; null when neither exists (then the case is skipped).
function systemBun() {
  if (process.env.BUN_EXE && existsSync(process.env.BUN_EXE)) return process.env.BUN_EXE;
  const found = spawnSync("sh", ["-c", "command -v bun"], { encoding: "utf8" });
  const path = found.stdout.trim();
  return path && existsSync(path) ? path : null;
}

describe("bun runner", () => {
  const EXE = buildDrill();

  test("runs the program with the BUN_EXE executable", () => {
    const dir = mkdtempSync(join(tmpdir(), "drill-bun-exe-"));
    try {
      // the stub marks itself, drops the runner's leading --no-install and
      // runs the program with node (the compiled bundle is plain JS), so
      // the program output proves the file and argv reached it
      const wrapper = join(dir, "marked-bun");
      writeFileSync(wrapper, `#!/bin/sh\necho a marked bun\n[ "$1" = "--no-install" ] && shift\nexec ${process.execPath} "$@"\n`);
      chmodSync(wrapper, 0o755);
      const marked = spawnSync(process.execPath, [EXE, "--no-source-map", "-Rbun", FILE], { encoding: "utf8", env: { ...process.env, BUN_EXE: wrapper } });
      assert.equal(marked.stdout, "a marked bun\nhi from opal!\n", marked.stderr);
      assert.equal(marked.status, 0);
      // a missing one is reported instead of running the program anyway
      const missing = spawnSync(process.execPath, [EXE, "--no-source-map", "-Rbun", FILE], { encoding: "utf8", env: { ...process.env, BUN_EXE: join(dir, "no-such-bun") } });
      assert.match(missing.stderr, /no-such-bun \(from BUN_EXE\) not found/);
      assert.notEqual(missing.status, 0);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("a program runs on a real Bun", (t) => {
    const bun = systemBun();
    if (!bun) return t.skip("no bun executable found");
    const spawned = spawnSync(process.execPath, [EXE, "--no-source-map", "-Rbun", FILE], { encoding: "utf8", env: { ...process.env, BUN_EXE: bun } });
    assert.equal(spawned.stdout, "hi from opal!\n", spawned.stderr);
    assert.equal(spawned.status, 0);
  });

  test("the bun runner refuses a Bun older than the floor", () => {
    // a fake bun answers --version below the floor: the run is denied (the
    // runner's exit, as for a missing one) and the version found is named
    const dir = mkdtempSync(join(tmpdir(), "drill-bun-old-"));
    try {
      const fake = join(dir, "bun");
      writeFileSync(fake, "#!/bin/sh\necho 1.4.9\n");
      chmodSync(fake, 0o755);
      const spawned = spawnSync(process.execPath, [EXE, "-Rbun", FILE], { encoding: "utf8", env: { ...process.env, BUN_EXE: fake } });
      assert.match(spawned.stderr, /the bun runner needs Bun 1\.5 or newer, but .*bun answers 1\.4\.9/);
      assert.notEqual(spawned.status, 0);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("program arguments reach the program through Bun", (t) => {
    const bun = systemBun();
    if (!bun) return t.skip("no bun executable found");
    const spawned = spawnSync(process.execPath, [EXE, "--no-source-map", "-Rbun", "-e", "p ARGV", "--", "one", "two"],
      { encoding: "utf8", env: { ...process.env, BUN_EXE: bun } });
    assert.equal(spawned.stdout, '["one", "two"]\n', spawned.stderr);
    assert.equal(spawned.status, 0);
  });

  // The engine-default marker program: answers the running engine's Bun
  // version (the bun runner) or nil (the nodejs runner).
  function engineProgram(dir) {
    const program = join(dir, "engine.rb");
    writeFileSync(program, "# backtick_javascript: true\nputs `Opal.platform.bun || \"nil\"`\n");
    return program;
  }

  test("drill hosted by Bun runs the program on Bun by default", (t) => {
    const bun = systemBun();
    if (!bun) return t.skip("no bun executable found");
    const version = spawnSync(bun, ["--version"], { encoding: "utf8" }).stdout.trim();
    const dir = mkdtempSync(join(tmpdir(), "drill-bun-host-"));
    try {
      // no -R: the runner follows the hosting engine (HOST_RUNNER)
      const hosted = spawnSync(bun, [EXE, engineProgram(dir)], { encoding: "utf8", env: { ...process.env, BUN_EXE: bun } });
      assert.equal(hosted.stdout, `${version}\n`, hosted.stderr);
      assert.equal(hosted.status, 0);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("drill hosted by Node.js defaults to the nodejs runner", () => {
    if (process.versions.bun) return; // the Bun-host pair above covers that host
    const dir = mkdtempSync(join(tmpdir(), "drill-node-host-"));
    try {
      const hosted = spawnSync(process.execPath, [EXE, engineProgram(dir)], { encoding: "utf8" });
      assert.equal(hosted.stdout, "nil\n", hosted.stderr);
      assert.equal(hosted.status, 0);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("tasks/drill_exe.mjs builds a Bun executable when the task runs on Bun", (t) => {
    const bun = systemBun();
    if (!bun) return t.skip("no bun executable found");
    // (bun test hosting a Bun task that itself spawns `bun build` nests
    // three Buns and the inner spawn stalls; the node --test leg drives
    // exactly that build, and the built executable's default runner is
    // covered by the hosted case above)
    if (process.versions.bun) return t.skip("the exe-build e2e runs on the node --test leg");
    const outRel = `tmp/drill-exe-bun-${process.pid}`;
    const outPath = join(OPAL_ROOT, outRel);
    const dir = mkdtempSync(join(tmpdir(), "drill-bun-exe-"));
    try {
      const build = spawnSync(bun, [join(OPAL_ROOT, "tasks", "drill_exe.mjs")], { encoding: "utf8", env: { ...process.env, BUN_EXE: bun, OUT: outRel }, timeout: 300000 });
      assert.equal(build.status, 0, build.stderr);
      // the executable hosts itself on Bun, so its default runner is bun
      const version = spawnSync(bun, ["--version"], { encoding: "utf8" }).stdout.trim();
      const hosted = spawnSync(outPath, [engineProgram(dir)], { encoding: "utf8", env: { ...process.env, BUN_EXE: bun } });
      assert.equal(hosted.stdout, `${version}\n`, hosted.stderr);
      // and its own execPath is not mistaken for the bun CLI: its
      // --version answers the program's, not the Bun version. The PATH is
      // pinned to keep the hunt deterministic whatever the harness set.
      const noBunEnv = { ...process.env, PATH: "/usr/bin:/bin" };
      delete noBunEnv.BUN_EXE;
      if (!spawnSync("/usr/bin/env", ["sh", "-c", "command -v bun"], { encoding: "utf8", env: noBunEnv }).stdout.trim()) {
        const bare = spawnSync(outPath, [engineProgram(dir)], { encoding: "utf8", env: noBunEnv });
        assert.match(bare.stderr, /Please install Bun/);
        assert.notEqual(bare.status, 0);
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
      rmSync(outPath, { force: true });
    }
  });
});
