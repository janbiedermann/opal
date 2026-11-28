// Per-line code-coverage counters for the `coverage` compiler option.
//
// Every statement in a statement list gets a preceding OpalCoverageHit for
// its starting line. The file's counter array is registered where the file
// body starts: nodes/top.mjs turns compiler.coverageData into the $cov$
// scope temp of the file function, which every hit in the file closes over.
// The registry lives in opal/runtime/coverage.js.
//
// Interpolation and backtick bodies stay out (their statements are not the
// file's line-executed statements), as do runtime-mode files (the
// opal/runtime splice). A backtick block itself counts as a line like any
// other statement: nodes/begin.mjs routes the lists holding one through the
// paths that close themselves, where a hit is just another statement.
import { mapChildren } from "./walk.mjs";

// Nodes whose statements don't run as lines of the file. defined? never
// evaluates its argument (nodes/defined.mjs reads the tree, not runs it).
const OPAQUE = new Set(["EmbeddedStatementsNode", "XStringNode", "InterpolatedXStringNode", "DefinedNode"]);

export function coverage(compiler, ast) {
  if (!compiler.isCoverage || compiler.isRuntimeMode) return ast;

  const source = compiler.source;
  const lines = new Set();

  // Skip compiler-made statements (no source location, or synthetic nodes of
  // the earlier rewrites): their lines are not lines of the file.
  const countable = (node) => node.location != null && node.synthetic !== true;

  const walk = (node) => {
    if (OPAQUE.has(node.type)) return node;

    // The guard of a pattern match (`in X if cond`) is an IfNode/UnlessNode
    // wrapping the pattern: normalize (a later pass) takes its
    // statements.body[0] as the pattern node itself, so the hit insertion
    // below must not run on that list - a hit there becomes the pattern.
    if (node.type === "InNode" && (node.pattern?.type === "IfNode" || node.pattern?.type === "UnlessNode")) {
      const guard = node.pattern;
      guard.predicate = walk(guard.predicate);
      guard.statements = mapChildren(guard.statements, walk);
      if (node.statements) node.statements = walk(node.statements);
      return node;
    }

    if (node.type === "StatementsNode") {
      const body = [];
      for (const stmt of node.body) {
        if (countable(stmt)) {
          const line = compiler.lineOf(stmt);
          if (line != null) {
            lines.add(line);
            body.push({ type: "OpalCoverageHit", location: stmt.location, line });
          }
        }
        body.push(walk(stmt));
      }
      node.body = body;
      return node;
    }

    return mapChildren(node, walk);
  };

  ast = walk(ast);

  // Ruby's count of the file's lines (the length of its result array).
  let total = 0;
  for (let i = 0; i < source.length; i++) if (source.charCodeAt(i) === 10) total++;
  if (total === 0 || !source.endsWith("\n")) total++;
  compiler.coverageData = { total, lines: [...lines].sort((a, b) => a - b) };
  return ast;
}
