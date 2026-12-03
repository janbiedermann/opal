// The T0 command decisions (client/features.js) and the opalHome probe
// (client/state.js#detectOpalHome): the syntax-tree document shape, the
// compile answer split, the lint argv/payload contract, and checkout
// detection. Pure modules, so node --test drives them without an editor.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { join } from "node:path";

const require = createRequire(import.meta.url);
const {
  syntaxTreeDocument, compileToJsDocument, lintCheckArgs, parseLintPayload, lintEntries, lintSummaryText, unsavedDocument,
} = require("../client/features.js");
const { detectOpalHome } = require("../client/state.js");

describe("the syntax tree document", () => {
  test("a clean parse answers just the tree", () => {
    const doc = syntaxTreeDocument(JSON.stringify({ type: "program" }), "[]");
    assert.equal(doc.language, "json");
    assert.deepEqual(JSON.parse(doc.content), { ast: { type: "program" } });
    assert.ok(!doc.content.includes("errors"));
  });

  test("parse errors ride first", () => {
    const doc = syntaxTreeDocument(JSON.stringify({ type: "program" }), JSON.stringify([{ message: "boom" }]));
    const parsed = JSON.parse(doc.content);
    assert.deepEqual(Object.keys(parsed), ["errors", "ast"]);
    assert.deepEqual(parsed.errors, [{ message: "boom" }]);
  });
});

describe("the compile answer", () => {
  test("code opens as JavaScript", () => {
    assert.deepEqual(compileToJsDocument({ code: "var x = 1;" }),
      { kind: "code", content: "var x = 1;", language: "javascript" });
  });

  test("a compiler error is shown, not opened", () => {
    assert.deepEqual(compileToJsDocument({ error: { message: "unexpected end-of-input" } }),
      { kind: "error", message: "unexpected end-of-input" });
  });

  test("an answer with neither is an error", () => {
    assert.equal(compileToJsDocument({}).kind, "error");
    assert.equal(compileToJsDocument(null).kind, "error");
  });
});

describe("the workspace lint (S3)", () => {
  test("the argv names the JSON form", () => {
    assert.deepEqual(lintCheckArgs("/ext/vendor/opal-lsp.mjs", "/ws"),
      ["/ext/vendor/opal-lsp.mjs", "--check", "/ws", "--json"]);
  });

  test("the payload passes through, and shapes are enforced", () => {
    const payload = { files: [{ path: "/a.rb", diagnostics: [] }], summary: { files: 1, errors: 0, warnings: 0 } };
    assert.deepEqual(parseLintPayload(JSON.stringify(payload)), payload);
    assert.throws(() => parseLintPayload("node: internal error"), /no JSON/);
    assert.throws(() => parseLintPayload(JSON.stringify({ files: [] })), /shape/);
  });

  test("every scanned file gets an entry, so clean files clear", () => {
    const entries = lintEntries({ files: [{ path: "/a.rb", diagnostics: [] }, { path: "/b.rb", diagnostics: [{ message: "m" }] }] },
      (p) => `uri:${p}`);
    assert.deepEqual(entries, [["uri:/a.rb", []], ["uri:/b.rb", [{ message: "m" }]]]);
  });

  test("the summary line counts", () => {
    assert.equal(lintSummaryText({ files: 7, errors: 2, warnings: 1 }), "Opal lint: 7 files, 2 errors, 1 warnings");
  });
});

describe("opalHome auto-detection", () => {
  const checkoutMarkers = (p) => p === "/ws/opal/corelib" || p === "/ws/lib/opal/language-server";
  test("an Opal checkout folder is found by its two marker trees", () => {
    assert.equal(detectOpalHome(["/plain", "/ws"], checkoutMarkers), "/ws");
  });
  test("anything else answers empty (the setting then stays the only source)", () => {
    assert.equal(detectOpalHome(["/plain"], () => false), "");
    assert.equal(detectOpalHome([], checkoutMarkers), "");
    // one marker alone is not enough
    assert.equal(detectOpalHome(["/ws"], (p) => p === join("/ws", "opal", "corelib")), "");
  });
});

describe("the saved-file gate of the Run/Compile/Debug commands", () => {
  // isUntitled is a TextDocument PROPERTY: read as a method it throws inside
  // the command, which is why the decision lives here.
  test("a saved file document passes", () => {
    assert.equal(unsavedDocument({ isUntitled: false, uri: { scheme: "file" } }), false);
  });
  test("an untitled buffer or a non-file uri is unusable", () => {
    assert.equal(unsavedDocument({ isUntitled: true, uri: { scheme: "file" } }), true);
    assert.equal(unsavedDocument({ isUntitled: false, uri: { scheme: "untitled" } }), true);
    assert.equal(unsavedDocument({ isUntitled: false, uri: { scheme: "vscode-remote" } }), true);
  });
});
