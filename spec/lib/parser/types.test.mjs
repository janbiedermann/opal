// Gate G7 of PP.md: the generated TypeScript surface cannot silently drift from
// the grammar. nodes.d.ts is compared against the vendored prism config.yml
// (node count, node names, per-node field sets), ast.d.ts against ast.mjs, and
// the hand-written options.d.ts / token_type.d.ts against what their .mjs
// actually exports. A grammar bump that regenerates the config without
// regenerating the types - or regenerates types from another config - fails here.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { PKG } from "../../../tasks/parser/package.mjs";

const CONFIG = join(PKG, "prism-2.1.0.config.yml");

// The config's `nodes:` section: [{ name, fields: [name...] }] (the scan the
// generator uses, kept independent here so the gate re-derives the truth).
function configNodes(text) {
  const section = text.slice(text.search(/^nodes:$/m));
  const names = [...section.matchAll(/^  - name: (\w+)$/gm)];
  const nodes = [];
  for (let i = 0; i < names.length; i++) {
    const start = names[i].index;
    const end = i + 1 < names.length ? names[i + 1].index : section.length;
    const nodeSection = section.slice(start, end);
    const fields = [...nodeSection.matchAll(/^      - name: (\w+)\n/gm)].map((m) => m[1]);
    nodes.push({ name: names[i][1], fields });
  }
  return nodes;
}

// An emitted interface block: { name, typeTag, fields: [name...] }.
function dtsInterfaces(text) {
  const out = [];
  const blocks = text.matchAll(/export interface (\w+) extends PrismNodeBase \{\n([\s\S]*?)^\}/gm);
  for (const block of blocks) {
    const body = block[2];
    const typeTag = body.match(/^ {2}type: "(\w+)";$/m);
    const fields = [...body.matchAll(/^ {2}(\w+)\??: /gm)].map((m) => m[1]).filter((f) => f !== "type");
    out.push({ name: block[1], typeTag: typeTag && typeTag[1], fields });
  }
  return out;
}

const nodes = configNodes(readFileSync(CONFIG, "utf8"));
const nodesDts = readFileSync(join(PKG, "nodes.d.ts"), "utf8");
const interfaces = dtsInterfaces(nodesDts);

test("nodes.d.ts covers exactly the config's node types", () => {
  assert.ok(nodes.length >= 150, `the config scan found only ${nodes.length} nodes`);
  assert.deepEqual(
    interfaces.map((i) => i.name).sort(),
    nodes.map((n) => n.name).sort(),
    "the interface set must equal the config's node list",
  );
  assert.equal(interfaces.length, nodes.length);
});

test("every node interface carries its own type tag", () => {
  for (const iface of interfaces) {
    assert.equal(iface.typeTag, iface.name, `${iface.name} must have type: "${iface.name}"`);
  }
});

test("every node interface carries exactly the config's fields", () => {
  for (const node of nodes) {
    const iface = interfaces.find((i) => i.name === node.name);
    assert.ok(iface, `nodes.d.ts is missing ${node.name}`);
    assert.deepEqual(
      iface.fields, node.fields,
      `${node.name} fields drifted from config.yml (regenerate with npm run build-parser)`,
    );
  }
});

test("the PrismNode union names every node", () => {
  for (const node of nodes) {
    assert.match(nodesDts, new RegExp(`^\\s*(?:\\| )?${node.name};?$`, "m"), `${node.name} is not in PrismNode`);
  }
  assert.match(nodesDts, /export type PrismNodeType = PrismNode\["type"\];/);
});

test("ast.d.ts matches ast.mjs exactly", () => {
  // The generated .d.ts must carry every numeric constant with its value.
  const mjs = [...readFileSync(join(PKG, "ast.mjs"), "utf8")
    .matchAll(/^export const ([A-Z][A-Z0-9_]*) = (-?\d+);$/gm)].map((m) => `${m[1]}=${m[2]}`);
  const dts = [...readFileSync(join(PKG, "ast.d.ts"), "utf8")
    .matchAll(/^export const ([A-Z][A-Z0-9_]*): (-?\d+);$/gm)].map((m) => `${m[1]}=${m[2]}`);
  assert.ok(mjs.length >= 400, `the ast.mjs scan found only ${mjs.length} constants`);
  assert.deepEqual(dts.sort(), mjs.sort(), "ast.d.ts drifted from ast.mjs");
});

// The hand-maintained declarations must not fall behind the committed modules.
function moduleExports(file) {
  const text = readFileSync(join(PKG, file), "utf8");
  const names = [
    ...[...text.matchAll(/^export function (\w+)/gm)].map((m) => m[1]),
    ...[...text.matchAll(/^export const (\w+)/gm)].map((m) => m[1]),
  ];
  for (const list of [...text.matchAll(/^export \{([^}]*)\}/gm)].map((m) => m[1])) {
    for (const entry of list.split(",")) {
      const name = entry.trim().split(/\s+as\s+/).pop();
      if (/^\w+$/.test(name)) names.push(name);
    }
  }
  return names;
}

for (const [module, dts] of [["options.mjs", "options.d.ts"], ["token_type.mjs", "token_type.d.ts"]]) {
  test(`${dts} declares everything ${module} exports`, () => {
    const declared = readFileSync(join(PKG, dts), "utf8");
    for (const name of moduleExports(module)) {
      assert.ok(
        new RegExp(`export (function|const|interface|type) ${name}\\b`).test(declared),
        `${dts} does not declare ${name}`,
      );
    }
  });
}

test("index.d.ts declares the public API", () => {
  const dts = readFileSync(join(PKG, "index.d.ts"), "utf8");
  for (const name of ["parse", "parseWithMetadata", "lexWithMetadata", "getLastParseMs",
    "inspect", "envelopeOffsetsToBytes", "version", "pm_version", "pm_parser_init"]) {
    assert.match(dts, new RegExp(`export function ${name}[<(]`), `index.d.ts misses ${name}`);
  }
  // index.mjs's runtime exports: every named export the .mjs declares must be
  // typed (the low-level pm_* re-exports included).
  const runtime = moduleExports("index.mjs");
  for (const name of runtime) {
    assert.match(dts, new RegExp(`export function ${name}[<(]`), `index.d.ts misses ${name}`);
  }
});

// An optional tsc leg: TSC_BIN=<path to tsc> type-checks a consumer against
// the staged types (a resolution problem is invisible to the structural gates
// above). Skipped without it, like the rubocop lint is skipped without Ruby.
const tscBin = process.env.TSC_BIN;
test("a typed consumer compiles (TSC_BIN)", { skip: !tscBin ? "TSC_BIN is not set" : false, timeout: 120_000 }, async (t) => {
  const { spawnSync } = await import("node:child_process");
  const { mkdtempSync, writeFileSync } = await import("node:fs");
  const { tmpdir } = await import("node:os");
  const { stage } = await import("../../../tasks/parser/package.mjs");
  const consumer = mkdtempSync(join(tmpdir(), "opal-parser-typed-"));
  try {
    stage(join(consumer, "node_modules", "@opal", "parser"));
    writeFileSync(join(consumer, "package.json"), JSON.stringify({ name: "typed-consumer", type: "module" }));
    writeFileSync(join(consumer, "consumer.ts"), `
import { parse, parseWithMetadata, lexWithMetadata, envelopeOffsetsToBytes } from "@opal/parser";
import type { PrismNode, ProgramNode } from "@opal/parser";
import { pm_options_version_set, PM_OPTIONS_VERSION_CRUBY_3_3 } from "@opal/parser/options";
import { PM_TOKEN_PLUS } from "@opal/parser/ast";
import { pm_token_type_name } from "@opal/parser/token_type";

const result = parse("if x = 1\\nend\\n");
const program: ProgramNode = result.value;
const envelope = parseWithMetadata("x = 1\\n", { line: 2, version: PM_OPTIONS_VERSION_CRUBY_3_3 }, true);
const tokenType: string = envelope.tokens[0].type;
const lexState: number = lexWithMetadata("1 + 2").tokens[0].lex_state;
const tokenName: string = pm_token_type_name(PM_TOKEN_PLUS);
const opts = {};
const grammarOk: boolean = pm_options_version_set(opts, "3.3", 3);
envelopeOffsetsToBytes(envelope, "x = 1\\n");
let anyNode: PrismNode = result.value.statements.body[0];

// @ts-expect-error parse() takes a string, not a number
parse(42);
void [program, tokenType, lexState, tokenName, grammarOk, anyNode];
`);
    for (const moduleResolution of ["bundler", "nodenext"]) {
      const run = spawnSync(tscBin, ["--noEmit", "--strict", "--moduleResolution", moduleResolution,
        "--module", moduleResolution === "nodenext" ? "nodenext" : "esnext",
        "--target", "es2022", "--skipLibCheck", "false", join(consumer, "consumer.ts")],
      { encoding: "utf8" });
      if (run.status !== 0) t.assert.fail(`tsc (${moduleResolution}):\n${run.stdout}${run.stderr}`);
    }
  } finally {
    const { rmSync } = await import("node:fs");
    rmSync(consumer, { recursive: true, force: true });
  }
});
