// The pure half of the T0 commands (VS CODE.md §5/§7 M3): what the server's
// custom requests become in the editor, and how `--check --json` (S3) becomes
// diagnostics. The vscode API stays in extension.js - the request results
// come in as plain data and the answers go out as plain data, which is what
// lets node --test pin every decision here.
"use strict";

// `Opal: Show Syntax Tree`. opalLsp/showSyntaxTree answers the Prism AST and
// the parse errors as JSON *strings* (raw compiler data - features/
// syntax_tree.mjs). The editor document is one pretty-printed JSON object:
// the errors ride first, and only when the parse has any, because an
// unparseable file's tree is mostly ErrorRecoveryNode noise.
function syntaxTreeDocument(ast, errors) {
  const parsed = { ast: JSON.parse(ast) };
  const parseErrors = JSON.parse(errors);
  if (parseErrors.length) {
    return { content: JSON.stringify({ errors: parseErrors, ast: parsed.ast }, null, 2), language: "json" };
  }
  return { content: JSON.stringify(parsed, null, 2), language: "json" };
}

// `Opal: Compile to JavaScript`. opalLsp/compileToJs answers {code} or
// {error: {message}} (features/compile_to_js.mjs) - the same compiler the
// compile-gate diagnostic runs.
function compileToJsDocument(answer) {
  if (answer && typeof answer.code === "string") {
    return { kind: "code", content: answer.code, language: "javascript" };
  }
  if (answer && answer.error && typeof answer.error.message === "string") {
    return { kind: "error", message: answer.error.message };
  }
  return { kind: "error", message: "the language server answered no JavaScript and no error" };
}

// `Opal: Lint Workspace`: the argv for one headless gate run over a folder
// (the vendored bundle, the same parse + x-string gate as the editor).
function lintCheckArgs(bundle, dir) {
  return [bundle, "--check", dir, "--json"];
}

// The --check --json contract (check.mjs, pinned in lsp_cli.test.mjs): one
// JSON document with a files array and a summary. Anything else (a crashed
// bundle printing a stack to stdout, say) is reported, not half-parsed.
function parseLintPayload(text) {
  let payload;
  try {
    payload = JSON.parse(text);
  } catch (e) {
    throw new Error(`the workspace lint answered no JSON: ${e.message}`);
  }
  if (!payload || !Array.isArray(payload.files) || typeof payload.summary !== "object" || payload.summary === null) {
    throw new Error("the workspace lint answered an unexpected JSON shape");
  }
  return payload;
}

// One entry per file for vscode.languages.DiagnosticCollection#set: empty
// arrays included, so a re-lint clears files that became clean.
function lintEntries(payload, toUri) {
  return payload.files.map((file) => [toUri(file.path), file.diagnostics]);
}

function lintSummaryText(summary) {
  return `Opal lint: ${summary.files} files, ${summary.errors} errors, ${summary.warnings} warnings`;
}

// The Run/Compile/Debug commands hand the toolchain a PATH, so the active
// document must be a saved file. `isUntitled` is a TextDocument PROPERTY, not
// a method (calling it as one throws a TypeError inside the command - the
// shape this pins), and an untitled/non-file uri has no path to build.
function unsavedDocument(doc) {
  return Boolean(doc && (doc.isUntitled || (doc.uri && doc.uri.scheme) !== "file"));
}

module.exports = { syntaxTreeDocument, compileToJsDocument, lintCheckArgs, parseLintPayload, lintEntries, lintSummaryText, unsavedDocument };
