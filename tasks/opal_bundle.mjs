#!/usr/bin/env node
// Builds the packaged compile command into exe/opal-bundle (or OUT): one
// relocatable Node.js program that compiles Ruby to JavaScript with no
// checkout beside it - the compiler CLI plus the Opal sources it embeds.
// exe/opal is the development launcher of the same CLI: a 20-line script that
// imports the tree, so it only works inside a checkout. See
// tasks/opal_bundle/bundle.mjs for the bundle's contents.
import { writeFileSync, chmodSync, mkdirSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { ROOT } from "./testing/common.mjs";
import { buildCompileBundle } from "./opal_bundle/bundle.mjs";

const out = join(ROOT, process.env.OUT || "exe/opal-bundle");
mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, `#!/usr/bin/env node\n${await buildCompileBundle()}`);
chmodSync(out, 0o755);
console.log(`built ${out} (${(statSync(out).size / 1024 / 1024).toFixed(2)} MB)`);
