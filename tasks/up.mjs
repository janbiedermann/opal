#!/usr/bin/env node
// Builds the `up` command (lib/opal/exe/up.rb) into exe/up (or OUT): a
// standalone Node.js program that serves a Rack application on the
// Net::HTTPServer stack. See tasks/up/bundle.mjs for the bundle's
// contents and the missing trailing exit that keeps the server up.
import { writeFileSync, chmodSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { ROOT } from "./testing/common.mjs";
import { buildUpBundle } from "./up/bundle.mjs";

const out = join(ROOT, process.env.OUT || "exe/up");
mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, `#!/usr/bin/env node\n${await buildUpBundle()}`);
chmodSync(out, 0o755);
console.log(`built ${out}`);
