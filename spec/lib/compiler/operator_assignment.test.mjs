// Index/accessor compound assignment evaluation order: CRuby evaluates the
// receiver and the argument expressions once each, left to right, before the
// read and (for the write) reuses them; a splatted argument's #to_a runs
// once too. The rewrite caches those into compiler temps - assert the shape
// (the old naive `recvr[idx] op= rhs` desugaring re-evaluated them twice).
import { test } from "node:test";
import assert from "node:assert/strict";
import { Compiler } from "../../../lib/opal/compiler/index.mjs";

const compile = (code) => new Compiler(code, { file: "opasgn.rb", warning() {} }).compile();
const count = (js, needle) => js.split(needle).length - 1;

test("an index target caches each argument once", () => {
  const js = compile("h = {}; h[x(), y()] ||= v");

  assert.equal(count(js, "self.$x()"), 1, "the first index runs once");
  assert.equal(count(js, "self.$y()"), 1, "the second index runs once");

  // the read and the write both go through the temps
  assert.ok(js.includes("($logical_op_recvr_tmp_1, $logical_op_recvr_tmp_2)"),
    "the [] read uses the cached temps");
  assert.ok(js.includes("$a = [$logical_op_recvr_tmp_1, $logical_op_recvr_tmp_2, self.$v()]"),
    "the []= write gets the temps");
});

test("an accessor target caches a complex receiver once", () => {
  const js = compile("x().m ||= v");

  assert.equal(count(js, "self.$x()"), 1, "the receiver call runs once");
  assert.match(js, /\$logical_op_recvr_tmp_1 = self\.\$x\(\);/);
});

test("a splatted argument is expanded into the cached array once", () => {
  const js = compile("h = {}; h[*k()] ||= v");

  // to_a (the ruby2_keywords-aware splat conversion, Opal.to_a_r2k) on the
  // splatted object runs at the single build of the arg array; the two call
  // sites only re-splat the cached array
  assert.equal(count(js, "$to_a_r2k(self.$k())"), 1, "the splat conversion runs once");
  assert.match(js, /\$logical_op_recvr_tmp_\d+ = \[\]\.concat\(\$to_a_r2k\(self\.\$k\(\)\)\)/);
  assert.equal(count(js, "$to_a_r2k($logical_op_recvr_tmp_"), 2, "both call sites re-splat the temp");
});

test("binary operator assignment caches the same way", () => {
  const js = compile("h = {}; h[i()] += v");

  assert.equal(count(js, "self.$i()"), 1, "the index runs once");
  assert.match(js, /\$binary_op_recvr_tmp_\d+ = /);
});

test("pure arguments and receivers stay uncached", () => {
  const js = compile("h = {}; i = 0; h[i] += v");

  assert.doesNotMatch(js, /_op_recvr_tmp/, "no temps for a variable receiver and index");
});
