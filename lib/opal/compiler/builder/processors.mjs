// Builder processors: turn a source file into compiled JS. Port of
// lib/opal/builder/processor.rb. (The .rb.erb and .js.erb processors are
// not ported: they evaluate Ruby at build time.)
import { Compiler } from "../compiler.mjs";
import { SourceMapFile } from "../source_map/file.mjs";
import { prepareErb, renderErb } from "../erb.mjs";
import { rubyInspect } from "../helpers.mjs";
import { extname } from "node:path";
import { linkModules, assembleLinked, hasModuleSyntax, hasCommonJsExports } from "./js_linker.mjs";
import { linkRoot } from "../paths.mjs";

// A source map from a cached compile result.
class CachedSourceMap {
  constructor(map, generatedCode) {
    this.mapValue = map;
    this.generatedCode = generatedCode;
  }

  map() {
    return this.mapValue;
  }
}

export class Processor {
  // extensions this processor handles, e.g. ["rb", "opal"]
  static extensions = [];

  static match(path) {
    if (typeof path !== "string") return false;
    return this.extensions.some((ext) => path.endsWith(`.${ext}`));
  }

  constructor(source, filename, absPath = null, options = {}) {
    if (!source.endsWith("\n")) source += "\n";
    this.originalSourceValue = source;
    this.sourceValue = source;
    this.filename = filename;
    this.absPath = absPath;
    this.options = { ...options };
    this.cache = this.options.cache;
    delete this.options.cache;
    // a run(js) function for renderErb, for ERB templates (see builder.mjs)
    this.erbRunner = this.options.erbRunner;
    delete this.options.erbRunner;
    // the JS modules linked so far in this build (see JsProcessor)
    this.jsLinked = this.options.jsLinked;
    delete this.options.jsLinked;
    // linked JavaScript names one bundle URL, not this file's (an exe bundle
    // runs anywhere - see js_linker's bundleUrl option)
    this.jsBundleUrl = !!this.options.jsBundleUrl;
    delete this.options.jsBundleUrl;
    this.requires = [];
    this.requiredTrees = [];
    this.autoloads = [];
  }

  get originalSource() {
    return this.originalSourceValue;
  }

  get source() {
    return this.sourceValue;
  }

  // The Compiler options for this file: `file` is the name the compiled
  // module registers itself under, while a coverage run also needs the real
  // path the source was read from - that is what the counter registry (and
  // so Coverage.result) keys the file by.
  get compilerOptions() {
    const options = { ...this.options, file: this.filename };
    if (this.absPath) options.absolute_path = this.absPath;
    if (options.coverage) options.coverage_path = this.absPath ?? this.filename;
    return options;
  }

  toString() {
    return this.source;
  }

  // A JS file stands for its side effects, so the builder marks it required
  // and a later runtime require answers without loading anything. A JS file
  // that registered its own module (the compiled tree of a gem, D7) is a
  // module to require, not a side effect already run: claiming it loaded
  // would leave the module never executed, because Opal.normalize collapses
  // "./name.js" to the very name the require asks with.
  markAsRequired(filename) {
    const name = filename.replace(/^\.\//, "").replace(/\.(rb|opal|js)$/, "");
    return `(function () {if (Opal.modules[${JSON.stringify(name)}] == null) {Opal.loaded(${rubyInspect(filename)});}})();`;
  }
}

export class JsProcessor extends Processor {
  static extensions = ["js", "mjs", "cjs"];

  constructor(...args) {
    super(...args);
    // Three JS entry forms (see js_linker.mjs):
    // - an ES module (.mjs with import/export statements) is linked with
    //   its import graph; its exports end up in
    //   Opal.esm["<name without .mjs>"].
    // - a CJS entry (.cjs, or a .js/.mjs that exports through
    //   module.exports/exports) is linked with its require graph; its
    //   module.exports ends up in Opal.esm["<name as required>"], keeping
    //   the extension (Opal.normalize collapses "./name.js" to the very
    //   name the require asks with).
    // - a side-effect JS file with no exports (Opal's own runtime files,
    //   the compiled .js trees of gems) is still spliced verbatim.
    if (this.absPath && this.absPath.endsWith(".mjs") && hasModuleSyntax(this.sourceValue)) {
      // The modules are kept in Opal.$$esm_registry (ids relative to
      // Opal's root), so a module that an earlier JS file of the build
      // has linked (the compiler of opal-parser in opal-builder) is shared,
      // not included again.
      this.esmName = this.filename.replace(/^\.\//, "").replace(/\.mjs$/, "");
      this.jsGraph = linkModules(this.absPath, { root: linkRoot(), registry: "Opal.$$esm_registry", linked: this.jsLinked || null, bundleUrl: this.jsBundleUrl });
      this.assembleJs();
    } else if (this.absPath && (this.absPath.endsWith(".cjs")
      || ((this.absPath.endsWith(".js") || this.absPath.endsWith(".mjs")) && hasCommonJsExports(this.sourceValue)))) {
      this.cjsName = this.filename.replace(/^\.\//, "");
      this.jsGraph = linkModules(this.absPath, { root: linkRoot(), registry: "Opal.$$esm_registry", linked: this.jsLinked || null, bundleUrl: this.jsBundleUrl });
      this.assembleJs();
    }
  }

  // The script of the linked graph; with `used` (see usedExports in
  // js_linker.mjs) the ES modules only export what is used (Builder's
  // esmPrune; CJS modules never prune).
  assembleJs(used = null, idSuffix = "") {
    const linked = assembleLinked(this.jsGraph, { used, idSuffix });
    const name = this.cjsName ?? this.esmName;
    this.sourceValue = `(Opal.esm || (Opal.esm = {}))[${JSON.stringify(name)}] = ${linked};\n`;
    this.sourceMapValue = null;
  }

  get sourceMap() {
    if (!this.sourceMapValue) this.sourceMapValue = this.lineSourceMap(this.source);
    return this.sourceMapValue;
  }

  // A source map with one segment per line, at its first non-space character.
  lineSourceMap(source) {
    const lines = source.split(/(?<=\n)/);
    const fragments = lines.map((code, index) => {
      const column = code.search(/\S/);
      return { code, line: index + 1, column: column === -1 ? null : column, sourceMapName: null, node: null };
    });
    return new SourceMapFile(fragments, this.filename, source);
  }

  get source() {
    return this.sourceValue + this.markAsRequired(this.filename);
  }
}

export class RubyProcessor extends Processor {
  static extensions = ["rb", "opal"];

  // Also catches files with missing extensions.
  static match(path) {
    return super.match(path) || extname(path == null ? "" : String(path)) === "";
  }

  get compiled() {
    if (!this.compiledValue) {
      const compile = () => {
        const compiler = new Compiler(this.sourceValue, this.compilerOptions);
        compiler.compile();
        return this.resultOf(compiler);
      };
      if (this.options.cache_fragments) {
        // post-processing (DCE) needs the compiler's fragments: no cache
        this.compiler = new Compiler(this.sourceValue, this.compilerOptions);
        this.compiler.compile();
        this.compiledValue = this.resultOf(this.compiler);
      } else {
        const key = [this.constructor.name, this.filename, this.sourceValue, this.compilerOptions];
        this.compiledValue = this.cache ? this.cache.fetch(key, compile) : compile();
      }
    }
    return this.compiledValue;
  }

  resultOf(compiler) {
    return {
      code: compiler.compile(),
      requires: compiler.requires,
      requiredTrees: compiler.requiredTrees,
      autoloads: compiler.autoloads,
      sourceMap: compiler.sourceMap.map(),
      dynamicCacheResult: compiler.dynamicCacheResult,
    };
  }

  // Post-processors replacing the compiler's fragments (needs the
  // cache_fragments option).
  replaceFragments(fragments) {
    this.compiler.fragments = fragments;
    this.compiledValue = this.resultOf(this.compiler);
  }

  get source() {
    return this.compiled.code;
  }

  get sourceMap() {
    return new CachedSourceMap(this.compiled.sourceMap, this.compiled.code);
  }

  get requires() {
    return this.compiled.requires;
  }

  set requires(_value) {}

  get requiredTrees() {
    return this.compiled.requiredTrees;
  }

  set requiredTrees(_value) {}

  get autoloads() {
    return this.compiled.autoloads;
  }

  set autoloads(_value) {}
}

// .opalerb: a template compiled to Ruby code, then with Opal.
export class OpalERBProcessor extends RubyProcessor {
  static extensions = ["opalerb"];

  constructor(...args) {
    super(...args);
    this.sourceValue = prepareErb(this.sourceValue, this.filename);
  }

  get requires() {
    return ["erb", ...super.requires];
  }

  set requires(_value) {}
}

// Renders a Ruby ERB template at build time with the builder's ERB runner.
function renderTemplate(processor) {
  const run = processor.erbRunner;
  if (!run) throw new Error(`no ERB runner to render ${processor.filename}`);
  return renderErb(processor.sourceValue, { file: processor.absPath || processor.filename, run });
}

// .rb.erb: a Ruby ERB template, rendered at build time, whose result is
// compiled with Opal. Not cached (the template may read files, ENV, ...).
export class RubyERBProcessor extends RubyProcessor {
  static extensions = ["rb.erb"];

  get compiled() {
    if (!this.compiledValue) {
      const result = renderTemplate(this);
      this.sourceValue = result.endsWith("\n") ? result : result + "\n";
      this.originalSourceValue = this.sourceValue;
      const compiler = new Compiler(this.sourceValue, this.compilerOptions);
      compiler.compile();
      if (this.options.cache_fragments) this.compiler = compiler;
      this.compiledValue = this.resultOf(compiler);
    }
    return this.compiledValue;
  }
}

// .js.erb (any .erb): a Ruby ERB template, rendered at build time, whose
// result is JavaScript, loaded as the module of the file.
export class ERBProcessor extends Processor {
  static extensions = ["erb"];

  get source() {
    if (this.renderedValue === undefined) {
      const result = renderTemplate(this);
      const moduleName = Compiler.moduleName(this.filename);
      this.renderedValue = `Opal.modules[${rubyInspect(moduleName)}] = function() {${result}};`;
    }
    return this.renderedValue;
  }

  // one segment per line, as for JS files
  get sourceMap() {
    return JsProcessor.prototype.lineSourceMap.call(this, this.source);
  }
}

// In the order of lib/opal/builder/processor.rb.
export const PROCESSORS = [JsProcessor, RubyProcessor, OpalERBProcessor, RubyERBProcessor, ERBProcessor];
