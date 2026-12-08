# helpers: is_a, send, truthy, coerce_to, coerce_to_or_nil, coerce_to_or_raise, respond_to, global_regexp, prop, opal32_init, opal32_add, transform_regexp, str, raise
# backtick_javascript: true

# depends on:
# require 'corelib/comparable' # required by mini
# require 'corelib/regexp'     # required by mini

### Performance considerations ###

## .valueOf() ##

# We use primitive JavaScript strings and String objects here, code is supposed to work with both of them equally.
# But this is very challenging for JavaScript engines to optimize, because internally these are different types.
# In such situation using .valueOf() on strings before calling a string operator or function ensures that the
# JavaScript engine can rely on getting always the same type (a primitive string) and can optimize code much better.
# In short in JavaScript with string1 and string2 being a primitive or Object:
#   string1.valueOf() + string2.valueOf();
# is faster than:
#   string1 + string2;
# YMMV depending on JavaScript engine.

## String Ropes ##

# Because strings are immutable in JavaScript the way to concatenate or modify strings is to create new strings.
# Usually this would require a new allocation for each new string, which is rather expensive.
# To optimize this situation and prevent frequent allocations JavaScript engines employ "string ropes" internally.
# For example, when concatenating string3 = string1 + string2, instead of making string3 a new allocation, string3
# may just be internally represented as string1 with a pointer to string2, essentially avoiding a new allocation.
# There are certain conditions that must be met to use string ropes and there may be differences between engines.
# In general, as a rule of thumb, when concatenating to a existing string:
#   string = string + other_string;
# creates a rope and is faster than:
#   string += other_string;
# which allocates a new string.
# Also, if a string rope is used for IO or in the DOM or passed anywhere else outside the JavaScript engine it must
# be serialized which may require a final allocation and copying of the individual rope strings into the final string.
# Overall this is still more efficient than the otherwise required multiple smaller allocations and copies.
# YMMV depending on JavaScript engine.

class ::String < `String`
  include ::Comparable

  # The encoding to be used for binary representation of the string.
  # For literal strings that would be mostly UTF-8, for strings read from a file
  # it would be the IO#external_encoding, for newly created strings the same as
  # encoding below, mostly UTF-8 by default.
  # This is set to the default encoding (UTF-8) at the end of corelib/string/encoding.rb
  attr_reader :binary_encoding

  # The encoding to be used for everything else.
  # For literal strings that would be mostly UTF-8, for strings read from a file
  # it would be the IO#internal_encoding.
  # This is set to a default encoding (UTF-8) at the end of corelib/string/encoding.rb
  attr_reader :encoding

  %x{
    const MAX_STR_LEN = Number.MAX_SAFE_INTEGER;

    Opal.prop(#{self}.$$prototype, '$$is_string', true);

    var string_id_map = new Map();

    // Only a surrogate pair makes the JavaScript length differ from the number
    // of characters, so testing for one is what makes it usable as the
    // character length.
    var surrogate_pair = new RegExp('[\\uD800-\\uDBFF][\\uDC00-\\uDFFF]');

    function has_surrogates(str) {
      return surrogate_pair.test(str);
    }

    // The encoding of a string, ready to be shared by the strings built out of
    // its pieces, or null when it is not an Encoding object yet.
    function resolved_encoding(string) {
      const encoding = string.encoding;
      return encoding?.name && encoding.names ? encoding : null;
    }

    // Box a piece of a string with an encoding that is already resolved.
    // Opal.str does the same with three calls and an encoding lookup.
    function box_string(str, encoding) {
      const boxed = new String(str);
      boxed.encoding = encoding;
      boxed.binary_encoding = encoding;
      return boxed;
    }

    // The mutable character data of a boxed String: the [[StringData]] slot
    // of a String object cannot be rewritten (its index properties are
    // non-writable), so a boxed string that mutates (String#<<, #concat,
    // #clear, ...) keeps its characters here instead. A boxed string must
    // carry the slot from its first mutation: with a stale slot already
    // present (an index written by outside JS) the primitive base and the
    // slot would disagree.
    function string_data(string) {
      return typeof string === "string" ? string : (string.$$chars ?? string.valueOf());
    }

    function set_string_data(string, chars) {
      if (string.$$chars !== undefined) {
        string.$$chars = chars;
      } else {
        Opal.prop(string, '$$chars', chars);
        // (the base value and the length/index views of the String object
        // stay stale from here on: they are non-configurable and cannot be
        // rewritten. Every corelib reader goes through valueOf, the note at
        // the top of this file is what makes that hold)
      }
    }
    // IO#read's out_string buffer writes through these too
    Opal.string_data = string_data;
    Opal.set_string_data = set_string_data;

    // Every reader in corelib goes through valueOf (see the note at the top
    // of this file), so the override gives the mutating methods one place
    // to write. Primitives reach here through the boxing of `this`: they
    // carry no $$chars and answer themselves. (The native valueOf is
    // captured and called for the unmutated case: `+this` inside valueOf
    // would run ToPrimitive, which calls this very valueOf again on a
    // boxed string, and the compiler emits `switch (x.valueOf())` for
    // case/when, where the answer must be a primitive, not the object.)
    const native_value_of = String.prototype.valueOf;
    const native_to_string = String.prototype.toString;
    $prop(#{self}.$$prototype, 'valueOf', function () {
      return this.$$chars !== undefined ? this.$$chars : native_value_of.call(this);
    });

    // String.prototype.toString is the other base-value reader (String#==
    // and many JS/Node paths call it); native toString reads the
    // [[StringData]] slot directly rather than going through valueOf, so it
    // needs the same redirect. (The natives are captured above, before the
    // overrides: naming String.prototype.toString after an override would
    // resolve to the override itself and recurse.)
    $prop(#{self}.$$prototype, 'toString', function () {
      return this.$$chars !== undefined ? this.$$chars : native_to_string.call(this);
    });

    // The body of String#<< and String#concat: append one argument (a
    // String-like object, or an Integer codepoint) to a boxed receiver.
    // CRuby keeps the receiver's tag, except that an untagged receiver
    // adopts the argument's tag ("".encode(US_ASCII) << "x".encode(UTF_8)
    // is UTF-8); two non-empty different tags go through the same
    // Encoding.compatible? check the other multi-string operations use.
    function string_append(self, arg) {
      // (Opal.deny_frozen_access is the corelib's shared frozen guard; it is
      // not one of this file's # helpers: bindings, so name it through Opal)
      if (typeof self === "string")
        $raise(Opal.FrozenError, 'can\'t modify frozen String: "' + self + '"', new Map([["receiver", self]]));
      Opal.deny_frozen_access(self);

      let chars, adopt = null;
      if (typeof arg === "number") {
        if (arg < 0 || arg > 0x10FFFF || (arg >= 0xD800 && arg <= 0xDFFF) ||
            (self.encoding && self.encoding.name !== "UTF-8" &&
             self.encoding.name !== "ASCII-8BIT" && self.encoding.name !== "US-ASCII" && arg > 0xFF))
          $raise(Opal.RangeError, arg + " out of char range");
        chars = String.fromCodePoint(arg);
      } else {
        arg = $coerce_to(arg, Opal.String, 'to_str');
        chars = string_data(arg);
        const self_enc = resolved_encoding(self), arg_enc = resolved_encoding(arg);
        if (self_enc && arg_enc && self_enc !== arg_enc) {
          const comp = #{::Encoding}['$compatible?'](self, arg);
          if (comp === nil) {
            if (string_data(self).length !== 0 && chars.length !== 0) {
              $raise(Opal.Encoding['$const_get']('CompatibilityError'),
                'incompatible character encodings: ' + self_enc.name + ' and ' + arg_enc.name);
            }
          } else {
            // CRuby associates the compatible encoding into the receiver
            // (rb_str_buf_append's rb_enc_check): "" << "x".b adopts
            // BINARY, and an ASCII-only UTF-8 receiver << "\x9c".b turns
            // BINARY too; an ASCII-only argument answers the receiver's
            // own tag, which makes that assignment a no-op.
            adopt = comp;
          }
        }
      }

      const before = string_data(self);
      set_string_data(self, before + chars);
      if (adopt) {
        self.encoding = adopt;
        self.binary_encoding = adopt;
      }
      if (self.encoding === undefined && arg.encoding !== undefined) {
        self.encoding = arg.encoding;
        self.binary_encoding = arg.binary_encoding;
      }
      return self;
    }
    // the def bodies below are separate x-strings, they reach it through Opal
    Opal.string_append = string_append;

    let UTF8_ENCODING; // the Encoding::UTF-8 object, taken on first use

    // The Encoding::UTF-8 object, taken once. A plain JavaScript string is one,
    // so its encoding is only re-boxed when the string has another one.
    function utf8_encoding() {
      return UTF8_ENCODING ??= #{::Encoding::UTF_8};
    }

    // The NUL bytes and the ASCII whitespace that String#strip removes.
    function is_strippable(code) {
      return code === 0 || (code >= 9 && code <= 13) || code === 32;
    }

    // The regular expressions that String#sub and String#gsub build from their
    // string patterns. Escaping and compiling a pattern costs more than a Map
    // lookup, so the last ones seen are kept.
    const sub_pattern_regexps = new Map();
    const gsub_pattern_regexps = new Map();

    // String#split with a limit turns a literal separator into a Regexp to walk
    // the matches, which means escaping and transpiling it. The same separator
    // comes back again and again, so the result is kept like the two above.
    const split_pattern_regexps = new Map();

    function split_literal_regexp(literal) {
      const key = literal.valueOf();
      let regexp = split_pattern_regexps.get(key);
      if (regexp === undefined) {
        if (split_pattern_regexps.size > 128) split_pattern_regexps.clear();
        const transformed = $transform_regexp(Opal.escape_regexp(literal), 'gmu');
        regexp = new RegExp(transformed[0], transformed[1]);
        split_pattern_regexps.set(key, regexp);
      }
      regexp.lastIndex = 0;
      return regexp;
    }

    function regexp_for_pattern(pattern, global) {
      const key = pattern.valueOf(), cache = global ? gsub_pattern_regexps : sub_pattern_regexps;
      let regexp = cache.get(key);
      if (regexp === undefined) {
        if (cache.size > 128) cache.clear();
        // d carries the group positions MatchData wants; the annotation
        // below makes the regexp reader inspect and compare like CRuby's
        // (the pattern string compiled to a Regexp, without the engine
        // flags showing through)
        const escaped = key.replace(/[.*+?^${}()|[\]\\]/gu, '\\$&');
        regexp = Opal.annotate_regexp(global
          ? new RegExp(escaped, 'gmud')
          : new RegExp(escaped, 'd'), null, '');
        cache.set(key, regexp);
      }
      regexp.lastIndex = 0;
      return regexp;
    }

    /* eslint-disable no-misleading-character-class */
    // The characters String#dump escapes, the escape table shared by
    // String#dump and String#inspect, and the # of a Ruby interpolation, which
    // both escape too.
    const dump_escapable = new RegExp("[\\\\\"\x00-\x1F\x7F-\xFF\u0600-\u0604\u070f\u17b4\u17b5\u200c-\u200f\u2028-\u202f\u2060-\u206f" +
      String.fromCharCode(0xd800) + '-' + String.fromCharCode(0xdfff) + "\ufeff\ufff0-\uffff]", 'g');

    const escape_meta = {
      '\u0007': '\\a',
      '\u001b': '\\e',
      '\b': '\\b',
      '\t': '\\t',
      '\n': '\\n',
      '\f': '\\f',
      '\r': '\\r',
      '\v': '\\v',
      '"' : '\\"',
      '\\': '\\\\'
    };

    const escape_interpolation = /\#[\$\@\{]/g;
    /* eslint-enable no-misleading-character-class */

    function hex_byte(code) {
      return ('00' + code.toString(16).toUpperCase()).slice(-2);
    }

    function hex_escape(code) {
      return '\\x' + hex_byte(code);
    }

    // The leading underscore, the sign and base prefix, and the separators of
    // the numeric strings of String#to_i and String#oct.
    const number_leading_underscore = /^\s*_/;
    const number_prefix = /^(\s*[+-]?)(0[bodx]?)(.+)$/;
    const number_prefix_i = /^(\s*[+-]?)(0[bodx]?)(.+)$/i;
    const number_underscores = /_(?!_)/g;

    // Whether the digits of an integer string of the given radix can start
    // here: after the whitespace and the sign there must be a digit of that
    // radix or an underscore.
    function starts_with_a_number(string, radix) {
      let at = 0, code;
      while (at < string.length) {
        code = string.charCodeAt(at);
        if (code === 32 || (code >= 9 && code <= 13)) at++;
        else break;
      }
      if (at < string.length) {
        code = string.charCodeAt(at);
        if (code === 0x2b || code === 0x2d) at++;
      }
      if (at === string.length) return false;
      code = string.charCodeAt(at);
      if (code === 0x5f) return true;
      if (code >= 0x30 && code <= 0x39) return code - 0x30 < radix;
      if (code >= 0x41 && code <= 0x5a) code += 0x20;
      return radix > 10 && code >= 0x61 && code - 0x61 + 10 < radix;
    }

    // The whitespace of the default separator of String#split.
    function is_whitespace(code) {
      return code === 32 || code === 0xa0 || (code >= 9 && code <= 13);
    }

    // The pieces of a string between the runs of whitespace, which is what
    // splitting it with the default separator regular expression gives.
    function split_on_whitespace(string) {
      const result = [];
      let index = 0, length = string.length;
      while (index < length && is_whitespace(string.charCodeAt(index))) index++;
      let start = index;
      while (index < length) {
        if (is_whitespace(string.charCodeAt(index))) {
          result.push(string.slice(start, index));
          while (index < length && is_whitespace(string.charCodeAt(index))) index++;
          start = index;
        } else {
          index++;
        }
      }
      result.push(string.slice(start));
      return result;
    }

    // The pieces of a string between the matches of a global regular
    // expression, which is what String#split returns. It gives up with null for
    // the cases split treats differently: a match of zero length, and capture
    // groups, whose values split returns as pieces too.
    function split_by_matches(string, regexp) {
      const result = [];
      let start = 0, match;
      regexp.lastIndex = 0;
      while ((match = regexp.exec(string)) !== null) {
        if (match[0].length === 0 || match.length > 1) {
          regexp.lastIndex = 0;
          return null;
        }
        result.push(string.slice(start, match.index));
        start = match.index + match[0].length;
      }
      result.push(string.slice(start));
      return result;
    }

    function first_char(str) {
      return String.fromCodePoint(str.codePointAt(0));
    }

    // The characters that make a Regexp source more than the literal text it
    // is, so that String#match? can tell when a String pattern is a plain
    // substring test.
    const REGEXP_METACHARS = /[\^$.|?*+(){}\[\]\\]/;

    // UTF-16 aware find_index_of, args:
    //   str: string
    //   search: the string to search for in str
    //   search_l: is optional, if given must be search.$length(), do NOT use search.length
    //   last: boolean, optional too, if true returns the last index otherwise the first
    function find_index_of(str, search, search_l, last) {
      let search_f = (search.length === 1) ? search : first_char(search);
      let i = 0, col = [], l = 0, idx = -1;
      for (const c of str) {
        if (col.length > 0) {
          for (const e of col) {
            if (e.l < l) { e.search = e.search + c; e.l++; }
            if (e.l === l) {
              if (e.search == search) { if (last) idx = e.index; else return e.index; }
              e.search = null;
            }
          }
          if (!col[0].search) col.shift();
        }
        if (search_f == c) {
          if (search.length === 1) { if (last) idx = i; else return i; }
          else {
            if (l === 0) l = search_l || search.$length();
            if (l === 1) { if (last) idx = i; else return i; }
            else col.push({ index: i, search: c, l: 1 });
          }
        }
        i++;
      }
      return idx;
    }

    // Whether a UTF-16 index starts a character instead of its second unit.
    function starts_a_character(string, index) {
      const code = string.charCodeAt(index);
      return code < 0xDC00 || code > 0xDFFF;
    }

    // multi byte character aware find_byte_index_of, args:
    //   str: string
    //   search: the string to search for in str
    //   search_l: is optional, if given must be search.$length(), do NOT use search.length
    //   last: boolean, optional too, if true returns the last index otherwise the first
    function find_byte_index_of(str, search, search_l, offset, last) {
      let search_f = (search.length === 0 || search.length === 1) ? search : first_char(search);
      let i = 0, col = [], l = 0, idx = -1, hit_boundary = (offset === 0) ? true : false;
      if (last) l = search_l || search.$length();
      for (const c of str) {
        if (col.length > 0) {
          for (const e of col) {
            if (e.l < l) { e.search = e.search + c; e.l++; }
            if (e.l === l) {
              if (e.search == search) { if (last) idx = e.index; else return e.index; }
              e.search = null;
            }
          }
          if (!col[0].search) col.shift();
        }
        if (!(!last && offset > 0 && i < offset)) {
          if (last && ((l < 2 && i > offset) || (i > offset + l))) {
            break;
          } else if (search_f == c) {
            if (search.length === 1) { if (last && i <= offset) idx = i; else return i; }
            else {
              if (l === 0) l = search_l || search.$length();
              if (l === 1) { if (last && i <= offset) idx = i; else return i; }
              else if (!(last && i > offset)) col.push({ index: i, search: c, l: 1 });
            }
          }
        }
        i += c.$bytesize();
        if (offset === i) hit_boundary = true;
      }
      if (!last && i < offset) return -1;
      if (last && offset > i) {
        if (search.length === 0) return i;
        return idx;
      }
      if ((!hit_boundary) && (idx > -1 || search.length === 0))
        #{raise IndexError, "offset #{`offset`} does not land on character boundary"};
      if (search.length === 0) return offset;
      return idx;
    }

    // UTF-16 aware cut_from_end, cuts characters from end
    //   str: the string to cut
    //   cut_l: the length, count of characters to cut
    function cut_from_end(str, cut_l) {
      let i = str.length - 1, curr_cp;
      for (; i >= 0; i--) {
        curr_cp = str.codePointAt(i);
        if (curr_cp >= 0xDC00 && curr_cp <= 0xDFFF) continue; // low surrogate, get the full code point
        cut_l--;
        if (cut_l === 0) break;
      }
      return str.slice(0, i);
    }

    function padding(padstr, width) {
      let result_l = 0,
          result = '',
          p_l = padstr.length,
          padstr_l = p_l === 1 ? p_l : padstr.$length();

      while (result_l < width) {
        result = result + padstr;
        result_l += padstr_l;
      }

      if (result_l === width) return result;
      if (p_l === padstr_l) return result.slice(0, width);
      return cut_from_end(result, result_l - width);
    }

    function starts_with_low_surrogate(str) {
      if (str.length === 0) return false;
      let cp = str.codePointAt(0);
      if (cp >= 0xDC00 && cp <= 0xDFFF) return true;
      return false;
    }

    function ends_with_high_surrogate(str) {
      if (str.length === 0) return false;
      let cp = str.codePointAt(str.length - 1);
      if (cp >= 0xD800 && cp <= 0xDBFF) return true;
      return false;
    }

    // (both valueOf first: a boxed mutable String carries stale native
    // length/index views; see the contract at the top of this file. Callers
    // that already unwrapped answer themselves.)
    function starts_with(str, prefix) {
      if (typeof str !== 'string') str = str.valueOf();
      return (str.length >= prefix.length && !ends_with_high_surrogate(prefix) && str.startsWith(prefix));
    }

    function ends_with(str, suffix) {
      if (typeof str !== 'string') str = str.valueOf();
      return (str.length >= suffix.length && !starts_with_low_surrogate(suffix) && str.endsWith(suffix));
    }

    let GRAPHEME_SEGMENTER; // initialized on demand by #each_grapheme_cluster below using:

    function grapheme_segmenter() {
      if (!GRAPHEME_SEGMENTER) {
        // Leaving the locale parameter as undefined, indicating browsers default locale.
        // Depending on implementation quality and default locale, there is a chance,
        // that grapheme segmentation results differ.
        GRAPHEME_SEGMENTER = new Intl.Segmenter(undefined, { granularity: "grapheme" });
      }
      return GRAPHEME_SEGMENTER;
    }

    // The characters that continue the grapheme cluster before them: the marks
    // and the format characters (which include the prepend ones), the joiners
    // of Hangul jamo and of regional indicators, the pictographs joining with a
    // zero width joiner, and the few characters Intl.Segmenter segments like
    // marks without being a mark, a format character or a pictograph. A string
    // holding none of them has one grapheme cluster per character.
    /* eslint-disable-next-line no-misleading-character-class */
    const CLUSTER_JOINING = /[\p{M}\p{Nl}\p{Cf}\u0D4E\u0E33\u0EB3\uFF9E-\uFF9F\u1100-\u11FF\u{11000}-\u{11FFF}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\uA960-\uA97C\uD7B0-\uD7FF]|\p{Extended_Pictographic}/u;

    // The grapheme clusters of a string, as plain JavaScript strings.
    function grapheme_clusters_of(string) {
      if (string.isWellFormed() && !CLUSTER_JOINING.test(string)) {
        // One cluster per character, with the CR LF pair kept together.
        const length = string.length, result = new Array(length);
        let i = 0, count = 0;
        while (i < length) {
          let end = i + 1;
          const code = string.charCodeAt(i);
          if (code >= 0xD800 && code <= 0xDBFF) end++;
          else if (code === 13 && string.charCodeAt(end) === 10) end++;
          result[count++] = string.slice(i, end);
          i = end;
        }
        return count === length ? result : result.slice(0, count);
      }
      const result = [];
      for (const cluster of grapheme_segmenter().segment(string)) result[result.length] = cluster.segment;
      return result;
    }

    function char_class_from_char_sets(sets) {
      // Escape the characters of a generated character class. Only the few
      // characters that are special inside a class need a backslash, and doing
      // it here keeps Regexp.escape, a Ruby method, out of the hot path.
      function escape_char_class(chars) {
        return chars.replace(/[\\^\-\]]/g, '\\$&');
      }

      function explode_sequences_in_character_set(set_s) {
        var result = [],
            i, len = set_s.length,
            curr_char,
            skip_next_dash,
            code_point_from,
            code_point_upto,
            code_point;
        for (i = 0; i < len; i++) {
          curr_char = set_s[i];
          if (curr_char === '-' && i > 0 && i < (len - 1) && !skip_next_dash) {
            code_point_from = set_s[i - 1].codePointAt(0);
            code_point_upto = set_s[i + 1].codePointAt(0);
            if (code_point_from > code_point_upto) {
              #{::Kernel.raise ::ArgumentError, "invalid range \"#{`code_point_from`}-#{`code_point_upto`}\" in string transliteration"}
            }
            for (code_point = code_point_from + 1; code_point < code_point_upto + 1; code_point++) {
              if (code_point >= 0xD800 && code_point <= 0xDFFF) code_point = 0xE000; // exclude surrogate range
              result.push(String.fromCodePoint(code_point));
            }
            skip_next_dash = true;
            i++;
          } else {
            skip_next_dash = (curr_char === '\\');
            result.push(curr_char);
          }
        }
        return result;
      }

      function intersection(setA, setB) {
        if (setA.length === 0) {
          return setB;
        }
        var result = [],
            i, len = setA.length,
            chr;
        for (i = 0; i < len; i++) {
          chr = setA[i];
          if (setB.indexOf(chr) !== -1) {
            result.push(chr);
          }
        }
        return result;
      }

      var i, len, set, set_s, neg, chr, tmp,
          pos_intersection = [],
          neg_intersection = [];

      for (i = 0, len = sets.length; i < len; i++) {
        set = $coerce_to(sets[i], Opal.String, 'to_str').valueOf();
        set_s = [];
        for (const c of set) {
          let cd = c.codePointAt(0);
          if (cd < 0xD800 || cd > 0xDFFF) set_s.push(c); // exclude surrogate range
        }
        neg = (set_s[0] === '^' && set_s.length > 1);
        set_s = explode_sequences_in_character_set(neg ? set_s.slice(1) : set_s);
        if (neg) {
          neg_intersection = intersection(neg_intersection, set_s);
        } else {
          pos_intersection = intersection(pos_intersection, set_s);
        }
      }

      if (pos_intersection.length > 0 && neg_intersection.length > 0) {
        tmp = [];
        for (i = 0, len = pos_intersection.length; i < len; i++) {
          chr = pos_intersection[i];
          if (neg_intersection.indexOf(chr) === -1) {
            tmp.push(chr);
          }
        }
        pos_intersection = tmp;
        neg_intersection = [];
      }

      if (pos_intersection.length > 0) {
        return '[' + escape_char_class(pos_intersection.join('')) + ']';
      }

      if (neg_intersection.length > 0) {
        return '[^' + escape_char_class(neg_intersection.join('')) + ']';
      }

      return null;
    }

    // Ruby 4.0: String#strip and friends take character selectors like
    // String#delete's sets, and remove the matching leading and trailing
    // characters.
    function strip_with_selectors(self, sets, leading, trailing) {
      // CRuby first checks every selector's encoding against the receiver
      // and refuses an incompatible one.
      for (let i = 0, length = sets.length; i < length; i++) {
        sets[i] = $coerce_to(sets[i], Opal.String, 'to_str');
        if (self.encoding !== sets[i].encoding &&
            #{::Encoding}['$compatible?'](self, sets[i]) === nil) {
          let message = 'incompatible character encodings: ' +
            self.encoding.name + ' and ' + sets[i].encoding.name;
          #{::Kernel.raise ::Encoding::CompatibilityError, `message`};
        }
      }

      let char_class = char_class_from_char_sets(sets);
      if (char_class === null) return self;

      const string = self.valueOf();
      if (leading && trailing)
        return box_string(string.replace(new RegExp('^(?:' + char_class + ')+|(?:' + char_class + ')+$', 'gu'), ''), self.encoding);
      if (leading)
        return box_string(string.replace(new RegExp('^(?:' + char_class + ')+', 'gu'), ''), self.encoding);
      return box_string(string.replace(new RegExp('(?:' + char_class + ')+$', 'gu'), ''), self.encoding);
    }

    function slice_by_string(string, index, length) {
      if (length != null) #{::Kernel.raise ::TypeError};
      if (find_index_of(string, index) === -1) return nil;
      return index.toString();
    }

    function slice_by_regexp(string, index, length) {
      let match = string.match(index);
      if (match === null) {
        #{$~ = nil}
        return nil;
      }
      #{$~ = ::MatchData.new(`index`, `match`)}
      if (length == null) return match[0];
      length = $coerce_to(length, Opal.Integer, 'to_int');
      if (length < 0 && -length < match.length) {
        return match[length += match.length];
      }
      if (length >= 0 && length < match.length) {
        return match[length];
      }
      return nil;
    }

    function slice_by_index_neg(string, index, length) {
      // negative index, walk from the end of the string,
      if (index < -string.length || length < -string.length) return nil;
      let j = string.length - 1, i = -1, result = '', result_l = 0, curr_cp, idx_end, max;
      if (length != null) {
        if (length < 0) max = length;
        else if (length === Infinity || (index + length >= 0)) max = -1;
        else max = index + length - 1;
      }
      for (; j >= 0; j--) {
        curr_cp = string.codePointAt(j);
        if (curr_cp >= 0xDC00 && curr_cp <= 0xDFFF) continue; // low surrogate, get the full code point next
        if (length != null && i <= max) {
          if (!idx_end) idx_end = (curr_cp > 0xDFFF) ? j + 2 : j + 1;
          result_l++;
        }
        if (i === index) {
          if (length === 0 || index === length) return "";
          if (length === 1 || length == null) return String.fromCodePoint(curr_cp);
          break;
        }
        i--;
      }
      if (result_l > 0) {
        result = string.slice(j, idx_end);
        if (length < 0 && ((result_l + length) < 0)) return "";
        return result;
      }
      return nil;
    }

    function slice_by_index_zero(string, length) {
      // special conditions
      if (length === 0 || string.length === 0) return (length != null) ? "" : nil;
      if (length === 1 || length == null) return first_char(string);
      if (length === Infinity) return string.toString();
      // walk the string
      let i = 0, result = '';
      for (const c of string) {
        result = result + c;
        i++;
        if (i === length) break;
      }
      if (length < 0) {
        // if length is a negative index from a range, we walked to the end, so shorten the result
        if ((i + length) > 0) return cut_from_end(result, -length);
        else return "";
      }
      return result;
    }

    function slice_by_index_pos(string, index, length) {
      let i = 0, result_l = 0, result;
      for (const c of string) {
        if (i < index) {
          i++;
        } else if (i === index) {
          if (length === 1 || length == null) return c;
          if (length === 0) return "";
          result = c;
          i++; result_l++;
        } else if (i > index) {
          if (result_l < length || length < 0) {
            result = result + c;
            i++; result_l++;
          } else if (length > 0 && result_l >= length) break;
        }
      }
      if (result) {
        if (length < 0) {
          // if length is a negative index from a range, we walked to the end, so shorten the result
          if ((result_l + length) > 0) return cut_from_end(result, -length);
          else return "";
        }
        if (result_l > 0 && index <= i && length > 1) return result;
      }
      // special condition for ruby weirdness
      if (i === index && length != null) return "";
      return nil;
    }

    function slice(string, index, length) {
      if (index.$$is_string) return slice_by_string(string, index.valueOf(), length);
      if (index.$$is_regexp) return slice_by_regexp(string, index, length);

      if (index.$$is_range) {
        if (length) #{raise TypeError, 'length not allowed if range is given'};
        // This part sets index and length, basically converting string[2..3] range
        // to string[2, 1] index + length and letting the range get handled by the
        // index + length code below.
        //
        // For ranges, first index always is a index, possibly negative.
        // Length is either the length, if it can be determined by the indexes of the range,
        // or its a possibly negative index, because the exact string length is not known,
        // or Infinity, with Infinity indicating 'walk to end of string'.
        const range = index;
        const r_end = range.end === nil ? Infinity : $coerce_to(range.end, Opal.Integer, 'to_int');
        index = range.begin === nil ? 0 : $coerce_to(range.begin, Opal.Integer, 'to_int');

        if (((index > 0 && r_end > 0) || (index < 0 && r_end < 0)) && index > r_end) {
          length = 0;
        } else if (index === r_end) {
          length = range.excl ? 0 : 1;
        } else {
          const e = range.excl ? 0 : 1;
          if ((!range.excl && r_end === -1) || r_end === Infinity) length = Infinity;
          else if (index == 0 || (index > 0 && r_end < 0)) length = r_end === Infinity ? Infinity : (r_end + e);
          else if (index < 0 && r_end >= 0) length = 0;
          else if ((index < 0 && r_end < 0) || (index > 0 && r_end > 0)) {
            length = r_end === Infinity ? Infinity : (r_end - index + e);
            if (length < 0) length = 0;
          }
        }
      } else {
        index = $coerce_to(index, Opal.Integer, 'to_int');
        if (length != null) length = $coerce_to(length, Opal.Integer, 'to_int');
        if (length < 0) return nil;
      }

      if (index > MAX_STR_LEN) #{raise RangeError, 'index too large'};
      if (length !== Infinity && length > MAX_STR_LEN) #{raise RangeError, 'length too large'};
      if (index < 0) return slice_by_index_neg(string, index, length);
      if (index === 0) return slice_by_index_zero(string, length);
      return slice_by_index_pos(string, index, length);
    }

    function raise_if_not_stringish(obj) {
      if (obj === nil) #{raise TypeError, 'no implicit conversion of nil into String'};
      if (typeof obj === "number") #{raise TypeError, 'no implicit conversion of Integer into String'};
      if (obj === true || obj === false) #{raise TypeError, "no implicit conversion of #{`obj`} into String"};
    }

    // The options of the case methods as a mask: 1 for :ascii, 2 for :fold, 4
    // for :turkic and 8 for :lithuanian. Only downcase takes :fold, and the
    // only pair of options Ruby accepts is :turkic with :lithuanian.
    function case_options(options, allow_fold) {
      let found = 0, count = 0;
      for (const option of options) {
        const bit = option === 'ascii' ? 1 : option === 'fold' ? 2
          : option === 'turkic' ? 4 : option === 'lithuanian' ? 8 : 0;
        if (!bit) #{raise ArgumentError, 'invalid option'};
        if (count === 1) {
          if (found & 3) #{raise ArgumentError, 'too many options'};
          if (found + bit !== 12) #{raise ArgumentError, 'invalid second option'};
        } else if (count > 1) #{raise ArgumentError, 'too many options'}
        found |= bit;
        count++;
      }
      if (found === 2 && !allow_fold) #{raise ArgumentError, 'option :fold only allowed for downcasing'};
      return found;
    }

    // The byte-offset model of String#bytesplice and String#append_as_bytes.
    // Encodings outside the UTF families count one byte per JavaScript unit
    // (Opal keeps single-byte tagged strings one character per byte), UTF-8
    // walks the code points, UTF-16 counts its units and UTF-32 four bytes
    // per character.
    function opal_enc_kind(encoding) {
      const name = encoding && encoding.$name ? encoding.$name() : null;
      if (name === 'UTF-8') return 'utf8';
      if (name === 'UTF-16LE' || name === 'UTF-16BE') return 'utf16';
      if (name === 'UTF-32LE' || name === 'UTF-32BE') return 'utf32';
      return 'bytes';
    }

    function opal_enc_size(kind, code_point) {
      if (kind === 'bytes') return 1;
      if (kind === 'utf16') return code_point > 0xFFFF ? 4 : 2;
      if (kind === 'utf32') return 4;
      if (code_point < 0x80) return 1;
      if (code_point < 0x800) return 2;
      if (code_point < 0x10000) return 3;
      return 4;
    }

    // The byte size of the string under its encoding's model.
    function opal_enc_bytesize(string, kind) {
      if (kind === 'bytes') return string.length;
      let size = 0;
      for (let i = 0; i < string.length; i++) {
        const cp = string.codePointAt(i);
        size += opal_enc_size(kind, cp);
        if (cp > 0xFFFF) i++;
      }
      return size;
    }

    // Walks the string to the byte offset, and answers the JavaScript index
    // the offset lands at, or null when it does not end a character.
    function opal_walk_byte_index(string, kind, offset) {
      if (kind === 'bytes') return offset <= string.length ? offset : null;
      let pos = 0, i = 0;
      while (i < string.length) {
        if (pos === offset) return i;
        const cp = string.codePointAt(i);
        pos += opal_enc_size(kind, cp);
        if (cp > 0xFFFF) i += 2;
        else i++;
      }
      return pos === offset ? i : null;
    }

    // The head and tail pieces of the string around a validated byte region,
    // {head, tail} of JavaScript pieces whose byte sizes sum with the removed
    // length to the byte size.
    function opal_byte_region(string, kind, begin, length) {
      const b = opal_walk_byte_index(string, kind, begin);
      const e = opal_walk_byte_index(string, kind, begin + length);
      return { head: string.slice(0, b), tail: string.slice(e) };
    }

    // Whether every byte of the region is ASCII, which is telling whether an
    // ASCII compatible encoding keeps its tag through a splice.
    function opal_region_ascii(string, kind) {
      if (kind === 'utf16' || kind === 'utf32') return false;
      for (let i = 0; i < string.length; i++) if (string.charCodeAt(i) >= 0x80) return false;
      return true;
    }

    // The bytes of a region of the string under its encoding's model, as the
    // array of numbers the receiver of String#append_as_bytes gets.
    function opal_region_bytes(string, kind, encoding, out) {
      for (let i = 0; i < string.length; i++) {
        const cp = string.codePointAt(i);
        if (kind === 'bytes') {
          out.push(cp);
        } else if (kind === 'utf16') {
          const little = encoding.$name() === 'UTF-16LE';
          for (let n = 0; n < (cp > 0xFFFF ? 4 : 2); n++) {
            const shift = (little ? n : ((cp > 0xFFFF ? 4 : 2) - 1 - n)) * 8;
            out.push(cp >> shift & 0xff);
          }
          if (cp > 0xFFFF) i++;
        } else if (kind === 'utf32') {
          const little32 = encoding.$name() === 'UTF-32LE';
          for (let n = 0; n < 4; n++) {
            const shift = (little32 ? n : 3 - n) * 8;
            out.push(cp >> shift & 0xff);
          }
        } else if (cp < 0x80) {
          out.push(cp);
        } else if (cp < 0x800) {
          out.push(cp >> 6 | 0xC0, cp & 0x3F | 0x80);
        } else if (cp < 0xD800) {
          out.push(cp >> 12 | 0xE0, cp >> 6 & 0x3F | 0x80, cp & 0x3F | 0x80);
        } else if (cp < 0xE000) {
          // a lone surrogate encodes as the replacement character's bytes,
          // as Encoding#bytes writes them
          out.push(0xEF, 0xBF, 0xBD);
          if (cp >= 0xDC00 && i > 0 &&
              string.charCodeAt(i - 1) >= 0xD800 && string.charCodeAt(i - 1) <= 0xDBFF) i--;
        } else if (cp < 0x10000) {
          out.push(cp >> 12 | 0xE0, cp >> 6 & 0x3F | 0x80, cp & 0x3F | 0x80);
        } else {
          out.push(cp >> 18 | 0xF0, cp >> 12 & 0x3F | 0x80, cp >> 6 & 0x3F | 0x80, cp & 0x3F | 0x80);
          i++;
        }
      }
      return out;
    }

    // Turns a Range into the byte region it selects, CRuby's
    // rb_range_beg_len: the begin must land in the string, the end clamps and
    // a begin past it makes a zero length insertion.
    function opal_range_region(range, total) {
      let b = range.begin === nil ? 0 : $coerce_to(range.begin, Opal.Integer, 'to_int');
      let e = range.end === nil ? total : $coerce_to(range.end, Opal.Integer, 'to_int');
      if (b < 0) b += total;
      if (b < 0 || b > total) return null;
      if (e < 0) e += total;
      if (!range.excl) e += 1;
      let length = e - b;
      if (length < 0) length = 0;
      if (b + length > total) length = total - b;
      return [b, length];
    }
  }

  # Force strict mode to suppress autoboxing of `this`
  %x{
    (function() {
      'use strict';
      #{
        def __id__
          %x{
            if (typeof self === 'object') {
              return #{super}
            }
            if (string_id_map.has(self)) {
              return string_id_map.get(self);
            }
            var id = Opal.uid();
            string_id_map.set(self, id);
            return id;
          }
        end

        def hash
          %x{
            // (self.valueOf(): for a boxed mutable String the native length/
            // index views are the stale base value; see the contract at the
            // top of this file)
            var hash = $opal32_init(), i, s = self.valueOf(), length = s.length;
            hash = $opal32_add(hash, 0x5);
            hash = $opal32_add(hash, length);
            for (i = 0; i < length; i++) {
              hash = $opal32_add(hash, s.charCodeAt(i));
            }
            return hash;
          }
        end
      }
    })();
  }

  def self.try_convert(what)
    `$coerce_to_or_nil(what, Opal.String, "to_str")`
  end

  def self.new(*args)
    %x{
      var str = args[0] || "";
      var opts = args[args.length-1];
      str = $coerce_to(str, Opal.String, 'to_str');
      if (self.$$constructor === String) {
        str = $str(str);
      } else {
        str = new self.$$constructor(str);
      }
      if (opts && opts.$$is_hash) {
        if (opts.has('encoding')) str = str.$force_encoding(opts.get('encoding'));
      }
      if (!str.$initialize.$$pristine) #{`str`.initialize(*args)};
      return str;
    }
  end

  # Our initialize method does nothing, the string value setup is being
  # done by String.new. Therefore not all kinds of subclassing will work.
  # As a rule of thumb, when subclassing String, either make sure to override
  # .new or make sure that the first argument given to a constructor is
  # a string we want our subclass-string to hold.
  def initialize(str = undefined, encoding: nil, capacity: nil)
  end

  def %(data)
    if ::Array === data
      format(self, *data)
    elsif data.respond_to?(:to_ary)
      ary = `$coerce_to_or_nil(data, Opal.Array, "to_ary")`
      ary = [data] if ary.nil?
      format(self, *ary)
    else
      format(self, data)
    end
  end

  def *(count)
    %x{
      count = $coerce_to(count, Opal.Integer, 'to_int');

      if (count < 0) {
        #{::Kernel.raise ::ArgumentError, 'negative argument'}
      }

      if (count === 0) {
        return $str('', self.$encoding());
      }

      var result = '',
          string = self.valueOf();

      // All credit for the bit-twiddling magic code below goes to Mozilla
      // polyfill implementation of String.prototype.repeat() posted here:
      // https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/repeat

      if (string.length * count >= MAX_STR_LEN) {
        #{::Kernel.raise ::RangeError, 'multiply count must not overflow maximum string size'}
      }

      for (;;) {
        if ((count & 1) === 1) {
          result = result + string;
        }
        count >>>= 1;
        if (count === 0) {
          break;
        }
        string = string + string;
      }

      // (the receiver's encoding tag rides onto the result, as CRuby's *
      // keeps it: an ASCII-8BIT receiver must not gain UTF-8 bytes)
      return $str(result, self.$encoding());
    }
  end

  def +(other)
    other = `$coerce_to(#{other}, Opal.String, 'to_str')`
    %x{
      // (valueOf reads on both: a to_str coerced argument can be a boxed
      // mutable String with the stale native length)
      var s = self.valueOf(), o = other.valueOf();
      if (o.length === 0 && self.$$class === Opal.String) return self;
      if (s.length === 0 && other.$$class === Opal.String) return other;
      return $str(s + o, self.encoding);
    }
  end

  def +@
    # (CRuby's +@ copies "optimized" literal strings and answers self for
    # anything already mutable. A primitive String is Opal's frozen literal,
    # so the copy becomes a boxed String object: the mutating methods carry
    # its characters in the $$chars slot (see the note at the top of this
    # file); boxed receivers are already mutable and answer themselves.)
    %x{
      if (typeof self === 'string' || self.$$frozen) return self.$dup();
      return self;
    }
  end

  def -@
    %x{
      if (typeof self === 'string' || self.$$frozen) return self;
      return self.$dup().$freeze();
    }
  end

  # Ruby 3.x+ alias: String#dedup is String#-@ (CRuby keeps one definition
  # site, so instance_method(:dedup) == instance_method(:-@) holds through
  # the alias's shared body).
  alias dedup -@

  def <<(string)
    # Appends the given argument to self, returning self; an Integer arg
    # is appended as its codepoint. Frozen receivers raise FrozenError -
    # a String literal is frozen, so this lands on boxed strings (+"x",
    # String.new, dup, and literals in files with
    # # frozen_string_literal: false).
    %x{
      if (arguments.length !== 1)
        $raise(Opal.ArgumentError, "wrong number of arguments (given " + arguments.length + ", expected 1)");
      return Opal.string_append(self, string);
    }
  end

  def <=>(other)
    if other.respond_to? :to_str
      %x{
        other = other.$to_str().valueOf();
        let s = self.valueOf();
        return s > other ? 1 : (s < other ? -1 : 0);
      }
    else
      %x{
        var cmp = #{other <=> self};

        if (cmp === nil) {
          return nil;
        }
        else {
          return cmp > 0 ? -1 : (cmp < 0 ? 1 : 0);
        }
      }
    end
  end

  def ==(other)
    %x{
      if (other.$$is_string) {
        return self.toString() === other.toString();
      }
      if ($respond_to(other, '$to_str')) {
        return #{other == self};
      }
      return false;
    }
  end

  alias === ==

  def =~(other)
    %x{
      if (other.$$is_string) {
        #{::Kernel.raise ::TypeError, 'type mismatch: String given'};
      }

      return #{other =~ self};
    }
  end

  def [](index, length = undefined)
    # (CRuby runs the Integer through rb_big2long in the index, length form:
    # anything outside the signed long range raises before slicing)
    %x{
      if (typeof index === "number" && Number.isFinite(index) && (index >= Math.pow(2, 63) || index < -Math.pow(2, 63)))
        $raise(Opal.RangeError, "bignum too big to convert into 'long'");
      if ((length !== undefined && length !== null) && typeof length === "number" && Number.isFinite(length) &&
          (length >= Math.pow(2, 63) || length < -Math.pow(2, 63)))
        $raise(Opal.RangeError, "bignum too big to convert into 'long'");
    }
    result = `slice(self.valueOf(), index, length)`
    if result
      %x{
        if (self.encoding === Opal.Encoding?.UTF_8) return result;
        return $str(result, self.encoding);
      }
    end
    nil
  end

  # []= - not supported, mutates string
  def append_as_bytes(*args)
    # CRuby appends the argument bytes to the receiver in place: no encoding
    # conversion, no validity check, and the receiver's encoding never
    # changes. Opal Strings are immutable, so this builds and answers the
    # appended string; the specs compare values, and the receiver tag stays.
    %x{
      if (self.$$frozen) {
        $raise(Opal.FrozenError, 'can\'t modify frozen String: "' + self.valueOf() + '"');
      }

      var bytes = [], i, n = args.length, arg;
      for (i = 0; i < n; i++) {
        arg = args[i];
        if (arg.$$is_string) {
          var arg_enc = arg.binary_encoding || arg.encoding;
          opal_region_bytes(arg.valueOf(), opal_enc_kind(arg_enc), arg_enc, bytes);
        } else if (typeof arg === 'number' && Number.isInteger(arg)) {
          // the least significant byte, wrapping around negatives
          bytes.push(((arg % 256) + 256) % 256);
        } else {
          $raise(Opal.TypeError, 'wrong argument type ' +
            (arg === nil ? 'nil' : arg.$class().$name()) + ' (expected String or Integer)');
        }
      }

      var chars = self.valueOf();
      for (i = 0; i < bytes.length; i++) chars += String.fromCodePoint(bytes[i]);

      // the receiver keeps its encoding tag whatever comes in
      return $str(chars, self.encoding);
    }
  end

  def ascii_only?
    # a non-ASCII-compatible or dummy encoding never reports ASCII-only
    %x{
      var enc = self.encoding;
      if (!(enc && enc.ascii && !enc.dummy)) return false;
      return /^[\x00-\x7F]*$/.test(self.valueOf());
    }
  end

  def b
    %x{
     let b_enc = self.binary_encoding,
        s = $str(self, 'BINARY');
      s.binary_encoding = b_enc;
      return s;
    }
  end

  def byteindex(search, offset = 0)
    %x{
      let index, match, regex;

      if (offset == nil || offset == null) {
        offset = 0;
      } else {
        offset = $coerce_to(offset, Opal.Integer, 'to_int');
        if (offset < 0) {
          offset += self.$bytesize();
          if (offset < 0) return nil;
        }
      }

      raise_if_not_stringish(search);

      if (search.$$is_regexp) {
        let str, b_size;
        if (offset > 0) {
          // because we cannot do binary RegExp, we byteslice self from offset
          // then exec the regexp on the remaining string, getting the
          // char index, and then measure the bytesize until the char index
          b_size = self.$bytesize();
          if (offset > b_size) return nil;
          str = self.$byteslice(offset, b_size - offset);
        }
        else str = self;
        regex = $global_regexp(search);
        match = regex.exec(str);
        if (match === null) {
          #{$~ = nil};
          return nil;
        }
        #{$~ = ::MatchData.new(`regex`, `match`)};
        index = match.index;
        if (index === 0) return offset;
        return offset + #{binary_encoding.bytesize(`str`, `index - 1`)};
      }
      search = $coerce_to(search, Opal.String, 'to_str').valueOf();

      // A search string at a positive byte offset on a character boundary is
      // found with indexOf, then the characters before it are measured. The
      // encoding converts the byte offset to a character index and back.
      if (search.length > 0 && offset >= 0) {
        const string = self.valueOf(), encoding = self.binary_encoding;
        const char_index = encoding.$char_index(string, offset);
        if (char_index !== -1) {
          if (char_index === -2) return nil;
          let found = string.indexOf(search, char_index);
          while (found !== -1 && !starts_a_character(string, found)) found = string.indexOf(search, found + 1);
          if (found !== -1) return encoding.$byte_index(string, found);
          return nil;
        }
      }

      index = find_byte_index_of(self.valueOf(), search, search.$length(), offset, false);
      if (index === -1) return nil;
      return index;
    }
  end

  def byterindex(search, offset = undefined)
    %x{
      let index, match, regex, _m;

      if (offset == undefined) {
        offset = self.$bytesize();
      } else {
        offset = $coerce_to(offset, Opal.Integer, 'to_int');
        if (offset < 0) {
          offset += self.$bytesize();
          if (offset < 0) return nil;
        }
      }

      raise_if_not_stringish(search);

      if (search.$$is_regexp) {
        let br_idx, b_length = self.$bytesize();
        if (offset < b_length)
          br_idx = self.$byteslice(0, offset + 1).length - 1;
        match = null;
        regex = $global_regexp(search);
        while (true) {
          _m = regex.exec(self);
          if (_m === null || _m.index > br_idx) break;
          match = _m;
          regex.lastIndex = match.index + 1;
        }
        if (match === null) {
          #{$~ = nil}
          return nil;
        }
        #{$~ = ::MatchData.new `regex`, `match`};
        index = match.index;
        if (index === 0) return 0;
        return #{binary_encoding.bytesize(`self`, `index - 1`)};
      }
      search = $coerce_to(search, Opal.String, 'to_str').valueOf();

      // The same lookup as byteindex, from the byte offset backwards.
      if (search.length > 0 && offset >= 0) {
        const string = self.valueOf(), encoding = self.binary_encoding;
        let char_limit = encoding.$char_index(string, offset);
        if (char_limit === -2) char_limit = string.length; // an offset past the end is its end
        if (char_limit !== -1) {
          let found = string.lastIndexOf(search, char_limit);
          while (found !== -1 && !starts_a_character(string, found)) found = string.lastIndexOf(search, found - 1);
          if (found !== -1) return encoding.$byte_index(string, found);
          return nil;
        }
      }

      index = find_byte_index_of(self.valueOf(), search, search.$length(), offset, true);
      if (index === -1) return nil;
      return index;
    }
  end

  def bytes(&block)
    return binary_encoding.bytes(self) unless block_given?
    binary_encoding.each_byte(self, &block)
    self
  end

  def bytesize
    binary_encoding.bytesize(self, `self.valueOf().length`)
  end

  def byteslice(index, length = undefined)
    %x{
      if (index.$$is_range) {
        if (length) #{raise TypeError, 'length not allowed if range is given'};
        // This part sets index and length, basically converting self[2..3] range
        // to self[2, 1] index + length and letting the range get handled by the
        // index + length code below.
        const range = index;
        const r_end = index.end === nil ? Infinity : $coerce_to(range.end, Opal.Integer, 'to_int');
        index = range.begin === nil ? 0 : $coerce_to(range.begin, Opal.Integer, 'to_int');

        if (((index > 0 && r_end > 0) || (index < 0 && r_end <0)) && index > r_end) {
          length = 0;
        } else if (index === r_end) {
          length = range.excl ? 0 : 1;
        } else {
          const e = range.excl ? 0 : 1;
          if ((!range.excl && r_end === -1) || r_end === Infinity) length = Infinity;
          else if (index == 0 || (index > 0 && r_end < 0)) length = r_end === Infinity ? Infinity : (r_end + e);
          else if (index < 0 && r_end >= 0) length = 0;
          else if ((index < 0 && r_end < 0) || (index > 0 && r_end > 0)) {
            length = r_end === Infinity ? Infinity : (r_end - index + e);
            if (length < 0) length = 0;
          }
        }
      } else {
        index = $coerce_to(index, Opal.Integer, 'to_int');
        // (CRuby's rb_big2long refuses anything outside the signed long range)
        if (index >= Math.pow(2, 63) || index < -Math.pow(2, 63))
          $raise(Opal.RangeError, "bignum too big to convert into 'long'");
        if (length != null) length = $coerce_to(length, Opal.Integer, 'to_int');
        if (length != null && (length >= Math.pow(2, 63) || length < -Math.pow(2, 63)))
          $raise(Opal.RangeError, "bignum too big to convert into 'long'");
        if (length < 0) return nil;
        if (length == null || length === nil) {
          if (self.valueOf().length === 0) return nil; // no match possible
          length = 1;
        }
      }
      if (index > MAX_STR_LEN) #{raise RangeError, 'index too large'};
      if (length !== Infinity && length > MAX_STR_LEN) #{raise RangeError, 'length too large'};
    }
    result = binary_encoding.byteslice(self, index, length)
    if result
      %x{
        if (self.encoding === Opal.Encoding?.UTF_8) return result;
        return $str(result, self.encoding);
      }
    end
  end

  def bytesplice(*args)
    # CRuby splices bytes over the receiver in place; Opal Strings are
    # immutable JavaScript values, so this builds and answers the spliced
    # string instead. Value comparisons see the same string; the identity
    # specs sit in spec/filters/bugs/string.rb.
    %x{
      var argc = args.length;
      if (argc < 2 || argc > 5) {
        $raise(Opal.ArgumentError,
          'wrong number of arguments (given ' + argc + ', expected 2..5)');
      }
      if (argc === 4) {
        $raise(Opal.ArgumentError,
          'wrong number of arguments (given 4, expected 2, 3, or 5)');
      }

      function splice_arg_name(obj) {
        if (obj === nil) return 'nil';
        if (typeof obj === 'number') return Number.isInteger(obj) ? 'Integer' : 'Float';
        return obj.$class().$name();
      }

      // The range forms put a Range first: (range, other) and
      // (range, other, str_range); the index forms are (index, length,
      // other) and (index, length, other, str_index, str_length). CRuby
      // wants an exact Integer for a non Range first argument, and its
      // error names Range as expected either way.
      var range_form = args[0].$$is_range, b, len, ob = 0, olen, orange = nil;
      if (range_form) {
        if (argc === 3) {
          if (!args[2].$$is_range) {
            $raise(Opal.TypeError, 'wrong argument type ' +
              splice_arg_name(args[2]) + ' (expected Range)');
          }
          orange = args[2];
        } else if (argc === 5) {
          ob = $coerce_to(args[3], Opal.Integer, 'to_int');
          olen = $coerce_to(args[4], Opal.Integer, 'to_int');
        }
      } else if (argc === 3 || argc === 5) {
        if (!(typeof args[0] === 'number' && Number.isInteger(args[0]))) {
          $raise(Opal.TypeError, 'wrong argument type ' +
            splice_arg_name(args[0]) + ' (expected Range)');
        }
        b = args[0];
        len = $coerce_to(args[1], Opal.Integer, 'to_int');
        if (argc === 5) {
          ob = $coerce_to(args[3], Opal.Integer, 'to_int');
          olen = $coerce_to(args[4], Opal.Integer, 'to_int');
        }
      } else {
        $raise(Opal.TypeError, 'wrong argument type ' +
          splice_arg_name(args[0]) + ' (expected Range)');
      }

      var string = self.valueOf();
      var enc = self.encoding;
      var kind = opal_enc_kind(self.binary_encoding || enc);
      var total = opal_enc_bytesize(string, kind);

      if (range_form) {
        var region = opal_range_region(args[0], total);
        if (region === null) {
          $raise(Opal.RangeError, args[0].$inspect() + ' out of range');
        }
        b = region[0];
        len = region[1];
      } else {
        var raw_b = b;
        if (b < 0) b += total;
        if (b < 0 || b > total) {
          $raise(Opal.IndexError, 'index ' + raw_b + ' out of string');
        }
        if (len < 0) $raise(Opal.IndexError, 'negative length ' + len);
        if (b + len > total) len = total - b;
      }

      // the multibyte encodings cut at character boundaries only, the begin
      // offset first and the (clamped) end offset after it
      if (kind !== 'bytes') {
        if (opal_walk_byte_index(string, kind, b) === null) {
          $raise(Opal.IndexError, 'offset ' + b + ' does not land on character boundary');
        }
        if (opal_walk_byte_index(string, kind, b + len) === null) {
          $raise(Opal.IndexError, 'offset ' + (b + len) + ' does not land on character boundary');
        }
      }

      // the other string converts implicitly, never through #to_str
      var other = args[range_form ? 1 : 2];
      if (!other.$$is_string) {
        $raise(Opal.TypeError, 'no implicit conversion of ' +
          splice_arg_name(other) + ' into String');
      }

      var ostring = other.valueOf();
      var oenc = other.binary_encoding || other.encoding;
      var okind = opal_enc_kind(oenc);
      var ototal = opal_enc_bytesize(ostring, okind);

      if (orange !== nil) {
        var oregion = opal_range_region(orange, ototal);
        if (oregion === null) {
          $raise(Opal.RangeError, orange.$inspect() + ' out of range');
        }
        ob = oregion[0];
        olen = oregion[1];
      } else if (argc === 2 || argc === 3) {
        ob = 0;
        olen = ototal;
      } else {
        var raw_ob = ob;
        if (ob < 0) ob += ototal;
        if (ob < 0 || ob > ototal) {
          $raise(Opal.IndexError, 'index ' + raw_ob + ' out of string');
        }
        if (olen < 0) $raise(Opal.IndexError, 'negative length ' + olen);
        if (ob + olen > ototal) olen = ototal - ob;
      }

      if (okind !== 'bytes') {
        if (opal_walk_byte_index(ostring, okind, ob) === null) {
          $raise(Opal.IndexError, 'offset ' + ob + ' does not land on character boundary');
        }
        if (opal_walk_byte_index(ostring, okind, ob + olen) === null) {
          $raise(Opal.IndexError, 'offset ' + (ob + olen) + ' does not land on character boundary');
        }
      }

      // everything validated: only now does the frozen receiver fail
      if (self.$$frozen) {
        $raise(Opal.FrozenError, 'can\'t modify frozen String: "' + string + '"');
      }

      var region2 = opal_byte_region(string, kind, b, len);
      var head = region2.head, tail = region2.tail;
      var mid = ostring.slice(opal_walk_byte_index(ostring, okind, ob),
                              opal_walk_byte_index(ostring, okind, ob + olen));
      var recv_ascii = opal_region_ascii(head, kind) && opal_region_ascii(tail, kind);
      var mid_ascii = opal_region_ascii(mid, okind);

      // the result keeps the receiver's encoding, unless its own regions are
      // all ASCII and the inserted piece brings the non-ASCII bytes along;
      // two non-ASCII sides under incompatible encodings fail, and an ASCII
      // incompatible pairing fails even when ASCII-only
      var enc_name = enc && enc.$name ? enc.$name() : 'UTF-8';
      var other_name = other.encoding && other.encoding.$name ? other.encoding.$name() : 'UTF-8';
      var tag;
      if (kind === 'utf16' || kind === 'utf32' || okind === 'utf16' || okind === 'utf32') {
        if (enc !== other.encoding && enc_name !== other_name) {
          var emsg1 = 'incompatible character encodings: ' + enc_name + ' and ' + other_name;
          #{::Kernel.raise ::Encoding::CompatibilityError, `emsg1`};
        }
        tag = enc;
      } else if (!recv_ascii && !mid_ascii && enc !== other.encoding && enc_name !== other_name) {
        var emsg2 = 'incompatible character encodings: ' +
          (enc_name === 'ASCII-8BIT' ? 'BINARY (ASCII-8BIT)' : enc_name) + ' and ' +
          (other_name === 'ASCII-8BIT' ? 'BINARY (ASCII-8BIT)' : other_name);
        #{::Kernel.raise ::Encoding::CompatibilityError, `emsg2`};
      } else if (recv_ascii && !mid_ascii) {
        tag = other.encoding;
      } else {
        tag = enc;
      }

      return $str(head + mid + tail, tag);
    }
  end

  def capitalize(*options)
    %x{
      if (self.valueOf().length === 0) return '';
      const opts = case_options(options, false);
      const locale = opts & 4 ? 'tr' : opts & 8 ? 'lt' : null;
      let first = first_char(self);
      if ((opts & 1) && first.codePointAt(0) > 127) return self;
      let first_upper = locale ? first.toLocaleUpperCase(locale) : first.toUpperCase();
      if (first_upper.length > first.length && first_upper.codePointAt(0) < 128) {
        first_upper = first_upper[0] + (locale ? first_upper[1].toLocaleLowerCase(locale) : first_upper[1].toLowerCase());
      }
      const rest = self.substring(first.length);
      // :ascii leaves the non-ASCII characters of the rest alone.
      const downcased = opts & 1 ? rest.replace(/[A-Z]+/g, (match) => match.toLowerCase())
        : locale ? rest.toLocaleLowerCase(locale) : rest.toLowerCase();
      return $str(first_upper + downcased, self.encoding);
    }
  end

  # capitalize! - not supported, mutates string

  def casecmp(other)
    return nil unless other.respond_to?(:to_str)
    other = `$coerce_to(other, Opal.String, "to_str")`
    %x{
      // The ASCII case folding of downcase(:ascii), compared character by
      // character instead of building the two downcased strings.
      const a = self.valueOf(), b = other.valueOf();
      let i = 0, j = 0, ca, cb;
      while (i < a.length && j < b.length) {
        ca = a.codePointAt(i);
        cb = b.codePointAt(j);
        if (ca >= 0x41 && ca <= 0x5A) ca += 32;
        if (cb >= 0x41 && cb <= 0x5A) cb += 32;
        if (ca !== cb) return ca < cb ? -1 : 1;
        i += ca > 0xFFFF ? 2 : 1;
        j += cb > 0xFFFF ? 2 : 1;
      }
      if (i < a.length) return 1;
      if (j < b.length) return -1;
      return 0;
    }
  end

  def casecmp?(other)
    return nil unless other.respond_to?(:to_str)
    other = `$coerce_to(other, Opal.String, 'to_str').valueOf()`
    c = downcase(:fold) <=> other.downcase(:fold)
    return true if c == 0
    return nil if c.nil?
    false
  end

  def center(width, padstr = ' ')
    width  = `$coerce_to(#{width}, Opal.Integer, 'to_int')`
    padstr = `$coerce_to(#{padstr}, Opal.String, 'to_str').valueOf()`

    ::Kernel.raise ::ArgumentError, 'zero width padding' if padstr.empty?

    l = length

    return self if width <= l

    %x{
      return $str(padding(padstr, Math.floor((width + l) / 2) - l) +
                  self.valueOf() +
                  padding(padstr, Math.ceil((width + l) / 2) - l),
                  self.encoding);
    }
  end

  def chars(&block)
    return each_char(&block) if block_given?
    %x{
      // Building the array here avoids the enumerator of each_char.to_a, and
      // the encoding is resolved once for all of the pieces. Array#push is a
      // Ruby method, so the array is filled by index.
      const encoding = resolved_encoding(self);
      if (!encoding) return #{each_char.to_a};
      const string = self.valueOf(), length = string.length, result = new Array(length);
      let count = 0;
      if (!has_surrogates(string)) {
        for (let i = 0; i < length; i++) result[count++] = box_string(string[i], encoding);
      } else {
        for (let i = 0; i < length; i++) {
          let end = i + 1;
          const code = string.charCodeAt(i);
          if (code >= 0xD800 && code <= 0xDBFF) {
            const next = string.charCodeAt(end);
            if (next >= 0xDC00 && next <= 0xDFFF) end++;
          }
          result[count++] = box_string(string.slice(i, end), encoding);
          i = end - 1;
        }
      }
      if (count !== length) result.length = count;
      return result;
    }
  end

  def chomp(separator = $/)
    return self if `separator === nil || self.valueOf().length === 0`

    separator = `$coerce_to_or_raise(separator, Opal.String, "to_str").valueOf()`

    %x{
      var result;
      // (valueOf: for a boxed mutable String the native length view is the
      // stale base value; see the contract at the top of this file)
      var s = self.valueOf();

      if (separator == "\n") {
        result = s.replace(/\r?\n?$/, '');
      }
      else if (separator.length === 0) {
        result = s.replace(/(\r?\n)+$/, '');
      }
      else if (s.length >= separator.length &&
               !starts_with_low_surrogate(separator) &&
               !ends_with_high_surrogate(separator)) {

        // compare tail with separator
        if (s.substring(s.length - separator.length) == separator) {
          result = s.substring(0, s.length - separator.length);
        }
      }

      if (result != null) {
        return $str(result, self.encoding);
      }
    }

    self
  end

  # chomp! - not supported, mutates string

  def chop
    %x{
      var s = self.valueOf(), length = s.length, result;

      if (length <= 1) {
        result = "";
      } else if (s[length - 1] === "\n" && s[length - 2] === "\r") {
        result = s.substring(0, length - 2);
      } else {
        let cut = s.codePointAt(length - 2) > 0xFFFF ? 2 : 1;
        result = s.substring(0, length - cut);
      }
      return $str(result, self.encoding);
    }
  end

  # chop! - not supported, mutates string

  def chr
    %x{
      let s = self.valueOf(), result = s.length > 0 ? first_char(s) : '';
      return $str(result, self.encoding);
    }
  end

  def clear
    # Empties self, returning self; see String#<< for the boxed-receiver
    # note. The encoding tags survive.
    %x{
      if (typeof self === "string")
        $raise(Opal.FrozenError, 'can\'t modify frozen String: "' + self + '"', new Map([["receiver", self]]));
      Opal.deny_frozen_access(self);
      set_string_data(self, "");
      return self;
    }
  end

  # Ruby 4.1 bit operations: bit_get/bit_set?/bit_count read, while
  # bit_set/bit_clear/bit_flip rewrite the receiver and answer self,
  # bitwise_and/or/xor/not answer a new BINARY-tagged String, and the
  # bang pair of the bitwise family rewrites the receiver. Bit offsets
  # count BYTES: Opal Strings carry characters, so the family is exact
  # for ASCII-compatible tags (the binary-tagged receivers ruby/spec
  # pins) and treats characters as bytes otherwise. The mutating
  # methods work through the boxed-receiver $$chars layer (the specs
  # mutate +@ boxes); a frozen receiver is refused only when the box
  # carries $$frozen - a frozen String LITERAL reaches the body as an
  # unfrozen auto-box, indistinguishable from a real one, and the
  # ".freeze raises FrozenError" examples stay filtered as the
  # frozen-literal model gap (the same reason a primitive-variable
  # mutation answers a mutated copy without mutating the variable).
  %x{
    function bit_lsb(lsb_first) {
      if (lsb_first === undefined || lsb_first === true) return true;
      if (lsb_first === false) return false;
      #{::Kernel.raise ::ArgumentError, 'lsb_first must be true or false'};
    }

    function bit_mask(bit, lsb) {
      return lsb ? (1 << (bit & 7)) : (1 << (7 - (bit & 7)));
    }

    // The (offset, length) pair form; bounds answer at the call site,
    // where the single-bit shape and the region shape take different
    // IndexError messages. The third slot says whether a length was
    // given at all.
    function bit_pair(offset, length) {
      var begin = $coerce_to(offset, #{::Integer}, 'to_int');
      if (length === undefined || length === nil)
        return [begin, 1, false];
      length = $coerce_to(length, #{::Integer}, 'to_int');
      if (length < 0)
        #{::Kernel.raise ::ArgumentError, 'negative bit length'};
      return [begin, length, true];
    }

    // The Range form: a beginless range starts at bit 0, an endless one
    // runs to the end of the string, and both ends go through to_int
    // (CRuby's 1.5..2.5 shape answers the 1..2 region).
    function bit_range(rng, total) {
      var begin = rng.begin, end = rng.end, len;
      if (begin !== nil && begin !== undefined) begin = $coerce_to(begin, #{::Integer}, 'to_int');
      if (end !== nil && end !== undefined) end = $coerce_to(end, #{::Integer}, 'to_int');
      if (begin === nil || begin === undefined) begin = 0;
      if (end === nil || end === undefined) len = total - begin;
      else {
        len = end - begin + (rng.excl ? 0 : 1);
        if (len < 0) len = 0;
      }
      return [begin, len];
    }

    function bit_each(begin, len, lsb, callback) {
      for (var bit = begin; bit < begin + len; bit++)
        callback(bit, bit >> 3, bit_mask(bit, lsb));
    }

    // mode: 0 set, 1 clear, 2 flip
    function bit_mutate(self, begin, len, lsb, mode) {
      var data = string_data(self), n = data.length, codes = new Array(n);
      for (var i = 0; i < n; i++) codes[i] = data.charCodeAt(i);
      bit_each(begin, len, lsb, function (bit, bi, mask) {
        codes[bi] = mode === 0 ? (codes[bi] | mask)
                : mode === 1 ? (codes[bi] & ~mask & 0xff)
                : (codes[bi] ^ mask);
      });
      set_string_data(self, String.fromCharCode.apply(null, codes));
    }

    function bit_combine(a, b, mode) {
      if (a.length !== b.length)
        #{::Kernel.raise ::ArgumentError, "operands must have the same length (#{`a.length`} vs #{`b.length`})"};
      var codes = new Array(a.length);
      for (var i = 0; i < a.length; i++)
        codes[i] = mode === 0 ? (a.charCodeAt(i) & b.charCodeAt(i))
                 : mode === 1 ? (a.charCodeAt(i) | b.charCodeAt(i))
                 : (a.charCodeAt(i) ^ b.charCodeAt(i));
      return String.fromCharCode.apply(null, codes);
    }

    /* Shared body of bit_set/bit_clear/bit_flip (mode 0 set, 1 clear,
       2 flip) - a JS helper, not a Ruby method, so the String method
       inventory stays exactly CRuby's. The frozen guard goes through
       frozen?: a primitive String answers it true (Opal's frozen-literal
       model, where CRuby 4.1 would rewrite the fresh literal - the
       model gap), and an auto-boxed primitive receiver at a call site
       carries no $$frozen flag, so the typeof/deny_frozen_access pair
       cannot see the frozen primitive through that box. */
    function bit_frozen_guard(self) {
      if (self['$frozen?']())
        $raise(Opal.FrozenError, 'can\'t modify frozen String: ' + Opal.$inspect(self), new Map([["receiver", self]]));
    }

    function bit_write(self, offset, length, lsb_first, mode) {
      bit_frozen_guard(self);

      var lsb = bit_lsb(lsb_first),
          total = string_data(self).length * 8,
          begin, len;

      if (offset.$$is_range) {
        var r = bit_range(offset, total);
        begin = r[0]; len = r[1];
        if (begin < 0)
          #{::Kernel.raise ::IndexError, "bit index out of range"};
        if (begin >= total || begin + len > total)
          #{::Kernel.raise ::IndexError, "bit range out of range"};
      } else {
        var p = bit_pair(offset, length);
        begin = p[0]; len = p[1];
        if (begin < 0)
          #{::Kernel.raise ::IndexError, "bit index out of range"};
        if (!p[2] && len === 1) {
          if (begin >= total)
            #{::Kernel.raise ::IndexError, "bit index out of range"};
        } else if (begin >= total || begin + len > total)
          #{::Kernel.raise ::IndexError, "bit range out of range"};
      }

      bit_mutate(self, begin, len, lsb, mode);
      return self;
    }

    // Shared body of the bitwise bangs (mode 3 is bitwise_not!).
    function bitwise_write(self, other, mode) {
      bit_frozen_guard(self);

      var a = string_data(self), out;
      if (mode === 3) {
        var codes = new Array(a.length);
        for (var i = 0; i < a.length; i++) codes[i] = (~a.charCodeAt(i)) & 0xff;
        out = String.fromCharCode.apply(null, codes);
      } else {
        out = bit_combine(a, string_data(other), mode);
      }

      set_string_data(self, out);
      return self;
    }
  }

  def bit_count(*args, lsb_first: undefined)
    %x{
      var lsb = bit_lsb(lsb_first),
          data = string_data(self),
          total = data.length * 8,
          begin = 0, len = total;

      if (args.length === 1 && args[0].$$is_range) {
        var r = bit_range(args[0], total);
        begin = r[0]; len = r[1];
      } else if (args.length > 0) {
        if (args.length < 2)
          #{::Kernel.raise ::ArgumentError, 'no bit length given'};
        var p = bit_pair(args[0], args[1]);
        begin = p[0]; len = p[1];
      }

      // bit_count clamps a region past the end (bit_set raises on one).
      if (begin < 0)
        #{::Kernel.raise ::IndexError, 'bit index out of range'};
      if (begin >= total) return 0;
      if (begin + len > total) len = total - begin;

      var count = 0;
      bit_each(begin, len, lsb, function (bit, bi, mask) {
        if ((data.charCodeAt(bi) & mask) !== 0) count++;
      });
      return count;
    }
  end

  def bit_get(offset, lsb_first: undefined)
    %x{
      var lsb = bit_lsb(lsb_first),
          data = string_data(self),
          total = data.length * 8,
          bit = $coerce_to(offset, #{::Integer}, 'to_int');

      if (bit < 0)
        #{::Kernel.raise ::IndexError, 'bit index out of range'};
      if (bit >= total) return nil;
      return (data.charCodeAt(bit >> 3) & bit_mask(bit, lsb)) !== 0 ? 1 : 0;
    }
  end

  def bit_set?(offset, lsb_first: undefined)
    %x{
      var lsb = bit_lsb(lsb_first),
          data = string_data(self),
          total = data.length * 8,
          bit = $coerce_to(offset, #{::Integer}, 'to_int');

      if (bit < 0)
        #{::Kernel.raise ::IndexError, 'bit index out of range'};
      if (bit >= total) return nil;
      return (data.charCodeAt(bit >> 3) & bit_mask(bit, lsb)) !== 0;
    }
  end

  def bit_set(offset, length = nil, lsb_first: undefined)
    `bit_write(self, offset, length, lsb_first, 0)`
  end

  def bit_clear(offset, length = nil, lsb_first: undefined)
    `bit_write(self, offset, length, lsb_first, 1)`
  end

  def bit_flip(offset, length = nil, lsb_first: undefined)
    `bit_write(self, offset, length, lsb_first, 2)`
  end

  def bitwise_and(other)
    other = ::Opal.coerce_to!(other, ::String, :to_str)
    %x{
      var out = bit_combine(string_data(self), string_data(other), 0);
      return $str(out, "binary");
    }
  end

  def bitwise_or(other)
    other = ::Opal.coerce_to!(other, ::String, :to_str)
    %x{
      var out = bit_combine(string_data(self), string_data(other), 1);
      return $str(out, "binary");
    }
  end

  def bitwise_xor(other)
    other = ::Opal.coerce_to!(other, ::String, :to_str)
    %x{
      var out = bit_combine(string_data(self), string_data(other), 2);
      return $str(out, "binary");
    }
  end

  def bitwise_not
    %x{
      var a = string_data(self), codes = new Array(a.length);
      for (var i = 0; i < a.length; i++) codes[i] = (~a.charCodeAt(i)) & 0xff;
      return $str(String.fromCharCode.apply(null, codes), "binary");
    }
  end

  def bitwise_and!(other)
    other = ::Opal.coerce_to!(other, ::String, :to_str)
    `bitwise_write(self, other, 0)`
  end

  def bitwise_or!(other)
    other = ::Opal.coerce_to!(other, ::String, :to_str)
    `bitwise_write(self, other, 1)`
  end

  def bitwise_xor!(other)
    other = ::Opal.coerce_to!(other, ::String, :to_str)
    `bitwise_write(self, other, 2)`
  end

  def bitwise_not!
    `bitwise_write(self, nil, 3)`
  end

  %x{
    (function() {
      "use strict";
      #{
        def clone(freeze: nil)
          unless freeze.nil? || freeze == true || freeze == false
            raise ArgumentError, "unexpected value for freeze: #{::Opal.class_name_of(freeze)}"
          end

          copy = `$str(self)`
          copy.copy_singleton_methods(self)
          copy.initialize_clone(self, freeze: freeze)

          if freeze == true
            `copy.$$frozen = true`
          elsif freeze.nil?
            `if (typeof self === "string" || self.$$frozen) copy.$$frozen = true;`
          end

          copy
        end
      }
    })();
  }

  def codepoints(&block)
    # If a block is given, which is a deprecated form, works the same as each_codepoint.
    return each_codepoint(&block) if block_given?
    %x{
      const string = self.valueOf(), length = string.length;
      if (self.encoding === utf8_encoding() && string.isWellFormed()) {
        // Array#push is a Ruby method, so the array is filled by index.
        const result = new Array(length);
        let count = 0;
        for (let i = 0; i < length; i++) {
          let code = string.charCodeAt(i);
          if (code >= 0xD800 && code <= 0xDBFF) { code = string.codePointAt(i); i++; }
          result[count++] = code;
        }
        if (count !== length) result.length = count;
        return result;
      }
      return #{each_codepoint.to_a};
    }
  end

  def concat(*args)
    # Appends each argument to self, returning self; see String#<<.
    %x{
      for (const arg of args) Opal.string_append(self, arg);
      return self;
    }
  end

  def count(*sets)
    %x{
      if (sets.length === 0) {
        #{::Kernel.raise ::ArgumentError, 'ArgumentError: wrong number of arguments (0 for 1+)'}
      }
      let char_class = char_class_from_char_sets(sets);
      if (char_class === null) return 0;

      // The character class is built above out of escaped characters, so it is
      // already a valid JavaScript pattern, and it always matches a whole
      // character, so its matches are the characters of the sets.
      const string = self.valueOf();
      const regexp = new RegExp(char_class, 'gu');
      let count = 0;
      while (regexp.exec(string) !== null) { count++; }
      return count;
    }
  end

  # crypt - not implemented, crypt(3) missing
  # dedup - not implemented

  def delete(*sets)
    %x{
      if (sets.length === 0) {
        #{::Kernel.raise ::ArgumentError, 'ArgumentError: wrong number of arguments (0 for 1+)'}
      }
      let char_class = char_class_from_char_sets(sets);
      if (char_class === null) return self;

      // The pieces between the matches are joined, which costs less than
      // letting the regular expression build the whole replaced string.
      const string = self.valueOf(), regexp = new RegExp(char_class, 'gu');
      let result = '', start = 0, match;
      while ((match = regexp.exec(string)) !== null) {
        result += string.slice(start, match.index);
        start = match.index + match[0].length;
      }
      return box_string(result + string.slice(start), self.encoding);
    }
  end

  # delete! - not supported, mutates string

  def delete_prefix(prefix)
    %x{
      if (!prefix.$$is_string) {
        prefix = $coerce_to(prefix, Opal.String, 'to_str');
      }
      let s = self.valueOf();
      if (starts_with(s, prefix)) {
        return $str(s.slice(prefix.length), self.encoding);
      }
      return self;
    }
  end

  # delete_prefix! - not supported, mutates string

  def delete_suffix(suffix)
    %x{
      if (!suffix.$$is_string) {
        suffix = $coerce_to(suffix, Opal.String, 'to_str');
      }
      var s = self.valueOf();
      if (ends_with(s, suffix)) {
        return $str(s.slice(0, s.length - suffix.valueOf().length), self.encoding);
      }
      return self;
    }
  end

  # delete_suffix! - not supported, mutates string

  def downcase(*options)
    %x{
      let str = self.valueOf();
      const opts = case_options(options, true);

      if (opts & 1) {
        str = str.replace(/[A-Z]+/g, (match)=>{ return match.toLowerCase(); });
      } else if (opts & 2) {
        str = str.toUpperCase(); // ß -> SS
        str = str.toLowerCase(); // SS -> ss
      } else if (opts & 12) {
        str = str.toLocaleLowerCase(opts & 4 ? 'tr' : 'lt');
      } else {
        str = str.toLowerCase();
      }
      return $str(str, self.encoding);
    }
  end

  # downcase! - not supported, mutates string

  def dump
    %x{
      const encoding = self.encoding;
      if (!encoding['$ascii_compatible?']()) {
        // A String that is not ASCII-compatible is dumped as its bytes, and a
        // suffix says which encoding they are bytes of.
        let escaped = '';
        for (const byte of encoding['$bytes'](self)) {
          const chr = String.fromCharCode(byte);
          if (escape_meta[chr]) escaped += escape_meta[chr];
          else if (byte < 0x20 || byte > 0x7e) escaped += hex_escape(byte);
          else escaped += chr;
        }
        return box_string('"' + escaped.replace(escape_interpolation, '\\$&') + '".dup.force_encoding("' + encoding.name + '")', #{::Encoding::ASCII_8BIT});
      }
      const string = self.valueOf();
      // The printable ASCII characters that need no escaping and are not the
      // # of a Ruby interpolation, the common case.
      let plain = true;
      for (let i = 0, length = string.length; i < length; i++) {
        const code = string.charCodeAt(i);
        if (code < 0x20 || code > 0x7e || code === 0x22 || code === 0x5c ||
            code === 0x23 || code === 0x24 || code === 0x40 || code === 0x7b) {
          plain = false;
          break;
        }
      }
      if (plain) return box_string('"' + string + '"', self.encoding);

      let prev_chr = '',
          escaped = string.replace(dump_escapable, function (chr) {
            if (escape_meta[chr]) return escape_meta[chr];
            const char_code = chr.charCodeAt(0);
            if (encoding['$dump_byte_escape?'](char_code)) {
              return hex_escape(char_code);
            } else if (char_code >= 0xD800 && char_code <= 0xDBFF) {
              prev_chr = chr;
              return '';
            } else if (char_code >= 0xDC00 && char_code <= 0xDFFF) {
              return '\\u{' + (prev_chr + chr).codePointAt(0).toString(16).toUpperCase() + '}';
            } else {
              return '\\u' + ('0000' + char_code.toString(16).toUpperCase()).slice(-4);
            }
          });
      return box_string('"' + escaped.replace(escape_interpolation, '\\$&') + '"', self.encoding);
    }
  end

  def dup
    copy = `$str(self)`
    copy.initialize_dup(self)
    copy
  end

  def each_byte(&block)
    return enum_for(:each_byte) { bytesize } unless block_given?
    binary_encoding.each_byte(self, &block)
    self
  end

  def each_char(&block)
    return enum_for(:each_char) { size } unless block_given?
    %x{
      const encoding = resolved_encoding(self), string = self.valueOf();
      if (encoding && !has_surrogates(string)) {
        for (let i = 0, length = string.length; i < length; i++) {
          #{yield `box_string(string[i], encoding)`};
        }
      } else if (encoding) {
        for (const c of string) { #{yield `box_string(c, encoding)`}; }
      } else {
        for (const c of string) { #{yield `$str(c, self.encoding)`}; }
      }
    }
    self
  end

  def each_codepoint(&block)
    return enum_for(:each_codepoint) { length } unless block_given?
    %x{
      const string = self.valueOf();
      if (self.encoding === utf8_encoding() && string.isWellFormed()) {
        for (let i = 0, length = string.length; i < length; i++) {
          let code = string.charCodeAt(i);
          if (code >= 0xD800 && code <= 0xDBFF) { code = string.codePointAt(i); i++; }
          #{yield `code`};
        }
      } else {
        #{raise ArgumentError, 'string has invalid encoding' unless valid_encoding?}
        for (const c of string) { #{yield `c.codePointAt(0)`}; }
      }
    }
    self
  end

  def each_grapheme_cluster(&block)
    return enum_for(:each_grapheme_cluster) { length } unless block_given?

    %x{
      const string = self.valueOf(), encoding = self.encoding;
      if (string.isWellFormed() && !CLUSTER_JOINING.test(string)) {
        // One cluster per character, with the CR LF pair kept together.
        let i = 0;
        const length = string.length;
        while (i < length) {
          let end = i + 1;
          const code = string.charCodeAt(i);
          if (code >= 0xD800 && code <= 0xDBFF) end++;
          else if (code === 13 && string.charCodeAt(end) === 10) end++;
          #{yield `box_string(string.slice(i, end), encoding)`};
          i = end;
        }
        return self;
      }
      for (const cluster of grapheme_segmenter().segment(string)) #{yield `box_string(cluster.segment, encoding)`};
    }

    self
  end

  def each_line(separator = $/, chomp: false, &block)
    return enum_for :each_line, separator, chomp: chomp unless block_given?

    %x{
      if (separator === nil) {
        Opal.yield1(block, self);

        return self;
      }

      separator = $coerce_to(separator, Opal.String, 'to_str');

      var a, i, n, length, chomped, trailing, splitted, value;

      if (separator.length === 1 && (separator.charCodeAt(0) < 0xD800 || separator.charCodeAt(0) > 0xDFFF)) {
        // The common case: a one character separator, walked with indexOf
        // instead of split, which first builds the array of the pieces.
        const string = self.valueOf(), separator_string = separator.valueOf();
        const separator_code = separator_string.charCodeAt(0);
        let start = 0, at;
        while ((at = string.indexOf(separator_string, start)) !== -1) {
          // chomp takes "\r\n" as the line end when the separator is "\n"
          let end = at;
          if (!chomp) end = at + 1;
          else if (separator_code === 10 && at > start && string.charCodeAt(at - 1) === 13) end = at - 1;
          Opal.yield1(block, box_string(string.slice(start, end), self.encoding));
          start = at + 1;
        }
        if (start < string.length) {
          Opal.yield1(block, box_string(string.slice(start), self.encoding));
        }
        return self;
      }

      if (self.valueOf().length === 0) return self;

      if (separator.length === 0) {
        for (a = self.split(/((?:\r?\n){2})(?:(?:\r?\n)*)/), i = 0, n = a.length; i < n; i += 2) {
          if (a[i] || a[i + 1]) {
            value = (a[i] || "") + (a[i + 1] || "");
            if (chomp) {
              // (the whole separator group goes away: chomp of one "\n" would
              // leave the second newline of the paragraph separator on)
              value = a[i + 1] ? #{`value`.chomp(`a[i + 1]`)} : value;
            }
            Opal.yield1(block, $str(value, self.encoding));
          }
        }

        return self;
      }

      chomped  = #{chomp(separator)};
      trailing = self.valueOf().length != chomped.length;

      if (starts_with_low_surrogate(separator) || ends_with_high_surrogate(separator)) {
        splitted = [chomped];
      } else {
        splitted = chomped.split(separator);
      }

      for (i = 0, length = splitted.length; i < length; i++) {
        value = splitted[i];
        if (i < length - 1 || trailing) {
          value = value + separator;
        }
        if (chomp) {
          value = #{`value`.chomp(separator)};
        }
        Opal.yield1(block, $str(value, self.encoding));
      }
    }

    self
  end

  # (not `self.length`: for a boxed mutable String the native property is
  # the stale base value; the contract at the top of this file means readers
  # go through valueOf)
  def empty?
    `self.valueOf() === ''`
  end

  def encode(encoding = nil, from = nil, **options)
    # Opal models encodings as tags over JavaScript's UTF-16 strings, so a
    # real transcode table between the multibyte codecs is out of scope;
    # what is implementable over the tag model is done here: same-encoding
    # copies, newline normalization, the xml escapes, and the undefined
    # character handling (replace / fallback) when the destination cannot
    # represent source characters (US-ASCII and ASCII-8BIT targets).
    src = self.encoding
    begin
      to = encoding.nil? ? ::Encoding.default_internal : ::Encoding.find(encoding)
    rescue ::StandardError
      raise(::Encoding::ConverterNotFoundError,
            "code converter not found (#{src.name} to #{encoding})")
    end
    unless from.nil?
      begin
        src = ::Encoding.find(from)
      rescue ::StandardError
        raise(::Encoding::ConverterNotFoundError,
              "code converter not found (#{from} to #{encoding})")
      end
    end

    nl = nil
    nl = :universal if options[:universal_newline]
    nl = :crlf if options[:crlf_newline]
    nl = :cr if options[:cr_newline]

    xml = options[:xml]
    unless xml.nil? || xml == :text || xml == :attr
      raise(::ArgumentError, 'expected xml: :predicate, :text or :attr')
    end

    body = self
    if nl
      body = case nl
             when :universal then gsub(/\r\n?/, "\n")
             when :crlf      then gsub("\n", "\r\n")
             else                 gsub("\n", "\r")
             end
    end

    # Emacs-Mule has no codec pair in CRuby's converter database (see
    # Encoding.no_converter_for?): 7-bit content crosses on the generic
    # ASCII loop, anything else raises ConverterNotFoundError.
    if !to.nil? && ::Encoding.no_converter_for?(to.name)
      if body.ascii_only?
        return `Opal.str(#{body}, to.name)`
      end
      raise(::Encoding::ConverterNotFoundError,
            "code converter not found (#{src.name} to #{to.name})")
    end

    # an ASCII-incompatible destination keeps the current tag-copy behavior:
    # only the codec tables CRuby has would say more, and those specs stay
    # filtered
    if to.nil? || !to.ascii_compatible? || (to == src && xml.nil? && nl.nil?)
      return `Opal.str(#{body}, (#{to} || src).name)`
    end

    # the code point ceiling of the destination codec: what the ASCII
    # compatible single byte destinations can represent (windows-1252 is
    # the registered dummy model, see opal/corelib/string/encoding/dummy.rb)
    tname = to.name
    undef_target =
      if to == ::Encoding::US_ASCII
        0x7f
      elsif `['ASCII-8BIT','ISO-8859-1','Windows-1252'].indexOf(tname) >= 0`
        0xff
      end
    has_work = !undef_target.nil? || !xml.nil? || !nl.nil?
    return `Opal.str(#{body}, #{to}.name)` unless has_work

    # CRuby's precedence for a character the destination cannot represent:
    # the replacement chain (replace: option or undef: :replace answers the
    # replacement string, ignoring the fallback), then the xml escape, then
    # the fallback handler, else UndefinedConversionError
    fallback = options[:fallback]
    replace  = options[:replace]
    # CRuby's rule for a character the destination cannot represent: a
    # bare replace: option turns on the replacement for both the invalid
    # and the undefined category, but naming one of the two flags
    # (invalid: :replace / undef: :replace) restricts it to that one;
    # undef: :replace alone answers the default "?". The chain after the
    # replacement is off: the xml escape, then the fallback handler,
    # else UndefinedConversionError.
    replace_mode = options[:undef] == :replace ||
      (!replace.nil? && options[:invalid].nil? && options[:undef].nil?)

    out = ''
    i   = 0
    while `i < #{body}.length`
      ch = `#{body}[i]`
      cp = `ch.codePointAt(0)`
      `i += ch.length`
      if !undef_target.nil? && cp > undef_target
        if replace_mode
          out += replace.nil? ? '?' : replace.to_s
        elsif xml
          out += xml_escape(ch, xml)
        elsif !fallback.nil?
          value = fallback_value(fallback, ch)
          raise(::Encoding::UndefinedConversionError,
                ("U+%04X" % cp) + " from #{src.name} to #{to.name}") if value.nil?
          value = `$coerce_to(value, Opal.String, "to_str")`
          unless representable?(value, undef_target)
            raise(::ArgumentError, 'too big fallback string')
          end
          out += value
        else
          raise(::Encoding::UndefinedConversionError,
                ("U+%04X" % cp) + " from #{src.name} to #{to.name}")
        end
      else
        out += xml.nil? ? ch : xml_escape(ch, xml)
      end
    end

    out = "\"#{out}\"" if xml == :attr
    `Opal.str(out, #{to}.name)`
  end

  def fallback_value(fallback, char)
    if fallback.respond_to?(:call)
      fallback.call(char)
    elsif fallback.respond_to?(:[])
      fallback[char]
    end
  end

  def representable?(str, limit)
    %x{
      for (var i = 0; i < str.length; i++) {
        var cp = str.codePointAt(i);
        if (cp > limit) return false;
        if (cp > 0xffff) i++;
      }
      return true;
    }
  end

  def xml_escape(ch, mode)
    case ch
    when '&' then '&amp;'
    when '<' then '&lt;'
    when '>' then '&gt;'
    when '"' then mode == :attr ? '&quot;' : '"'
    else
      cp = `#{ch}.codePointAt(0)`
      return ch unless cp > 0x7f
      '&#x' + `cp.toString(16).toUpperCase()` + ';'
    end
  end

  # encode! - not supported, mutates string
  # encoding - read only accessor, see above

  def end_with?(*suffixes)
    %x{
      for (let i = 0, suffix, length = suffixes.length; i < length; i++) {
        suffix = $coerce_to(suffixes[i], Opal.String, 'to_str').valueOf();
        if (ends_with(self.valueOf(), suffix)) return true;
      }
    }

    false
  end

  alias eql? ==
  alias equal? ===

  def force_encoding(encoding)
    `if (encoding === self.encoding) return self;`
    unless encoding.is_a?(::Encoding)
      %x{
        encoding = $coerce_to_or_raise(encoding, Opal.String, "to_str");
        encoding = #{::Encoding.find(encoding)};
        if (encoding === self.encoding) return self;
      }
    end
    `Opal.set_encoding(self, encoding.name)`
  end

  %x{
    (function() {
      "use strict";
      #{
        def freeze
          %x{
            if (typeof self === 'string') { return self; }
            $prop(self, "$$frozen", true);
            return self;
          }
        end

        def frozen?
          `typeof self === 'string' || self.$$frozen === true`
        end
      }
    })();
  }

  def getbyte(idx)
    idx = `$coerce_to_or_raise(#{idx}, Opal.Integer, "to_int")`
    `self.binary_encoding.$byte_at(self, idx)`
  end

  def grapheme_clusters(&block)
    return each_grapheme_cluster(&block) if block_given?

    %x{
      const encoding = self.encoding, clusters = grapheme_clusters_of(self);
      const result = new Array(clusters.length);
      for (let i = 0, length = clusters.length; i < length; i++) result[i] = box_string(clusters[i], encoding);
      return result;
    }
  end

  def gsub(pattern, replacement = undefined, &block)
    %x{
      if (replacement === undefined && block === nil) {
        return #{enum_for :gsub, pattern};
      }

      var result = '', match_data = nil, last_match = null, index = 0, match, _replacement;

      if (pattern.$$is_regexp) {
        pattern = $global_regexp(pattern);
      } else {
        pattern = regexp_for_pattern($coerce_to(pattern, Opal.String, 'to_str'), true);
      }

      // The escapes of the replacement are resolved for every match, but a
      // replacement holding none of them is used as it is.
      var plain_replacement = (replacement !== undefined && replacement.$$is_string &&
        !/[\\&`'+0-9]/.test(replacement)) ? replacement : null;

      var lastIndex, s = self.valueOf();
      while (true) {
        match = pattern.exec(s);

        if (match === null) {
          result = result + s.slice(index);
          break;
        }

        if (replacement === undefined) {
          // The block sees $~ of every match, so every one becomes a MatchData.
          match_data = #{::MatchData.new `pattern`, `match`};
        } else {
          last_match = match;
        }

        if (replacement === undefined) {
          lastIndex = pattern.lastIndex;
          _replacement = block(match[0]);
          pattern.lastIndex = lastIndex; // save and restore lastIndex
        }
        else if (plain_replacement !== null) {
          _replacement = plain_replacement;
        }
        else if (replacement.$$is_hash) {
          _replacement = #{`replacement`[`match[0]`].to_s};
        }
        else {
          if (!replacement.$$is_string) {
            replacement = $coerce_to(replacement, Opal.String, 'to_str');
          }
          _replacement = replacement.replace(/([\\]+)([0-9+&`'])/g, function (original, slashes, command) {
            if (slashes.length % 2 === 0) {
              return original;
            }
            switch (command) {
            case "+":
              for (var i = match.length - 1; i > 0; i--) {
                if (match[i] !== undefined) {
                  return slashes.slice(1) + match[i];
                }
              }
              return '';
            case "&": return slashes.slice(1) + match[0];
            case "`": return slashes.slice(1) + s.slice(0, match.index);
            case "'": return slashes.slice(1) + s.slice(match.index + match[0].length);
            default:  return slashes.slice(1) + (match[command] || '');
            }
          }).replaceAll('\\\\', '\\');
        }

        if (pattern.lastIndex === match.index) {
          result = result + (s.slice(index, match.index) + _replacement + (s[match.index] || ""));
          pattern.lastIndex += 1;
        }
        else {
          result = result + (s.slice(index, match.index) + _replacement)
        }
        index = pattern.lastIndex;
      }

      if (match_data !== nil) {
        #{$~ = `match_data`}
      }
      else if (last_match !== null) { #{$~ = ::MatchData.new(`pattern`, `last_match`)} }
      else { #{$~ = nil} }
      return result;
    }
  end

  # gsub! - not supported, mutates string

  def hex
    to_i 16
  end

  def include?(other)
    %x{
      if (!other.$$is_string) {
        other = $coerce_to(other, Opal.String, 'to_str');
      }
      if (other.length === 0) return true;
      return find_index_of(self.valueOf(), other.valueOf()) !== -1;
    }
  end

  def index(search, offset = undefined)
    %x{
      let index;

      if (offset === undefined) offset = 0;
      else offset = $coerce_to(offset, Opal.Integer, 'to_int');

      if (search.$$is_regexp) {
        let regex = $global_regexp(search), str = self.valueOf(), match;
        if (offset < 0) {
          offset += str.$length();
          if (offset < 0) return nil;
        }
        while (true) {
          match = regex.exec(str);
          if (match === null) {
            #{$~ = nil};
            return nil;
          }
          if (match.index >= offset) {
            #{$~ = ::MatchData.new(`regex`, `match`)}
            return match.index;
          }
          regex.lastIndex = match.index + 1;
        }
      } else {
        search = $coerce_to(search, Opal.String, 'to_str').valueOf();
        if (search.length === 0) {
          let l = self.$length();
          if (offset > l) return nil;
          if (offset < 0) {
            offset += l;
            if (offset < 0) return nil;
          }
          return offset;
        } else {
          let str = self.valueOf();
          if (offset < 0) {
            offset += str.$length();
            if (offset < 0) return nil;
          }
          if (offset > 0) {
            str = str["$[]"](offset, Infinity);
            if (str.length === 0 || str === nil) return nil;
          }
          index = find_index_of(str, search);
          if (index === -1) return nil;
          return index + offset;
        }
      }

      return nil;
    }
  end

  def initialize_copy(other)
    `self.encoding = other.encoding`
    `self.binary_encoding = other.binary_encoding`
  end

  # insert - not supported, mutates string

  def inspect
    %x{
      /* eslint-disable no-misleading-character-class */
      let escapable = /[\\\"\x00-\x1f\x7F-\xFF\u0600-\u0604\u070f\u17b4\u17b5\u200c-\u200f\u2028-\u202f\u2060-\u206f\ufeff\ufff0-\uffff]/g,
          char_code,
          encoding = self.encoding,
          name = encoding.name,
          is_binary = encoding == Opal.Encoding?.ASCII_8BIT || self.binary_encoding == Opal.Encoding?.ASCII_8BIT,
          byte_escape = is_binary || (encoding["$ascii_compatible?"]() && name !== "UTF-8"),
          external_is_utf8 = Opal.Encoding.default_external == Opal.Encoding.UTF_8,
          escaped = self.replace(escapable, function (chr) {
            if (escape_meta[chr]) return escape_meta[chr];
            char_code = chr.charCodeAt(0);
            if (byte_escape && char_code <= 0xff) {
              return hex_escape(char_code);
            } else if (external_is_utf8 && char_code >= 0xA0 && char_code <= 0xff) {
              return chr;
            } else {
              return '\\u' + ('0000' + char_code.toString(16).toUpperCase()).slice(-4);
            }
          });
      // A string in an encoding other than UTF-8 (the result's encoding)
      // shows its other non-ASCII characters escaped, as in CRuby: \\u00E9
      // (\\u{1F600}) in UTF-16/UTF-32, else \\x{93FA} (its bytes).
      if (!is_binary && name !== "UTF-8" && !encoding["$dummy?"]()) {
        let unicode = name.startsWith("UTF-16") || name.startsWith("UTF-32");
        escaped = escaped.replace(/[^\x00-\x7F]/gu, function (chr) {
          let cp = chr.codePointAt(0);
          if (unicode) return cp > 0xffff ? '\\u{' + cp.toString(16).toUpperCase() + '}' : '\\u' + ('0000' + cp.toString(16).toUpperCase()).slice(-4);
          return '\\x{' + $str(chr, encoding).$bytes().map(hex_byte).join('') + '}';
        });
      }
      return '"' + escaped.replace(escape_interpolation, '\\$&') + '"';
      /* eslint-enable no-misleading-character-class */
    }
  end

  def intern
    # specs expect the exception to have the invalid character: "(invalid symbol in encoding UTF-8 :"\xC3")"
    #   raise EncodingError, "invalid symbol in encoding #{encoding.name}" unless valid_encoding?
    #   return `self.toString().$force_encoding(Opal.Encoding.US_ASCII)` if ascii_only?
    # but lets keep things fast until we have real Symbols
    `self.valueOf()` # .$force_encoding(self.encoding)
  end

  ##
  # Symbol#name: the symbol as a String. CRuby answers the interned name, so
  # the same frozen String comes back for the same symbol every time, and the
  # table below is what keeps that identity here.
  #
  # Opal: a Symbol method, on String because symbols are strings until there
  # are real Symbols (Symbol = String at the end of this file); the table is
  # keyed by the symbol, which is a JavaScript string.
  def name
    %x{
      const key = self.valueOf();
      const cache = Opal.symbol_names || (Opal.symbol_names = new Map());
      let name = cache.get(key);
      if (name === undefined) {
        name = $str(self.valueOf(), #{encoding});
        cache.set(key, name.$freeze());
      }
      return cache.get(key);
    }
  end

  # Symbol#id2name: deprecated since forever but still public in CRuby
  # (IRB's Context#to_s calls it). Same answer as #name here.
  alias id2name name

  def length
    %x{
      const string = self.valueOf();
      if (!has_surrogates(string)) return string.length;
      let length = 0;
      for (const _c of string) { length++; }
      return length;
    }
  end

  def lines(separator = $/, chomp: false, &block)
    return each_line(separator, chomp: chomp, &block) if block_given?

    %x{
      if (separator === nil) return [self];

      separator = $coerce_to(separator, Opal.String, 'to_str');

      const string = self.valueOf(), sep = separator.valueOf();

      // The paragraph splitting and the surrogate edge cases stay with each_line.
      if (sep.length === 0 || starts_with_low_surrogate(sep) || ends_with_high_surrogate(sep))
        return #{each_line(`separator`, chomp: chomp).to_a};

      const encoding = self.encoding, result = [];
      let start = 0, index, value;
      while ((index = string.indexOf(sep, start)) !== -1) {
        value = string.slice(start, index + sep.length);
        if (chomp) value = #{`value`.chomp(`separator`)};
        result.push(box_string(value, encoding));
        start = index + sep.length;
      }
      if (start < string.length) result.push(box_string(string.slice(start), encoding));
      return result;
    }
  end

  def ljust(width, padstr = ' ')
    width  = `$coerce_to(#{width}, Opal.Integer, 'to_int')`
    padstr = `$coerce_to(#{padstr}, Opal.String, 'to_str').valueOf()`

    if padstr.empty?
      ::Kernel.raise ::ArgumentError, 'zero width padding'
    end

    l = size

    return self if width <= l

    `$str(self.valueOf() + padding(padstr, width - l), self.encoding)`
  end

  def lstrip(*sets)
    %x{
      if (sets.length === 0) {
        const string = self.valueOf();
        let start = 0;
        while (start < string.length && is_strippable(string.charCodeAt(start))) start++;
        return box_string(string.slice(start), self.encoding);
      }

      return strip_with_selectors(self, sets, true, false);
    }
  end

  # lstrip! - not supported, mutates string

  def match(pattern, pos = undefined, &block)
    %x{
      if (pattern.$$is_string || $respond_to(pattern, '$to_str')) {
        pattern = #{::Regexp}.$new(pattern['$to_str']());
      }

      if (!pattern.$$is_regexp) {
        #{::Kernel.raise ::TypeError, "wrong argument type #{pattern.class} (expected Regexp)"}
      }

      // (CRuby passes only the string when no position was given, so a mock
      // Regexp#match sees one argument, not a trailing nil)
      if (pos === undefined || pos === null)
        return $send(pattern, 'match', [self], block);
      return $send(pattern, 'match', [self, pos], block);
    }
  end

  def match?(pattern, pos = undefined)
    %x{
      // A String pattern is turned into a Regexp, which transpiles the whole
      // source from Ruby to JS syntax. Without a metacharacter that
      // transpilation is the identity and a substring test answers the same
      // question, so skip it.
      if (pos === undefined && (pattern.$$is_string || typeof pattern === 'string') &&
          !REGEXP_METACHARS.test(pattern)) {
        return self.valueOf().indexOf(pattern) !== -1;
      }

      if ($is_a(pattern, #{::String}) || $truthy($respond_to(pattern, '$to_str', false))) {
        pattern = $send(#{::Regexp}, 'new', [pattern['$to_str']()]);
      }

      if (!$is_a(pattern, #{::Regexp})) {
        #{::Kernel.raise ::TypeError, "wrong argument type #{pattern.class} (expected Regexp)"}
      }

      return $truthy(pattern['$match?'](self, pos));
    }
  end

  %x{
    // CRuby's str_succ family (string.c), ported over code points with the
    // UTF-8 length classes standing in for the byte slots. Onigmo's ALPHA and
    // DIGIT ctypes map to the Unicode L categories and Nd for the scripts the
    // specs walk (U+09A9/U+09B1 and U+03A2 are unassigned in both engines).
    var $SUCC_ALPHA_RE = /\p{L}/u,
        $SUCC_DIGIT_RE = /\p{Nd}/u;

    function succ_utf8len(c) {
      return c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
    }

    function succ_utf8_blen(s) {
      var n = 0, i = 0;
      for (; i < s.length; i++) {
        var c = s.codePointAt(i);
        n += succ_utf8len(c);
        if (c > 0xFFFF) i++;
      }
      return n;
    }

    function succ_is_alpha(c) {
      if (c < 0x80) return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
      return $SUCC_ALPHA_RE.test(String.fromCodePoint(c));
    }

    function succ_is_digit(c) {
      if (c < 0x80) return c >= 48 && c <= 57;
      return $SUCC_DIGIT_RE.test(String.fromCodePoint(c));
    }

    // the ASCII ISALPHA/ISDIGIT byte macros of str_succ's cross-kind break
    function succ_ascii_alpha(c) { return c < 0x80 && ((c >= 65 && c <= 90) || (c >= 97 && c <= 122)); }
    function succ_ascii_digit(c) { return c < 0x80 && c >= 48 && c <= 57; }

    // enc_succ_char: [status, code point], status 0 NOT_CHAR, 1 FOUND, 2 WRAPPED.
    // A next code point in the surrogate gap lands on the next same-length
    // valid one (U+E000): CRuby's byte counter passes through the invalid ED
    // A0-BF sequences to EE 80 80.
    function succ_cp(c) {
      var n = c + 1;
      if (n >= 0xD800 && n <= 0xDFFF) n = 0xE000;
      if (n > 0x10FFFF) return [2, 0x10000];
      if (succ_utf8len(n) !== succ_utf8len(c)) return [2, n];
      return [1, n];
    }

    // enc_pred_char
    function pred_cp(c) {
      if (c === 0) return [0, c];
      var n = c - 1;
      if (n >= 0xD800 && n <= 0xDFFF) return [0, c];
      if (succ_utf8len(n) !== succ_utf8len(c)) return [2, n];
      return [1, n];
    }

    // enc_succ_alnum_char: [status, slot value, carry]; WRAPPED writes the run
    // head into the slot and hands back the carry value ('0' + 1 for digits,
    // the run head itself for letters); the two gap tries skip at most one
    // unassigned code point (max_gaps = 1)
    function succ_alnum_cp(c) {
      // U+00FF is the model stand-in for CRuby's raw 0xFF byte (Opal decodes
      // the "\xFF" literals the specs pin), which is no character at all in
      // CRuby's string: it must fall to the byte-like walk, not the alpha run
      if (c === 255) return [0, c];
      var ctype = 0;
      if (succ_is_digit(c)) ctype = 1;
      else if (succ_is_alpha(c)) ctype = 2;
      if (!ctype) return [0, c];

      var in_type = ctype === 1 ? succ_is_digit : succ_is_alpha,
          p = c, r;
      for (var t = 0; t <= 1; t++) {
        r = succ_cp(p);
        p = r[1];
        if (r[0] === 1 && in_type(p)) return [1, p];
      }

      p = c;
      var range = 1;
      while (true) {
        r = pred_cp(p);
        if (r[0] !== 1 || !in_type(r[1])) break;
        p = r[1];
        range++;
      }
      if (range === 1) return [0, c];
      if (ctype === 1) return [2, p, p + 1];
      return [2, p, p];
    }
  }

  def next
    %x{
      // CRuby returns a fresh String (a subclass receiver's succ answers a
      // String instance, not the subclass)
      if (self.valueOf().length === 0) return $str('', self.encoding);

      // str_succ walks the string right to left: the first alphanumeric finds
      // its successor, a wrapped run leaves its class start in the slot and
      // carries, and the carry is finally INSERTED at the leftmost wrapped
      // position
      var cps = [], ci, cu, s = self.valueOf();
      for (ci = 0; ci < s.length; ci++) {
        cu = s.charCodeAt(ci);
        cps.push(s.codePointAt(ci));
        if (cu >= 0xD800 && cu <= 0xDBFF) ci++; // surrogate pair: skip the low half
      }
      var carry = 1,
          carry_pos = 0,
          carry_len = 1,
          found_alnum = false,
          neighbor = 1,
          last_alnum = null,
          i, res;

      for (i = cps.length - 1; i >= 0; i--) {
        if (neighbor === 0 && last_alnum !== null) {
          if ((succ_ascii_alpha(last_alnum) && succ_ascii_digit(cps[i])) ||
              (succ_ascii_digit(last_alnum) && succ_ascii_alpha(cps[i]))) break;
        }
        res = succ_alnum_cp(cps[i]);
        neighbor = res[0];
        cps[i] = res[1];

        if (neighbor === 0) continue;
        if (neighbor === 1) {
          return $str(String.fromCodePoint.apply(String, cps), self.encoding);
        }

        last_alnum = cps[i];
        found_alnum = true;
        carry = res[2];
        carry_pos = i;
      }

      if (!found_alnum) {
        // no alphanumeric anywhere: the rightmost incrementable character is
        // succeeded on its own. U+00FF plays the role of byte 0xFF for
        // CRuby's raw-byte strings (Opal decodes "\xFF" to U+00FF), so it
        // wraps to NUL and carries like CRuby's enc_succ_char does.
        for (i = cps.length - 1; i >= 0; i--) {
          if (cps[i] === 255) {
            cps[i] = 0;
            carry_pos = i;
            continue;
          }
          res = succ_cp(cps[i]);
          if (res[0] === 1) {
            cps[i] = res[1];
            return $str(String.fromCodePoint.apply(String, cps), self.encoding);
          }
          if (res[0] === 2) cps[i] = res[1];
          carry_pos = i;
        }
      }

      cps.splice(carry_pos, 0, carry);
      return $str(String.fromCodePoint.apply(String, cps), self.encoding);
    }
  end

  # next! - not supported, mutates string

  def oct
    %x{
      var result,
          string = self.valueOf(),
          radix = 8;

      if (!starts_with_a_number(string, 8)) {
        // What starts with neither a digit nor an underscore is zero.
        return 0;
      }

      if (number_leading_underscore.test(string)) {
        return 0;
      }

      string = string.replace(number_prefix_i, function (original, head, flag, tail) {
        switch (tail[0]) {
        case '+':
        case '-':
          return original;
        case '0':
          if (tail[1] === 'x' && flag === '0x') {
            return original;
          }
        }
        switch (flag) {
        case '0b':
          radix = 2;
          break;
        case '0':
        case '0o':
          radix = 8;
          break;
        case '0d':
          radix = 10;
          break;
        case '0x':
          radix = 16;
          break;
        }
        return head + tail;
      });

      result = parseInt(string.replace(number_underscores, ''), radix);
      return isNaN(result) ? 0 : result;
    }
  end

  def ord
    if `self.valueOf().length === 0`
      ::Kernel.raise ::ArgumentError, 'empty string'
    end
    `self.valueOf().codePointAt(0)`
  end

  def partition(sep)
    %x{
      var i, m, s = self.valueOf();

      if (sep.$$is_regexp) {
        m = sep.exec(s);
        if (m === null) {
          i = -1;
        } else {
          #{::MatchData.new `sep`, `m`};
          sep = m[0];
          i = m.index;
        }
      } else {
        sep = $coerce_to(sep, Opal.String, 'to_str');
        if (starts_with_low_surrogate(sep) || ends_with_high_surrogate(sep)) i = -1;
        else i = s.indexOf(sep);
      }

      if (i === -1) return [self, $str('', sep.encoding), $str('', self.encoding)];

      return [
        $str(s.slice(0, i), self.encoding),
        $str(s.slice(i, i + sep.length), sep.encoding),
        $str(s.slice(i + sep.length), self.encoding)
      ];
    }
  end

  # prepend - not supported, mutates string
  # replace - not supported, mutates string

  def reverse
    %x{
      let res = '';
      for (const c of self) { res = c + res; }
      return $str(res, self.encoding);
    }
  end

  # reverse! - not supported, mutates string

  def rindex(search, offset = undefined)
    %x{
      let index, m, r, _m;

      if (offset === undefined) {
        offset = Infinity; // to avoid calling #size here, to call it only when necessary later on
      } else {
        offset = $coerce_to(offset, Opal.Integer, 'to_int');
        if (offset < 0) {
          offset += self.$length();
          if (offset < 0) return nil;
        }
      }

      if (search.$$is_regexp) {
        let str = self.valueOf();
        if (offset === Infinity) offset = str.$length();
        m = null;
        r = $global_regexp(search);
        while (true) {
          _m = r.exec(str);
          if (_m === null || _m.index > offset) break;
          m = _m;
          r.lastIndex = m.index + 1;
        }
        if (m === null) {
          #{$~ = nil}
          return nil;
        } else {
          #{::MatchData.new `r`, `m`};
          return m.index;
        }
      } else {
        search = $coerce_to(search, Opal.String, 'to_str').valueOf();
        if (search.length === 0) {
          let str_l = self.$length();
          if (offset > str_l) index = str_l;
          else index = offset;
        } else {
          let str = self.valueOf(),
              search_l = search.$length();
          if (offset !== Infinity && offset + search_l < self.$length()) {
            str = self["$[]"](0, offset + search_l);
          }
          index = find_index_of(str, search, search_l, true);
        }
      }

      return index === -1 ? nil : index;
    }
  end

  def rjust(width, padstr = ' ')
    width  = `$coerce_to(#{width}, Opal.Integer, 'to_int')`
    padstr = `$coerce_to(#{padstr}, Opal.String, 'to_str').valueOf()`

    if padstr.empty?
      ::Kernel.raise ::ArgumentError, 'zero width padding'
    end

    l = size

    return self if width <= l

    `$str(padding(padstr, width - l) + self.valueOf(), self.encoding)`
  end

  def rpartition(sep)
    %x{
      var i, m, r, _m, s = self.valueOf();

      if (sep.$$is_regexp) {
        m = null;
        r = $global_regexp(sep);

        while (true) {
          _m = r.exec(s);
          if (_m === null) {
            break;
          }
          m = _m;
          r.lastIndex = m.index + 1;
        }

        if (m === null) {
          i = -1;
        } else {
          #{::MatchData.new `r`, `m`};
          sep = m[0];
          i = m.index;
        }

      } else {
        sep = $coerce_to(sep, Opal.String, 'to_str');
        if (starts_with_low_surrogate(sep) || ends_with_high_surrogate(sep)) i = -1;
        else i = s.lastIndexOf(sep);
      }

      if (i === -1) return [$str('', self.encoding), $str('', sep.encoding), self];

      return [
        $str(s.slice(0, i), self.encoding),
        $str(s.slice(i, i + sep.length), sep.encoding),
        $str(s.slice(i + sep.length), self.encoding)
      ];
    }
  end

  def rstrip(*sets)
    %x{
      if (sets.length === 0) {
        const string = self.valueOf();
        let last = string.length;
        while (last > 0 && is_strippable(string.charCodeAt(last - 1))) last--;
        return box_string(string.slice(0, last), self.encoding);
      }

      return strip_with_selectors(self, sets, false, true);
    }
  end

  # rstrip! - not supported, mutates string

  def scan(pattern, no_matchdata: false, &block)
    %x{
      var result = [], match_data = nil, last_match = null, match, match_o, captures;

      // A block sees $~ of every match, without one only the last match is
      // turned into a MatchData.
      var every_match = #{!no_matchdata} && block !== nil;

      if (pattern.$$is_regexp) {
        pattern = $global_regexp(pattern);
      } else {
        pattern = regexp_for_pattern($coerce_to(pattern, Opal.String, 'to_str'), true);
      }

      while ((match = pattern.exec(self)) != null) {
        if (every_match) {
          match_data = #{::MatchData.new `pattern`, `match`, no_matchdata: no_matchdata};
        } else {
          last_match = match;
        }
        if (match.length === 1) {
          match_o = $str(match[0], self.encoding);
          if (block === nil) result.push(match_o);
          else Opal.yield1(block, match_o);
        } else {
          captures = match.slice(1).map((group) => group === undefined ? nil : $str(group, self.encoding));
          if (block === nil) result.push(captures);
          else Opal.yield1(block, captures);
        }
        if (pattern.lastIndex === match.index) {
          pattern.lastIndex += 1;
        }
      }

      if (#{!no_matchdata}) {
        if (match_data !== nil) { #{$~ = `match_data`} }
        else if (last_match !== null) { #{$~ = ::MatchData.new(`pattern`, `last_match`)} }
        else { #{$~ = nil} }
      }

      return (block !== nil ? self : result);
    }
  end

  def scrub(replacement_string = nil, &block)
    if replacement_string.is_a?(String)
      raise ArgumentError, 'replacement string has invalid encoding' unless replacement_string.valid_encoding?
      replacement_string = `replacement_string.toString()`
    elsif !replacement_string.nil?
      raise TypeError, 'replacement must be a String'
    end

    encoding.scrub(self, replacement_string)
  end

  # scrub! - not supported, mutates string
  # setbyte - not supported, mutates string
  # shellescape - defined in stdlib/shellescape
  # shellsplit - defined in stdlib/shellescape

  # We redefine this method on String, as kernel.rb is in strict mode
  # so that things like Boolean don't get boxed. For String though -
  # we either need to box it to define properties on it, or run it in
  # non-strict mode. This is a mess and we need to come back to it
  # at a later time.
  def singleton_class
    `Opal.get_singleton_class(self)`
  end

  alias size length

  alias slice []

  # slice! - not supported, mutates string

  def split(pattern = undefined, limit = undefined, &block)
    %x{
      if (self.valueOf().length === 0) return (block && block !== nil) ? self : [];

      if (limit === undefined) {
        limit = 0;
      } else {
        limit = $coerce_to_or_raise(limit, Opal.Integer, "to_int");
        if (limit === 1) {
          if (block && block !== nil) {
            #{yield self};
            return self;
          }
          return [self]
        }
        if (limit > MAX_STR_LEN) #{raise RangeError, 'limit too large'};
      }

      if (pattern === undefined || pattern === nil) {
        pattern = #{$; || ' '};
      }

      var result,
          string = self.valueOf(),
          index = 0,
          match,
          match_count = 0,
          valid_result_length = 0,
          split_whitespace = false,
          i, max;

      if (pattern.$$is_regexp) {
        pattern = $global_regexp(pattern);
      } else {
        pattern = $coerce_to(pattern, Opal.String, 'to_str');

        if (pattern === ' ') {
          // The default separator is ASCII, so its encoding is always valid.
          pattern = /[\f\n\r\t\v\u0020\u00a0]+/gmu;
          let lead = 0;
          while (lead < string.length && is_whitespace(string.charCodeAt(lead))) lead++;
          if (lead > 0) {
            string = string.slice(lead);
            if (string.length === 0) return [];
          }
          split_whitespace = true;
        } else {
          // An ASCII-only pattern of an ASCII-compatible encoding is always
          // valid, and valid_encoding? is a Ruby call.
          var pattern_s = pattern.valueOf();
          if ((pattern.encoding && pattern.encoding.ascii === false) || !/^[\x00-\x7F]*$/.test(pattern_s)) {
            if (!pattern["$valid_encoding?"]()) #{raise ArgumentError, 'pattern has invalid encoding'};
          }
          if (pattern.length > 0 && (starts_with_low_surrogate(pattern) || ends_with_high_surrogate(pattern))) {
            result = [string];
          }
        }
      }

      if (!result) {
        if (split_whitespace) {
          result = split_on_whitespace(string);
        } else if (pattern.$$is_regexp) {
          result = split_by_matches(string, pattern) || string.split(pattern);
        } else if (pattern.length === 0) {
          result = [...string];
        } else {
          result = string.split(pattern);
        }

        if (!(result.length === 1 && result[0] === string)) {
          // Only a regular expression can produce undefined for a group that
          // did not participate in a match.
          if (pattern.$$is_regexp) {
            while ((i = result.indexOf(undefined)) !== -1) {
              result.splice(i, 1);
            }
          }

          if (limit === 0) {
            while (result[result.length - 1] === '') {
              result.pop();
            }
          } else {
            if (!pattern.$$is_regexp) {
              pattern = split_literal_regexp(pattern);
            }

            match = pattern.exec(string);

            if (limit < 0) {
              if (match !== null && match[0] === '' && pattern.source.indexOf('(?=') === -1) {
                for (i = 0, max = match.length; i < max; i++) {
                  result.push('');
                }
              }
            } else  if (match !== null && match[0] === '') {
              valid_result_length = (match.length - 1) * (limit - 1) + limit
              result.splice(valid_result_length - 1, result.length - 1, result.slice(valid_result_length - 1).join(''));
            } else if (limit < result.length) {
              while (match !== null) {
                match_count++;
                index = pattern.lastIndex;
                valid_result_length += match.length
                if (match_count + 1 === limit) {
                  break;
                }
                match = pattern.exec(string);
              }
              result.splice(valid_result_length, result.length - 1, string.slice(index));
            }
          }
        }
      }
      // Box the pieces in place, with the encoding resolved once instead of
      // looking it up for every piece.
      var encoding = self.encoding;
      if (encoding && encoding.name && encoding.names) {
        for (let i = 0, length = result.length; i < length; i++) {
          const str = new String(result[i]);
          str.encoding = encoding;
          str.binary_encoding = encoding;
          result[i] = str;
        }
      } else {
        for (let i = 0, length = result.length; i < length; i++) {
          result[i] = $str(result[i], encoding);
        }
      }
      if (block && block !== nil) {
        for (const substr of result) {#{yield `substr`}}
        return self;
      }
      return result;
    }
  end

  def squeeze(*sets)
    %x{
      if (sets.length === 0) {
        return $str(self.valueOf().replace(/(.)\1+/g, '$1'), self.encoding);
      }
      var char_class = char_class_from_char_sets(sets);
      if (char_class === null) {
        return self;
      }
      return $str(self.valueOf().replace(new RegExp('(' + char_class + ')\\1+', 'gu'), '$1'), self.encoding);
    }
  end

  # squeeze! - not supported, mutates string

  def start_with?(*prefixes)
    %x{
      for (var i = 0, length = prefixes.length; i < length; i++) {
        if (prefixes[i].$$is_regexp) {
          var regexp = prefixes[i];
          var match = regexp.exec(self.valueOf());

          if (match != null && match.index === 0) {
            #{$~ = ::MatchData.new(`regexp`, `match`)};
            return true;
          } else {
            #{$~ = nil}
          }
        } else {
          let prefix = $coerce_to(prefixes[i], Opal.String, 'to_str').valueOf();
          // this is correct behavior since ruby 3.3
          // specs work when RUBY_VERSION is set to at least 3.3
          if (starts_with(self.valueOf(), prefix) || prefix.length === 0) return true;
        }
      }

      return false;
    }
  end

  def strip(*sets)
    %x{
      if (sets.length === 0) {
        const string = self.valueOf();
        let start = 0, last = string.length;
        while (start < last && is_strippable(string.charCodeAt(start))) start++;
        while (last > start && is_strippable(string.charCodeAt(last - 1))) last--;
        return box_string(string.slice(start, last), self.encoding);
      }

      return strip_with_selectors(self, sets, true, true);
    }
  end

  # strip! - not supported, mutates string

  def sub(pattern, replacement = undefined, &block)
    %x{
      if (!pattern.$$is_regexp) {
        pattern = regexp_for_pattern($coerce_to(pattern, Opal.String, 'to_str'), false);
      }

      var s = self.valueOf(), result, match = pattern.exec(s);

      if (match === null) {
        #{$~ = nil}
        result = s;
      } else {
        #{::MatchData.new `pattern`, `match`}

        if (replacement === undefined) {

          if (block === nil) {
            #{::Kernel.raise ::ArgumentError, 'wrong number of arguments (1 for 2)'}
          }
          result = s.slice(0, match.index) + block(match[0]) + s.slice(match.index + match[0].length);

        } else if (replacement.$$is_hash) {

          result = s.slice(0, match.index) + #{`replacement`[`match[0]`].to_s} + s.slice(match.index + match[0].length);

        } else {

          replacement = $coerce_to(replacement, Opal.String, 'to_str').valueOf();

          if (!/[\\&`'+0-9]/.test(replacement)) {
            // A replacement holding none of the escapes is used as it is.
            result = s.slice(0, match.index) + replacement + s.slice(match.index + match[0].length);
          } else {
            replacement = replacement.replace(/([\\]+)([0-9+&`'])/g, function (original, slashes, command) {
              if (slashes.length % 2 === 0) {
                return original;
              }
              switch (command) {
              case "+":
                for (var i = match.length - 1; i > 0; i--) {
                  if (match[i] !== undefined) {
                    return slashes.slice(1) + match[i];
                  }
                }
                return '';
              case "&": return slashes.slice(1) + match[0];
              case "`": return slashes.slice(1) + s.slice(0, match.index);
              case "'": return slashes.slice(1) + s.slice(match.index + match[0].length);
              default:  return slashes.slice(1) + (match[command] || '');
              }
            }).replaceAll('\\\\', '\\');

            result = s.slice(0, match.index) + replacement + s.slice(match.index + match[0].length);
          }
        }
      }

      return result;
    }
  end

  # sub! - not supported, mutates string

  alias succ next

  # succ! - not supported, mutates string

  def sum(n = 16)
    %x{
      n = $coerce_to(n, Opal.Integer, 'to_int');

      const result = self.binary_encoding.$bytes_sum(self);

      if (n <= 0) {
        return result;
      }

      return result & (Math.pow(2, n) - 1);
    }
  end

  def swapcase(*options)
    %x{
      const opts = case_options(options, false);
      if (opts & 1) {
        return self.valueOf().replace(/([a-z]+)|([A-Z]+)/g, function($0,$1,$2) {
          return $1 ? $0.toUpperCase() : $0.toLowerCase();
        });
      }
      if (opts & 12) {
        // :turkic and :lithuanian swap one character at a time so that the tr
        // and lt mappings apply to each of them.
        const locale = opts & 4 ? 'tr' : 'lt';
        let swapped = '';
        for (const c of self.valueOf()) {
          const upper_cased = c.toLocaleUpperCase(locale);
          swapped += upper_cased === c ? c.toLocaleLowerCase(locale) : upper_cased;
        }
        return $str(swapped, self.encoding);
      }
      // The runs of ASCII letters are swapped at once. A run of other
      // characters is kept when its case mapping is the identity, and only a
      // run that changes is swapped character by character.
      const string = self.valueOf();
      let swapped = '', start = 0, i = 0, length = string.length, code;
      while (i < length) {
        code = string.charCodeAt(i);
        if (code >= 0x61 && code <= 0x7a) {
          do { i++; } while (i < length && (code = string.charCodeAt(i)) >= 0x61 && code <= 0x7a);
          swapped += string.slice(start, i).toUpperCase();
          start = i;
        } else if (code >= 0x41 && code <= 0x5a) {
          do { i++; } while (i < length && (code = string.charCodeAt(i)) >= 0x41 && code <= 0x5a);
          swapped += string.slice(start, i).toLowerCase();
          start = i;
        } else if (code <= 0x7f) {
          i++;
        } else {
          if (start < i) swapped += string.slice(start, i);
          const run_start = i;
          do { i++; } while (i < length && string.charCodeAt(i) > 0x7f);
          const run = string.slice(run_start, i);
          if (run.toUpperCase() === run && run.toLowerCase() === run) swapped += run;
          else {
            for (const c of run) {
              const upper_cased = c.toUpperCase();
              swapped += upper_cased === c ? c.toLowerCase() : upper_cased;
            }
          }
          start = i;
        }
      }
      if (start < length) swapped += string.slice(start);
      return $str(swapped, self.encoding);
    }
  end

  # swapcase! - not supported, mutates string

  # to_c - defined in corelib/complex

  def to_f
    %x{
      var enc = self.$encoding();
      if (enc && !enc['$ascii_compatible?']()) {
        #{::Kernel.raise ::Encoding::CompatibilityError, `('ASCII incompatible encoding: ' + enc.$name())`}
      }

      // CRuby's to_f scans a strtod-shaped prefix: an optional sign, a
      // digit run, a fraction after '.', an exponent, and '_' is only a
      // digit-to-digit separator - an underscore anywhere else ENDS the
      // number, it does not get skipped. A sign followed by a bad '_'
      // ("+_1") or a '.' with no digits on either side gives no number
      // at all, which is zero.
      var s = self.valueOf(), i = 0, n = s.length, c, j, d;

      while (i < n && /\s/.test(s[i])) i++;
      if (s[i] === '+' || s[i] === '-') i++;

      // the cleaned numeric prefix, built without the separators so
      // parseFloat can read it ("5_5e-5_0" -> "55e-50")
      var num = s.slice(0, i);

      d = 0;
      while (i < n) {
        c = s[i];
        if (c >= '0' && c <= '9') { d++; num += c; i++; }
        else if (c === '_' && d > 0 && i + 1 < n && s[i + 1] >= '0' && s[i + 1] <= '9') i++;
        else break;
      }
      var int_digits = d;

      var frac_digits = 0;
      if (i < n && s[i] === '.') {
        j = i + 1;
        d = 0;
        var frac = '';
        while (j < n) {
          c = s[j];
          if (c >= '0' && c <= '9') { d++; frac += c; j++; }
          else if (c === '_' && d > 0 && j + 1 < n && s[j + 1] >= '0' && s[j + 1] <= '9') j++;
          else break;
        }
        if (d > 0) {
          frac_digits = d;
          num += '.' + frac;
          i = j;
        }
        else if (int_digits > 0 && (s[j] === 'e' || s[j] === 'E')) {
          // "1.e2" -> 100.0: a bare dot keeps its place as ".0" when an
          // exponent follows, and the exponent decides below
          num += '.0';
          i = j;
        }
      }

      if (int_digits === 0 && frac_digits === 0) return 0;

      if (i < n && (s[i] === 'e' || s[i] === 'E')) {
        j = i + 1;
        var exp = s[i];
        if (s[j] === '+' || s[j] === '-') { exp += s[j]; j++; }
        d = 0;
        while (j < n) {
          c = s[j];
          if (c >= '0' && c <= '9') { d++; exp += c; j++; }
          else if (c === '_' && d > 0 && j + 1 < n && s[j + 1] >= '0' && s[j + 1] <= '9') j++;
          else break;
        }
        // an exponent without digits ("1.2ex_3") is not part of the number
        if (d > 0) {
          num += exp;
          i = j;
        }
      }

      var result = parseFloat(num);

      if (isNaN(result) || result == Infinity || result == -Infinity) {
        return 0;
      }
      else {
        return result;
      }
    }
  end

  def to_i(base = 10)
    %x{
      let result,
          string,
          radix = $coerce_to(base, Opal.Integer, 'to_int');

      if (radix === 1 || radix < 0 || radix > 36) {
        #{::Kernel.raise ::ArgumentError, "invalid radix #{`radix`}"}
      }

      if (radix !== 0 && !starts_with_a_number(self.valueOf(), radix)) {
        // What starts with neither a digit nor an underscore is zero, which is
        // most of the strings that are not numbers at all.
        return 0;
      }

      string = self.valueOf().toLowerCase();

      if (number_leading_underscore.test(string)) {
        return 0;
      }

      string = string.replace(number_prefix, function (original, head, flag, tail) {
        switch (tail[0]) {
        case '+':
        case '-':
          return original;
        case '0':
          if (tail[1] === 'x' && flag === '0x' && (radix === 0 || radix === 16)) {
            return original;
          }
        }
        switch (flag) {
        case '0b':
          if (radix === 0 || radix === 2) {
            radix = 2;
            return head + tail;
          }
          break;
        case '0':
        case '0o':
          if (radix === 0 || radix === 8) {
            radix = 8;
            return head + tail;
          }
          break;
        case '0d':
          if (radix === 0 || radix === 10) {
            radix = 10;
            return head + tail;
          }
          break;
        case '0x':
          if (radix === 0 || radix === 16) {
            radix = 16;
            return head + tail;
          }
          break;
        }
        return original
      });

      result = parseInt(string.replace(number_underscores, ''), radix);
      return isNaN(result) ? 0 : result;
    }
  end

  def to_proc
    method_name = `self.valueOf()`
    jsid = `Opal.jsid(method_name)`

    proc = ::Kernel.proc do |*args, &block|
      %x{
        if (args.length === 0) {
          #{::Kernel.raise ::ArgumentError, 'no receiver given'}
        }

        var recv = args[0];

        recv ??= nil;

        var body = recv[jsid];

        if (!body) {
          body = recv.$method_missing;
          args[0] = #{method_name};
        } else {
          args = args.slice(1);
        }

        if (typeof block === 'function') {
          body.$$p = block;
        }

        if (args.length === 0) {
          return body.call(recv);
        } else {
          return body.apply(recv, args);
        }
      }
    end

    `proc.$$source_location = nil`
    # CRuby's Proc#refined refuses these: a Symbol/Method proc has no Ruby
    # block to run with refinements ($$refine_forbidden, see corelib/proc.rb)
    `proc.$$refine_forbidden = true`
    # CRuby's Proc#to_s prints '(&:name)' for Symbol procs, glued to the id
    `proc.$$desc = '(&:' + #{method_name} + ')'`

    proc
  end

  # to_r - defined in corelib/rational/base

  %x{
    (function() {
      "use strict";
      #{
        def to_s
          return self if instance_of?(::String)
          `self.toString()`
        end
      }
    })();
  }

  alias to_str to_s

  alias to_sym intern

  %x{
    // tr's pattern language reads backslash escapes first: \- is a
    // literal dash (no range), \^ is not a negation, \\ one backslash;
    // the usual C escapes answer their control chars and any other \X
    // the character itself. Tokens are [char, escaped] pairs so the
    // range pass below can tell an operator dash from an escaped one.
    function unescape_tr(chars) {
      var out = [], i = 0, length = chars.length, ch, nx;
      while (i < length) {
        ch = chars[i];
        if (ch === '\\' && i + 1 < length) {
          nx = chars[i + 1];
          switch (nx) {
            case 'n': nx = '\n'; break;
            case 't': nx = '\t'; break;
            case 'r': nx = '\r'; break;
            case 'f': nx = '\f'; break;
            case 'v': nx = '\v'; break;
            case 'b': nx = '\b'; break;
            case 'a': nx = '\x07'; break;
            case 'e': nx = '\x1b'; break;
          }
          out.push([nx, true]);
          i += 2;
        } else {
          out.push([ch, false]);
          i += 1;
        }
      }
      return out;
    }

    function expand_chars(chars) {
      let length = chars.length,
          expanded = [],
          ch, last_ch, start, end,
          c, i = 0, in_range;
      for (; i < length; i++) {
        ch = chars[i];
        if (last_ch == null) {
          last_ch = ch;
          expanded.push(ch[0]);
        }
        else if (ch[0] == '-' && !ch[1] && !in_range) {
          if (i > 0 && i < length - 1) {
            in_range = true;
          } else {
            expanded.push('-');
          }
        }
        else if (in_range) {
          start = last_ch[0].codePointAt(0);
          end = ch[0].codePointAt(0);
          if (start > end) {
            #{::Kernel.raise ::ArgumentError, "invalid range \"#{`String.fromCodePoint(start)`}-#{`String.fromCodePoint(end)`}\" in string transliteration"}
          } else if (start !== end) {
            for (c = start + 1; c < end; c++) {
              expanded.push(String.fromCodePoint(c));
            }
            expanded.push(ch[0]);
          }
          in_range = null;
          last_ch = null;
        } else {
          expanded.push(ch[0]);
        }
      }
      return expanded;
    }

    function common_tr(self, from, to, is_tr_s) {
      from = $coerce_to(from, Opal.String, 'to_str').$to_s();
      to = $coerce_to(to, Opal.String, 'to_str').$to_s();

      // CRuby's tr checks the encodings of receiver, pattern and
      // replacement first: an invalid byte sequence raises ArgumentError
      // even for an empty pattern, and an incompatible pair (a UTF-8
      // receiver against a UTF-16LE pattern, say) raises
      // CompatibilityError with both names in the message. Calling
      // #encoding (not reading the property: before corelib/string/
      // encoding.rb finishes its boot the property still answers the
      // attr reader's function, not an Encoding) keeps this boot-safe:
      // the encoding file's own boot calls tr("-", "_") while the
      // property is unset, and those strings are pure ASCII anyway.
      var self_enc = self.$encoding(),
          from_enc = from.$encoding(),
          to_enc = to.$encoding(),
          enc_mod = #{::Encoding};
      if (self_enc !== nil && self_enc && from_enc && to_enc && enc_mod['$compatible?']) {
        if (!self_enc['$valid_encoding?'](self)) {
          #{::Kernel.raise ::ArgumentError, `('invalid byte sequence in ' + self_enc.$name())`};
        }
        if (!from_enc['$valid_encoding?'](from)) {
          #{::Kernel.raise ::ArgumentError, `('invalid byte sequence in ' + from_enc.$name())`};
        }
        if (!to_enc['$valid_encoding?'](to)) {
          #{::Kernel.raise ::ArgumentError, `('invalid byte sequence in ' + to_enc.$name())`};
        }
        var enc = enc_mod['$compatible?'](self, from);
        if (enc === nil) {
          #{::Kernel.raise ::Encoding::CompatibilityError, `('incompatible character encodings: ' + self_enc.$name() + ' and ' + from_enc.$name())`};
        }
        if (enc_mod['$compatible?'](enc, to) === nil) {
          #{::Kernel.raise ::Encoding::CompatibilityError, `('incompatible character encodings: ' + self_enc.$name() + ' and ' + to_enc.$name())`};
        }
      }

      if (from.length == 0) return self;

      var i, in_range, c, ch, start, end, length, size;
      var subs = new Map();
      var from_chars = unescape_tr([...from]);
      var from_length = from_chars.length;
      var to_chars = [...to];
      var to_length = to_chars.length;

      var inverse = false;
      var global_sub = null;
      if (from_chars.length > 1 && from_chars[0][0] == '^' && !from_chars[0][1]) {
        inverse = true;
        from_chars.shift();
        global_sub = to_chars.at(-1)
        from_length -= 1;
      }

      from_chars = expand_chars(from_chars);
      from_length = from_chars.length;

      if (inverse) {
        for (i = 0; i < from_length; i++) {
          subs.set(from_chars[i].codePointAt(0), true);
        }
      } else {
        if (to_length > 0) {
          to_chars = expand_chars(unescape_tr(to_chars));
          to_length = to_chars.length;
        }

        var length_diff = from_length - to_length;
        if (length_diff > 0) {
          var pad_char = (to_length > 0 ? to_chars.at(-1) : '');
          for (i = 0; i < length_diff; i++) {
            to_chars.push(pad_char);
          }
        }

        for (i = 0; i < from_length; i++) {
          subs.set(from_chars[i].codePointAt(0), to_chars[i]);
        }
      }

      let new_str = '',
          sub;

      // The characters are read by index and looked up by code point, which
      // costs less than iterating them and indexing an object by their strings.
      // tr_s keeps the last substitute, which tr leaves null so that it always
      // takes the substitutions.
      const string = self.valueOf(),
            string_length = string.length;
      var last_substitute = null;

      for (i = 0; i < string_length; i++) {
        c = string.charCodeAt(i);
        size = 1;
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < string_length &&
            string.charCodeAt(i + 1) >= 0xDC00 && string.charCodeAt(i + 1) <= 0xDFFF) {
          c = string.codePointAt(i);
          size = 2;
        }
        sub = subs.get(c);
        if (inverse) {
          if (sub === undefined) {
            if (last_substitute == null) {
              new_str += global_sub;
              last_substitute = is_tr_s ? true : null;
            }
          } else {
            new_str += (size === 1 ? string[i] : string.slice(i, i + 2));
            last_substitute = null;
          }
        } else if (sub !== undefined) {
          if (last_substitute == null || last_substitute !== sub) {
            new_str += sub;
            last_substitute = is_tr_s ? sub : null;
          }
        } else {
          new_str += (size === 1 ? string[i] : string.slice(i, i + 2));
          last_substitute = null;
        }
        i += size - 1;
      }
      // CRuby answers the receiver's encoding on the result; during the
      // encoding boot there is no encoding to carry (see above).
      return self_enc ? $str(new_str, self_enc) : new_str;
    }

    // Ruby 4.1 String#tr(hash): every key is one codepoint mapped to a
    // replacement String (empty deletes). The receiver's encoding is
    // checked first - a broken receiver raises even for an empty hash -
    // then every pair is coerced through to_str and its key size checked,
    // and finally the encodings chain (receiver, key, value per pair) with
    // the first clash naming the accumulated encoding and the offending
    // string, all ordered as probed on preview1.
    function common_tr_hash(self, hash) {
      var self_enc = self.$encoding(),
          enc_mod = #{::Encoding},
          enc_gate = self_enc !== nil && self_enc && enc_mod['$compatible?'];
      if (enc_gate && !self_enc['$valid_encoding?'](self)) {
        #{::Kernel.raise ::ArgumentError, `('invalid byte sequence in ' + self_enc.$name())`};
      }

      var pairs = [], entry, key, value;
      for (entry of hash) {
        // NOTE: hash KEYs keep only the primitive String in Opal's key
        // model - a boxed "x".encode(ISO_8859_1) key arrives UTF-8 - so
        // the key-side encoding pins are filtered as that model's gap
        key = $coerce_to(entry[0], Opal.String, 'to_str');
        value = $coerce_to(entry[1], Opal.String, 'to_str');
        if (Array.from(key).length !== 1) {
          #{::Kernel.raise ::ArgumentError, 'keys must be of size 1'};
        }
        pairs.push([key, value]);
      }
      if (pairs.length === 0) return self;

      // the chain starts on the receiver STRING (an ASCII-only receiver is
      // compatible with a wider string) and continues on the accumulated
      // Encoding, exactly as common_tr chains from/to
      var acc_enc = self_enc, next, pair;
      for (var i = 0; i < pairs.length; i++) {
        for (var j = 0; j < 2; j++) {
          pair = pairs[i][j];
          next = enc_mod['$compatible?'](i === 0 && j === 0 ? self : acc_enc, pair);
          if (next === nil) {
            #{::Kernel.raise ::Encoding::CompatibilityError,
              `('incompatible character encodings: ' + acc_enc.$name() + ' and ' + pair.$encoding().$name())`};
          }
          acc_enc = next;
        }
      }

      var subs = new Map();
      for (i = 0; i < pairs.length; i++) {
        subs.set(pairs[i][0].codePointAt(0), pairs[i][1]);
      }

      var new_str = '', c, size, sub;
      const string = self.valueOf(), string_length = string.length;
      for (i = 0; i < string_length; i++) {
        c = string.charCodeAt(i);
        size = 1;
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < string_length &&
            string.charCodeAt(i + 1) >= 0xDC00 && string.charCodeAt(i + 1) <= 0xDFFF) {
          c = string.codePointAt(i);
          size = 2;
        }
        sub = subs.get(c);
        if (sub === undefined) {
          new_str += (size === 1 ? string[i] : string.slice(i, i + 2));
        } else {
          new_str += sub;
        }
        i += size - 1;
      }
      // the result carries the chained encoding, not the receiver's: an
      // ASCII receiver transliterated to a UTF-8 value answers UTF-8
      return enc_gate ? $str(new_str, acc_enc) : new_str;
    }
  }

  def tr(from, to = undefined)
    # Ruby 4.1: the one-argument form is the Hash form; any other single
    # argument takes the TypeError, and 3+ arguments the arity error
    # (given N, expected 1..2) the optional slot already answers
    if `to === undefined`
      unless `#{from}.$$is_hash`
        ::Kernel.raise ::TypeError, "wrong argument type #{from.class} (expected Hash)"
      end
      `common_tr_hash(self, from)`
    else
      `common_tr(self, from, to, false)`
    end
  end

  # tr! - not supported, mutates string

  def tr_s(from, to)
    `common_tr(self, from, to, true)`
  end

  # tr_s! - not supported, mutates string

  def undump
    invalid = "invalid dumped string; not wrapped with '\"' nor '\"...\".force_encoding(\"...\")' form"
    %x{
      const string = self.valueOf(), length = string.length;
      if (length === 1 || string.charCodeAt(0) !== 0x22) #{raise RuntimeError, invalid};
      if (string.indexOf('\0') !== -1) #{raise RuntimeError, 'string contains null byte'};
      if (!self.encoding['$ascii_compatible?']()) #{raise CompatibilityError, 'ASCII incompatible encoding: ' + self.encoding.name};

      function hex_digit(code) {
        if (code >= 0x30 && code <= 0x39) return code - 0x30;
        if (code >= 0x61 && code <= 0x66) return code - 0x57;
        if (code >= 0x41 && code <= 0x46) return code - 0x37;
        return -1;
      }

      function codepoint(value) {
        if (value > 0x10FFFF) #{raise RuntimeError, 'invalid Unicode codepoint (too large)'};
        if (value >= 0xD800 && value <= 0xDFFF) #{raise RuntimeError, 'invalid Unicode codepoint'};
        return String.fromCodePoint(value);
      }

      // The dump of a String that is not ASCII-compatible ends with a
      // .force_encoding("...") suffix, which a .dup may precede.
      let encoding = self.encoding, end = length - 1;
      if (string.charCodeAt(end) !== 0x22) {
        const quote = string.indexOf('"', 1);
        if (quote < 0) #{raise RuntimeError, 'unterminated dumped string'};
        end = quote;
        let suffix = string.slice(quote + 1);
        if (suffix.slice(0, 4) === '.dup') suffix = suffix.slice(4);
        const name = /^\.force_encoding\("([^"]*)"\)$/.exec(suffix);
        if (!name) #{raise RuntimeError, invalid};
        encoding = Opal.encodings[name[1]] || Opal.encodings[name[1].toUpperCase()];
        if (!encoding) #{raise RuntimeError, 'dumped string has unknown encoding name'};
      }

      let result = '', i = 1;
      while (i < end) {
        const code = string.charCodeAt(i);
        if (code === 0x22) #{raise RuntimeError, invalid};
        if (code > 0x7f) #{raise RuntimeError, 'non-ASCII character detected'};
        if (code !== 0x5c) { result += string[i++]; continue; }
        if (i + 1 >= end) #{raise RuntimeError, 'unterminated dumped string'};
        const next = string.charCodeAt(i + 1);
        if (next === 0x61) result += '\x07';
        else if (next === 0x62) result += '\x08';
        else if (next === 0x74) result += '\x09';
        else if (next === 0x6e) result += '\x0a';
        else if (next === 0x76) result += '\x0b';
        else if (next === 0x66) result += '\x0c';
        else if (next === 0x72) result += '\x0d';
        else if (next === 0x65) result += '\x1b';
        else if (next === 0x5c) result += '\\';
        else if (next === 0x22) result += '"';
        else if (next === 0x23) {
          // The dump escapes the # of an interpolation, undump drops the slash.
          result += '#';
        } else if (next === 0x78) {
          const high = hex_digit(string.charCodeAt(i + 2)), low = hex_digit(string.charCodeAt(i + 3));
          if (i + 3 >= end || high < 0 || low < 0) #{raise RuntimeError, 'invalid hex escape'};
          result += String.fromCharCode(high * 16 + low);
          i += 2;
        } else if (next === 0x75) {
          if (string.charCodeAt(i + 2) === 0x7b) {
            // The brace form holds code points separated by spaces.
            let j = i + 3, value = 0, digits = 0;
            while (j < end) {
              const digit = hex_digit(string.charCodeAt(j));
              if (digit >= 0) { value = value * 16 + digit; digits++; j++; continue; }
              if (string.charCodeAt(j) !== 0x20) break;
              if (digits) { result += codepoint(value); value = 0; digits = 0; }
              j++;
            }
            if (j >= end || string.charCodeAt(j) !== 0x7d) #{raise RuntimeError, 'invalid Unicode escape'};
            if (digits) result += codepoint(value);
            i = j - 1;
          } else {
            let value = 0;
            for (let k = 0; k < 4; k++) {
              const digit = hex_digit(string.charCodeAt(i + 2 + k));
              if (i + 2 + k >= end || digit < 0) #{raise RuntimeError, 'invalid Unicode escape'};
              value = value * 16 + digit;
            }
            result += codepoint(value);
            i += 4;
          }
        } else {
          // An escape that a dump never writes is left as it is.
          result += '\\' + string[i + 1];
        }
        i += 2;
      }
      if (!encoding['$ascii_compatible?']()) {
        const bytes = new Uint8Array(result.length);
        for (let i = 0; i < result.length; i++) bytes[i] = result.charCodeAt(i);
        const name = encoding.name;
        if (name === 'UTF-32BE' || name === 'UTF-32LE') {
          let decoded = '';
          for (let i = 0; i + 3 < bytes.length; i += 4) {
            const value = name === 'UTF-32LE'
              ? bytes[i] | (bytes[i + 1] << 8) | (bytes[i + 2] << 16) | (bytes[i + 3] << 24)
              : (bytes[i] << 24) | (bytes[i + 1] << 16) | (bytes[i + 2] << 8) | bytes[i + 3];
            decoded += String.fromCodePoint(value);
          }
          result = decoded;
        } else {
          let label = name.toLowerCase();
          if (label === 'utf-16') label = 'utf-16le';
          try {
            result = new TextDecoder(label).decode(bytes);
          } catch {
            // Leave the bytes as they are when the engine has no decoder for it.
          }
        }
      }
      return box_string(result, encoding);
    }
  end

  def unicode_normalize(form = :nfc)
    ::Kernel.raise ::ArgumentError, "Invalid normalization form #{form}" unless %i[nfc nfd nfkc nfkd].include?(form)
    `self.normalize(#{form.upcase})`
  end

  # unicode_normalize! - not supported, mutates string

  def unicode_normalized?(form = :nfc)
    unicode_normalize(form) == self
  end

  def unpack(format)
    ::Kernel.raise "To use String#unpack, you must first require 'corelib/string/unpack'."
  end

  def unpack1(format)
    ::Kernel.raise "To use String#unpack1, you must first require 'corelib/string/unpack'."
  end

  def upcase(*options)
    %x{
      let result, s = self.valueOf();
      const opts = case_options(options, false);
      if (opts & 1) {
        result = s.replace(/[a-z]+/g, (match)=>{ return match.toUpperCase(); });
      } else if (opts & 12) {
        result = s.toLocaleUpperCase(opts & 4 ? 'tr' : 'lt');
      } else {
        result = s.toUpperCase();
      }
      return $str(result, self.encoding)
    }
  end

  # upcase! -not supported, mutates string

  def upto(stop, excl = false, &block)
    return enum_for :upto, stop, excl unless block_given?
    %x{
      // rb_str_upto_each: single ASCII character edges and all-digits edges
      // have their own fast walks; the general one walks String#succ until it
      // reaches end.succ, equals the (exclusive) end, or outgrows the end's
      // byte length ('b' is emitted before 'aa' for 'a'..'aa')
      var s = self.valueOf(),
          stop_s = $coerce_to(stop, Opal.String, 'to_str'),
          stop_sv = stop_s.valueOf(),
          ascii = !/[^\x00-\x7f]/.test(s) && !/[^\x00-\x7f]/.test(stop_sv),
          a, b;

      if (s.length === 1 && stop_sv.length === 1 && ascii) {
        a = s.codePointAt(0);
        b = stop_sv.codePointAt(0);
        if (a > b || (excl && a === b)) return self;
        for (;;) {
          block(String.fromCodePoint(a));
          if (!excl && a === b) break;
          a += 1;
          if (excl && a === b) break;
        }
        return self;
      }

      if (ascii && /^[0-9]+$/.test(s) && /^[0-9]+$/.test(stop_sv)) {
        var width = s.length,
            fmt = function (v) {
              var t = String(v);
              return t.length < width ? '0'.repeat(width - t.length) + t : t;
            };
        if (Number.isSafeInteger(+s) && Number.isSafeInteger(+stop_sv)) {
          for (var bi = +s; bi <= +stop_sv; bi++) {
            if (excl && bi === +stop_sv) break;
            block(fmt(bi));
          }
        } else {
          for (var bv = BigInt(s); excl ? bv < BigInt(stop_sv) : bv <= BigInt(stop_sv); bv += 1n) {
            block(fmt(bv));
          }
        }
        return self;
      }

      if (s > stop_sv || (excl && s === stop_sv)) return self;

      var after_end = stop_s.$next().valueOf(),
          current = s,
          stop_len = succ_utf8_blen(stop_sv);

      while (current !== after_end) {
        var nxt = (excl || current !== stop_sv) ? current.$next().valueOf() : nil;
        block(current);
        if (nxt === nil) break;
        current = nxt;
        if (excl && current === stop_sv) break;
        if (succ_utf8_blen(current) > stop_len || current.length === 0) break;
      }

      return self;
    }
  end

  def valid_encoding?
    encoding.valid_encoding?(self)
  end

  def instance_variables
    []
  end

  def self._load(*args)
    new(*args)
  end

  alias object_id __id__

  alias object_id __id__

  ::Opal.pristine self, :initialize
end

Symbol = String
