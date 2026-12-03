// The enablement decision (the plan's settled activation design, VS CODE.md
// §8.2): the extension activates with Ruby, but the language server only runs
// once a choice is recorded in `opal.server.enabled` - a user-scope value
// with a workspace-scope override. Until then, one non-modal notice asks.
//
// Pure module: the vscode API must not be required here, so the config
// snapshot and the storage flags are injected - which also makes the whole
// decision testable with node --test.
"use strict";

// The recorded choice: the workspace value overrides the user value, and
// null/undefined on both means "no choice yet".
function effectiveChoice({ user, workspace } = {}) {
  if (workspace === true || workspace === false) return { enabled: workspace, scope: "workspace" };
  if (user === true || user === false) return { enabled: user, scope: "user" };
  return { enabled: null, scope: null };
}

// The first-run notice: once per user (the asked flag rides globalState), and
// only while no choice is recorded.
function shouldAskFirstRun({ choice, asked } = {}) {
  return choice.enabled === null && !asked;
}

// What each button records. `enabled` is the new setting, `scope` where it
// goes, and "not now" only marks the notice as asked (the choice stays open,
// `Opal: Enable for this workspace` can record it later).
const NOTICE_ACTIONS = {
  everywhere: { scope: "user", value: true },
  here: { scope: "workspace", value: true },
  notNow: { scope: null, value: null, asked: true },
};

// The compatibility text the notice, the README and the Marketplace page
// share: Opal answers a different Ruby, and the CRuby extensions answer the
// same file at the same time.
const COMPATIBILITY_TEXT =
  "Opal analyzes Ruby with Opal's own semantics, not CRuby's: its diagnostics and quickfixes " +
  "(String is immutable, there is no Thread, no fork) appear in every Ruby file. Widely installed " +
  "extensions - Ruby LSP, rebornix Ruby, Solargraph, Sorbet - can answer the same file with CRuby " +
  "semantics, and VS Code merges their results. Enable Opal where the project builds with Opal.";

// When the workspace *is* an Opal checkout, the server initializes with
// `opalHome` set: navigation into corelib/stdlib then lands in the checkout
// and a drifted corelib re-indexes (indexer/global_state.mjs). The markers
// are two trees only an Opal checkout carries together; the explicit
// opal.server.opalHome setting always wins over this answer.
function detectOpalHome(folders, exists) {
  for (const folder of folders) {
    if (exists(require("node:path").join(folder, "opal", "corelib")) &&
        exists(require("node:path").join(folder, "lib", "opal", "language-server"))) {
      return folder;
    }
  }
  return "";
}

// The status-bar rendering: state, then the tooltip.
function statusText({ choice, running }) {
  if (choice.enabled === null) return "$(ruby) Opal: off (not set)";
  if (!choice.enabled) return "$(ruby) Opal: off";
  return running ? "$(ruby) Opal" : "$(ruby) Opal: starting";
}

function statusTooltip(choice, engineVersion) {
  const where = choice.scope === "workspace" ? "for this workspace" : choice.scope === "user" ? "everywhere" : "not chosen yet";
  const base = `Opal: ${choice.enabled === true ? `on (${where})` : choice.enabled === false ? `off (${where})` : `no choice recorded (${where})`} - click for the menu`;
  // The engine version the running server reports (serverInfo.version, the one
  // number the extension's own version tracks - tasks/vscode.mjs) so the
  // pairing is visible where the toolchain state is shown.
  return engineVersion ? `${base}. Server: Opal ${engineVersion}` : base;
}

// B6 (VSDEBUG.md §11): while an `opal`-type debug session runs, the status
// bar says so (the js-debug sessions of `Opal: Debug File` are js-debug's
// own UI and stay out of this entry). null = no entry.
function debugStatus(session) {
  if (!session || session.type !== "opal") return null;
  const program = session.program;
  return {
    text: "$(ruby) Opal: debugging",
    tooltip:
      `Opal debug session${session.name ? ` (${session.name})` : ""}` +
      (program ? `\nArtifact: ${program}` : "") +
      " - click for the debug console",
  };
}

module.exports = { effectiveChoice, shouldAskFirstRun, NOTICE_ACTIONS, COMPATIBILITY_TEXT, detectOpalHome, statusText, statusTooltip, debugStatus };
