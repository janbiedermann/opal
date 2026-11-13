// Transforms a regular expression from Ruby syntax to JS syntax, as much
// as possible. Used by the compiler at compile time (nodes/regexp.mjs) and
// by the runtime (Opal.transform_regexp in runtime/regexp.rb).

// A map of some Ruby regexp patterns to their JS representations
const REGEXP_EQUIVALENTS = new Map(Object.entries({
  "\\h": "[\\dA-Fa-f]",
  "\\H": "[^\\dA-Fa-f]",
  "\\e": "\\x1b",
  "\\a": "\\x07",

  // Invalid cases in JS Unicode mode
  "\\_": "_",
  "\\~": "~",
  "\\#": "#",
  "\\'": "'",
  '\\"': '"',
  "\\ ": " ",
  "\\=": "=",
  "\\!": "!",
  "\\%": "%",
  "\\&": "&",
  "\\<": "<",
  "\\>": ">",
  "\\@": "@",
  "\\:": ":",
  "\\`": "`",

  // POSIX classes
  "[:alnum:]": "\\p{Alphabetic}\\p{Number}", // Alphanumeric characters
  "[:alpha:]": "\\p{Alphabetic}", // Alphabetic characters
  "[:blank:]": "\\p{Space_Separator}\\t", // Space and tab
  "[:cntrl:]": "\\p{Control}", // Control characters
  "[:digit:]": "\\d", // Digits
  "[:graph:]": "\\p{Alphabetic}\\p{Number}\\p{Punctuation}\\p{Symbol}", // Visible characters
  "[:lower:]": "\\p{Lowercase_Letter}", // Lowercase letters
  "[:print:]": "\\p{Alphabetic}\\p{Number}\\p{Punctuation}\\p{Symbol}\\p{Space_Separator}", // Visible characters and spaces
  "[:punct:]": "\\p{Punctuation}", // Punctuation characters
  "[:space:]": "\\p{White_Space}", // Whitespace characters
  "[:upper:]": "\\p{Uppercase_Letter}", // Uppercase letters
  "[:xdigit:]": "\\dA-Fa-f", // Hexadecimal digits
}));

// A map of some Ruby regexp patterns to their JS representations, but this set of
// representations is only applied outside of `[` and `]`.
const REGEXP_EQUIVALENTS_OUTSIDE = new Map(Object.entries({
  "\\A": "^",
  "\\z": "$",
  // a lookahead, not (?:\n?$): that would consume the trailing newline the
  // match could otherwise capture (Ruby's \Z is zero-width)
  "\\Z": "(?=\\n?$)",
  "\\-": "-",
  "\\R": "(?:\\r|\\n|\\r\\n|\\f|\\u0085|\\u2028|\\u2029)",
}));

const ESCAPES_REGEXP = /(\\.|\[:[a-z]*:\])/g;
const OUTSIDE_ESCAPES_REGEXP = /(\\.)/g;

// Escapes the u flag forbids a quantifier on; wrapped in (?:...) below.
const ASSERTION_ESCAPES = new Set(["\\A", "\\z", "\\Z", "\\b", "\\B"]);

function transformByReAndHash(regexp, transformer, hash) {
  return regexp.replace(transformer, (match, _group, offset, string) => {
    let mapped = hash.get(match) ?? match;
    // Ruby quantifies its anchors (a\A?b or a\b?b is valid Onigmo); the u
    // flag rejects a quantifier directly on ^, $, \b or a (?=...), so wrap
    // those when one follows. (The ^/$ of the character scan are already
    // emitted as groups.)
    if (ASSERTION_ESCAPES.has(match) && "?*+{".includes(string[offset + match.length])) {
      mapped = `(?:${mapped})`;
    }
    return mapped;
  });
}

// Ruby writes hex escapes with one or two digits (\x0, \x1F) and allows
// \x{...}; JS only knows \xHH (exactly two digits) and \u{...}.
function fixHexEscapes(regexp) {
  if (regexp.indexOf("\\x") === -1) return regexp;
  return regexp
    .replace(/(?<!\\)((?:\\\\)*)\\x\{([0-9A-Fa-f]+)\}/g, "$1\\u{$2}")
    .replace(/(?<!\\)((?:\\\\)*)\\x([0-9A-Fa-f])(?![0-9A-Fa-f])/g, "$1\\x0$2");
}

// JS rejects every octal escape under the u flag. Ruby's octal form starts
// with a zero (\0, \0n, \0nn); \1..\9 stay backreferences in both engines,
// untouched, and \0 followed by a non-octal is the NUL character. The
// values fit in a byte (\377 is Ruby's ceiling), so \xHH spells them.
function fixOctalEscapes(regexp) {
  if (regexp.indexOf("\\0") === -1) return regexp;
  return regexp.replace(/(?<!\\)((?:\\\\)*)\\0([0-7]{0,2})/g,
    (all, backslashes, digits) =>
      `${backslashes}\\x${parseInt(digits || "0", 8).toString(16).padStart(2, "0")}`);
}

// A hyphen in a group name (?<IP-literal>) is valid Onigmo but JavaScript
// demands an identifier, so hyphens become underscores everywhere the name
// appears: the definition, \k<name> backreferences and \g<name> calls.
function renameGroupNames(regexp) {
  const renamed = new Map();
  for (const match of regexp.matchAll(/\(\?<([A-Za-z0-9_][A-Za-z0-9_\-]*)>/g)) {
    if (match[1].includes("-")) renamed.set(match[1], match[1].replace(/-/g, "_"));
  }
  if (renamed.size === 0) return regexp;
  return regexp.replace(/\(\?<([\w-]+)>|\\k<([^<>]+)>|\\g<([^<>]+)>/g,
    (all, definition, backreference, call) => {
      const to = renamed.get(definition ?? backreference ?? call);
      if (to === undefined) return all;
      return definition ? `(?<${to}>` : backreference ? `\\k<${to}>` : `\\g<${to}>`;
    });
}

// Onigmo group-name characters; enough to tell a definition from noise.
const GROUP_NAME = /[A-Za-z0-9_][A-Za-z0-9_\-]*/y;

// One escape- and class-aware forward scan, shared by the passes that must
// see the pattern's structure. piece(text, pos) gets each piece (a single
// character, an escape, a whole "[...]" run, or - only when there is no
// named() - the opener of a "(?<name>..." group) and may return a count to
// consume past the piece; named(name, pos, end) sees a group definition's
// name and opener bounds; open(pos) and close(end, pos) bracket every
// group, pos -1 for a ")" that closes nothing.
function scanPattern(source, { piece, named, open, close }) {
  const opens = [];
  let i = 0;
  while (i < source.length) {
    const c = source[i];
    if (c === "\\") {
      i += piece ? piece(source.slice(i, i + 2), i) ?? 2 : 2;
      continue;
    }
    if (c === "[") {
      // a "]" right after "[" or "[^" is a literal; nested classes stay
      // with the run
      let end = i + 1;
      if (source[end] === "^") end++;
      if (source[end] === "]") end++;
      while (end < source.length) {
        const d = source[end];
        if (d === "\\") end += 2;
        else if (d === "]") { end++; break; }
        else { const nested = d === "[" && /\[[^\]]*\]/.exec(source.slice(end)); end += nested ? nested[0].length : 1; }
      }
      if (piece) piece(source.slice(i, end), i);
      i = end;
      continue;
    }
    if (c === "(") {
      opens.push(i);
      if (open) open(i);
      if (named && source[i + 1] === "?" && source[i + 2] === "<" && source[i + 3] !== ">") {
        GROUP_NAME.lastIndex = i + 3;
        const name = GROUP_NAME.exec(source);
        if (name !== null && source[i + 3 + name[0].length] === ">") {
          named(name[0], i, i + name[0].length + 4);
          i += name[0].length + 4;
          continue;
        }
      }
    }
    if (c === ")" && close) close(i, opens.pop() ?? -1);
    if (piece) {
      i += piece(c, i) ?? 1;
      continue;
    }
    i++;
  }
}

// Onigmo lets one pattern define the same group name several times, and
// each definition is then a capture of that name; JavaScript demands the
// name be unique. Each definition past the first therefore becomes a fresh
// name, and the caller returns the values together again by position.
// Only the definitions move: the backreferences and subexpression calls
// keep the name, which stays the first definition - the group a call or a
// backreference means, and the copies expandSubexpressions splices have
// their names stripped, so no renamed name reaches them.
function renameDuplicateGroups(regexp) {
  if (!regexp.includes("(?<")) return regexp;
  const used = new Set();
  let out = "";
  scanPattern(regexp, {
    piece: (text) => { out += text; },
    named: (name, pos, end) => {
      let to = name;
      while (used.has(to)) to = `${name}_${used.size}`;
      used.add(to);
      out += to === name ? regexp.slice(pos, end) : `(?<${to}>`;
    },
  });
  return out;
}

// index of the ")" closing the group that opens at the "(", class- and
// escape-aware.
function matchGroupClose(regexp, open) {
  let depth = 0, found = -1;
  scanPattern(regexp.slice(open), {
    open: () => depth++,
    close: (end) => { if (found === -1 && --depth === 0) found = open + end; },
  });
  return found;
}

// \g<name> is an Onigmo subexpression call: it re-expands the named
// group's pattern at the call site. The definitions stay (they are real
// groups) and each call is replaced by a copy of the body with its own
// group names stripped - JavaScript forbids one name twice in one
// pattern, and a call does not capture, as Onigmo's does not. Calls
// inside a body expand too. A recursive definition, or a \k backreference
// inside a called body, has no copy that keeps its meaning: those stay
// unexpanded and the engine rejects the pattern, the honest failure.
function expandSubexpressions(regexp) {
  if (!regexp.includes("\\g<")) return regexp;

  const definitions = new Map();
  scanPattern(regexp, {
    named: (name, pos, end) => {
      if (definitions.has(name)) return;
      const bodyEnd = matchGroupClose(regexp, pos);
      if (bodyEnd !== -1) definitions.set(name, regexp.slice(end, bodyEnd));
    },
  });

  const copies = new Map();
  const pending = new Set();

  function copyOf(name) {
    if (copies.has(name)) return copies.get(name);
    if (!definitions.has(name) || pending.has(name)) return null;
    pending.add(name);
    let body = expandCalls(definitions.get(name));
    pending.delete(name);
    // A \k backreference in a stripped copy would point outside the copy,
    // at a capture the call never fills: no faithful copy exists.
    if (body === null || body.includes("\\k<")) return null;
    const copy = `(?:${stripGroupNameDefinitions(body)})`;
    copies.set(name, copy);
    return copy;
  }

  function expandCalls(where) {
    let out = "", aborted = false;
    scanPattern(where, {
      piece: (text, pos) => {
        if (aborted) return;
        if (text[0] === "\\" && text[1] === "g" && where[pos + 2] === "<") {
          GROUP_NAME.lastIndex = pos + 3;
          const name = GROUP_NAME.exec(where);
          const callEnd = name === null ? -1 : where.indexOf(">", pos + 3 + name[0].length);
          if (callEnd !== -1) {
            const copy = copyOf(name[0]);
            if (copy === null) { aborted = true; return; }
            out += copy;
            return callEnd + 1 - pos;
          }
        }
        out += text;
      },
    });
    return aborted ? null : out;
  }

  const expanded = expandCalls(regexp);
  return expanded === null ? regexp : expanded;
}

// The \p{...} properties JS accepts with the u flag: the general categories,
// their long names and the binary properties.
const JS_UNICODE_PROPERTIES = new Set(Object.keys({
  L: 1, Lu: 1, Ll: 1, Lt: 1, Lm: 1, Lo: 1, M: 1, Mn: 1, Mc: 1, Me: 1, N: 1, Nd: 1, Nl: 1, No: 1,
  P: 1, Pc: 1, Pd: 1, Ps: 1, Pe: 1, Pi: 1, Pf: 1, Po: 1, S: 1, Sm: 1, Sc: 1, Sk: 1, So: 1,
  Z: 1, Zs: 1, Zl: 1, Zp: 1, C: 1, Cc: 1, Cf: 1, Co: 1, Cs: 1, Cn: 1,
  Cased_Letter: 1, Control: 1, Currency_Symbol: 1, Dash_Punctuation: 1, Decimal_Number: 1,
  Enclosing_Mark: 1, Final_Punctuation: 1, Format: 1, Initial_Punctuation: 1, Letter: 1,
  Letter_Number: 1, Line_Separator: 1, Lowercase_Letter: 1, Mark: 1, Math_Symbol: 1,
  Modifier_Letter: 1, Modifier_Symbol: 1, Nonspacing_Mark: 1, Number: 1, Open_Punctuation: 1,
  Other: 1, Other_Letter: 1, Other_Number: 1, Other_Punctuation: 1, Other_Symbol: 1,
  Paragraph_Separator: 1, Private_Use: 1, Punctuation: 1, Separator: 1, Space_Separator: 1,
  Spacing_Mark: 1, Surrogate: 1, Symbol: 1, Titlecase_Letter: 1, Unassigned: 1,
  Uppercase_Letter: 1,
  Alphabetic: 1, Any: 1, ASCII: 1, Assigned: 1, Bidi_Control: 1, Bidi_Mirrored: 1,
  Case_Ignorable: 1, Cased: 1, Changes_When_Casefolded: 1, Changes_When_Casemapped: 1,
  Changes_When_Lowercased: 1, Changes_When_NFKC_Casefolded: 1, Changes_When_Titlecased: 1,
  Changes_When_Uppercased: 1, Default_Ignorable_Code_Point: 1, Deprecated: 1, Diacritic: 1,
  Emoji: 1, Emoji_Component: 1, Emoji_Modifier: 1, Emoji_Modifier_Base: 1, Emoji_Presentation: 1,
  Extended_Pictographic: 1, Hyphen: 1, ID_Continue: 1, ID_Start: 1, Ideographic: 1,
  Join_Control: 1, Logical_Order_Exception: 1, Lowercase: 1, Math: 1,
  Noncharacter_Code_Point: 1, Pattern_Syntax: 1, Pattern_White_Space: 1, Quotation_Mark: 1,
  Radical: 1, Regional_Indicator: 1, Sentence_Break: 1, Soft_Dotted: 1,
  Terminal_Punctuation: 1, Unified_Ideograph: 1, Uppercase: 1, Variation_Selector: 1,
  White_Space: 1, Word: 1,
}));

// The POSIX class names Ruby accepts in \p{...} but JS doesn't; they stay as
// they were (they were never supported).
const RUBY_ONLY_PROPERTIES = new Set(["Alnum", "Alpha", "Blank", "Cntrl", "Digit", "Graph", "Lower", "Print", "Punct", "Space", "Upper", "XDigit"]);

// Ruby writes a script name bare (\p{Han}); JS only accepts bare script names
// with the v flag, so they become \p{Script=Han}. \p{^Han} is \P{Script=Han}.
function fixUnicodeProperties(regexp) {
  if (regexp.indexOf("\\p") === -1 && regexp.indexOf("\\P") === -1) return regexp;
  return regexp.replace(/(?<!\\)((?:\\\\)*)\\([pP])\{(\^)?([A-Za-z_]+)\}/g, (all, backslashes, letter, negated, name) => {
    if (JS_UNICODE_PROPERTIES.has(name) || RUBY_ONLY_PROPERTIES.has(name)) return all;
    const out = negated ? (letter === "p" ? "P" : "p") : letter;
    return `${backslashes}\\${out}{Script=${name}}`;
  });
}

// (?<name> -> (?: at all: a duplicated pattern fragment may not define
// a group name or numbered capture twice.
function stripGroupNameDefinitions(fragment) {
  return fragment.replace(/(?<!\\)((?:\\\\)*)\(\?<([A-Za-z0-9_\-]+)>/g, "$1(?:");
}

function addFlag(flags, flag) {
  return flags.includes(flag) ? flags : flags + flag;
}

function isAsciiLetter(c) {
  return c !== undefined && ((c >= "a" && c <= "z") || (c >= "A" && c <= "Z"));
}

function otherCase(c) {
  return c >= "a" && c <= "z" ? c.toUpperCase() : c.toLowerCase();
}

// Folds the i flag's case-insensitivity into the pattern's ASCII letters:
// a literal becomes a two-case class, and a class grows the counterpart
// letters and ranges. Answers null when the fold can not keep the meaning:
// non-ASCII text (whose case JavaScript folds beyond ASCII), \p{...}
// properties, \u escapes, and backreferences - \1, \k<name> and \g<name>
// matching is folded by the i flag too, and a name-stripped copy of a
// called group would not carry the fold.
export function foldCaseAscii(pattern) {
  let out = "", i = 0, inClass = false;
  while (i < pattern.length) {
    const c = pattern[i];
    if (c.codePointAt(0) > 0x7f) return null;

    if (c === "\\") {
      const rest = pattern.slice(i + 1), e = rest[0];
      if (e === undefined || "123456789kgQEuP".includes(e) ||
          (e === "0" && /[0-7]/.test(rest[1] ?? "")) ||
          (/[A-Za-z]/.test(e) && e !== "x" && !"dDwWsSbBhHRzGA".includes(e))) return null;

      if (e === "x") {
        const hex = /^x(?:\{([0-9A-Fa-f]+)\}|([0-9A-Fa-f]{2}))/.exec(rest);
        if (hex === null) return null;
        const code = parseInt(hex[1] ?? hex[2], 16);
        if (code > 0x7f) return null;
        const ch = String.fromCharCode(code);
        if (isAsciiLetter(ch)) out += inClass ? ch + otherCase(ch) : `[${otherCase(ch)}${ch}]`;
        else out += "\\" + hex[0];
        i += 1 + hex[0].length;
        continue;
      }

      out += "\\" + e;
      i += 2;
      continue;
    }

    if (!inClass) {
      if (c === "[") {
        inClass = true;
        out += "[";
        i++;
        if (pattern[i] === "^") { out += "^"; i++; }
        if (pattern[i] === "]") { out += "]"; i++; } // a leading ] is a literal
        continue;
      }
      if (isAsciiLetter(c)) { out += `[${otherCase(c)}${c}]`; i++; continue; }
    } else {
      if (c === "]") { inClass = false; out += "]"; i++; continue; }
      if (isAsciiLetter(c) && pattern[i + 1] === "-" && isAsciiLetter(pattern[i + 2])) {
        out += c + "-" + pattern[i + 2] + otherCase(c) + "-" + otherCase(pattern[i + 2]);
        i += 3;
        continue;
      }
      if (isAsciiLetter(c)) { out += c + otherCase(c); i++; continue; }
    }
    out += c;
    i++;
  }
  return out;
}

// Possessive quantifiers - X*+, X++, X?+ - repeat without giving anything
// back; V8 answers "Nothing to repeat" for them. A greedy repeat followed
// by an assertion that the atom can not continue matches exactly the same:
// the assertion fails for every shorter repeat that could only come from
// backtracking, so the greedy maximum stands. X?+ is its own small form.
// Runs on the JavaScript output, where atoms are classes, groups and JS
// escapes. {n,m}+ is not rewritten: its bounded backtracking has no
// assertion equivalent, and it gets the honest engine error.
function fixPossessiveQuantifiers(regexp) {
  if (!/[+*?]\+/.test(regexp)) return regexp;
  let out = "";
  const atoms = [], marks = [];
  scanPattern(regexp, {
    piece: (text, pos) => {
      if ((text === "*" || text === "+" || text === "?") && regexp[pos + 1] === "+") {
        const atom = atoms.length > 0 ? atoms[atoms.length - 1] : null;
        if (atom !== null && !"*+?^$|".includes(atom)) {
          // The assertion copies the atom; a copy can not re-define its
          // group names, and only a bare class, group or escape stands on
          // its own inside the lookahead.
          let wrapped = stripGroupNameDefinitions(atom);
          if (atom.length > 2 && !"([".includes(atom[0]) && atom[0] !== "\\") wrapped = `(?:${wrapped})`;
          if (text === "?") out = out.slice(0, out.length - atom.length) + `(?:(?=${wrapped})${atom}|(?!${wrapped}))`;
          else out += `${text}(?!${wrapped})`;
          return 2;
        }
      }
      out += text;
      if (text === "(") marks.push(atoms.length);
      else if (text !== ")") atoms.push(text); // close() already pushed the group
    },
    close: (end, openPos) => {
      if (openPos === -1) { atoms.push(null); return; }
      atoms.length = marks.pop();
      atoms.push(regexp.slice(openPos, end + 1));
    },
  });
  return out;
}

// Removes the whitespace and comments of an extended (x) regexp, except in
// character classes and escapes.
export function stripExtended(regexp) {
  const length = regexp.length;
  let out = "", i = 0, depth = 0, c;
  while (i < length) {
    c = regexp[i];
    if (c === "\\") {
      out += regexp.slice(i, i + 2);
      i += 2;
      continue;
    }
    if (depth > 0) {
      if (c === "[") depth++;
      else if (c === "]") depth--;
      out += c;
      i++;
      continue;
    }
    if (c === "[") {
      depth = 1;
      out += c;
      i++;
      // a "]" right after "[" or "[^" is a literal
      if (regexp[i] === "^") out += regexp[i++];
      if (regexp[i] === "]") out += regexp[i++];
      continue;
    }
    if (c === " " || c === "\t" || c === "\n" || c === "\r" || c === "\f" || c === "\v") {
      i++;
      continue;
    }
    if (c === "#") {
      // a comment, to the end of the line
      while (i < length && regexp[i] !== "\n") i++;
      continue;
    }
    out += c;
    i++;
  }
  return out;
}

// Validates a Ruby pattern the way Onigmo does before compiling, answering
// null or the RegexpError message ("<detail>: /<pattern>/"). The factory
// paths (Regexp.new/compile, interpolated literals through Opal.regexp)
// call this so a broken pattern answers a Ruby RegexpError instead of a raw
// JavaScript SyntaxError. It checks the escape forms Onigmo rejects, the
// parenthesis stack, an unterminated character class, and a quantifier with
// no target; Onigmo's looser cases (an escape of an ordinary letter, a
// stray "{") pass through and the engine builder deals with them.
export function validateRegexp(pattern) {
  const length = pattern.length;
  let i = 0;
  // where a quantifier (*, +, ?, {n,m}) finds no target to repeat
  let expectTarget = true;
  const groups = [];
  let inCharClass = false;

  const fail = (detail) => detail + ": /" + pattern + "/";

  while (i < length) {
    const c = pattern[i];

    if (inCharClass) {
      if (c === "\\") {
        if (i + 1 >= length) return fail("too short escape sequence");
        // the escape forms are checked by the main pass when the class ends;
        // inside a class Onigmo relaxes most of them, but \x and \u still
        // parse their digits, so run those two here too
        const e = pattern[i + 1];
        if (e === "x") {
          const msg = checkHexEscape(pattern, i + 2);
          if (msg !== null) return fail(msg);
          i = skipHexEscape(pattern, i + 2);
          continue;
        } else if (e === "u") {
          const msg = checkUnicodeEscape(pattern, i + 2);
          if (msg !== null) return fail(msg);
          i = skipUnicodeEscape(pattern, i + 2);
          continue;
        }
        i += 2;
        continue;
      }
      if (c === "]") {
        // "[]" at the class start is a literal ']' (except when the class
        // is only "[]", which Onigmo rejects; the trailing-bracket scan
        // below then simply ends the class, matching Onigmo for [x]] too)
        if (i > classStart + 1) {
          inCharClass = false;
          expectTarget = false;
        }
        i++;
        continue;
      }
      i++;
      continue;
    }

    if (c === "\\") {
      if (i + 1 >= length) return fail("too short escape sequence");
      const e = pattern[i + 1];
      if (e === "x") {
        const msg = checkHexEscape(pattern, i + 2);
        if (msg !== null) return fail(msg);
        i = skipHexEscape(pattern, i + 2);
        expectTarget = false;
        continue;
      } else if (e === "u") {
        const msg = checkUnicodeEscape(pattern, i + 2);
        if (msg !== null) return fail(msg);
        i = skipUnicodeEscape(pattern, i + 2);
        expectTarget = false;
        continue;
      }
      i += 2;
      expectTarget = false;
      continue;
    }

    if (c === "[") {
      inCharClass = true;
      var classStart = i; // eslint-disable-line no-var
      i++;
      continue;
    }

    if (c === "(") {
      groups.push(i);
      i++;
      expectTarget = true;
      continue;
    }

    if (c === ")") {
      if (groups.length === 0) return fail("unmatched close parenthesis");
      groups.pop();
      i++;
      expectTarget = false;
      continue;
    }

    if (c === "|") {
      i++;
      expectTarget = true;
      continue;
    }

    if (c === "*" || c === "+" || c === "?") {
      // (?X groups open with "(?" - the flag letters or the name are not
      // quantifier positions, and an empty (?| alternation keeps expecting
      if (expectTarget && !insideGroupOpen(pattern, i))
        return fail("target of repeat operator is not specified");
      i++;
      expectTarget = false;
      continue;
    }

    if (c === "{") {
      const quant = /^(?:\{\d+(?:,\d*)?\}|\{,\d+\})/.exec(pattern.slice(i));
      if (quant) {
        if (expectTarget) return fail("target of repeat operator is not specified");
        i += quant[0].length;
        continue;
      }
      // a "{" that forms no quantifier is a literal in Onigmo
      i++;
      expectTarget = false;
      continue;
    }

    i++;
    expectTarget = false;
  }

  if (inCharClass) return fail("premature end of char-class");
  if (groups.length > 0) return fail("end pattern with unmatched parenthesis");
  return null;
}

// True when a "?"/"+" at position i is part of a group opening "(?" rather
// than a quantifier: the only such spot is a "?" right after a "(".
function insideGroupOpen(pattern, i) {
  return i > 0 && pattern[i - 1] === "(";
}

// \x: either {hex+} or exactly two hex digits. Answers null or the detail.
function checkHexEscape(pattern, at) {
  if (pattern[at] === "{") {
    let j = at + 1;
    while (j < pattern.length && /[0-9a-fA-F]/.test(pattern[j])) j++;
    const digits = j - (at + 1);
    if (pattern[j] !== "}" || digits < 1 || digits > 8)
      return "invalid hex escape";
    return null;
  }
  if (!/^[0-9a-fA-F]{2}$/.test(pattern.substr(at, 2)))
    return "invalid hex escape";
  return null;
}

function skipHexEscape(pattern, at) {
  if (pattern[at] === "{") {
    let j = at + 1;
    while (j < pattern.length && pattern[j] !== "}") j++;
    return j + 1;
  }
  return at + 2;
}

// \u: either a {list} of space separated hex codepoints, or exactly four
// hex digits. Answers null or the detail.
function checkUnicodeEscape(pattern, at) {
  if (pattern[at] === "{") {
    let j = at + 1;
    if (pattern[j] === "}") return "invalid Unicode list";
    let sawCode = false;
    while (j < pattern.length && pattern[j] !== "}") {
      let digits = 0;
      while (j < pattern.length && /[0-9a-fA-F]/.test(pattern[j])) {
        digits++;
        j++;
      }
      if (digits === 0) return "invalid Unicode list";
      if (digits > 6 || parseInt(pattern.substr(j - digits, digits), 16) > 0x10ffff)
        return "invalid Unicode range";
      sawCode = true;
      // Onigmo separates the list entries with spaces only: a comma reads
      // as a non hexadecimal digit
      if (pattern[j] === " ") {
        j++;
        if (pattern[j] === "}") return "invalid Unicode list";
      }
    }
    if (pattern[j] !== "}" || !sawCode) return "invalid Unicode list";
    return null;
  }
  if (!/^[0-9a-fA-F]{4}$/.test(pattern.substr(at, 4)))
    return "invalid Unicode escape";
  return null;
}

function skipUnicodeEscape(pattern, at) {
  if (pattern[at] === "{") {
    let j = at + 1;
    while (j < pattern.length && pattern[j] !== "}") j++;
    return j + 1;
  }
  return at + 4;
}

// Letter escapes JavaScript's u flag rejects and Onigmo reads as the plain
// letter (\N, \y, \V, \i, ...): drop the backslash so both engines match
// the letter. \N{U+...} is a unicode-name escape JavaScript accepts, so an
// escape followed by "{" stays. The letters Onigmo defines with a special
// reading (\A \e \h \R \p ... and the JavaScript-native \b \d \s \w \k \g
// \c \x \u ...) are kept for the equivalents maps and the engine.
const KEPT_LETTER_ESCAPES = new Set(
  "bBdDsSwWcxunrtvfhkpgPAZGzHRea".split("")
);

function fixLetterEscapes(regexp) {
  return regexp.replace(/(?<!\\)((?:\\\\)*)\\([A-Za-z])(?!\{)/g, (all, pairs, letter) =>
    KEPT_LETTER_ESCAPES.has(letter) ? all : pairs + letter
  );
}

// Returns [jsRegexpSource, jsFlags].
export function transformRegexp(originalRegexp, flags) {
  flags = flags || "";

  // JS has no extended mode
  if (flags.includes("x")) {
    originalRegexp = stripExtended(originalRegexp);
    flags = flags.replace("x", "");
  }

  let rubyMultiline = false;
  if (flags.includes("m")) {
    rubyMultiline = true;
    flags = flags.replace("m", "");
  }

  flags = addFlag(flags, "u"); // always be unicode aware to handle surrogates correctly

  // Onigmo-only spellings with a JavaScript equivalent: \0NN octal,
  // hyphenated group names, {,n} quantifier bounds (inside the scan), and
  // the \g<name> subexpression calls.
  originalRegexp = expandSubexpressions(renameDuplicateGroups(renameGroupNames(fixOctalEscapes(originalRegexp))));
  originalRegexp = fixUnicodeProperties(fixHexEscapes(originalRegexp));
  originalRegexp = fixLetterEscapes(originalRegexp);

  // First step - easy replacements
  const regexp = transformByReAndHash(originalRegexp, ESCAPES_REGEXP, REGEXP_EQUIVALENTS);

  // Tokenize the regexp into tokens of `[]` and anything else.
  let escaping = false;
  let str = "";
  let depth = 0;
  let inside = false;
  let currInside = false;
  let newRegexp = "";
  let unicodeCharacterClass = false;
  let quantifier = false;

  const applyOutsideTransform = () => {
    if (!currInside) str = transformByReAndHash(str, OUTSIDE_ESCAPES_REGEXP, REGEXP_EQUIVALENTS_OUTSIDE);
    newRegexp += str;
  };

  for (let i = 0; i < regexp.length; i++) {
    let char = regexp[i];
    let capture = true;

    if (escaping) {
      escaping = false;
      if (char === "p" || char === "P" || char === "u") {
        unicodeCharacterClass = 1;
      }
    } else if (char === "\\") {
      escaping = true;
    } else if (depth === 0 && char === "." && rubyMultiline) {
      // If user has specified //m modifier, it means it's expected for '.' to match
      // any character, including newlines
      char = "[\\s\\S]";
    } else if (depth === 0 && (char === "^" || char === "$")) {
      // Ruby's line-based anchors, spelled out instead of switching on the
      // JavaScript m flag: m would also make the ^ and $ that \A and \z
      // rewrite to line-based (a regexp could not mix the two), and m counts
      // \r, \u2028 and \u2029 as line breaks while Ruby counts only \n.
      // Onigmo's ^ matches at the start of the string or after a newline
      // that is not the last character; its $ before a newline or at the
      // end of the string. All of it stays zero-width, as Ruby is, and
      // each form is group-wrapped: Ruby quantifies anchors (/a$$?b/),
      // which the u flag forbids on a bare (?=...|...).
      char = char === "^" ? "(?:^|(?<=\\n)(?!$))" : "(?:(?=\\n|$))";
    } else if (char === "[") {
      depth += 1;
      // Skip additional ['s. This is important for expressions, that are valid in Ruby
      // like [[[:alnum:]]_]
      if (depth > 1) capture = false;
    } else if (char === "]") {
      // Skip additional ]'s
      if (depth > 1) capture = false;
      if (depth <= 0) {
        // Re-add a [, since it is possible for that to happen.
        str = "[" + str;
        depth = 0;
      }
      depth -= 1;
    } else if (char === "{") {
      // escape { to \\{ unless it belongs to
      // a unicode escape \p{...}, \P{...} or \u{...} or
      // a quantifier x{1}, x{1,} or x{1,2}
      if (unicodeCharacterClass === 1) {
        // look behind
        const prevChars = regexp.slice(i - 2, i);
        if (prevChars === "\\p" || prevChars === "\\P" || prevChars === "\\u") {
          unicodeCharacterClass = 2;
        } else {
          unicodeCharacterClass = false;
          char = "\\{";
        }
      } else if (i > 0) {
        // look forward
        if (/^,\d+\}/.test(regexp.slice(i + 1))) {
          // Ruby's {,n} means {0,n}; JavaScript writes the zero out.
          char = "{0";
          quantifier = true;
        } else if (/^\d+(,|)\d*}/.test(regexp.slice(i + 1))) {
          quantifier = true;
        } else {
          char = "\\{";
        }
      } else {
        unicodeCharacterClass = false;
        quantifier = false;
        char = "\\{";
      }
    } else if (char === "}") {
      // escape } to \\} unless it belongs to
      // a unicode escape \p{...}, \P{...} or \u{...} or
      // a quantifier x{1}, x{1,} or x{1,2}
      if (unicodeCharacterClass === 2) {
        unicodeCharacterClass = false;
      } else if (quantifier) {
        quantifier = false;
      } else {
        unicodeCharacterClass = false;
        quantifier = false;
        char = "\\}";
      }
    }

    if (capture) str += char;

    currInside = inside;
    inside = depth > 0;

    // Switching a token
    if (currInside !== inside) {
      // Since we are outside, let's apply a transformation
      applyOutsideTransform();
      str = "";
    }
  }

  applyOutsideTransform();

  return [fixPossessiveQuantifiers(newRegexp), flags];
}

// Control characters other than whitespace.
function isControl(c) {
  const code = c.charCodeAt(0);
  return code <= 0x08 || (code >= 0x0e && code <= 0x1f) || code === 0x7f;
}

// The regexp source as Ruby's Regexp#inspect prints it (without the
// slashes): escape sequences are kept, unescaped slashes get escaped and
// non-printable characters are written as \xHH.
export function regexpInspectSource(source) {
  let out = "";
  for (let i = 0; i < source.length; i++) {
    const c = source[i];
    if (c === "\\" && i + 1 < source.length) {
      out += c + source[i + 1];
      i++;
    } else if (c === "/") {
      out += "\\/";
    } else if (isControl(c)) {
      out += "\\x" + c.charCodeAt(0).toString(16).toUpperCase().padStart(2, "0");
    } else {
      out += c;
    }
  }
  return out;
}
