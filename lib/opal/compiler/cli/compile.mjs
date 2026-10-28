// The compiled program's output: writes the JavaScript (or a directory of
// files) instead of running it. Port of the former Ruby
// lib/opal/cli_runners/compiler.rb - one of the CLI's runners back when
// exe/opal had a runner registry; after the exe/opal / exe/drill split it is
// simply what the compiler does with a program it built: one writer, no
// registry. --watch uses fs.watch.
import { writeFileSync, watch, openSync, ftruncateSync, writeSync, closeSync, fstatSync } from "node:fs";
import { dirname } from "node:path";
import { minifyJs } from "./minify.mjs";

// Writes the program the CLI assembles to output: a file path, or a stream
// such as stdout. createBuilder builds the program; --watch rebuilds it on
// change, so every compile calls the factory again. The CLI's output-side
// fields - mapFile, watch, noSourceMap, minify, mangle, directory - answer
// how. Returns the process exit status.
export function compileProgram(cli, { output, err = (s) => process.stderr.write(s) } = {}) {
  return new OutputWriter(cli, output, err).start();
}

class OutputWriter {
  constructor(cli, output, err) {
    this.mapFile = cli.mapFile;
    this.watch = cli.watch;
    this.noSourceMap = cli.noSourceMap;
    this.minify = cli.minify;
    this.mangle = cli.mangle;
    this.directory = cli.directory;
    this.builderFactory = () => cli.createBuilder();
    this.output = output;
    this.err = err;
  }

  async compile() {
    const builder = this.builderFactory();
    if (this.directory) {
      builder.compileToDirectory(this.output, { withSourceMap: !this.noSourceMap });
    } else {
      // terser doesn't keep the source map of the bundle
      const noMap = this.noSourceMap || this.minify || this.mangle;
      let code = builder.compiledSource({ withSourceMap: !noMap });
      code = await minifyJs(code, { minify: this.minify, mangle: this.mangle });
      if (!code.endsWith("\n")) code += "\n"; // like IO#puts
      if (typeof this.output === "string") {
        // a file: rewritten on every (re)compile
        const fd = openSync(this.output, "w");
        // (open "w" truncates regular files; the Ruby original's truncate(0)
        // rode along, but devices and pipes reject ftruncate with EINVAL -
        // `-o /dev/null` must work)
        if (fstatSync(fd).isFile()) ftruncateSync(fd);
        writeSync(fd, code);
        closeSync(fd);
      } else {
        if (this.watch) this.failUnrewindable();
        this.output.write(code);
      }
      if (this.mapFile && !noMap) writeFileSync(this.mapFile, JSON.stringify(builder.sourceMap.map()));
    }
    return builder;
  }

  async compileNoraise() {
    try {
      return await this.compile();
    } catch (e) {
      this.err(`* Compilation failed: ${e.message}\n`);
      return null;
    }
  }

  failUnrewindable() {
    this.err("You have specified --watch, but for watch to work, you must specify an\n--output file.\n");
    process.exit(1);
  }

  async start() {
    if ((this.minify || this.mangle) && this.directory) {
      this.err("opal: --minify and --mangle don't apply to --directory output\n");
      return 64; // EX_USAGE, as in exe/opal
    }
    if (!this.watch) {
      await this.compile();
      return 0;
    }
    if (typeof this.output !== "string" || isTTY(this.output)) this.failUnrewindable();
    return this.watchCompile();
  }

  // Recompiles on changes of the files the program depends on; resolves
  // (never, until interrupted) to an exit status.
  async watchCompile() {
    const builder = await this.compile();
    let watchers = [];
    const rewatch = async (files) => {
      for (const w of watchers) w.close();
      const directories = topmostDirectories(files.map((f) => dirname(f)));
      let timer = null;
      watchers = directories.map((dir) => watch(dir, { recursive: true }, (_event, filename) => {
        if (!filename) return;
        clearTimeout(timer);
        timer = setTimeout(async () => {
          this.err(`* Modified code: ${filename}; rebuilding\n`);
          const rebuilt = await this.compileNoraise();
          // Ignore the bad compilation
          if (rebuilt) await rewatch(rebuilt.dependentFiles);
        }, 50);
      }));
    };
    await rewatch(builder.dependentFiles);
    this.err("* Opal successfully compiled your program in --watch mode\n");
    return new Promise((resolve) => {
      process.on("SIGINT", () => {
        this.err("* Stopping watcher...\n");
        for (const w of watchers) w.close();
        resolve(0);
      });
    });
  }
}

function isTTY(path) {
  try {
    const fd = openSync(path, "r");
    const tty = fstatSync(fd).isCharacterDevice();
    closeSync(fd);
    return tty;
  } catch {
    return false;
  }
}

// Only the topmost directories
function topmostDirectories(dirs) {
  const out = [];
  for (const dir of [...new Set(dirs)].sort()) {
    if (out.length && (dir === out[out.length - 1] || dir.startsWith(out[out.length - 1] + "/"))) continue;
    out.push(dir);
  }
  return out;
}
