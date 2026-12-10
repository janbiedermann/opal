// textDocument/formatting (docs/LSP.md §9 P7; port of
// ../../features/formatting.rb): the configured formatter decides. The
// value "builtin" runs the built-in token-model layouter
// (features/formatter.mjs, VSFORMAT.md F1), which answers minimal
// whitespace TextEdits and honors the request's FormattingOptions
// (tabSize/insertSpaces, plus a non-standard lineWidth the server may
// override from initializationOptions.formatterWidth /
// OPAL_LSP_FORMAT_WIDTH, VSFORMAT.md G5). Any other value is an external
// formatter command
// (initializationOptions.formatter or OPAL_LSP_FORMATTER, a full shell
// command line like `st --baseline`), fed the document source on stdin,
// answering the formatted text on stdout as one whole-document edit. An
// absent formatter answers null - the client simply keeps the buffer
// (degrading silently, as the plan asks); a failing command does the same.
import { spawnSync } from "node:child_process";
import { perform as builtinFormat } from "./formatter.mjs";

export function perform(document, command, options) {
  if (command == null) return null;
  if (command === "builtin") return builtinFormat(document, options);
  let out;
  try {
    const r = spawnSync(String(command), {
      shell: true, input: String(document.source),
      encoding: "utf8", timeout: 10_000, maxBuffer: 33554432,
    });
    out = r.status === 0 && typeof r.stdout === "string" ? r.stdout : null;
  } catch {
    out = null;
  }
  if (out === null) return null;
  const [line, character] = document.parse().positionAt(document.source.length);
  return [{
    range: {
      start: { line: 0, character: 0 },
      end: { line, character },
    },
    newText: out,
  }];
}
