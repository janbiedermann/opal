// The installed package, not the working tree (PP.md P2). The parser's own
// suite imports lib/opal/parser/*.mjs by path, so it stays green for an install
// that misses a module, resolves a subpath wrongly, or loses the CLI. This test
// packs the tarball, installs it into a throwaway project, and runs the public
// API through bare specifiers - what a consumer actually types.

import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { spawnSync } from "node:child_process";

import { NPM, npmVersionFromOpal, pack } from "../../../tasks/parser/package.mjs";
import { OPAL_VERSION } from "../../../opal/corelib/version.mjs";

function run(args, cwd) {
  return spawnSync(args[0], args.slice(1), { cwd, encoding: "utf-8" });
}

// 1. The tarball, built from this tree by the pack task.
const tgz = pack();

// 2. A consumer project. Its own package.json matters: npm would otherwise walk
// up the directory tree and install into whatever project contains the tmpdir.
const project = mkdtempSync(join(tmpdir(), "opal-parser-consumer-"));
writeFileSync(join(project, "package.json"), JSON.stringify({
  name: "opal-parser-consumer", private: true, type: "module",
}));
const installed = run(["npm", "install", "--no-audit", "--no-fund", tgz], project);
if (installed.status !== 0) throw new Error(`npm install failed: ${installed.stdout}${installed.stderr}`);

// 3. The contract, run from inside that project.
const contract = `
import assert from "node:assert/strict";
import {
  parse, parseWithMetadata, lexWithMetadata, getLastParseMs, inspect,
  envelopeOffsetsToBytes, version,
} from "@opal/parser";
import { pm_options_line_set, pm_options_scopes_init, pm_options_scope_get,
  pm_options_scope_init } from "@opal/parser/options";
import { PM_TOKEN_PLUS } from "@opal/parser/ast";
import { pm_token_type_human, pm_token_type_name } from "@opal/parser/token_type";
import { pm_char_is_whitespace } from "@opal/parser/util/pm_char";
import { parse as bundleParse, inspect as bundleInspect } from "@opal/parser/esm";

// parse(): the tree, and the source back out of it by slicing.
const code = "def greet(name)\\n  \\"hi \\" + name\\nend\\n";
const result = parse(code);
assert.deepEqual(result.errors, []);
assert.equal(result.value.type, "ProgramNode");
assert.equal(result.value.statements.body[0].type, "DefNode");
assert.equal(code.slice(result.value.statements.body[0].name_loc.start,
                        result.value.statements.body[0].name_loc.end), "greet");

// parseWithMetadata(): the envelope a language tool consumes.
const src = "# frozen_string_literal: true\\nx = 1\\n__END__\\nthe data\\n";
const env = parseWithMetadata(src, null, true);
assert.deepEqual(env.offsets, [0, 30, 36, 44, 53], "the line table");
assert.equal(env.magic_comments[0].key, "frozen_string_literal");
assert.equal(env.magic_comments[0].value, "true");
assert.equal(env.ast.statements.body[0].type, "LocalVariableWriteNode");
assert.deepEqual([env.data_loc.start, env.data_loc.end], [36, 53], "__END__ data");
assert.ok(env.tokens.length > 0, "wantTokens");

// lexWithMetadata(): tokens, and the constants the envelope names. Tokens
// carry the name; ast.mjs carries the number pm_token_type_name maps.
const { tokens } = lexWithMetadata("1 + 2");
assert.deepEqual(tokens.map((t) => t.type),
  ["PM_TOKEN_INTEGER", "PM_TOKEN_PLUS", "PM_TOKEN_INTEGER", "PM_TOKEN_EOF"]);
assert.equal("PM_TOKEN_" + pm_token_type_name(PM_TOKEN_PLUS), tokens[1].type,
  "ast.mjs's number, token_type's name, the envelope's type string");
assert.equal(pm_token_type_human(PM_TOKEN_PLUS), "'+'", "the human form prism gives operators");

// options: the POJO the setters fill, and what a scope changes.
const options = {};
pm_options_line_set(options, 10);
assert.equal(parseWithMetadata("x = 1", options).start_line, 10);
pm_options_scopes_init(options, 1);
pm_options_scope_init(pm_options_scope_get(options, 0), 1);
options.scopes[0].locals[0] = "foo";
assert.equal(parse("foo").value.statements.body[0].type, "CallNode", "no scope: a call");
assert.equal(parseWithMetadata("foo", options).ast.statements.body[0].type,
  "LocalVariableReadNode", "with foo in scope: a local read");

// The result helpers.
assert.equal(typeof version(), "string");
assert.ok(inspect("puts 1").includes("ProgramNode"));
const last = getLastParseMs();
assert.ok(typeof last === "number" && last >= 0, "getLastParseMs after a parse");

// Locations are UTF-16 code units, so slice is exact; UTF-8 bytes on request.
const emoji = "\\ud83d\\ude01 = 1\\n";
const wide = parseWithMetadata(emoji).ast.statements.body[0].name_loc;
assert.deepEqual([wide.start, wide.end], [0, 2], "UTF-16 code units");
const asBytes = JSON.parse(JSON.stringify(parseWithMetadata(emoji)));
envelopeOffsetsToBytes(asBytes, emoji);
assert.deepEqual([asBytes.ast.statements.body[0].name_loc.start,
  asBytes.ast.statements.body[0].name_loc.end], [0, 4], "the same node in UTF-8 bytes");

// Error recovery: a partial tree plus a structured error, never a throw.
const broken = parse("def x(");
assert.ok(broken.value !== null, "a tree to work with");
assert.equal(broken.errors[0].type, "def_params_term_paren");
assert.equal(broken.errors[0].level, "syntax");

// A deeper module still resolves through the package.
assert.ok(pm_char_is_whitespace(0x20));

// @opal/parser/esm: the single-file CDN build, resolved through the exports
// map from the installed package. It must answer exactly what the modules do.
assert.equal(bundleInspect(code), inspect(code), "the bundle answers the same tree as the modules");
assert.equal(bundleParse(code).value.statements.body[0].type, "DefNode");
assert.equal(bundleParse("def x(").errors[0].type, "def_params_term_paren", "recovery in the bundle too");

console.log(JSON.stringify({ ok: true, version: version(), package: PKG_VERSION }));
`.replace("PKG_VERSION", JSON.stringify(JSON.parse(readFileSync(join(NPM, "package.json"), "utf-8")).version));
writeFileSync(join(project, "contract.mjs"), contract);

const contractRun = run(["node", "contract.mjs"], project);

test("the installed package answers its public API", () => {
  assert.equal(contractRun.status, 0, `contract failed:\n${contractRun.stderr}`);
  const report = JSON.parse(contractRun.stdout.trim().split("\n").pop());
  assert.equal(report.ok, true);
  // version() answers the canonical Opal version; the manifest names the same
  // release in npm's syntax (a dev line publishes as a pre-release).
  assert.equal(report.version, OPAL_VERSION, "the installed parser reports the checkout's version");
  assert.equal(report.package, npmVersionFromOpal(report.version),
    "the package version is the Opal version, in npm syntax");
});

test("the installed bin prints the parse envelope", () => {
  const bin = join(project, "node_modules", ".bin", "opal-parse");
  const parsed = run([bin, "-e", "puts 1"], project);
  assert.equal(parsed.status, 0, parsed.stderr);
  const envelope = JSON.parse(parsed.stdout);
  assert.equal(envelope.ast.statements.body[0].type, "CallNode");
  assert.deepEqual(envelope.errors, []);

  const lexed = run([bin, "--lex", "-e", "1 + 2"], project);
  assert.equal(lexed.status, 0, lexed.stderr);
  assert.equal(JSON.parse(lexed.stdout).tokens.length, 4);

  // The usage line names the invoked command, not exe/potch.
  const usage = run([bin, "--nope"], project);
  assert.equal(usage.status, 2);
  assert.match(usage.stderr, /usage: opal-parse /);
});

test("the package installs no dependencies", () => {
  // Zero runtime deps is the package's claim; an accidental dep is a consumer's
  // install-size surprise.
  const manifest = JSON.parse(readFileSync(join(NPM, "package.json"), "utf-8"));
  assert.equal(manifest.dependencies, undefined);
  assert.equal(manifest.peerDependencies, undefined);
  const lock = JSON.parse(readFileSync(join(project, "package-lock.json"), "utf-8"));
  const packages = Object.keys(lock.packages ?? {}).filter((name) => name !== "");
  assert.deepEqual(packages, ["node_modules/@opal/parser"]);
});

test("the consumer project lives in a throwaway directory", () => {
  // Guards the setup above: an install that walked up into the repo would leave
  // node_modules/@opal/parser in the checkout and poison every later suite.
  assert.ok(dirname(project).startsWith(tmpdir()), project);
});
