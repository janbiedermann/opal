// The enablement decision (client/state.js): the recorded choice, the
// workspace override, the once-only first-run notice, and the status text.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { effectiveChoice, shouldAskFirstRun, NOTICE_ACTIONS, statusText, statusTooltip, debugStatus } = require("../client/state.js");

describe("the choice", () => {
  test("no stored value means no choice", () => {
    assert.deepEqual(effectiveChoice({ user: undefined, workspace: undefined }), { enabled: null, scope: null });
    assert.deepEqual(effectiveChoice({ user: null, workspace: null }), { enabled: null, scope: null });
  });

  test("the workspace value overrides the user value", () => {
    assert.deepEqual(effectiveChoice({ user: true, workspace: false }), { enabled: false, scope: "workspace" });
    assert.deepEqual(effectiveChoice({ user: false, workspace: true }), { enabled: true, scope: "workspace" });
    assert.deepEqual(effectiveChoice({ user: true, workspace: null }), { enabled: true, scope: "user" });
  });
});

describe("the first-run notice", () => {
  test("once, and only while the choice is open", () => {
    const open = effectiveChoice({});
    assert.equal(shouldAskFirstRun({ choice: open, asked: undefined }), true);
    assert.equal(shouldAskFirstRun({ choice: open, asked: true }), false); // (never re-asked)
    for (const chosen of [effectiveChoice({ user: true }), effectiveChoice({ workspace: false })]) {
      assert.equal(shouldAskFirstRun({ choice: chosen, asked: undefined }), false);
    }
  });

  test("the buttons write where the plan says", () => {
    assert.deepEqual(NOTICE_ACTIONS.everywhere, { scope: "user", value: true });
    assert.deepEqual(NOTICE_ACTIONS.here, { scope: "workspace", value: true });
    assert.equal(NOTICE_ACTIONS.notNow.scope, null); // (only marks it asked)
  });
});

describe("the status bar", () => {
  test("reads on / off / pending and running", () => {
    assert.match(statusText({ choice: effectiveChoice({ user: true }), running: true }), /\$\(ruby\) Opal$/);
    assert.match(statusText({ choice: effectiveChoice({ user: true }), running: false }), /starting/);
    assert.match(statusText({ choice: effectiveChoice({ workspace: false }), running: false }), /off$/);
    assert.match(statusText({ choice: effectiveChoice({}), running: false }), /not set/);
    assert.match(statusTooltip(effectiveChoice({ workspace: true })), /on \(for this workspace\)/);
    assert.match(statusTooltip(effectiveChoice({ user: true })), /on \(everywhere\)/);
  });

  test("the tooltip carries the engine version the server reports", () => {
    // The extension's version tracks it (tasks/vscode.mjs), so the pairing is
    // visible where the toolchain state is shown.
    assert.match(statusTooltip(effectiveChoice({ user: true }), "3.2.0"), /Server: Opal 3\.2\.0/);
    assert.doesNotMatch(statusTooltip(effectiveChoice({ user: true })), /Server:/); // not started yet
  });

  test("only an opal-adapter debug session shows the debugging entry (B6)", () => {
    assert.equal(debugStatus(null), null);
    assert.equal(debugStatus({ type: "node" }), null, "js-debug sessions stay out");
    const view = debugStatus({ type: "opal", name: "Opal: Ruby debugger", program: "/tmp/.opal-debug/app" });
    assert.equal(view.text, "$(ruby) Opal: debugging");
    assert.match(view.tooltip, /Opal: Ruby debugger/);
    assert.match(view.tooltip, /Artifact: \/tmp\/\.opal-debug\/app/);
    assert.doesNotMatch(debugStatus({ type: "opal" }).tooltip, /Artifact:/); // no program known
  });
});
