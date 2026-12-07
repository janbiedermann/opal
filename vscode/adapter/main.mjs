// The `opal` DAP adapter entry (VSDEBUG.md §11 M-B.0): VS Code spawns
//   node <extensionPath>/vendor/opal-dap.mjs
// and speaks DAP over stdio; the session it runs drives a --inspect-brk
// node of the M-A dir-mode artifact through CDP. One session per process
// (VS Code model: a new adapter process per debug session). No shebang
// here by design - tasks/vscode prepends it after bundling (a shebang
// inside the module body breaks terser, AGENTS.md js_linker traps).
import { OpalSession } from "./session.mjs";
import { encodeMessage, makeReader } from "./framing.mjs";

let seq = 1;
const encode = (msg) => encodeMessage(msg, (text) => process.stdout.write(text));
const event = (name, body) => encode({ seq: seq++, type: "event", event: name, body });
const respond = (request, body = {}, success = true, message) => encode({
  seq: seq++, type: "response", request_seq: request.seq, success, command: request.command, message, body,
});

const session = new OpalSession({ event, respond, exit: (code) => process.exit(code) });

// EPIPE when the client closes first (a cancelled session) is normal:
// swallow it, the process exits on its own schedule.
process.stdout.on("error", () => {});
process.stdin.on("data", makeReader((msg) => { if (msg.type === "request") session.handle(msg); }));
process.stdin.on("end", () => process.exit(0));
