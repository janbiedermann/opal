// Gate G6 of PP.md: the package README is documentation that cannot rot. Every
// ```js block of lib/opal/parser/npm/README.md is extracted, run against a copy
// of the staged package in a throwaway consumer project, and must pass (blocks
// marked `js expect-fail` must fail - they document a throw).

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";

import { checkReadme, readmeBlocks, README, STAGED } from "../../../tasks/parser/check_readme.mjs";
import { readManifest, stage } from "../../../tasks/parser/package.mjs";

const manifest = readManifest();

test("the README ships in the package", () => {
  assert.ok(manifest.files.includes("README.md"), "files must list README.md");
});

test("the README carries the contract it demonstrates", () => {
  const blocks = readmeBlocks(readFileSync(README, "utf8"));
  // A block count floor, so deleting documentation cannot pass the gate.
  assert.ok(blocks.length >= 15, `expected at least 15 js blocks, found ${blocks.length}`);
  // The tour, the byte conversion, the scopes recipe and the CLI recipe must
  // all be present: the sections the package promise is built on.
  const text = blocks.map((b) => b.code).join("\n");
  for (const marker of [
    "parse(code)", "envelopeOffsetsToBytes", "pm_options_scopes_init",
    "import.meta.resolve(\"@opal/parser/cli\")", "def x(",
  ]) {
    assert.ok(text.includes(marker), `the README no longer demonstrates: ${marker}`);
  }
});

// Stage into a directory of this suite's own: node --test runs the parser spec
// files concurrently, and package.test.mjs stages into STAGED / package_install
// .test.mjs packs there - none of them may have their tree pulled out mid-run.
const staged = join(dirname(STAGED), "readme-stage");

test("every README js block runs against the staged package", () => {
  stage(staged);
  const result = checkReadme({ staged });
  const detail = result.failures
    .map((f) => `\nblock ${f.number}${f.expectFail ? " (expect-fail)" : ""}:\n${f.detail}`)
    .join("");
  assert.deepEqual(
    result.failures.map((f) => f.number), [],
    `${result.passed}/${result.total} blocks passed${detail}`,
  );
});
