// The program assembly shared by the toolchain's CLIs: the options that say
// what the program *is* - its source (--eval, a file, stdin), the opal boot,
// load paths, gems, stubs, preload, requires, the $VERBOSE/$DEBUG flags and
// the builder/compiler options - and the Builder it assembles. What becomes
// of the compiled JavaScript is the CLI's output side (cli.mjs); how the
// program runs is the drill runner side (exe/drill builds through this
// class; the import direction stays drill -> compiler, never back).
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { Builder } from "../builder/builder.mjs";
import { FileCache, NullCache } from "../builder/cache.mjs";
import { gemLoadPaths } from "../builder/gem_paths.mjs";
import { decodeSource } from "../builder/path_reader.mjs";

// Options passed on to the compiler (CLI#compiler_option_names)
const COMPILER_OPTION_NAMES = [
  "method_missing", "arity_check", "dynamic_require_severity", "inline_operators",
  "enable_source_location", "enable_file_source_embed", "use_strict", "parse_comments",
  "esm", "directory", "await", "coverage", "xstring_source_maps",
];

export class Program {
  // options: as produced by parseOptions, plus argv, and optionally
  // stdout/stderr/stdin for embedding and tests. What the outer exe owns
  // (the CLI's output shaping, a runner exe's runner choice) is left in the
  // pending set: take() consumes this class's keys, and the outermost
  // constructor takes its own before checkOptions() answers the leftovers.
  constructor(options = {}) {
    options = { ...options };
    this.options = options; // consumed by take(); what remains is unknown
    const take = (key, fallback) => this.take(key, fallback);
    this.noExit = take("no_exit");
    this.libOnly = take("lib_only");
    this.argv = take("argv", []);
    this.evals = take("evals", []);
    this.loadPaths = take("load_paths", []);
    this.gems = take("gems", []);
    this.stubs = take("stubs", []);
    this.preload = take("preload", []);
    this.verbose = take("verbose", false);
    this.debug = take("debug", false);
    this.requires = [...take("requires", [])];
    this.noCache = take("no_cache", false);
    // A runner exe (drill) that may run without the checkout beside it
    // passes its Builder's load paths and cache key (lib/opal/drill/paths.mjs
    // resolves both at run time); the CLI's own defaults come from the tree
    // it runs in - and for a bundle with no tree, from the sources it embeds
    // (lib/opal/compiler/paths.mjs), the payload and OPAL_COMPILER_KEY both
    // stamped by tasks/opal_bundle/bundle.mjs.
    this.builderPaths = take("builder_paths", null);
    this.compilerKey = take("compiler_key", globalThis.OPAL_COMPILER_KEY || null);
    this.plugins = take("plugins", []);
    this.dce = take("dce", false);
    this.file = take("file");
    this.missingRequireSeverity = take("missing_require_severity", "error");
    this.stdout = take("stdout", process.stdout);
    this.stderr = take("stderr", process.stderr);
    this.stdin = take("stdin", null);
    if (!take("skip_opal_require")) this.requires.unshift("opal");

    this.compilerOptions = {};
    for (const name of COMPILER_OPTION_NAMES) {
      if (name in options) this.compilerOptions[name] = take(name);
    }
    take("inline_operators");

    // directory is both the builder's output shape and a runner option:
    // the CLI's writer and drill's runners read it from here
    this.directory = this.compilerOptions.directory;
  }

  // Consumes one option key from the pending set (the options the caller
  // passed, minus what every constructor has taken so far).
  take(key, fallback) {
    const value = key in this.options ? this.options[key] : fallback;
    delete this.options[key];
    return value;
  }

  // The library-only checks and where the program comes from: --eval, a
  // file argument, or stdin. The outermost constructor calls this after its
  // own options are taken, so no half-built program is ever visible.
  resolveInput() {
    if (this.libOnly) {
      if (this.requires.length === 0) throw new Error("no libraries to compile");
      if (this.argv.length || this.evals.length) throw new Error("can't accept evals, file, or extra arguments in `library only` mode");
    } else if (this.evals.length) {
      this.filename = "-e";
      this.sourceFn = () => this.evals.join("\n");
    } else if (this.argv[0] && this.argv[0] !== "-") {
      this.filename = this.argv.shift();
      const filename = this.filename;
      this.sourceFn = () => decodeSource(readFileSync(filename));
    } else {
      this.filename = this.argv.shift() || "-";
      this.sourceFn = () => (this.stdin != null ? String(this.stdin) : readFileSync(0, "utf8"));
    }
  }

  // Answers for option keys no constructor took: the caller passed a typo or
  // a flag this exe's option table cannot produce.
  checkOptions() {
    const unknown = Object.keys(this.options);
    if (unknown.length) throw new Error(`unknown options: ${unknown.join(", ")}`);
  }

  // The program's source (read once).
  get source() {
    if (this.libOnly) return null;
    if (this.sourceValue === undefined) this.sourceValue = this.sourceFn();
    return this.sourceValue;
  }

  // --plugin: JavaScript modules that adjust the program (their default
  // export gets this assembly, e.g. to set compiler options).
  async loadPlugins() {
    for (const plugin of this.plugins) {
      const mod = await import(pathToFileURL(resolve(plugin)).href);
      if (typeof mod.default === "function") await mod.default(this);
    }
  }

  createBuilder() {
    const builder = new Builder({
      stubs: this.stubs,
      compilerOptions: this.compilerOptions,
      missingRequireSeverity: this.missingRequireSeverity,
      dce: this.dce,
      cache: this.noCache ? new NullCache() : (this.compilerKey ? new FileCache({ compilerKey: this.compilerKey }) : null),
      warn: (msg) => this.stderr.write(msg + "\n"),
      ...(this.builderPaths ? { paths: this.builderPaths } : {}),
    });

    // --include
    builder.appendPaths(...this.loadPaths);

    // --gem
    for (const gem of this.gems) {
      const paths = gemLoadPaths(gem);
      if (paths.length === 0) {
        this.stderr.write(`Opal: gem ${gem} is not installed in the gem repositories of this process (GEM_HOME, GEM_PATH); \`--gem ${gem}\` adds no path.\n`);
      }
      builder.appendPaths(...paths);
    }

    // --require
    for (const required of this.requires) builder.build(required, { requirable: true, load: true });

    // --preload
    for (const path of this.preload) builder.buildRequire(path);

    // --verbose
    // (CRuby -w also switches the :deprecated warning category on at
    // boot; corelib/warning.rb fixes that category from the verbose level
    // when it boots, before this boot line runs, so stamp it directly.)
    if (this.verbose) builder.buildStr('$VERBOSE = true; ::Warning[:deprecated] = true', "(flags)", { no_export: true });

    // --debug
    if (this.debug) builder.buildStr("$DEBUG = true", "(flags)", { no_export: true });

    // --coverage: the platform loaders read this to instrument the files
    // the program runtime-requires (not only the ones built here), and the
    // process dumps its counters at exit (opal/runtime/coverage.js). The
    // dump directory (OPAL_COVERAGE_OUTPUT) is stamped into the payload:
    // browsers have no environment, and the stamp must precede the program
    // because the at_exit dump runs while the program exits.
    if (this.compilerOptions.coverage) {
      const out = process.env.OPAL_COVERAGE_OUTPUT;
      const stamp = out ? `  Opal.coverage.output_dir = ${JSON.stringify(resolve(out))}\n` : "";
      // the block answers nil: stdlib/await.rb's async Kernel#exit runs
      // each at_exit block's value through .await, and undefined would crash
      builder.buildStr("# backtick_javascript: true\n%x{\n  Opal.coverage.compile_enabled = true\n}\n" +
        (stamp ? `%x{\n${stamp}}\n` : "") +
        "at_exit do\n  %x{ Opal.coverage_dump() }\n  nil\nend\n", "(flags)", { no_export: true });
    }

    // --eval / stdin / file
    const source = this.source;
    if (source != null) builder.buildStr(source, this.file || this.filename);

    // --no-exit
    if (!this.noExit) builder.buildStr("::Kernel.exit", "(exit)", { no_export: true });

    return builder;
  }
}
