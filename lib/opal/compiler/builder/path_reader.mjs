// Reads files from Opal's load paths. Port of the former Ruby
// lib/opal/path_reader.rb.
import { readFileSync, existsSync } from "node:fs";
import { isAbsolute, dirname, basename } from "node:path";
import { FileFinder } from "./file_finder.mjs";

export const DEFAULT_EXTENSIONS = [".js", ".js.rb", ".rb", ".opalerb"];
const RELATIVE_PATH = /^\.?\.\//;

export class PathReader {
  constructor(paths = [], extensions = DEFAULT_EXTENSIONS) {
    this.fileFinder = new FileFinder();
    this.fileFinder.appendPaths(...paths);
    this.fileFinder.appendExtensions(...extensions);
  }

  // The file's source as UTF-8 text, or null if it isn't found.
  read(path) {
    const fullPath = this.expand(path);
    if (fullPath == null || !existsSync(fullPath)) return null;
    return decodeSource(readFileSync(fullPath));
  }

  expand(path) {
    if (isAbsolute(path)) {
      // CRuby's require loads an absolute path directly; hike the
      // extensions in place for it (the absolute_path-rooted fixture
      // names of a ruby/spec build reach require() this way).
      return this.fileFinder.match(dirname(path), basename(path));
    }
    if (RELATIVE_PATH.test(path)) return path;
    return this.fileFinder.find(path);
  }

  get paths() {
    return this.fileFinder.paths;
  }

  get extensions() {
    return this.fileFinder.extensions;
  }

  appendPaths(...paths) {
    this.fileFinder.appendPaths(...paths);
  }
}

// Decodes a source file: UTF-8 unless an encoding magic comment on the first
// two lines names another encoding TextDecoder knows (the parser works on UTF-8
// text).
export function decodeSource(buffer) {
  const head = buffer.subarray(0, 400).toString("latin1");
  const m = /^(?:#![^\n]*\n)?#.*(?:en)?coding[:=]\s*([\w.-]+)/m.exec(head.split("\n").slice(0, 2).join("\n"));
  const encoding = m && m[1].toLowerCase();
  // ISO-8859-1 one byte per character (TextDecoder's "iso-8859-1" is
  // Windows-1252), so the compiler gets the exact bytes back
  if (encoding === "iso-8859-1" || encoding === "iso8859-1") return buffer.toString("latin1");
  if (encoding && !["utf-8", "utf8", "binary", "ascii-8bit", "us-ascii"].includes(encoding)) {
    try {
      return new TextDecoder(encoding).decode(buffer);
    } catch {
      // unknown to TextDecoder: read as UTF-8
    }
  }
  return new TextDecoder("utf-8").decode(buffer);
}
