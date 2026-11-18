// Multiple-assignment evaluation order: CRuby evaluates every target's
// receiver, index arguments and constant-path parent (left to right) BEFORE
// the right-hand side, caching each into a temp; and a `*nil` RHS splat
// becomes an empty array with no method call (CRuby 4.0).
import { test } from "node:test";
import assert from "node:assert/strict";
import { Compiler } from "../../../lib/opal/compiler/index.mjs";

const compile = (code) => new Compiler(code, { file: "masgn.rb", warning() {} }).compile();
const once = (js, needle) => assert.equal(js.split(needle).length - 1, 1, `${needle} must run once`);

test("target receivers are cached and evaluated before the RHS", () => {
  const js = compile("(x()).a, (y()).b = (u(); 1), (v(); 2)");

  for (const call of ["self.$x()", "self.$y()", "self.$u()", "self.$v()"]) once(js, call);
  assert.ok(js.indexOf("= self.$x()") < js.indexOf("self.$u()"), "the first receiver cache runs before the RHS");
  assert.ok(js.indexOf("= self.$y()") < js.indexOf("self.$u()"), "the second receiver cache runs before the RHS");
});

test("index target arguments are cached before the RHS", () => {
  const js = compile("h[(i(); :k)], z = (v(); 1), 2");

  once(js, "self.$i()");
  assert.ok(js.indexOf("= self.$i()") < js.indexOf("self.$v()"), "the index runs before the RHS");
});

test("a constant-path target caches the parent expression before the RHS", () => {
  const js = compile("(m(); Mod)::A, z = (v(); 1), 2");

  once(js, "self.$m()");
  assert.ok(js.indexOf("= self.$m()") < js.indexOf("self.$v()"), "the module part runs first");
});

test("pure targets need no temps", () => {
  const js = compile("o = 0; k = 0; o.a, k[k] = 1, 2");

  assert.doesNotMatch(js, /\$tmp\d+ = self\.\$o\(\)/, "a local-variable receiver is not cached");
});

test("a *nil RHS splat compiles to an empty array with no conversion call", () => {
  const js = compile("*a = *nil");

  assert.doesNotMatch(js, /\$to_a\(nil\)/, "nil is not converted through to_a");
  assert.doesNotMatch(js, /\$to_ary\(/, "nil is not converted through to_ary");
});
