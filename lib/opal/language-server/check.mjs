// Batch mode: run the parse gate and the x-string JavaScript gate over a
// tree and answer a process exit status - CI's way to ask "does everything
// here parse under Opal, and is every %x{} body valid JavaScript?" with no
// protocol involved (LSP.md §6; port of ../check.rb).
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

export function run(dir) {
  const files = rubyFiles(dir);
  let errors = 0;
  let warnings = 0;

  for (const file of files) {
    const document = new Document({ uri: file, source: readFileSync(file, "utf8") });
    // The x-string gate answers [] when the file does not parse, so a broken
    // file is still reported once, by the parse gate.
    const diagnostics = document.diagnostics.concat(xstringDiagnostics(document));
    for (const diagnostic of diagnostics) {
      const severity = diagnostic.severity;
      if (severity === 1) errors++;
      if (severity === 2) warnings++;
      const start = diagnostic.range.start;
      // human output is 1-based, LSP positions are 0-based;
      // process.stdout.write, not console.log: terser drops console.*
      // out of the exe bundle.
      process.stdout.write(`${file}:${start.line + 1}:${start.character + 1}: ` +
        `${SEVERITIES[severity]}: ${diagnostic.message} [${diagnostic.code}]\n`);
    }
  }

  process.stdout.write(`opal-lsp: ${files.length} files, ${errors} errors, ${warnings} warnings\n`);
  return errors === 0 ? 0 : 1;
}
