#!/usr/bin/env node
// Builds exe/up.exe (or OUT): the `up` command as a Node.js single
// executable application, the way `opal --compile-to-exe node` does. The
// executable embeds a copy of the Node.js that made it, and the re-run under
// the SEA-capable Node.js is the shared half of tasks/sea_exe.mjs.
import { buildSeaExecutable } from "./sea_exe.mjs";
import { buildUpBundle } from "./up/bundle.mjs";

process.exitCode = await buildSeaExecutable({
  bundle: buildUpBundle,
  task: new URL(import.meta.url).pathname,
  envFlag: "OPAL_UP_EXE_NODE",
  out: "exe/up.exe",
});
