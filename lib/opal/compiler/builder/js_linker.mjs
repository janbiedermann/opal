// A module linker: inlines a graph of JavaScript modules - ES modules
// (.mjs files with import/export statements) and CommonJS modules (.cjs
// files, .json files, and .js/.mjs files whose body uses module.exports/
// exports or sits inside a CJS graph) - into one classic script expression
// that evaluates to the entry module's exports. The builder uses it for
// literal `require "x.mjs" / "x.js" / "x.cjs"` asks (the JS compiler in
// opal-parser, the vendored npm packages under stdlib/dependencies).
//
// ES modules: the linker reads import/export statements at the start of a
// line (top level in formatted code) and handles the forms Opal's own
// modules use:
//   import { a, b as c } from "./x.mjs";   import * as ns from "./x.mjs";
//   import d from "./x.mjs";               import "./x.mjs";
//   export function/class/const/let/var name ...
//   export { a, b as c };                  export { a } from "./x.mjs";
//   export * from "./x.mjs";               export default expression;
// `node:` modules come from process.getBuiltinModule (Node.js only) and
// import.meta.url becomes the module file's URL - or, with the `bundleUrl`
// option, one shared `__bundleUrl` naming the bundle itself, which is what a
// packaged exe needs (see assembleLinked). Exports are copied when a
// module has finished evaluating, so a graph of pure ESM imports must not
// have cycles and exported bindings must not be reassigned later.
//
// CommonJS modules: the linker scans require("literal") call sites with a
// string/comment-aware scan (template interpolations and dynamic
// require(expr) calls stay out of the graph; so does a regex literal
// containing unescaped quotes). A relative specifier resolves with node's
// extension probes (exact, .js, .cjs, .mjs, .json, /index.*) and joins the
// graph; a node builtin (bare or node:) becomes __builtin; anything else
// (an optional native like bufferutil) stays a plain require() against the
// build's __nativeRequire seam. CJS modules get node's wrapper shape
// (module, exports, require) with the module object cached before the body
// runs, so a CJS cycle carries node's partial-exports semantics instead of
// an error.
//
// Mixed graphs: an ESM import of a CJS module binds node's interop - the
// namespace is module.exports, with `default` added at the wrapper tail.
import { readFileSync, statSync } from "node:fs";
import { builtinModules } from "node:module";
import { dirname, resolve, relative } from "node:path";
import { pathToFileURL } from "node:url";

export class LinkError extends Error {}

const IDENT = String.raw`[A-Za-z_$][\w$]*`;

// The name assembleLinked declares when linkModules was told `bundleUrl` (see
// the header): every import.meta.url of the graph reads it.
const BUNDLE_URL = "__bundleUrl";

export function hasModuleSyntax(source) {
  return /^(?:import|export)\b/m.test(source);
}

// A CJS entry marker: the file exports through node's module shape. A JS
// file without it (Opal's own runtime files, compiled gem .js trees) is a
// side-effect script and stays spliced verbatim.
export function hasCommonJsExports(source) {
  return /\bmodule\.exports\b/.test(source) || /^[ \t]*exports\.[A-Za-z_$]/m.test(source);
}

// Returns the script (an expression) for the module graph of entryPath.
//
// Options:
//   root      module ids are paths relative to it (default: the entry's
//             directory)
//   registry  a JS expression for an object where the script keeps its
//             modules ({modules, cache, cjs}), shared by scripts that use
//             the same one (default: private to the script)
//   linked    a Set of module paths: those in it are not included (an
//             earlier script with the same registry has them), and the
//             included ones are added
export function link(entryPath, options = {}) {
  return assembleLinked(linkModules(entryPath, options));
}

// The module graph of entryPath (options as for link): { entry, registry,
// paths, modules: [{ id, kind, body, exports, stars, imports }] } in
// evaluation order, for assembleLinked. `kind` is "esm", "cjs" or "json";
// `exports` are [name, expression] pairs (ESM only), `stars` the ids of
// `export *` sources (or { expr } for node: modules), `imports` a Map of
// the ids a module requires to the Set of names it uses from each ("*" for
// all of them, the only form CJS edges can have).
export function linkModules(entryPath, { root = dirname(entryPath), registry = null, linked = null, bundleUrl = false } = {}) {
  const modules = new Map(); // path -> transformed module
  const order = [];
  const visiting = [];
  const edgeCjs = []; // the kind of the edge that pulled visiting[j] in

  const classify = (path, source) => {
    if (path.endsWith(".json")) return "json";
    if (path.endsWith(".cjs")) return "cjs";
    if (hasModuleSyntax(source)) return "esm";
    return "cjs"; // inside a graph, an unmarked .js/.mjs is still a CJS module
  };

  const load = (path, incomingCjs) => {
    if (modules.has(path) || (linked && linked.has(path))) return;
    const at = visiting.indexOf(path);
    if (at >= 0) {
      const cycleKinds = edgeCjs.slice(at + 1).concat(incomingCjs);
      if (!cycleKinds.includes(true)) {
        const cycle = [...visiting.slice(at), path].map((p) => relative(root, p));
        throw new LinkError(`import cycle: ${cycle.join(" -> ")}`);
      }
      return; // a CJS edge in the cycle: node's partial-exports semantics
    }
    visiting.push(path);
    edgeCjs.push(incomingCjs);
    const source = readFileSync(path, "utf8");
    const kind = classify(path, source);
    let module;
    if (kind === "json") {
      // a .json module keeps node's shape: the parsed value, embedded as a
      // literal (JSON text is a valid JavaScript expression).
      module = { kind, body: `module.exports = ${JSON.stringify(JSON.parse(source))};`, exports: [], stars: [], imports: new Map(), deps: [] };
    } else if (kind === "esm") {
      module = { kind, ...transform(source, path, root, bundleUrl) };
    } else {
      module = { kind, ...transformCjs(source, path, root, bundleUrl) };
    }
    for (const dep of module.deps) load(dep, kind === "cjs");
    visiting.pop();
    edgeCjs.pop();
    modules.set(path, module);
    order.push(path);
  };
  load(resolve(entryPath), false);
  if (linked) for (const path of order) linked.add(path);

  // node's interop for an ESM body importing a CJS module: mark those
  // targets so their wrapper tail adds `default`. (A CJS module shared
  // through the `linked` set gets the mark only in the graph that included
  // it, like the export-pruning id suffix already implies.)
  const byId = new Map(order.map((p) => [moduleId(root, p), modules.get(p)]));
  for (const module of modules.values()) {
    if (module.kind !== "esm") continue;
    for (const id of module.imports.keys()) {
      const target = byId.get(id);
      if (target && target.kind !== "esm") target.esmImported = true;
    }
  }

  return {
    entry: moduleId(root, resolve(entryPath)),
    registry,
    bundleUrl,
    paths: order.slice(),
    modules: order.map((path) => {
      const { kind, body, exports, stars, imports, esmImported } = modules.get(path);
      return { id: moduleId(root, path), kind, body, exports, stars, imports, esmImported };
    }),
  };
}

// The names of the modules' exports that some module uses, over linked
// graphs (linkModules results) that share their modules: a Map of module
// id to a Set of names, or "*" for all of them (entry modules, modules
// imported as namespaces, `export *` sources, and all CJS edges - a CJS
// module's exports are not statically analyzable, so it never prunes).
export function usedExports(graphs) {
  const used = new Map();
  const use = (id, names) => {
    if (used.get(id) === "*") return;
    if (names === "*") return used.set(id, "*");
    if (!used.has(id)) used.set(id, new Set());
    for (const name of names) used.get(id).add(name);
  };
  for (const graph of graphs) {
    use(graph.entry, "*");
    for (const module of graph.modules) {
      for (const [id, names] of module.imports) use(id, names);
      for (const id of module.stars) if (typeof id === "string") use(id, "*");
    }
  }
  return used;
}

// The script of a linked graph. With `used` (see usedExports) an ES module
// only exports what is used, and the module ids in the registry get
// `idSuffix` (so that modules with left-out exports aren't shared with
// scripts that use other exports). A graph with no CJS modules assembles
// byte-for-byte as before: the __require dispatcher and the wrappers of
// its modules are the ES-module forms.
export function assembleLinked(graph, { used = null, idSuffix = "" } = {}) {
  const id = (moduleIdString) => JSON.stringify(JSON.parse(moduleIdString) + idSuffix);
  const hasCjs = graph.modules.some((m) => m.kind !== "esm");
  const store = graph.registry ? `${graph.registry} || (${graph.registry} = { modules: {}, cache: {} })` : "{ modules: {}, cache: {} }";
  const parts = ["(function() {", '"use strict";', `var __registry = ${store}, __modules = __registry.modules, __cache = __registry.cache;`];
  if (graph.bundleUrl) {
    // The bundle's own URL, for the modules whose `import.meta.url` the linker
    // would otherwise bake as the checkout of the machine that built the
    // bundle: a packaged exe (tasks/opal_bundle/bundle.mjs) runs anywhere. In a
    // SEA argv[1] is the first program argument, which only ever feeds guarded
    // lookups (paths.mjs checks the tree really is there).
    parts.push('var __bundleUrl = process.getBuiltinModule("node:url").pathToFileURL(process.argv[1] || process.execPath).href;');
  }
  if (hasCjs) {
    parts.push("var __cjs = __registry.cjs || (__registry.cjs = {});",
      "function __require(id) { var w = __cjs[id]; if (w) { var m = __cache[id]; if (!m) { m = __cache[id] = { exports: {} }; w(m, m.exports, __nativeRequire); } return m.exports; } var e = __cache[id]; if (!e) { e = __cache[id] = {}; __modules[id](e); } return e; }",
      "function __builtin(name) { return process.getBuiltinModule(name); }",
      'var __nativeRequire = (typeof require === "function") ? require : function (name) { throw new Error("js_linker: no require for " + name); };');
  } else {
    parts.push("function __require(id) { var m = __cache[id]; if (!m) { m = __cache[id] = {}; __modules[id](m); } return m; }",
      "function __builtin(name) { return process.getBuiltinModule(name); }");
  }
  for (const module of graph.modules) {
    const body = idSuffix ? module.body.replace(/__require\(("[^"]*")\)/g, (_, m) => `__require(${id(m)})`) : module.body;
    if (module.kind === "cjs" || module.kind === "json") {
      const params = module.kind === "json" ? "(module)" : "(module, exports, require)";
      const interop = module.esmImported ? "\nmodule.exports.default = module.exports;" : "";
      parts.push(`__cjs[${id(module.id)}] = function ${params} {`, body + interop, "};");
      continue;
    }
    const keep = used ? used.get(module.id) : "*";
    const assigns = [];
    for (const star of module.stars) {
      const source = typeof star === "string" ? `__require(${id(star)})` : star.expr;
      assigns.push(`(function(m) { for (var k in m) if (k !== "default" && !(k in __exports)) __exports[k] = m[k]; })(${source});`);
    }
    for (const [name, expr] of module.exports) {
      if (keep === "*" || (keep && keep.has(name))) assigns.push(`__exports[${JSON.stringify(name)}] = ${expr};`);
    }
    parts.push(`__modules[${id(module.id)}] = function(__exports) {`, body + "\n" + assigns.join("\n"), "};");
  }
  parts.push(`return __require(${id(graph.entry)});`, "})()");
  return parts.join("\n");
}

function moduleId(root, path) {
  return JSON.stringify(relative(root, path));
}

const BUILTINS = new Set(builtinModules);

// node's CJS resolution for a literal require(): exact path, then the
// extensions, then the index forms. Only relative and absolute specifiers
// resolve; bare names never join the graph (builtins became __builtin
// before this call, the rest stay dynamic).
const CJS_EXTS = ["", ".js", ".cjs", ".mjs", ".json"];
const CJS_INDEXES = ["/index.js", "/index.cjs", "/index.mjs"];

function isFile(path) {
  try { return statSync(path).isFile(); } catch { return false; }
}

function resolveCjsPath(fromDir, spec) {
  if (!(spec.startsWith("./") || spec.startsWith("../") || spec === "." || spec === ".." || spec.startsWith("/"))) return null;
  const base = resolve(fromDir, spec);
  for (const ext of CJS_EXTS) if (isFile(base + ext)) return base + ext;
  for (const index of CJS_INDEXES) if (isFile(base + index)) return base + index;
  return null;
}

function builtinRef(spec) {
  if (spec.startsWith("node:")) return spec;
  if (BUILTINS.has(spec)) return spec;
  return null;
}

// The CJS transform: rewrite the literal require() call sites, leaving
// everything else (including the line layout, for stack traces) alone.
function transformCjs(source, path, root, bundleUrl = false) {
  const deps = [];
  const imports = new Map(); // module id -> "*"
  const dir = dirname(path);
  const n = source.length;
  let out = "";
  let i = 0;
  while (i < n) {
    const c = source[i];
    if (c === "/" && source[i + 1] === "/") {
      const end = source.indexOf("\n", i);
      const to = end === -1 ? n : end;
      out += source.slice(i, to);
      i = to;
      continue;
    }
    if (c === "/" && source[i + 1] === "*") {
      const end = source.indexOf("*/", i + 2);
      const to = end === -1 ? n : end + 2;
      out += source.slice(i, to);
      i = to;
      continue;
    }
    if (c === '"' || c === "'" || c === "`") {
      let j = i + 1;
      while (j < n) {
        if (source[j] === "\\") j += 2;
        else if (source[j] === c) { j++; break; }
        else j++;
      }
      out += source.slice(i, j);
      i = j;
      continue;
    }
    if (c === "r" && !/[A-Za-z0-9_$.]/.test(source[i - 1] ?? "") && /^require\b/.test(source.slice(i))) {
      // read require ( "spec" ) by hand: the specifier must be a plain
      // string literal, and the scan must not mistake comments or strings
      // for call sites (nor a method named require on a receiver, which
      // the identifier check above rejects).
      let j = i + 7; // past "require"
      const ws = () => { while (j < n && (source[j] === " " || source[j] === "\t" || source[j] === "\n" || source[j] === "\r")) j++; };
      ws();
      let end = -1;
      let spec = null;
      if (source[j] === "(") {
        j++;
        ws();
        const q = source[j];
        if (q === '"' || q === "'") {
          const parts = [];
          let k = j + 1;
          let closed = false;
          while (k < n) {
            const ch = source[k];
            if (ch === "\\") { parts.push(source[k + 1]); k += 2; continue; }
            if (ch === q) { closed = true; break; }
            if (ch === "\n") break;
            parts.push(ch);
            k++;
          }
          if (closed) {
            j = k + 1;
            ws();
            if (source[j] === ")") { end = j + 1; spec = parts.join(""); }
          }
        }
      }
      if (end !== -1) {
        const builtin = builtinRef(spec);
        const target = builtin ? null : resolveCjsPath(dir, spec);
        if (builtin) {
          out += `__builtin(${JSON.stringify(builtin)})`;
          i = end;
          continue;
        }
        if (target) {
          deps.push(target);
          const id = moduleId(root, target);
          imports.set(id, "*");
          out += `__require(${id})`;
          i = end;
          continue;
        }
      }
      out += "require"; // a dynamic or unresolved require: the wrapper's
      i += 7;          // require parameter answers at run time
      continue;
    }
    out += c;
    i++;
  }
  const body = out.replace(/\bimport\.meta\.url\b/g, bundleUrl ? BUNDLE_URL : JSON.stringify(pathToFileURL(path).href));
  return { body, deps, exports: [], stars: [], imports };
}

function parseSpecifiers(list) {
  return list.split(",").map((s) => s.trim()).filter(Boolean).map((s) => {
    const m = new RegExp(`^(${IDENT}|default)(?:\\s+as\\s+(${IDENT}|default))?$`).exec(s);
    if (!m) throw new LinkError(`unsupported import/export specifier: ${s}`);
    return { imported: m[1], local: m[2] || m[1] };
  });
}

function transform(source, path, root, bundleUrl = false) {
  const deps = [];
  const exports = []; // [name, expression]
  const stars = [];
  const dir = dirname(path);
  let counter = 0;

  const imports = new Map(); // module id -> Set of names, or "*"
  const moduleRef = (spec, names = []) => {
    if (spec.startsWith("node:")) return `__builtin(${JSON.stringify(spec)})`;
    if (!spec.startsWith(".")) throw new LinkError(`${path}: can't link the package import "${spec}"`);
    const target = resolve(dir, spec);
    deps.push(target);
    const id = moduleId(root, target);
    if (names === "*" || imports.get(id) === "*") imports.set(id, "*");
    else {
      if (!imports.has(id)) imports.set(id, new Set());
      for (const name of names) imports.get(id).add(name);
    }
    return `__require(${id})`;
  };

  const lines = source.split("\n");
  const out = [];
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (!/^(?:import|export)\b/.test(line)) {
      out.push(line);
      continue;
    }
    // a statement may span lines: join until it is complete
    let stmt = line;
    const complete = (s) => /^import\s*["']/.test(s) ? /;\s*$/.test(s)
      : /^(?:import|export)\s*(?:\{|\*)/.test(s) || /^import\s/.test(s) ? /(?:from\s*["'][^"']+["']|\})\s*;\s*$/.test(s)
      : true;
    let consumed = 0;
    while (!complete(stmt) && i + consumed + 1 < lines.length) {
      consumed++;
      stmt += "\n" + lines[i + consumed];
    }
    const flat = stmt.replace(/\s+/g, " ").trim();
    let m;
    let replacement;
    if ((m = /^import ["']([^"']+)["'];?$/.exec(flat))) {
      replacement = `${moduleRef(m[1])};`;
    } else if ((m = new RegExp(`^import \\* as (${IDENT}) from ["']([^"']+)["'];?$`).exec(flat))) {
      replacement = `const ${m[1]} = ${moduleRef(m[2], "*")};`;
    } else if ((m = new RegExp(`^import (?:(${IDENT})\\s*,?\\s*)?(?:\\{([^}]*)\\})? ?from ["']([^"']+)["'];?$`).exec(flat))) {
      const names = [...(m[1] ? ["default"] : []), ...(m[2] ? parseSpecifiers(m[2]).map((sp) => sp.imported) : [])];
      const ref = moduleRef(m[3], names);
      const tmp = `__m${counter++}`;
      const decls = [`const ${tmp} = ${ref};`];
      if (m[1]) decls.push(`const ${m[1]} = ${tmp}.default;`);
      if (m[2]) {
        const specs = parseSpecifiers(m[2]);
        if (specs.length) decls.push(`const { ${specs.map((s) => (s.imported === s.local ? s.local : `${s.imported}: ${s.local}`)).join(", ")} } = ${tmp};`);
      }
      replacement = decls.join(" ");
    } else if ((m = /^export \* from ["']([^"']+)["'];?$/.exec(flat))) {
      // (a module id, or the expression of a node: module)
      const ref = moduleRef(m[1], "*");
      stars.push(m[1].startsWith("node:") ? { expr: ref } : ref.slice("__require(".length, -1));
      replacement = "";
    } else if ((m = /^export \{([^}]*)\} from ["']([^"']+)["'];?$/.exec(flat))) {
      const tmp = `__m${counter++}`;
      replacement = `const ${tmp} = ${moduleRef(m[2], parseSpecifiers(m[1]).map((sp) => sp.imported))};`;
      for (const s of parseSpecifiers(m[1])) exports.push([s.local, `${tmp}.${s.imported}`]);
    } else if ((m = /^export \{([^}]*)\};?$/.exec(flat))) {
      for (const s of parseSpecifiers(m[1])) exports.push([s.local, s.imported]);
      replacement = "";
    } else if ((m = /^export default /.exec(line))) {
      exports.push(["default", "__default"]);
      out.push(line.replace(/^export default /, "const __default = "));
      continue;
    } else if ((m = new RegExp(`^export ((?:async )?function\\*? ?(${IDENT})|class (${IDENT})|(?:const|let|var) (${IDENT}))`).exec(line))) {
      const name = m[2] || m[3] || m[4];
      exports.push([name, name]);
      out.push(line.slice("export ".length));
      continue;
    } else {
      throw new LinkError(`${path}: unsupported statement: ${flat.slice(0, 80)}`);
    }
    out.push(replacement);
    // keep the line count (for stack traces)
    for (let k = 0; k < consumed; k++) out.push("");
    i += consumed;
  }

  const body = out.join("\n").replace(/\bimport\.meta\.url\b/g, bundleUrl ? BUNDLE_URL : JSON.stringify(pathToFileURL(path).href));
  if (/\bimport\s*\(/.test(body.replace(/\/\/.*$/gm, ""))) {
    // dynamic import() stays as it is (works in ES module output only)
  }
  return { body, deps, exports, stars, imports };
}
