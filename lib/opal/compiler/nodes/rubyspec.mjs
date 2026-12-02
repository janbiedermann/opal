// Special calls for running ruby/spec (mspec) with Opal, enabled by the
// `rubyspec_specials` option. Port of tasks/testing/mspec_special_calls.rb:
// rubyspec uses these features at runtime, which Opal can't do, so they
// are handled during compilation.
import { addSpecial } from "./call.mjs";
import { resolveRequire } from "./call_specials.mjs";

const isOpalSym = (node) => node.type === "SymbolNode" && node.unescaped === "opal";

function rubyspec(handler) {
  return function (compileDefault) {
    if (!this.compiler.options.rubyspec_specials) return compileDefault();
    return handler.call(this, compileDefault);
  };
}

// The only static decision Opal makes is over a literal `:opal` argument:
// `platform_is_not :opal` and `not_supported_on :opal` never run under Opal,
// so those blocks are dropped; everything else stays an ordinary call for
// mspec's runtime guards (RUBY_ENGINE is "opal" there, so a literal
// `platform_is :opal` block runs through the runtime as well). The xstring
// check in this special, ported from the old Ruby toolchain, also dropped
// blocks whose *body* merely contains a backtick - `platform_is_not :windows
// do; @gid = \`id -g\`; end` in ruby/spec's getgrgid_spec registered zero
// examples that way. A backtick in the arguments only means the guard cannot
// be decided statically, which the runtime machinery handles; it must never
// remove the block.
addSpecial("not_supported_on", rubyspec(function (compileDefault) {
  if (!this.arglist.some(isOpalSym)) compileDefault();
}));

addSpecial("platform_is_not", rubyspec(function (compileDefault) {
  if (!this.arglist.some(isOpalSym)) compileDefault();
}));

addSpecial("platform_is", rubyspec(function (compileDefault) {
  compileDefault();
}));

addSpecial("requirable_spec_file", rubyspec(function () {
  const str = resolveRequire(this.compiler, this.arglist[0]);
  if (str != null) this.compiler.trackRequire(str);
}));
