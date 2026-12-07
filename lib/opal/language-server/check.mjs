// Batch mode: run the parse gate and the x-string JavaScript gate over a
// tree and answer a process exit status - CI's way to ask "does everything
// here parse under Opal, and is every %x{} body valid JavaScript?" with no
// protocol involved (docs/LSP.md §6; port of ../check.rb).
// Named imports only (the linked exe bundle has no default for builtins).
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { Document } from "./document.mjs";
import { xstringDiagnostics } from "./features/xstring_lint.mjs";

const SEVERITIES = { 1: "error", 2: "warning", 3: "information", 4: "hint" };

function rubyFiles(dir) {
  // Dir.glob(File.join(dir, "**", "*.rb")).sort: recursive, *.rb only, and
  // glob does not descend into dot-directories or match dotfiles.
  const found = [];
  const walk = (current) => {
    let entries;
    try {
      entries = readdirSync(current, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      if (entry.name.startsWith(".")) continue;
      const full = join(current, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith(".rb")) found.push(full);
    }
  };
  walk(dir);
  found.sort();
  return found;
}

// Every .rb under dir with its parse-gate and x-string diagnostics, files in
// the same sorted order the human output uses. Diagnostics keep their LSP
// shape (0-based positions, numeric severities, source, code).
export function collect(dir) {
  const files = rubyFiles(dir);
  const out = [];
  for (const file of files) {
    const document = new Document({ uri: file, source: readFileSync(file, "utf8") });
    // The x-string gate answers [] when the file does not parse, so a broken
    // file is still reported once, by the parse gate.
    const diagnostics = document.diagnostics.concat(xstringDiagnostics(document));
    out.push({ path: file, diagnostics });
  }
  return out;
}

export function run(dir, { json = false } = {}) {
  const files = collect(dir);
  let errors = 0;
  let warnings = 0;
  for (const { diagnostics } of files) {
    for (const diagnostic of diagnostics) {
      if (diagnostic.severity === 1) errors++;
      if (diagnostic.severity === 2) warnings++;
    }
  }

  if (json) {
    // The editor contract (VS CODE.md §6 S3): one JSON document, LSP-shaped
    // diagnostics, no human text to parse. One trailing newline, nothing else.
    process.stdout.write(`${JSON.stringify({
      files,
      summary: { files: files.length, errors, warnings },
    })}\n`);
    return errors === 0 ? 0 : 1;
  }

  for (const { path, diagnostics } of files) {
    for (const diagnostic of diagnostics) {
      const start = diagnostic.range.start;
      // human output is 1-based, LSP positions are 0-based;
      // process.stdout.write, not console.log: terser drops console.*
      // out of the exe bundle.
      process.stdout.write(`${path}:${start.line + 1}:${start.character + 1}: ` +
        `${SEVERITIES[diagnostic.severity]}: ${diagnostic.message} [${diagnostic.code}]\n`);
    }
  }

  process.stdout.write(`opal-lsp: ${files.length} files, ${errors} errors, ${warnings} warnings\n`);
  return errors === 0 ? 0 : 1;
}
