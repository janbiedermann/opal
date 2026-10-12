// Source-map "mirror" sources for x-strings (the `xstring_source_maps` option,
// plan of record in VSDEBUG.md §5a(ii)).
//
// An x-string body is spliced verbatim into the generated JavaScript, so a map
// of the Ruby file alone can only point the mappings inside a body at the
// surrounding Ruby text: a stack frame in the body, or a breakpoint on the
// JavaScript, lands on a line of Ruby. A mirror source gives each body its own
// coordinate space: a pseudo file `<file>.x<N>.js` holding the body inside a
// function shell, which every mapping of the body's own text points at. The
// `#{}` interpolations keep mapping to the Ruby file, since their generated
// code is compiled from Ruby.
//
// The mirror is also a real file in a directory build (Builder#writeDirectory
// writes it beside the copied Ruby sources), so the editor can open the body as
// JavaScript and read it while debugging.

// The mirror's body starts after these lines (the comment and the `function`).
const WRAPPER_LINES = 2;

export function xstrMirrorName(file, index) {
  return `${file}.x${index}.js`;
}

// Line starts of a string, as SourceMapFile keeps them for the Ruby source.
function lineStarts(text) {
  const starts = [0];
  for (let i = 0; i < text.length; i++) if (text.charCodeAt(i) === 10) starts.push(i + 1);
  return starts;
}

function lineOf(offset, starts) {
  let low = 0;
  let high = starts.length - 1;
  while (low < high) {
    const mid = (low + high + 1) >> 1;
    if (starts[mid] <= offset) low = mid;
    else high = mid - 1;
  }
  return low;
}

export class XstrRegion {
  // file: the compiled file's name; index: the x-string's place in the file
  // (in compile order); source: the Ruby source; node: the XStringNode or
  // InterpolatedXStringNode; parts: the xstrChildren() list, whose OpalXstrPart
  // entries are the literal JavaScript and whose other entries are the `#{}`
  // (or `#@foo`) interpolations; rubyLine: the 1-based line the x-string starts
  // on (the caller has the file's line table, this one only needs the body's).
  constructor(file, index, source, node, parts, rubyLine = 0) {
    this.file = file;
    this.index = index;
    this.node = node;

    let start = null;
    let end = null;
    for (const part of parts) {
      const location = part.location;
      if (!location) continue;
      if (start === null || location.start < start) start = location.start;
      if (end === null || location.end > end) end = location.end;
    }
    // An x-string with no parts at all (`%x{}`) has no body to mirror.
    this.bodyStart = start;
    this.bodyEnd = end;
    this.body = start === null ? "" : source.slice(start, end);
    this.starts = lineStarts(this.body);
    // 1-based line of the x-string in the Ruby source, for the header comment.
    this.rubyLine = rubyLine || 0;
  }

  get isEmpty() { return this.bodyStart === null; }

  // The map's source name (and, in a directory build, the file name).
  get name() { return xstrMirrorName(this.file, this.index); }

  // The body verbatim inside a function shell, so the mirror is a JavaScript
  // program on its own: the shell lines carry no mapping, and the body keeps
  // the columns it has in the generated code.
  get content() {
    if (this.contentValue === undefined) {
      this.contentValue = `// Opal: the x-string #${this.index} of ${this.file}, at Ruby line ${this.rubyLine}\n` +
        `function opal_xstr_${this.index}() {\n${this.body}\n}\n`;
    }
    return this.contentValue;
  }

  // [0-based line, 0-based column] in the mirror file of an offset into the body.
  position(offset) {
    const line = lineOf(offset, this.starts);
    return [WRAPPER_LINES + line, offset - this.starts[line]];
  }

  // The node carried by a fragment of the body's literal JavaScript: the map
  // builder turns it into a segment pointing at this region's mirror source.
  partNode(part) {
    return { type: "OpalXstrBodyPart", location: part.location, region: this, offset: part.location.start - this.bodyStart };
  }
}
