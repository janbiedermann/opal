// Ruby-free port of test/prism/version_test.rb — see UNI.md.

import { test } from "node:test";
import assert from "node:assert/strict";

import { version } from "../../../lib/opal/parser/index.mjs";
import { OPAL_VERSION } from "../../../opal/corelib/version.mjs";

test("version is set", () => {
  assert.ok(version(), "expected version() to return a non-empty string");
});

// The parser has no release of its own: it ships inside Opal, and the npm
// package is packed from this tree, so version() reports the Opal version. What
// it imports is lib/opal/parser/version.mjs, a copy of opal/corelib/version.mjs
// written by npm run build-parser - comparing the two here is the staleness gate
// for that copy.
test("version reports the Opal version", () => {
  assert.equal(version(), OPAL_VERSION,
    "lib/opal/parser/version.mjs is stale - run npm run build-parser");
});
