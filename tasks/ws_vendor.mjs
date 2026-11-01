// Regenerate the vendored ws library (stdlib/dependencies/ws).
//
// Fetches ws from npm in a scratch directory, bundles it with esbuild into
// one CommonJS file (the reference source ws.cjs) and generates
// ws_source.rb, the Ruby string constant the exe payloads embed (see the
// README there for why the library travels as a string: a browser page
// loads every embedded module eagerly, and ws is all node builtins).
//
// Run: node tasks/ws_vendor.mjs [version]
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const ROOT = process.cwd();
const OUT = join(ROOT, "stdlib", "dependencies", "ws");
const version = process.argv[2] || "8.22.1";
const scratch = join(ROOT, "tmp", "ws_vendor");

rmSync(scratch, { recursive: true, force: true });
mkdirSync(scratch, { recursive: true });
// the scratch dir must look like its own package: inside the repo, npm
// would walk up to the checkout's package.json and install nothing here
writeFileSync(join(scratch, "package.json"), '{"name":"ws_vendor_scratch","private":true}\n');
execFileSync("npm", ["install", "--silent", "--no-audit", "--no-fund", `ws@${version}`, "esbuild"], {
  cwd: scratch,
  stdio: "inherit",
});
execFileSync(
  "npx",
  [
    "esbuild", "--bundle", "--format=cjs", "--platform=node", "--target=node22",
    "--legal-comments=none", "--outfile=ws.cjs", "ws",
  ],
  { cwd: scratch, stdio: "inherit" }
);

const bundle = readFileSync(join(scratch, "ws.cjs"), "utf8");
const license = readFileSync(join(scratch, "node_modules", "ws", "LICENSE"), "utf8");
writeFileSync(join(OUT, "ws.cjs"), bundle);
writeFileSync(join(OUT, "LICENSE"), license);

const pkg = JSON.parse(readFileSync(join(scratch, "node_modules", "ws", "package.json"), "utf8"));
const header = [
  "# Generated file - the vendored ws library (see README.md next to this",
  "# file) as a Ruby string, embedded by the exe payloads and run at",
  "# server-listen time with new Function. NEVER EDIT: regenerate with",
  "#",
  "#     node tasks/ws_vendor.mjs",
  "#",
  "module Net",
  "  module HTTP",
  "    class Server",
  "      class Backend",
  `        # ws ${pkg.version} (${pkg.license}, LICENSE here), esbuild-bundled to one`,
  "        # CommonJS file; only the node-reachable server layer ever runs it.",
  `        WS_SOURCE = ${JSON.stringify(bundle)}`,
  "      end",
  "    end",
  "  end",
  "end",
  "",
].join("\n");
writeFileSync(join(OUT, "ws_source.rb"), header);
rmSync(scratch, { recursive: true, force: true });
console.log(`vendored ws ${pkg.version}: ws.cjs ${bundle.length} bytes, ws_source.rb ${header.length} bytes`);
