#!/usr/bin/env node
// tasks/build-parser.mjs - run the five parser build steps in order:
// tasks/parser/assemble.mjs (assembles lib/opal/parser/parser.mjs from
// lib/opal/parser/parts/), then gen_convert.mjs (lib/opal/parser/
// convert.mjs) and gen_field_order.mjs (lib/opal/parser/field_order.mjs) -
// the latter two regenerate from Prism's config.yml, defaulting to the
// vendored lib/opal/parser/prism-2.1.0.config.yml - then gen_types.mjs
// (index.d.ts, nodes.d.ts, ast.d.ts, the TypeScript surface, also from
// config.yml) and copy_version.mjs (lib/opal/parser/version.mjs, the
// canonical Opal version the parser reports). Arguments pass through to all
// of them (--check verifies without writing; --config=<path> points the
// generators at another Prism version; assemble and copy_version ignore it):
//
//   node tasks/build-parser.mjs
//   node tasks/build-parser.mjs --check
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const tasks = ["assemble.mjs", "gen_convert.mjs", "gen_field_order.mjs", "gen_types.mjs", "copy_version.mjs"];
for (const task of tasks) {
  console.log(`== tasks/parser/${task}`);
  const r = spawnSync(process.execPath, [join(root, "tasks", "parser", task), ...args], { stdio: "inherit" });
  if (r.status !== 0) process.exit(r.status ?? 1);
}
