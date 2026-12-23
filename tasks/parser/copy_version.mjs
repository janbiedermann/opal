#!/usr/bin/env node
// tasks/parser/copy_version.mjs — copy the canonical Opal version into the parser.
//
// The parser reports the Opal version: it has no release of its own, it ships
// inside Opal (and the npm package is built from this tree). But the parser tree
// is self-contained - zero dependencies, browser-clean, and the @opal/parser
// package root *is* lib/opal/parser - so it cannot import the canonical file at
// ../../../opal/corelib/version.mjs. This task copies that file next to
// index.mjs instead, verbatim below a provenance line, so the value cannot
// drift from the source it was copied from.
//
//   node tasks/parser/copy_version.mjs           # write lib/opal/parser/version.mjs
//   node tasks/parser/copy_version.mjs --check   # verify the copy is up to date
//
// The staleness gate is spec/lib/parser/version.test.mjs: it imports the
// canonical file and compares it with what the parser's version() answers.

import { existsSync, readFileSync } from "node:fs";
import { writeFileAtomic } from "./write_atomic.mjs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const target = join(root, "lib", "opal", "parser", "version.mjs");

const banner =
  "// Copied from opal/corelib/version.mjs by tasks/parser/copy_version.mjs - edit\n" +
  "// that file (or run npm run build-parser), not this one: the copy is what the\n" +
  "// parser imports, because the package root is this directory.\n";

const generated = `${banner}${readFileSync(join(root, "opal", "corelib", "version.mjs"), "utf-8")}`;
const current = existsSync(target) ? readFileSync(target, "utf-8") : null;

if (process.argv.includes("--check")) {
  if (current === generated) {
    console.log("lib/opal/parser/version.mjs is up to date");
  } else {
    console.error("lib/opal/parser/version.mjs is OUT OF DATE — run: npm run build-parser");
    process.exit(1);
  }
} else if (current === generated) {
  console.log("lib/opal/parser/version.mjs unchanged");
} else {
  writeFileAtomic(target, generated);
  console.log("wrote lib/opal/parser/version.mjs from opal/corelib/version.mjs");
}
