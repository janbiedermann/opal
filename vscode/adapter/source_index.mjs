// The dir-mode artifact's source-map tables (VSDEBUG.md §11 M-B.0/B1):
// every <out>/opal/<version>/**/*.map is decoded once with the compiler's
// own VLQ reader (no new dependency), and its sources - the Ruby files (the
// absolute editor paths the M-A map bridge guarantees) and the x-string
// mirror sources - are indexed both ways:
//   source line -> generated positions (for setBreakpoints),
//   generated position -> source line (for stackTrace).
// The map's line numbers are 0-based, its fields are deltas; DAP lines are
// 1-based; CDP lineNumbers are 0-based. The conversion lives here alone.
import { readdirSync, readFileSync } from "node:fs";
import { join, dirname, resolve } from "node:path";
import { pathToFileURL, fileURLToPath } from "node:url";
import { decodeMappings } from "../../lib/opal/compiler/source_map/vlq.mjs";

const MAP_EXT = ".map";

function walk(dir) {
  const found = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const p = join(dir, entry.name);
    if (entry.isDirectory()) found.push(...walk(p));
    else found.push(p);
  }
  return found;
}

export class SourceIndex {
  // OUT is the artifact root (the directory holding index.js and opal/).
  constructor(out) {
    this.out = out;
    this.bySource = new Map(); // resolved source path -> {entry, sourceIndex}
    this.byScriptUrl = new Map(); // script url -> entry
    const opalDir = join(out, "opal");
    for (const version of readdirSync(opalDir).filter((e) => e !== "src" && !e.startsWith("."))) {
      for (const file of walk(join(opalDir, version))) {
        if (file.endsWith(MAP_EXT)) this.addMap(file);
      }
    }
  }

  // One .map plus its script: scriptUrl is the fileURL of the sibling .js
  // (the very url node's Debugger.scriptParsed reports for a CJS module),
  // sources resolve against sourceRoot - against the MAP FILE'S OWN
  // DIRECTORY AS A DIRECTORY: a base URL without the trailing slash drops
  // the last segment and buries every mirror one level off (VSDEBUG.md
  // §11 trap 4).
  addMap(mapFile) {
    const map = JSON.parse(readFileSync(mapFile, "utf8"));
    const mapDir = new URL("./", pathToFileURL(resolve(mapFile)));
    const base = new URL(`${map.sourceRoot || "."}/`, mapDir);
    const resolved = map.sources.map((s) =>
      (s.startsWith("/") ? s : fileURLToPath(new URL(s, base))));
    const scriptUrl = pathToFileURL(resolve(dirname(mapFile), mapFile.slice(0, -MAP_EXT.length) + ".js")).href;

    // table[sourceIndex]: Map<origLine1, segments ascending by genCol> and
    // genLine0 -> the same segments (the reverse walk stays per-line, the
    // whole corelib map is too big to scan per frame).
    const groups = decodeMappings(map.mappings);
    const table = resolved.map(() => new Map());
    const byGenLine = new Map();
    let srcIdx = 0, origLine = 0, origCol = 0;
    for (let genLine = 0; genLine < groups.length; genLine += 1) {
      let genCol = 0;
      for (const seg of groups[genLine]) {
        genCol += seg[0];
        if (seg.length < 4) continue;
        srcIdx += seg[1]; origLine += seg[2]; origCol += seg[3];
        if (srcIdx < 0 || srcIdx >= table.length) continue;
        const s = { origLine0: origLine, origCol0: origCol, genLine0: genLine, genCol0: genCol };
        const line = origLine + 1;
        if (!table[srcIdx].has(line)) table[srcIdx].set(line, []);
        table[srcIdx].get(line).push(s);
        if (!byGenLine.has(genLine)) byGenLine.set(genLine, []);
        byGenLine.get(genLine).push({ ...s, src: srcIdx });
      }
    }
    const entry = { mapFile, scriptUrl, table, byGenLine, resolved };
    for (const [i, src] of resolved.entries()) this.bySource.set(src, { entry, sourceIndex: i });
    this.byScriptUrl.set(scriptUrl, entry);
  }

  // Ruby/editor path -> generated CDP positions for one 1-based source
  // line. The lookup tolerates the path spellings an editor may send by
  // also trying the resolved form.
  generatedFor(sourcePath, line1) {
    let hit = this.bySource.get(sourcePath);
    if (!hit) hit = this.bySource.get(resolve(sourcePath));
    if (!hit) return null;
    const segs = hit.entry.table[hit.sourceIndex].get(line1);
    if (!segs || segs.length === 0) return null;
    return { entry: hit.entry, segs };
  }

  // generated position -> {path, line} in the original source: an exact
  // column match wins, else snap to the first segment mapped on that
  // generated line (js-debug does the same; a call site mapped once per
  // line is why an exact hit is rare mid-line).
  originalFor(scriptUrl, genLine0, genCol0) {
    const entry = this.byScriptUrl.get(scriptUrl);
    if (!entry) return null;
    const segs = entry.byGenLine.get(genLine0);
    if (!segs) return null;
    let first = null;
    for (const s of segs) {
      if (s.genCol0 === genCol0) return { path: entry.resolved[s.src], line: s.origLine0 + 1 };
      if (!first || s.genCol0 < first.genCol0) first = s;
    }
    return first ? { path: entry.resolved[first.src], line: first.origLine0 + 1 } : null;
  }
}
