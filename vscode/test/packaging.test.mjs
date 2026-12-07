// M7's packaging rules, both pinned where they live (tasks/vscode.mjs and
// tasks/vscode/publish.mjs): the extension's version tracks the engine version
// the bundled server reports, and a store is never sent a version it already
// carries (or an older one).
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, rmSync, readFileSync, utimesSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { checkVersion, engineIsDevelopment, engineVersionCore } from "../../tasks/vscode.mjs";
import { compareVersions, findVsix, marketplaceLatest, openVsxLatest, publishPlan } from "../../tasks/vscode/publish.mjs";
import { OPAL_VERSION } from "../../opal/corelib/version.mjs";

const manifestVersion = JSON.parse(readFileSync(join(import.meta.dirname, "..", "package.json"), "utf8")).version;

describe("the version policy", () => {
  test("the manifest version is the engine version the server reports", () => {
    assert.equal(manifestVersion, engineVersionCore(OPAL_VERSION),
      `opal/corelib/version.mjs says ${OPAL_VERSION}; vscode/package.json says ${manifestVersion}`);
    assert.ok(checkVersion({ manifestVersion, engineVersion: OPAL_VERSION }).ok);
  });

  test("the engine core is the leading major.minor.patch", () => {
    assert.equal(engineVersionCore("3.2.0dev"), "3.2.0");
    assert.equal(engineVersionCore("1.10.2"), "1.10.2");
    assert.equal(engineVersionCore("2.0.0-rc1"), "2.0.0");
    assert.equal(engineVersionCore("nonsense"), null);
  });

  test("a dev engine version is a development line", () => {
    assert.equal(engineIsDevelopment("3.2.0dev"), true);
    assert.equal(engineIsDevelopment("3.2.0-dev"), true);
    assert.equal(engineIsDevelopment("3.2.0"), false);
  });

  test("drift and marketplace-unfit versions are refused", () => {
    const drift = checkVersion({ manifestVersion: "2.0.0", engineVersion: "3.2.0dev" });
    assert.equal(drift.ok, false);
    assert.match(drift.message, /2\.0\.0.*3\.2\.0dev/s);

    const label = checkVersion({ manifestVersion: "3.2.0dev", engineVersion: "3.2.0dev" });
    assert.equal(label.ok, false);
    assert.match(label.message, /major\.minor\.patch/);

    assert.equal(checkVersion({ manifestVersion: "3.2.0", engineVersion: "nonsense" }).ok, false);
  });
});

describe("the publishing plan", () => {
  test("compareVersions orders major.minor.patch", () => {
    assert.equal(compareVersions("3.2.0", "3.2.0"), 0);
    assert.equal(compareVersions("3.2.1", "3.2.0"), 1);
    assert.equal(compareVersions("1.10.0", "1.9.9"), 1);
    assert.equal(compareVersions("0.1.0", "0.1.1"), -1);
  });

  test("one decision per store", () => {
    const plan = publishPlan({ version: "3.2.0", remote: { marketplace: "3.2.0", openvsx: "3.1.0" } });
    assert.deepEqual(plan.map((p) => [p.target, p.action]), [["marketplace", "skip"], ["openvsx", "publish"]]);

    const older = publishPlan({ version: "2.0.0", remote: { openvsx: "3.0.0" } });
    assert.equal(older.find((p) => p.target === "openvsx").action, "refuse");
    assert.equal(older.find((p) => p.target === "marketplace").action, "publish");

    const fresh = publishPlan({ version: "3.2.0", remote: {} });
    assert.deepEqual(fresh.map((p) => p.action), ["publish", "publish"]);

    const forced = publishPlan({ version: "3.2.0", remote: { marketplace: "3.2.0" }, force: true });
    assert.equal(forced.find((p) => p.target === "marketplace").action, "publish");
  });

  test("the stores' answers are read out of their own shapes", () => {
    assert.equal(marketplaceLatest({ results: [{ extensions: [{ versions: [{ version: "2026.13.2" }, { version: "2026.12.1" }] }] }] }), "2026.13.2");
    assert.equal(marketplaceLatest({ results: [{ extensions: [] }] }), null);
    assert.equal(marketplaceLatest({}), null);
    assert.equal(openVsxLatest({ version: "1.59.2026120208" }), "1.59.2026120208");
    assert.equal(openVsxLatest({}), null);
  });

  test("findVsix picks the newest package, and answers null when there is none", () => {
    const dir = mkdtempSync(join(tmpdir(), "opal-vscode-publish-"));
    try {
      assert.equal(findVsix(dir), null);
      writeFileSync(join(dir, "opal-1.0.0.vsix"), "older package");
      writeFileSync(join(dir, "opal-2.0.0.vsix"), "newer package");
      writeFileSync(join(dir, "notes.txt"), "not a package");
      // Explicit times: the two writes can land in the same millisecond.
      utimesSync(join(dir, "opal-1.0.0.vsix"), new Date(1_700_000_000_000), new Date(1_700_000_000_000));
      utimesSync(join(dir, "opal-2.0.0.vsix"), new Date(1_700_000_900_000), new Date(1_700_000_900_000));
      assert.equal(findVsix(dir), "opal-2.0.0.vsix");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
