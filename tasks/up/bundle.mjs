// The JS bundle of the `up` command, shared by tasks/up.mjs (exe/up) and
// tasks/up_exe.mjs (exe/up.exe): the same shape as tasks/ruby/bundle.mjs -
// the full corelib (opal), opal/full, the thread shim, the RubyGems port
// and the parser/compiler (opal-parser) at boot, plus the server stack the
// command serves with (net/http/server and the rack handler, so the whole
// Net::HTTPServer/Rack surface and the linked ws package are already
// booted), and the whole stdlib as requirable modules, with
// lib/opal/exe/up.rb as the program: it compiles the app's config.ru in
// this process (RuntimeLoader) and hands the app to Rack::Handler::Up.
//
// The one deliberate difference: no trailing ::Kernel.exit. The server
// owns the process - an appended exit would answer every request's
// process a dead one. The command's own problem paths call exit in
// lib/opal/exe/up.rb.
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { gzipSync } from "node:zlib";
import { join } from "node:path";
import { Builder } from "../../lib/opal/compiler/builder/builder.mjs";
import { minifyJs } from "../../lib/opal/compiler/cli/minify.mjs";
import { ROOT } from "../testing/common.mjs";
import { compilerKey, treeRequireNames } from "../ruby/bundle.mjs";
import { collectSources } from "../bundle/payload.mjs";

export async function buildUpBundle() {
  // dynamic_require_severity: the app's `require`s inside config.ru are
  // runtime lookups through the loader, the warning would only be noise.
  const builder = new Builder({ compilerOptions: { dynamic_require_severity: "ignore" }, jsBundleUrl: true, warn: (msg) => process.stderr.write(msg + "\n") });
  // load: true puts them in the bundle's boot index, as the CLI does for
  // its requires, so they run before the program (see tasks/ruby/bundle.mjs
  // for why each boot entry is there).
  builder.build("opal", { requirable: true, load: true });
  builder.build("opal/full", { requirable: true, load: true });
  builder.build("thread", { requirable: true, load: true });
  // the loader the program installs calls Gem.try_activate for the gems a
  // config.ru requires beyond the bundle (rack foremost).
  builder.build("rubygems", { requirable: true, load: true });
  // the runtime compiler and loader live in the program file; the parser
  // and compiler they drive ship in opal-parser.
  builder.build("opal-parser", { requirable: true, load: true });
  // The server stack, booted: an up bundle is a server, so the evented
  // Net::HTTPServer (with the js_linker graph of the vendored ws package
  // it requires) and the Rack handler run before the program, exactly as
  // a CLI's own requires do. This is also what sets RACK_HANDLER=up and
  // registers the handler with a rack that loads later.
  builder.build("net/http/server", { requirable: true, load: true });
  builder.build("rack/handler/up", { requirable: true, load: true });
  // The asset middleware rides the boot too: an up bundle is a server
  // for Opal projects, and a config.ru's `use Opal::Assets` must answer
  // without a require (a require inside the Rack::Builder block would
  // compile to an async arrow the sync instance_eval never joins).
  builder.build("opal/assets", { requirable: true, load: true });
  // The HTML live-reload middleware too (it rides the Assets channel):
  // same rule, `use Opal::HtmlReload` with no require.
  builder.build("opal/html_reload", { requirable: true, load: true });
  // The whole stdlib, compiled and requirable but not loaded, exactly as
  // in tasks/ruby/bundle.mjs (see the reasoning there): the sweep dedups
  // on the raw require name, so the boot entries above stay as expanded.
  const bootNames = new Set(["thread", "opal-parser", "opal-builder", "rubygems", "opal", "opal/full", "net/http/server", "rack/handler/up", "opal/assets", "opal/html_reload"]);
  for (const name of treeRequireNames("stdlib")) {
    if (!bootNames.has(name)) builder.buildRequire(name);
  }
  builder.buildRequire("opal/base");
  builder.buildRequire("opal/mini");
  // What the program is, with no path in it (same constants as the other
  // exe bundles: SharedHelpers#program_path and friends answer paths
  // from these).
  builder.buildStr("OPAL_COMPILED_BUNDLE = true\n", "(opal-compiled-bundle)", { no_export: true });
  builder.buildStr("OPAL_PROGRAM = \"up\"\n", "(opal-program)", { no_export: true });
  builder.buildStr(`OPAL_COMPILER_KEY = ${JSON.stringify(compilerKey())}\n`, "(opal-compiler-key)", { no_export: true });
  builder.buildStr(readFileSync(join(ROOT, "lib", "opal", "exe", "up.rb"), "utf8"), "lib/opal/exe/up.rb");
  // No trailing ::Kernel.exit (exe/ruby's bundle has one): the listening
  // socket owns the process lifetime; lib/opal/exe/up.rb exits its own
  // problem paths.

  // The payload, so the command serves assets with no checkout beside it
  // (paths.mjs unpacks it into the cache directory once): opal/ and
  // stdlib/ are the Builder's side of Opal's load path - the runtime
  // Opal::Builder an Opal::Assets middleware drives reads the same .rb
  // files it reads in a checkout - and lib/opal/dependencies (terser,
  // with its package.json) is what cli/minify.mjs' createRequire seed
  // hits for the production-mode compression. Only that lib/ subtree
  // rides: the toolchain itself is linked into this bundle already.
  const sources = JSON.stringify(collectSources(ROOT, {
    dirs: ["opal", "stdlib", "lib/opal/dependencies"],
    npm: "lib/opal/dependencies",
  }));
  const sourcesKey = createHash("sha256").update(sources).digest("base64url").slice(0, 32);
  const stamps = [
    `globalThis.OPAL_PAYLOAD_SOURCES_KEY=${JSON.stringify(sourcesKey)};`,
    `globalThis.OPAL_PAYLOAD_SOURCES=${JSON.stringify(gzipSync(Buffer.from(sources, "utf8")).toString("base64"))};`,
  ].join("");

  // terser mangle-only: the compress pass doubles the build for ~5% of size
  return minifyJs(`${stamps}${builder}`, { mangle: true });
}
