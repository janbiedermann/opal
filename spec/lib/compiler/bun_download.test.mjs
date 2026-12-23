// The Bun download module (lib/opal/compiler/cli/bun_download.mjs): the
// release's platform naming and pickBun's version floor. The fetch and
// unpack are network work (verified by probes); the CLI's refusal without
// a floor-clearing Bun - the OPAL_BUN_DOWNLOAD policy and the too-old
// report - is pinned in cli.test.mjs.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { bunArchiveName, bunPlatform, pickBun } from "../../../lib/opal/compiler/cli/bun_download.mjs";

describe("bun download", () => {
  test("the release asset naming, per platform", () => {
    assert.equal(bunPlatform("linux", "x64"), "linux-x64");
    assert.equal(bunPlatform("darwin", "arm64"), "darwin-aarch64"); // (Bun says aarch64)
    assert.equal(bunPlatform("win32", "x64"), "windows-x64");
    assert.equal(bunPlatform("freebsd", "arm64"), "freebsd-aarch64");
    assert.equal(bunPlatform("sunos", "x64"), null); // (no release for it)
    assert.equal(bunPlatform("linux", "ia32"), null);
    assert.equal(bunArchiveName("linux", "x64"), "bun-linux-x64.zip");
    assert.equal(bunArchiveName("sunos", "x64"), null);
  });

  test("pickBun takes the first runnable Bun and applies the floor", () => {
    const dir = mkdtempSync(join(tmpdir(), "bun-pick-"));
    try {
      const fake = (name, answer) => {
        const path = join(dir, name);
        writeFileSync(path, `#!/bin/sh\necho ${answer}\n`);
        chmodSync(path, 0o755);
        return path;
      };
      const good = fake("bun-1.5.0", "1.5.0");
      const old = fake("bun-1.4.9", "1.4.9");
      const unreadable = fake("bun-weird", "a marked bun");

      assert.equal(pickBun([good]), good);
      // too old: refused, and recorded for the caller's message
      const tooOld = [];
      assert.equal(pickBun([old], tooOld), null);
      assert.deepEqual(tooOld, [{ exe: old, version: "1.4.9" }]);
      // an answer without a version is taken at face value
      assert.equal(pickBun([unreadable]), unreadable);
      // the hunt keeps looking past a too old candidate
      assert.equal(pickBun([old, good], []), good);
      // missing and nonexecuting answers
      assert.equal(pickBun([join(dir, "no-such-bun")]), null);
      assert.equal(pickBun([]), null);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
