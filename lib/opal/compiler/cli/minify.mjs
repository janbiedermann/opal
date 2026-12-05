// Minification of compiled JavaScript with terser, the --minify/--mangle
// options of the CLI. terser is bundled in lib/opal/dependencies/node_modules
// (like chrome-remote-interface for the browser runners), not the root one.
import { createRequire } from "node:module";
import { join } from "node:path";
import { OPAL_ROOT, compilerHome } from "../paths.mjs";

// The seed paths terser is required from, in order: the checkout (or unpacked
// payload) this process loads Opal from, the program's own directory (an npm
// project carries its own terser), and the import-based root - which inside a
// bundle names the machine that built it, so it is tried last and answers
// nothing there.
function loadTerser() {
  const home = compilerHome();
  const seeds = [];
  if (home) seeds.push(join(home, "lib", "opal", "dependencies", "index.mjs"));
  seeds.push(join(process.cwd(), "__opal_cli__.js"), join(OPAL_ROOT, "lib", "opal", "dependencies", "index.mjs"));
  for (const seed of seeds) {
    try {
      const terser = createRequire(seed)("terser");
      if (typeof terser?.minify === "function") return terser;
    } catch {
      // this seed reaches no terser: the next one
    }
  }
  throw new Error("minifying needs terser, which this Opal does not carry: it lives in "
    + "lib/opal/dependencies/node_modules of a checkout (run without --minify/--mangle, "
    + "or install terser where the program is compiled)");
}

let terser;

// Returns the minified code; {minify} compresses, {mangle} mangles names.
export async function minifyJs(code, { minify = false, mangle = false } = {}) {
  if (!minify && !mangle) return code;
  const result = await (terser ||= loadTerser()).minify(code, { compress: minify, mangle: mangle });
  if (result.error) throw result.error;
  return result.code;
}
