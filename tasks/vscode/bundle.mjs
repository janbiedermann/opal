// The opal DAP adapter bundle (VSDEBUG.md §11 M-B.0): the plain-JS ESM
// tree vscode/adapter/ inlined into one ESM program by the builder's
// js_linker, then mangle-only terser - the same shape as the lsp bundle.
// Its only toolchain dependency is the compiler's source-map VLQ reader;
// everything else is Node built-ins and the global WebSocket. One
// relocatable file: no checkout path is baked (the adapter spec pins it).
import { link } from "../../lib/opal/compiler/builder/js_linker.mjs";
import { minifyJs } from "../../lib/opal/compiler/cli/minify.mjs";
import { ROOT } from "../testing/common.mjs";
import { join } from "node:path";

export async function buildAdapterBundle() {
  const entry = join(ROOT, "vscode", "adapter", "main.mjs");
  const script = link(entry, { root: ROOT });
  return minifyJs(script, { mangle: true });
}
