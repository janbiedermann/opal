#!/usr/bin/env node
// The half the single-file executable tasks share (tasks/ruby_exe.mjs and
// the other *_exe tasks). The engine that runs the task builds the binary
// for its own engine: under Bun, `bun build --compile` embeds the running
// Bun and needs no further ceremony; under Node's --build-sea needs a
// Node.js built with the SEA fuse, and many distributions build Node.js
// without one, so the task re-runs itself under a SEA-capable Node.js (an
// official build that has the fuse), whose own binary is the one the
// executable then embeds. Finding that Node.js - OPAL_SEA_NODE, nvm, a
// previous download, or an offered official download - is the compiler-side
// machinery in lib/opal/compiler/cli/node_download.mjs, shared with
// `opal --compile-to-exe node`.
import { spawnSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { ROOT } from "./testing/common.mjs";
import { compileExe, seaUnsupported } from "../lib/opal/compiler/cli/exe_compiler.mjs";
import { bunForExe } from "../lib/opal/compiler/cli/bun_download.mjs";
import { seaNode } from "../lib/opal/compiler/cli/node_download.mjs";

// Answers the exit status. BUNDLE answers the program's JavaScript; TASK is
// the module to re-run under the SEA-capable Node.js, ENV_FLAG the variable
// telling it that it already runs under one, and OUT the path of the
// executable, relative to the repository (OUT of its own environment wins).
export async function buildSeaExecutable({ bundle, task, envFlag, out: defaultOut }) {
  const out = join(ROOT, process.env.OUT || defaultOut);

  if (process.versions.bun) {
    // (the one-step compile: bun embeds itself, no fuse to find and no
    // re-run; the resulting executable hosts its programs on Bun, and so
    // drill in it defaults to the bun runner. Without a reachable Bun the
    // official release download is offered, as for the SEA path's Node.js)
    const bunExe = await bunForExe();
    if (!bunExe) return 69; // EX_UNAVAILABLE
    writeFileSync(out, await bundle());
    return compileExe("bun", out, (s) => process.stdout.write(s), { bunExe });
  }

  if (process.env[envFlag]) {
    // (under the SEA-capable Node.js: its own binary is the one embedded in
    // the executable, so the fuse check can't fail here)
    const unsupported = seaUnsupported();
    if (unsupported) {
      process.stderr.write(unsupported + "\n");
      return 69; // EX_UNAVAILABLE, as the CLI does
    }
    writeFileSync(out, await bundle());
    return compileExe("node", out, (s) => process.stdout.write(s));
  }

  // The bundle is written by *this* process; the re-run rebuilds it under
  // the other Node.js (the blob and the embedded binary must match, so the
  // compile itself cannot be split across the two).
  const node = await seaNode();
  if (!node) {
    process.stderr.write("opal: no Node.js with the single-executable-application fuse was found\n");
    return 69;
  }
  if (node === process.execPath) {
    writeFileSync(out, await bundle());
    return compileExe("node", out, (s) => process.stdout.write(s));
  }
  const run = spawnSync(node, [task], { stdio: "inherit", env: { ...process.env, [envFlag]: "1" } });
  return run.status === null ? 1 : run.status;
}
