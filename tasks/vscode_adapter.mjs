#!/usr/bin/env node
// Builds the opal DAP adapter (vscode/adapter/) into
// vscode/vendor/opal-dap.mjs (or OUT). npm run build-vscode assembles it as
// part of the payload; this task is the standalone entry for iteration.
import { writeFileSync, mkdirSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { ROOT } from "./testing/common.mjs";
import { buildAdapterBundle } from "./vscode/bundle.mjs";

const out = join(ROOT, process.env.OUT || "vscode/vendor/opal-dap.mjs");
mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, `#!/usr/bin/env node\n${await buildAdapterBundle()}`);
console.log(`built ${out} (${(statSync(out).size / 1024).toFixed(0)} kB)`);
