// tasks/parser/check_readme.mjs — gate G6 of PP.md: run every ```js block of
// the package README against the *packed* package, so the documentation cannot
// rot. A block marked ```js expect-fail must fail (it documents a throw).
//
// The blocks are written to a throwaway consumer project (its own package.json,
// and node_modules/@opal/parser holding a copy of the staged package) and run
// with plain node — the same resolution a real `npm install` gives, so a block
// importing "@opal/parser" resolves exactly as a consumer's would.
//
// Usage: node tasks/parser/check_readme.mjs [--readme=<path>] [--staged=<dir>]

import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
export const README = join(ROOT, "lib", "opal", "parser", "npm", "README.md");
export const STAGED = join(ROOT, "tmp", "parser-package", "pkg");

// Fenced blocks whose info string is `js` (run, must pass) or
// `js expect-fail` (run, must fail).
const BLOCK_RE = /^```js( expect-fail)?\r?\n([\s\S]*?)^```$/gm;

export function readmeBlocks(text) {
  const blocks = [];
  for (const match of text.matchAll(BLOCK_RE)) {
    blocks.push({ expectFail: match[1] !== undefined, code: match[2] });
  }
  return blocks;
}

/**
 * Run every README block against `staged` (the staged package). Returns
 * { total, passed, failures: [{ number, expectFail, detail }] }.
 */
export function checkReadme({ readme = README, staged = STAGED } = {}) {
  if (!existsSync(join(staged, "package.json"))) {
    throw new Error(`the staged package is not built: ${staged} (run npm run parser-pack)`);
  }
  const blocks = readmeBlocks(readFileSync(readme, "utf8"));
  if (blocks.length === 0) throw new Error(`no \`\`\`js blocks found in ${readme}`);

  // A consumer project: package.json of its own (npm/node never walk past it),
  // and the staged package sitting in its node_modules.
  const consumer = mkdtempSync(join(tmpdir(), "opal-parser-readme-"));
  try {
    writeFileSync(
      join(consumer, "package.json"),
      `${JSON.stringify({ name: "opal-parser-readme-check", private: true, type: "module" }, null, 2)}\n`,
    );
    const installed = join(consumer, "node_modules", "@opal", "parser");
    mkdirSync(dirname(installed), { recursive: true });
    cpSync(staged, installed, { recursive: true });

    const failures = [];
    let passed = 0;
    for (let i = 0; i < blocks.length; i++) {
      const block = blocks[i];
      const file = join(consumer, `readme-block-${String(i + 1).padStart(2, "0")}.mjs`);
      writeFileSync(file, block.code);
      const run = spawnSync(process.execPath, [file], { cwd: consumer, encoding: "utf8" });
      const failed = run.status !== 0;
      if (failed === block.expectFail) {
        passed++;
      } else {
        const detail = block.expectFail
          ? "expected this block to fail (js expect-fail), but it passed"
          : (run.stderr || `exit status ${run.status}`).trim().split("\n").slice(0, 20).join("\n");
        failures.push({ number: i + 1, expectFail: block.expectFail, detail });
      }
    }
    return { total: blocks.length, passed, failures };
  } finally {
    rmSync(consumer, { recursive: true, force: true });
  }
}

function main() {
  const args = process.argv.slice(2);
  const argOf = (name) => {
    const found = args.find((a) => a.startsWith(`--${name}=`));
    return found && resolve(found.slice(name.length + 3));
  };
  const result = checkReadme({ readme: argOf("readme") ?? README, staged: argOf("staged") ?? STAGED });
  for (const failure of result.failures) {
    process.stderr.write(
      `opal: README block ${failure.number}${failure.expectFail ? " (expect-fail)" : ""}: ${failure.detail}\n`,
    );
  }
  if (result.failures.length > 0) {
    process.stderr.write(`opal: README check FAILED (${result.passed}/${result.total} blocks)\n`);
    process.exitCode = 1;
    return;
  }
  console.log(`opal: README ${result.total} blocks all run against the staged package`);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
