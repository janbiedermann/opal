// The parser generators' shared write: a generated module (parser.mjs and
// its kind) is imported by running specs while npm pack regenerates it in
// the tree (spec/lib/parser/package_install.test.mjs runs build-parser
// during the very node --test batch that imports the others), so plain
// writeFileSync truncation can be read mid-write. A sibling temp plus a
// rename is atomic on one filesystem: readers see the old file or the new
// one, never a splice.
import { renameSync, writeFileSync } from "node:fs";

export function writeFileAtomic(target, content) {
  const tmp = `${target}.tmp-${process.pid}`;
  writeFileSync(tmp, content);
  renameSync(tmp, target);
}
