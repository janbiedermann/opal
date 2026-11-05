import { strict as assert } from "node:assert";
import { describe, it } from "node:test";

import { transformRegexp } from "../../../opal/runtime/regexp_transpiler.mjs";

const t = (source, flags) => transformRegexp(source, flags);

describe("hex escapes", () => {
  it("pads a single hex digit, which JS rejects with the u flag", () => {
    assert.deepEqual(t("[\\x0-\\x1F\\x7F0-9]", ""), ["[\\x00-\\x1F\\x7F0-9]", "u"]);
    assert.deepEqual(t("\\x7", ""), ["\\x07", "u"]);
  });

  it("leaves the two digit form and the digits that follow it alone", () => {
    assert.deepEqual(t("\\x1F", ""), ["\\x1F", "u"]);
    assert.deepEqual(t("\\x0a", ""), ["\\x0a", "u"]);
    assert.deepEqual(t("\\x1F7", ""), ["\\x1F7", "u"]);
  });

  it("leaves an escaped backslash before the x alone", () => {
    assert.deepEqual(t("\\\\x0", ""), ["\\\\x0", "u"]);
  });

  it("writes \\x{...} as the \\u{...} form JS knows", () => {
    assert.deepEqual(t("\\x{1F600}", ""), ["\\u{1F600}", "u"]);
    assert.deepEqual(t("\\x{61}", ""), ["\\u{61}", "u"]);
  });
});

describe("unicode properties", () => {
  it("writes a bare Ruby script name as \\p{Script=...}", () => {
    assert.deepEqual(t("[\\p{Han}\\p{Hiragana}]+", ""), ["[\\p{Script=Han}\\p{Script=Hiragana}]+", "u"]);
    assert.deepEqual(t("\\p{Latin}+", ""), ["\\p{Script=Latin}+", "u"]);
  });

  it("writes the negated form as \\P{Script=...}", () => {
    assert.deepEqual(t("\\p{^Han}", ""), ["\\P{Script=Han}", "u"]);
    assert.deepEqual(t("\\P{^Han}", ""), ["\\p{Script=Han}", "u"]);
  });

  it("leaves the properties JS knows and the \\p{...=...} form alone", () => {
    for (const name of ["Word", "Alphabetic", "L", "Lu", "Lowercase_Letter", "White_Space", "Emoji"]) {
      assert.deepEqual(t(`\\p{${name}}`, ""), [`\\p{${name}}`, "u"]);
    }
    assert.deepEqual(t("\\p{Script=Han}", ""), ["\\p{Script=Han}", "u"]);
    assert.deepEqual(t("\\p{Script_Extensions=Han}", ""), ["\\p{Script_Extensions=Han}", "u"]);
  });

  it("leaves the POSIX names JS has no equivalent for as they were", () => {
    assert.deepEqual(t("\\p{Alnum}", ""), ["\\p{Alnum}", "u"]);
  });

  it("leaves an escaped backslash before the p alone", () => {
    assert.deepEqual(t("\\\\p{Han}", ""), ["\\\\p\\{Han\\}", "u"]);
  });
});

describe("anchors", () => {
  it("writes Ruby's line anchors as explicit line-boundary assertions", () => {
    // Onigmo's ^: start of string, or after a newline that is not the last
    // character; its $: before a newline or at the end of the string
    assert.deepEqual(t("^x", ""), ["(?:^|(?<=\\n)(?!$))x", "u"]);
    assert.deepEqual(t("require$", ""), ["require(?:(?=\\n|$))", "u"]);
    // the m flag is not used: it would line-anchor \A and \z and count
    // \r, \u2028 and \u2029 as breaks; and Ruby /m only means dotAll
    assert.deepEqual(t("a^b$", "m"), ["a(?:^|(?<=\\n)(?!$))b(?:(?=\\n|$))", "u"]);
  });

  it("keeps \\A, \\z and \\Z string anchors, also when ^ and $ are present", () => {
    assert.deepEqual(t("\\Ax\\Z", ""), ["^x(?=\\n?$)", "u"]);
    assert.deepEqual(t("(^|[^\\w])require\\(? *\\z", ""), ["((?:^|(?<=\\n)(?!$))|[^\\w])require\\(? *$", "u"]);
  });

  it("leaves the anchors of character classes and escapes literal", () => {
    assert.deepEqual(t("[a$^]", ""), ["[a$^]", "u"]);
    assert.deepEqual(t("x\\^y\\$z", ""), ["x\\^y\\$z", "u"]);
  });
});

describe("unicode escapes", () => {
  it("keeps the braces of \\u{...}", () => {
    assert.deepEqual(t("\\u{1F600}", ""), ["\\u{1F600}", "u"]);
    assert.deepEqual(t("\\u{61}", ""), ["\\u{61}", "u"]);
  });

  it("still reads u{2} as a quantifier", () => {
    assert.deepEqual(t("au{2,3}", ""), ["au{2,3}", "u"]);
  });
});

describe("octal escapes", () => {
  it("writes \\0NN octal as \\xHH, which JS accepts under the u flag", () => {
    assert.deepEqual(t("[\\000-\\037]", ""), ["[\\x00-\\x1f]", "u"]);
    assert.deepEqual(t("\\0", ""), ["\\x00", "u"]);
    assert.deepEqual(t("\\077", ""), ["\\x3f", "u"]);
  });

  it("takes only two octal digits, as Ruby does", () => {
    assert.deepEqual(t("\\0101", ""), ["\\x081", "u"]);
    assert.deepEqual(t("\\08", ""), ["\\x008", "u"]);
  });

  it("leaves backreferences and escaped backslashes alone", () => {
    assert.deepEqual(t("(a)\\1", ""), ["(a)\\1", "u"]);
    assert.deepEqual(t("\\\\0", ""), ["\\\\0", "u"]);
  });
});

describe("quantifier bounds", () => {
  it("writes Ruby's {,n} as the {0,n} form JS knows", () => {
    assert.deepEqual(t("\\w{,3}", ""), ["\\w{0,3}", "u"]);
  });

  it("keeps a {,} with no digits literal, as Ruby does", () => {
    assert.deepEqual(t("a{,}", ""), ["a\\{,\\}", "u"]);
  });
});

describe("possessive quantifiers", () => {
  // V8 has no possessive repeat; a greedy repeat followed by an assertion
  // that the atom can not continue matches exactly the same language.
  it("rewrites X++ as X+(?!X)", () => {
    assert.deepEqual(t("a++b", ""), ["a+(?!a)b", "u"]);
  });

  it("rewrites X*+ over a class or a group atom", () => {
    assert.deepEqual(t("\\h++\\.", ""), ["[\\dA-Fa-f]+(?![\\dA-Fa-f])\\.", "u"]);
    assert.deepEqual(t("(?:ab)*+c", ""), ["(?:ab)*(?!(?:ab))c", "u"]);
  });

  it("rewrites X?+ to its take-or-not-take form", () => {
    assert.deepEqual(t("ab?+c", ""), ["a(?:(?=b)b|(?!b))c", "u"]);
  });

  it("keeps the quantifier inside a character class alone", () => {
    assert.deepEqual(t("[a+*?]", ""), ["[a+*?]", "u"]);
  });

  it("leaves {n,m}+ to the engine, which rejects it as it does in Ruby", () => {
    // the bounded repeat has no assertion equivalent
    assert.deepEqual(t("a{2,3}+b", ""), ["a{2,3}+b", "u"]);
  });
});

describe("subexpression calls", () => {
  // \\g<name> re-expands the named group's pattern at the call site,
  // without capturing; the definitions stay as groups.
  it("splices a name-stripped copy of the group body", () => {
    assert.deepEqual(t("(?<d>[0-9])\\g<d>\\g<d>", ""),
      ["(?<d>[0-9])(?:[0-9])(?:[0-9])", "u"]);
  });

  it("expands calls inside a called body", () => {
    assert.deepEqual(t("(?<a>x)(?<b>\\g<a>y)\\g<b>", ""),
      ["(?<a>x)(?<b>(?:x)y)(?:(?:x)y)", "u"]);
  });

  it("leaves a recursive or unknown call unexpanded for the engine to reject", () => {
    assert.deepEqual(t("(?<a>x\\g<a>)y", ""), ["(?<a>x\\g<a>)y", "u"]);
    assert.deepEqual(t("\\g<nope>", ""), ["\\g<nope>", "u"]);
  });

  it("renames hyphenated group names, which JS identifiers reject", () => {
    assert.deepEqual(t("(?<IP-literal>x)\\k<IP-literal>", ""),
      ["(?<IP_literal>x)\\k<IP_literal>", "u"]);
    assert.deepEqual(t("(?<IP-literal>\\g<d>|x)(?<d>[1-9])", ""),
      ["(?<IP_literal>(?:[1-9])|x)(?<d>[1-9])", "u"]);
  });

  it("renames the second of two same-named groups, which JS rejects", () => {
    // Onigmo allows a name twice; the definitions keep their capture
    // order, and only the later definitions are renamed.
    assert.deepEqual(t("(?<a>x)|(?<a>y)", ""), ["(?<a>x)|(?<a_1>y)", "u"]);
    // the backreference keeps the name, which stays the first definition
    assert.deepEqual(t("(?<a>x)(?<a>y)?\\k<a>", ""),
      ["(?<a>x)(?<a_1>y)?\\k<a>", "u"]);
  });
});
