// The rubyfmt fixture scoreboard (VSFORMAT.md G0): rubyfmt's own printing
// decisions (fixtures/small, MIT - see the JSON's source field) as the
// target for the builtin formatter. The corpus is filtered to the pairs
// whose expected output preserves the input's token sequence - the pure
// whitespace domain the builtin layouter (docs/LSP.md §9 P9) lives in.
//
// Hard gates: formatting must stay token-safe, parse-clean and idempotent
// on this deliberately adversarial corpus. Score gate: the exact-match
// count against rubyfmt's expectations only grows (phase G advances it).
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { parseWithMetadata } from "../../../lib/opal/parser/index.mjs";
import { formatSource } from "../../../lib/opal/language-server/features/formatter.mjs";

const FIXTURE = join(fileURLToPath(import.meta.url), "../../fixtures/pretty_printer/rubyfmt.json");
const { pairs } = JSON.parse(readFileSync(FIXTURE, "utf8"));

const meaningfulTokens = (src) => {
  const env = parseWithMetadata(src, null, true);
  return env.tokens
    .filter((t) => !t.type.endsWith("_EOF") && t.type !== "PM_TOKEN_IGNORED_NEWLINE")
    .map((t) => `${t.type}\u0000${src.slice(t.start, t.end)}`)
    .join("\u0001");
};

describe("the rubyfmt fixture corpus", () => {
  test("the builtin formatter never breaks a fixture program", () => {
    const failures = [];
    for (const p of pairs) {
      const out = formatSource(p.input) ?? p.input;
      if (parseWithMetadata(out, null, true).errors.length > 0) {
        failures.push(`${p.name}: formatting introduced a parse error`);
        continue;
      }
      const src = p.input;
      const a = meaningfulTokens(src);
      const b = meaningfulTokens(out);
      // The final-newline promise may add one trailing NEWLINE token.
      const finalNewline = "\u0001PM_TOKEN_NEWLINE\u0000\n";
      if (a !== b && !(a + finalNewline === b && !/\n$/.test(src))) {
        failures.push(`${p.name}: the token sequence changed`);
      }
      if (formatSource(out) !== out && out !== p.input) failures.push(`${p.name}: not idempotent`);
    }
    assert.deepEqual(failures, []);
  });

  // Baseline pinned 2026-12-09 at the F1+F2 layouter (168/220); raised by
  // the G1 gap rules (comma/operator padding, bracket hugs) and the G2
  // bracket-region indent on 2026-12-10, at the same time the fixture
  // filter tightened to types+TEXTS (corpus: 206 pairs), then by the G3
  // chain/block-parameter hanging indents. Phase G raises it further;
  // nothing lowers it.
  test("the match score against rubyfmt is at least the pinned baseline", () => {
    let exact = 0;
    const misses = [];
    for (const p of pairs) {
      const out = formatSource(p.input) ?? p.input;
      if (out === p.expected) exact++;
      else misses.push(p.name);
    }
    assert.ok(exact >= 204, `exact match ${exact} < pinned baseline 204; misses: ${misses.slice(0, 10)}`);
  });
});
