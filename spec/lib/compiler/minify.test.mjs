// The terser seam of the CLI (cli/minify.mjs) and its synchronous twin.
// minifyJsSync is what the request path of the Opal::Assets middleware
// calls - a Rack #call cannot await - and the shape it passes is pinned
// here: compress, no name mangling, and terser's default (property-name
// mangling off) is what keeps Opal's generated code working, since its
// $$-prefixed helpers and its Opal.modules table are property accesses.
import { test } from "node:test";
import assert from "node:assert/strict";
import { minifyJs, minifyJsSync } from "../../../lib/opal/compiler/cli/minify.mjs";

const SOURCE = `
// a comment the compressor drops
Opal.modules["app"] = function (Opal) {
  var $gvars = Opal.$gvars, $return_val = Opal.return_val;
  var someLocalName = $gvars.nil;
  return $return_val(someLocalName);
};
`;

test("the two shapes answer the same bytes", async () => {
  const asyncOut = await minifyJs(SOURCE, { minify: true });
  assert.equal(minifyJsSync(SOURCE, { minify: true }), asyncOut);
});

test("compressing keeps the properties Opal's runtime reads", () => {
  const out = minifyJsSync(SOURCE, { minify: true });
  assert.ok(out.length < SOURCE.length, "the answer is smaller");
  assert.ok(!out.includes("a comment the compressor drops"), "comments go");
  assert.ok(out.includes("$gvars"), "the $$-prefixed helper names stay");
  assert.ok(out.includes("Opal.return_val"), "and the runtime helpers stay reachable");
  // the module table entry survives, in bracket or dot spelling
  assert.ok(out.includes('Opal.modules["app"]') || out.includes("Opal.modules.app"));
});

test("mangling renames the locals but not the property names", () => {
  const compressed = minifyJsSync(SOURCE, { minify: true });
  const out = minifyJsSync(SOURCE, { minify: true, mangle: true });
  assert.ok(compressed.includes("function (Opal)") || compressed.includes("function(Opal)"),
    "no mangle: the parameter keeps its name");
  assert.ok(!out.includes("Opal)"), "mangle: the parameter is renamed");
  assert.ok(out.includes("$gvars"), "property names stay either way");
});

test("no options answers the source untouched", () => {
  assert.equal(minifyJsSync(SOURCE), SOURCE);
});

test("a broken program raises", () => {
  assert.throws(() => minifyJsSync("function (", { minify: true }), /Unexpected token/);
});
