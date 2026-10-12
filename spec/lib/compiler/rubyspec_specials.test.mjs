// The rubyspec platform-guard specials (nodes/rubyspec.mjs) enabled by the
// `rubyspec_specials` option: only a literal `:opal` argument is decided at
// compile time; every other platform guard stays a runtime call, even when
// the block body contains a backtick (ruby/spec's getgrgid_spec has
// `@gid = `id -g`` inside `platform_is_not :windows do ... end`).
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { Compiler } from "../../../lib/opal/compiler/index.mjs";

function compiled(code) {
  return new Compiler(code, { file: "rubyspec_specials.rb", warning() {}, rubyspec_specials: true }).compile();
}

describe("rubyspec platform guards", () => {
  test("a platform_is_not block with a backtick body compiles as a runtime call", () => {
    const out = compiled("platform_is_not :windows do\n  @gid = `id -g`.to_i\nend\n");
    assert.match(out, /\$send\(self, 'platform_is_not', \["windows"\]/);
    assert.ok(out.includes("id -g"), "the block body must survive:\n" + out);
  });

  test("a platform_is block with a backtick body compiles as a runtime call", () => {
    const out = compiled("platform_is :linux do\n  `uname`\nend\n");
    assert.match(out, /\$send\(self, 'platform_is', \["linux"\]/);
    assert.ok(out.includes("uname"), "the block body must survive:\n" + out);
  });

  test("a backtick in the guard arguments keeps the runtime call", () => {
    const out = compiled("platform_is_not `uname`.chomp.to_sym do\n  1\nend\n");
    assert.match(out, /\$send\(self, 'platform_is_not', /);
    assert.ok(out.includes("uname"));
  });

  test("a literal :opal platform_is_not block is dropped", () => {
    const out = compiled("platform_is_not :opal do\n  never_run\nend\n");
    assert.ok(!out.includes("never_run"), "the block must be dropped:\n" + out);
    assert.ok(!/\$send\(self, 'platform_is_not'/.test(out));
  });

  test("a literal :opal not_supported_on block is dropped", () => {
    const out = compiled("not_supported_on :opal do\n  never_run\nend\n");
    assert.ok(!out.includes("never_run"), "the block must be dropped:\n" + out);
  });

  test("a literal :opal platform_is block keeps the runtime call", () => {
    const out = compiled("platform_is :opal do\n  run_me\nend\n");
    assert.match(out, /\$send\(self, 'platform_is', \["opal"\]/);
    assert.ok(out.includes("run_me"));
  });

  test("without the option the calls are ordinary sends anyway", () => {
    const out = new Compiler("platform_is_not :opal do\n  1\nend\n", { file: "x.rb", warning() {} }).compile();
    assert.match(out, /\$send\(self, 'platform_is_not', \["opal"\]/);
  });
});
