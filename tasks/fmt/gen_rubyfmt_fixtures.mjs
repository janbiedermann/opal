// Regenerates the rubyfmt fixture corpus (VSFORMAT.md G0) into
// spec/lib/fixtures/pretty_printer/rubyfmt.json.
//
// The fixtures are rubyfmt's own (MIT, github.com/fables-tales/rubyfmt):
// each <name>_actual.rb / <name>_expected.rb pair in fixtures/small pins
// rubyfmt's printing decision. We keep the pairs whose expected output
// preserves the input's token SEQUENCE - pure-whitespace reformatting, the
// domain the builtin formatter promises to live in (docs/LSP.md §9 P9);
// token-rewriting pairs (trailing-comma drops, block-pass rewrites, ...)
// are out of the whitespace model's reach and stay out of the corpus.
//
// Needs a checkout of rubyfmt with a built binary, e.g.
//   git clone --depth 1 https://github.com/fables-tales/rubyfmt tmp/fmt/rubyfmt-src
//   cargo build --release --manifest-path tmp/fmt/rubyfmt-src/Cargo.toml
// and then:  node tasks/fmt/gen_rubyfmt_fixtures.mjs [--ref=tmp/fmt/rubyfmt-src]
import { execFileSync } from "node:child_process";
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { parseWithMetadata } from "../../lib/opal/parser/index.mjs";

const arg = process.argv.find((a) => a.startsWith("--ref="));
const REF = arg ? arg.slice("--ref=".length) : "tmp/fmt/rubyfmt-src";
const BIN = join(REF, "target/release/rubyfmt-main");
const DIR = join(REF, "fixtures/small");
const OUT = "spec/lib/fixtures/pretty_printer/rubyfmt.json";

const format = (src) => {
  try {
    return execFileSync(BIN, [], { input: src, stdio: ["pipe", "pipe", "pipe"] }).toString();
  } catch {
    return null; // rubyfmt rejects it (its own error fixtures)
  }
};
// Types AND texts: a pair whose expected output rewrites a token (quote
// flip, comment-spacing normalization, percent-literal conversion) is not
// a whitespace-only change and sits outside the builtin formatter's model.
const tokenSeq = (src) => {
  try {
    return parseWithMetadata(src, null, true).tokens
      .filter((t) => !t.type.endsWith("_EOF"))
      .map((t) => `${t.type}\u0000${src.slice(t.start, t.end)}`).join("\u0001");
  } catch {
    return null;
  }
};

const pairs = [];
let skipped = { rubyfmt: 0, parse: 0, tokens: 0, unstable: 0 };
for (const file of readdirSync(DIR).sort()) {
  if (!file.endsWith("_actual.rb")) continue;
  const name = file.slice(0, -"_actual.rb".length);
  const input = readFileSync(join(DIR, file), "utf8");
  const expectedFile = join(DIR, `${name}_expected.rb`);
  const expectedFromGem = readFileSync(expectedFile, "utf8");
  const run = format(input);
  if (run == null) { skipped.rubyfmt++; continue; }
  if (run !== expectedFromGem) continue; // our rubyfmt disagrees with the gem's pin: skip, don't fight it
  const pi = parseWithMetadata(input, null, true);
  const pe = parseWithMetadata(run, null, true);
  if (pi.errors.length || pe.errors.length) { skipped.parse++; continue; }
  if (tokenSeq(input) !== tokenSeq(run)) { skipped.tokens++; continue; }
  if (format(run) !== run) { skipped.unstable++; continue; } // not idempotent under rubyfmt itself
  pairs.push({ name, input, expected: run });
}
mkdirSync(join(OUT, ".."), { recursive: true });
const doc = {
  source: "rubyfmt fixtures/small (github.com/fables-tales/rubyfmt, MIT), " +
    "pairs whose expected output preserves the input's token sequence; " +
    "regenerate with node tasks/fmt/gen_rubyfmt_fixtures.mjs",
  pairs,
};
writeFileSync(OUT, JSON.stringify(doc, null, 1) + "\n");
console.log(`${pairs.length} token-preserving pairs -> ${OUT}`);
console.log("skipped:", JSON.stringify(skipped));
