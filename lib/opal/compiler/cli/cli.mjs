// The `opal` command (exe/opal): compiles Ruby to JavaScript. Port of the
// former Ruby lib/opal/cli.rb and exe/opal; running programs left for
// exe/drill (lib/opal/drill/) and exe/ruby. The shared option-to-program
// assembly is program.mjs's Program (drill builds through it too); this
// class is opal's output side: the debug views, the compiled JavaScript,
// minification, and the --compile-to-exe executable.
import { spawnSync } from "node:child_process";
import { Compiler } from "../compiler.mjs";
import { parseWithMetadata } from "../../parser/index.mjs";
import { parseOptions, InvalidOption, movedOption, OPAL_OPTIONS } from "./options.mjs";
import { Program } from "./program.mjs";
import { compileProgram } from "./compile.mjs";
import { compileExe, seaUnsupported } from "./exe_compiler.mjs";
import { bunForExe } from "./bun_download.mjs";
import { seaNode } from "./node_download.mjs";

export class CLI extends Program {
  // options: what Program consumes, plus this output side - where the
  // compiled JavaScript goes, how it is shaped, and the debug views.
  constructor(options = {}) {
    super(options);
    this.sexp = this.take("sexp");
    this.debugSourceMap = this.take("debug_source_map", false);
    this.output = this.take("output", null);
    this.exeType = this.take("exe_type");
    this.minify = this.take("minify", false);
    this.mangle = this.take("mangle", false);
    this.mapFile = this.take("map_file");
    this.watch = this.take("watch", false);
    this.noSourceMap = this.take("no_source_map", false);
    // A Node.js executable (--compile-to-exe node) is a program on its own:
    // its opal boot already carries Node.js's platform (ARGV, ENV, STDIN,
    // File, Dir, ...), and it gets no source map (the executable needs none).
    if (this.exeType === "node") this.noSourceMap = true;

    this.resolveInput();
    this.checkOptions();
  }

  async run() {
    if (this.sexp) return this.showSexp();
    if (this.debugSourceMap) return this.showDebugSourceMap();

    await this.loadPlugins();

    // (checked before compiling: a Node.js that can't make an executable)
    if (this.exeType === "node") {
      const unsupported = seaUnsupported();
      if (unsupported) {
        const rerun = await this.rerunUnderSeaNode();
        if (rerun !== null) return (this.exitStatus = rerun);
        this.stderr.write(unsupported + "\n");
        return (this.exitStatus = 69); // EX_UNAVAILABLE
      }
    }
    // (checked before compiling too: an executable Bun builds the bun
    // executable, and bun_download.mjs offers the official download when
    // none is reachable - no re-run dance, `bun build --compile` embeds
    // whichever Bun runs it, the one found here)
    if (this.exeType === "bun") {
      this.bunExe = await bunForExe({
        err: (s) => this.stderr.write(s),
        stdin: this.stdin || (typeof process === "object" && process.stdin),
        stdout: this.stdout,
      });
      if (!this.bunExe) return (this.exitStatus = 69); // EX_UNAVAILABLE, as for node
    }

    let output = this.output;
    if (output == null) output = this.exeType ? `opal_${this.exeType}_exe` : this.stdout;

    this.exitStatus = await compileProgram(this, { output, err: (s) => this.stderr.write(s) });

    if (this.exeType && this.exitStatus === 0) this.exitStatus = compileExe(this.exeType, output, (s) => this.stdout.write(s), { bunExe: this.bunExe });
    return this.exitStatus;
  }

  // --compile-to-exe node on a Node.js without the SEA fuse: look for one
  // that has it (OPAL_SEA_NODE, nvm, the download cache, or an offered
  // official download - node_download.mjs) and re-run this whole CLI under
  // it. The blob and the embedded binary must come from one Node.js, so
  // switching mid-run would mismatch the startup snapshot / code cache.
  // null means "no answer for this process": the caller keeps its exit-69
  // message.
  async rerunUnderSeaNode() {
    const argv = typeof process === "object" && process ? process.argv : null;
    // (only a standalone program can be re-run: an imported CLI - the spec
    // harness, a library caller - has no command line to replay)
    if (!argv || !argv[1] || argv[1].endsWith(".mjs")) return null;
    const env = typeof process === "object" && process ? process.env : {};
    if (env.OPAL_SEA_NODE_RERUN) return null; // (never loop)
    const node = await seaNode({
      env,
      err: (s) => this.stderr.write(s),
      stdin: this.stdin || (typeof process === "object" && process.stdin),
      stdout: this.stdout,
    });
    if (!node || node === process.execPath) return null;
    const run = spawnSync(node, [argv[1], ...argv.slice(2)],
      { stdio: "inherit", env: { ...env, OPAL_SEA_NODE_RERUN: "1" } });
    return run.status === null ? 1 : run.status;
  }

  // --sexp: the syntax tree, one node per line
  showSexp() {
    const source = this.source;
    if (source == null) return 0;
    const { ast, errors } = parseWithMetadata(source);
    for (const error of errors) this.stderr.write(`${this.filename}: ${error.message}\n`);
    this.stdout.write(sexp(ast) + "\n");
    return errors.length ? 1 : 0;
  }

  showDebugSourceMap() {
    const source = this.source;
    if (source == null) return 0;
    const compiler = new Compiler(source, { file: this.filename, ...this.compilerOptions });
    const result = compiler.compile();
    const b64 = [result, JSON.stringify(compiler.sourceMap.map()), source].map((s) => Buffer.from(s, "utf8").toString("base64")).join(",");
    this.stdout.write(`https://sokra.github.io/source-map-visualization/#base64,${b64}\n`);
    return 0;
  }
}

const SKIPPED_FIELDS = new Set(["type", "location", "node_id", "flags"]);

// A compact s-expression-like dump of a (Prism) syntax tree.
export function sexp(node, indent = "") {
  if (node == null) return "nil";
  if (Array.isArray(node)) return `[${node.map((n) => sexp(n, indent)).join(", ")}]`;
  if (typeof node === "bigint") return String(node);
  if (typeof node !== "object") return JSON.stringify(node);
  if (!node.type) return JSON.stringify(node);
  const name = node.type.replace(/Node$/, "").replace(/([a-z0-9])([A-Z])/g, "$1_$2").toLowerCase();
  const fields = Object.entries(node).filter(([k, v]) => !SKIPPED_FIELDS.has(k) && !k.endsWith("_loc") && v !== null && !(Array.isArray(v) && v.length === 0));
  if (fields.length === 0) return `(${name})`;
  const inner = indent + "  ";
  const parts = fields.map(([k, v]) => {
    const value = v && typeof v === "object" && (v.type || Array.isArray(v)) ? sexpChild(v, inner) : sexp(v, inner);
    return `\n${inner}${k}: ${value}`;
  });
  return `(${name}${parts.join("")})`;
}

function sexpChild(v, indent) {
  if (!Array.isArray(v)) return sexp(v, indent);
  return `[${v.map((n) => `\n${indent}  ${sexp(n, indent + "  ")}`).join(",")}]`;
}

// exe/opal: compiles Ruby to JavaScript and answers the process exit status.
// It no longer runs programs: -e and the -R family moved to exe/drill (and
// evaluating Ruby from a shell moved to exe/ruby), and a lost one gets the
// pointer rather than "invalid option".
const MOVED_TO_DRILL = new Map([
  ["-R", "this is the compiler; run programs with exe/ruby, and the test matrix lives in exe/drill (-R nodejs, chrome, firefox, server, ...)"],
  ["--runner", "this is the compiler; run programs with exe/ruby, and the test matrix lives in exe/drill (--runner)"],
  ["--server-port", "this is the compiler; exe/drill serves the built program (--server-port)"],
  ["--runner-options", "this is the compiler; exe/drill takes the runners' options (--runner-options)"],
  ["-e", "this is the compiler; to evaluate Ruby use exe/ruby -e (or pipe: echo ... | opal)"],
  ["--eval", "this is the compiler; to evaluate Ruby use exe/ruby -e (or pipe: echo ... | opal)"],
]);

export async function opalMain(args = process.argv.slice(2), io = {}) {
  const stdout = io.stdout || process.stdout;
  const stderr = io.stderr || process.stderr;
  let parsed;
  try {
    const moved = movedOption(args, OPAL_OPTIONS, MOVED_TO_DRILL);
    if (moved) {
      stderr.write(`opal: ${moved} (-h will show valid options)\n`);
      return 64; // EX_USAGE
    }
    let exitNow = null;
    parsed = parseOptions(args, {
      out: (s) => stdout.write(s),
      err: (s) => stderr.write(s),
      exit: (s) => { exitNow = s; throw exitNow; },
    });
  } catch (e) {
    if (typeof e === "string") {
      stdout.write(e);
      return 0;
    }
    if (e instanceof InvalidOption) {
      stderr.write(`opal: ${e.message} (-h will show valid options)\n`);
      return 64;
    }
    throw e;
  }

  const options = parsed.options;
  if (!options.lib_only) options.argv = parsed.argv;
  const cli = new CLI({ ...options, stdout, stderr, stdin: io.stdin });
  const status = await cli.run();
  return status || 0;
}
