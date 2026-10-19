# helpers: coerce_to, coerce_to_or_raise, prop, freeze, annotate_regexp, escape_metacharacters, str, gvars, deny_frozen_access
# backtick_javascript: true
# use_strict: true

class ::RegexpError < ::StandardError; end

class ::Regexp < `RegExp`
  self::IGNORECASE = 1
  self::EXTENDED = 2
  self::MULTILINE = 4
  # Not supported:
  self::FIXEDENCODING = 16
  self::NOENCODING = 32

  `Opal.prop(self.$$prototype, '$$is_regexp', true)`
  `Opal.prop(self.$$prototype, '$$source', null)`
  `Opal.prop(self.$$prototype, '$$options', null)`
  `Opal.prop(self.$$prototype, '$$g', null)`

  class << self
    def allocate
      allocated = super
      `#{allocated}.uninitialized = true`
      allocated
    end

    def escape(string)
      %x{
        string = $coerce_to(string, Opal.String, 'to_str');
        return Opal.escape_regexp(string);
      }
    end

    def last_match(n = nil)
      if n.nil?
        $~
      elsif $~
        $~[n]
      end
    end

    def union(*parts)
      %x{
        var part, source, bits, item, items = [], i;
        if (parts.length == 0) {
          return /(?!)/;
        }
        // cover the 2 arrays passed as arguments case
        var is_first_part_array = parts[0].$$is_array;
        if (parts.length > 1 && is_first_part_array) {
          #{::Kernel.raise ::TypeError, 'no implicit conversion of Array into String'}
        }
        // deal with splat issues (related to https://github.com/opal/opal/issues/858)
        if (is_first_part_array) {
          parts = parts[0];
        }

        // Turn every part into [pattern text, options bits or null]; parts
        // that answer to_regexp convert, as CRuby's union converts them.
        for (i = 0; i < parts.length; i++) {
          part = parts[i];
          if (!part.$$is_string && !part.$$is_regexp && part['$respond_to?']('to_regexp')) {
            parts[i] = part = #{::Regexp.try_convert(`part`)};
          }
        }

        // return fast if there's only one element, conversion included
        if (parts.length == 1 && parts[0].$$is_regexp) {
          return parts[0];
        }

        items = [];
        for (i = 0; i < parts.length; i++) {
          part = parts[i];
          if (part.$$is_string) {
            items.push([#{escape(`part`)}, null]);
          }
          else if (part.$$is_regexp) {
            items.push([(part.$$source != null ? part.$$source : part.source), #{`part`.options}]);
          }
          else {
            items.push([#{escape(`part`.to_str)}, null]);
          }
        }

        var any_i = false, all_i = true, plain = false, last_bits, fold_i;
        for (i = 0; i < items.length; i++) {
          bits = items[i][1];
          if (bits === null) { plain = true; continue; }
          if (bits & #{IGNORECASE}) { any_i = true; } else { all_i = false; }
          last_bits = bits;
        }

        // CRuby keeps each part's flags in its own (?flags:...) group, and
        // of Opal's three flags only i has a per-part meaning the JavaScript
        // engine can not carry: m only ever reaches the engine as the flag
        // string of the last part (as it did before), and x an assembly can
        // strip per part with the language preserved (Opal's own literal
        // handling is that same strip). So when the parts disagree on i -
        // or a case sensitive quoted string sits among i parts, as CRuby
        // keeps them - every i part has its ASCII letters case-folded into
        // the pattern text, and the result carries no i. A part that will
        // not fold that way keeps the old refusal.
        fold_i = any_i && (!all_i || plain);

        var quoted_validated = [], options, folded;
        for (i = 0; i < items.length; i++) {
          item = items[i];
          source = item[0];
          bits = item[1];
          if (bits === null) {
            quoted_validated.push(source);
            continue;
          }
          if (bits & #{EXTENDED}) {
            source = #{::Opal.strip_extended(`source`)};
          }
          if (fold_i && (bits & #{IGNORECASE})) {
            folded = #{::Opal.fold_case_ascii(`source`)};
            if (folded === nil) {
              #{::Kernel.raise ::TypeError, 'All expressions must use the same options'}
            }
            source = folded;
          }
          quoted_validated.push('(?:' + source + ')');
        }

        if (last_bits !== undefined) {
          options = last_bits & ~#{EXTENDED};
          if (fold_i) {
            options &= ~#{IGNORECASE};
          }
        }
      }
      # Take advantage of logic that can parse options from JS Regex
      new(`quoted_validated`.join('|'), `options`)
    end

    def try_convert(object)
      %x{
        if (object.$$is_regexp) {
          return object;
        }
        if (object['$respond_to?']('to_regexp')) {
          var converted = object.$to_regexp();
          if (converted.$$is_regexp) {
            return converted;
          }
          #{::Kernel.raise ::TypeError, "can't convert #{`object`.class} into Regexp (#{`object`.class}#to_regexp gives #{`converted`.class})"}
        }
        return nil;
      }
    end

    # The pattern String's encoding for the shown source: US-ASCII for a
    # 7-bit pattern, else the input's own encoding. Lazy because the
    # factory runs during boot (runtime/regexp_anchors builds one) before
    # the Encoding class lands.
    def regexp_source_encoding(str)
      if str.ascii_only?
        ::Object.const_defined?(:Encoding) ? ::Encoding::US_ASCII : nil
      else
        str.encoding
      end
    rescue NameError
      nil
    end

    def new(regexp, options = undefined)
      %x{
        // CRuby's option model: nil/false/absent means no flags, an
        // Integer is the bit flags, a String is a set of i/m/x letters
        // (an unknown one is the ArgumentError), true is ignorecase, and
        // any other truthy object reads as true with the verbose-mode
        // warning - its #to_int is never called. Then the pattern runs
        // through Onigmo's validation, and the engine pattern is built as
        // a member of the receiving class so subclasses work, with
        // #initialize running down the class chain as CRuby's new does.
        var shown, engine, eflags, ropts;

        if (regexp.$$is_regexp) {
          if (options !== undefined && options !== nil)
            Opal.Kernel.$warn('flags ignored');
          // copy the engine pattern with d added, the way the factories
          // build them, so its exec results carry group indices
          eflags = regexp.flags.indexOf('d') >= 0 ? regexp.flags : regexp.flags + 'd';
          shown = regexp.$$source != null ? regexp.$$source : regexp.source;
          ropts = regexp.$$options != null ? regexp.$$options : '';
          engine = regexp.source;
        } else {
          regexp = Opal.coerce_to_or_raise(regexp, Opal.String, 'to_str');
          var src = String(regexp);

          if (src[src.length - 1] === '\\' && src[src.length - 2] !== '\\') {
            #{::Kernel.raise ::RegexpError, `('too short escape sequence: /' + src + '/')`}
          }

          var verr = Opal.validate_regexp(src);
          if (verr !== null && verr !== undefined)
            #{::Kernel.raise ::RegexpError, `verr`};

          if (options === undefined || options === nil || options === false) {
            ropts = ''; eflags = 'u';
          }
          else if (options.$$is_number) {
            ropts = ''; eflags = 'u';
            if ((#{IGNORECASE} & options) !== 0) { ropts += 'i'; eflags += 'i'; }
            if ((#{MULTILINE}  & options) !== 0) { ropts += 'm'; eflags += 'm'; }
            if ((#{EXTENDED}   & options) !== 0) { ropts += 'x'; eflags += 'x'; }
          }
          else if (options === true) {
            ropts = 'i'; eflags = 'ui';
          }
          else if (options.$$is_string) {
            ropts = ''; eflags = 'u';
            var letters = String(options);
            for (var li = 0; li < letters.length; li++) {
              var letter = letters[li];
              if ('imx'.indexOf(letter) === -1)
                #{::Kernel.raise ::ArgumentError, `('unknown regexp option: ' + letters)`};
              if (ropts.indexOf(letter) === -1) ropts += letter;
            }
            eflags += ropts;
          }
          else {
            // any other truthy object is read as true for ignorecase,
            // with CRuby's verbose-mode warning naming the object
            var verb = $gvars.VERBOSE;
            if (verb !== undefined && verb !== nil && verb !== false)
              Opal.Kernel.$warn('expected true or false as ignorecase: ' + Opal.$inspect(options));
            ropts = 'i'; eflags = 'ui';
          }

          var result = Opal.transform_regexp(src, eflags);
          engine = result[0];
          eflags = result[1];
          // A \g<call> the expansion pass left in place is a recursive
          // definition (or a called body holding a \k<backref>): Onigmo
          // calls the first one a never ending recursion, and JavaScript
          // would only read \g as a plain letter
          if (engine.indexOf('\\g<') >= 0)
            #{::Kernel.raise ::RegexpError, `('never ending recursion: /' + src + '/')`};
          if (eflags.indexOf('d') < 0) eflags += 'd';

          // keep the pattern's encoding on the shown source, as CRuby's
          // Regexp carries the encoding of its pattern string
          var enc = #{::Regexp.regexp_source_encoding(regexp)};
          shown = $str($escape_metacharacters(src), enc);
        }

        var re = Opal.build_engine(engine, eflags, self.$$constructor || self);

        $prop(re, '$$source', shown);
        $prop(re, '$$options', ropts);

        // new runs #initialize down the class chain, as CRuby's does -
        // the base initialize steps aside here (the engine pattern above
        // is already built) while a subclass' initialize gets its args
        re.$$initializing = true;
        try {
          var init = re['$initialize'];
          if (init !== undefined && !init.$$stub)
            init.apply(re, arguments);
        } finally {
          re.$$initializing = undefined;
        }

        // Ruby 4.1: Regexp.new/compile answer a frozen Regexp; a subclass
        // instance stays unfrozen (CRuby freezes only the exact class, and
        // its re-entry answer is the 'already initialized regexp' TypeError)
        if (re.$$class === Opal.Regexp) {
          Opal.freeze_regexp(re);
        }

        return re;
      }
    end

    alias compile new
    alias quote escape
  end

  # CRuby's Regexp#initialize: the pattern slots are JavaScript
  # construction-time internals Opal cannot refill, so the factory above
  # builds the engine pattern and this method only guards re-entry: a
  # frozen receiver is the FrozenError, an initialized one the TypeError.
  # An allocate'd Regexp stays uninitialized (every pattern method answers
  # 'uninitialized Regexp' there, as has always been Opal's shape).
  def initialize(source = '', options = 0)
    %x{
      $deny_frozen_access(self);

      if (self.$$initializing) {
        // the factory's call, and the super a subclass' initialize
        // reaches on its way to its own work
        return nil;
      }

      if (self.uninitialized === undefined || self.uninitialized === false) {
        #{::Kernel.raise ::TypeError, 'already initialized regexp'}
      }

      nil
    }
  end

  # CRuby's Regexp carries the encoding of its pattern: US-ASCII for a
  # pattern of only 7-bit characters, UTF-8 once \u escapes or literal
  # non-ASCII characters appear, else the source's own encoding.
  def encoding
    %x{
      var src = #{source()},
          text = String(src);

      if (/[^\x00-\x7f]/.test(text)) {
        var enc = typeof src.$encoding === 'function' ? src.$encoding() : nil;
        if (enc === nil || enc === undefined) return #{::Encoding::UTF_8};
        if (enc === #{::Encoding::US_ASCII}) return #{::Encoding::UTF_8};
        return enc;
      }
      if (/\\u\{?[0-9a-fA-F]/.test(text)) return #{::Encoding::UTF_8};
      return #{::Encoding::US_ASCII};
    }
  end

  def ==(other)
    return false unless ::Regexp === other

    # the sources are Strings: compare them with Ruby semantics, boxed
    # sources would otherwise fail a raw JavaScript identity check
    options == other.options && source == other.source
  end

  def ===(string)
    # CRuby's Regexp#=== matches through the recording mechanism: $~ (and
    # $1...) are set - match or nil - which is what makes `case x when /re/`
    # bodies see $1. A non-string goes through to_str first, and one that
    # has none clears $~ and answers false.
    `#{match(`Opal.coerce_to_or_nil(string, Opal.String, "to_str")`)} !== nil`
  end

  def =~(string)
    match(string) && $~.begin(0)
  end

  def freeze
    # Specialized freeze: the JS engine object must stay writable (the
    # gsub family drives lastIndex on the pattern it is given), so the
    # freeze is the $$frozen flag the Ruby guards read plus the $$g slot
    # the match path writes - never a JavaScript seal.

    `Opal.freeze_regexp(self)`
  end

  def dup
    # The Kernel#dup shape with one difference: the pattern slots are JS
    # construction-time internals, so the copy is built from the receiver's
    # engine pattern (Opal.regexp_copy) rather than allocated empty. CRuby
    # 4.1: a dup is never frozen, even from a frozen receiver.
    copy = `Opal.regexp_copy(self)`
    copy.copy_instance_variables(self)
    copy.copy_singleton_methods(self)
    copy.initialize_dup(self)
    copy
  end

  def clone(freeze: nil)
    # Kernel#clone's shape on the regexp_copy'd copy: the frozen state is
    # carried (and clone(freeze: false) lifts it), as CRuby's does.
    unless freeze.nil? || freeze == true || freeze == false
      raise ArgumentError, "unexpected value for freeze: #{::Opal.class_name_of(freeze)}"
    end

    copy = `Opal.regexp_copy(self)`
    copy.copy_instance_variables(self)
    copy.copy_singleton_methods(self)
    copy.initialize_clone(self, freeze: freeze)

    if freeze == true || (freeze.nil? && frozen?)
      copy.freeze
    end

    copy
  end

  def inspect
    # Use a regexp to extract the regular expression and the optional mode modifiers from the string.
    # In the regular expression, escape any front slash (not already escaped) with a backslash.
    %x{
      var regexp_pattern = self.$source();
      var regexp_flags = self.$$options != null ? self.$$options : self.flags;
      regexp_flags = regexp_flags.replace('u', '').replace('d', '');
      var chars = regexp_pattern.split('');
      var chars_length = chars.length;
      var char_escaped = false;
      var regexp_pattern_escaped = '';
      for (var i = 0; i < chars_length; i++) {
        var current_char = chars[i];
        if (!char_escaped && current_char == '/') {
          regexp_pattern_escaped += '\\';
        }
        regexp_pattern_escaped += current_char;
        if (current_char == '\\') {
          // does not over escape
          char_escaped = !char_escaped;
        } else {
          char_escaped = false;
        }
      }
      return '/' + regexp_pattern_escaped + '/' + regexp_flags;
    }
  end

  def match(string, pos = undefined, &block)
    %x{
      if (self.uninitialized) {
        #{::Kernel.raise ::TypeError, 'uninitialized Regexp'}
      }

      if (pos === undefined) {
        if (string === nil) return #{$~ = nil};
        var m = self.exec($coerce_to(string, Opal.String, 'to_str'));
        if (m) {
          #{$~ = ::MatchData.new(`self`, `m`)};
          return block === nil ? #{$~} : #{yield $~};
        } else {
          return #{$~ = nil};
        }
      }

      pos = $coerce_to(pos, Opal.Integer, 'to_int');

      if (string === nil) {
        return #{$~ = nil};
      }

      string = $coerce_to(string, Opal.String, 'to_str');

      if (pos < 0) {
        pos += string.length;
        if (pos < 0) {
          return #{$~ = nil};
        }
      }

      // global RegExp maintains state, so not using self/this
      var md, re = Opal.global_regexp(self);

      while (true) {
        md = re.exec(string);
        if (md === null) {
          return #{$~ = nil};
        }
        if (md.index >= pos) {
          #{$~ = ::MatchData.new(`re`, `md`)};
          return block === nil ? #{$~} : #{yield $~};
        }
        re.lastIndex = md.index + 1;
      }
    }
  end

  def match?(string, pos = undefined)
    %x{
      if (self.uninitialized) {
        #{::Kernel.raise ::TypeError, 'uninitialized Regexp'}
      }

      if (pos === undefined) {
        return string === nil ? false : self.test($coerce_to(string, Opal.String, 'to_str'));
      }

      pos = $coerce_to(pos, Opal.Integer, 'to_int');

      if (string === nil) {
        return false;
      }

      string = $coerce_to(string, Opal.String, 'to_str');

      if (pos < 0) {
        pos += string.length;
        if (pos < 0) {
          return false;
        }
      }

      // global RegExp maintains state, so not using self/this
      var md, re = Opal.global_regexp(self);

      md = re.exec(string);
      if (md === null || md.index < pos) {
        return false;
      } else {
        return true;
      }
    }
  end

  # The capture indexes of every named group, in pattern order. A named
  # group's index is its position among ALL capture groups, unnamed ones
  # counted too (rack's AUTHORITY pattern, for one, wraps the port group in
  # an unnamed one). The paren is required, not optional: a bare <name> in
  # the pattern (a \g<name> subexpression call, for one) is not a group
  # definition, and Onigmo names may hold hyphens where JavaScript
  # identifiers stop.
  #
  # Name characters are tested against this frozen string, not with =~:
  # this method runs through MatchData#[] on a name, and a =~ that misses
  # would answer $~ nil over there and break Regexp.last_match.
  # group names run past the JavaScript identifier stops: Onigmo names
  # hold hyphens and multi-byte characters ("æ" in ruby/spec), and JS
  # group names under u take the non-ASCII identifiers as they are
  NAME_CHARS = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-'

  def name_char?(ch)
    return false if ch.nil?
    return true if `ch.codePointAt(0) > 0x7f`
    NAME_CHARS.include?(ch)
  end

  def named_captures
    result = {}
    index = 0
    i = 0
    depth = 0 # character class nesting
    src = source
    len = src.length

    while i < len
      c = src[i]

      if c == '\\'
        i += 2
        next
      end

      if depth > 0
        depth += 1 if c == '['
        depth -= 1 if c == ']'
        i += 1
        next
      end

      if c == '['
        depth = 1
        i += 1
        i += 1 if src[i] == '^'
        i += 1 if src[i] == ']' # a leading ] is a literal
        next
      end

      if c == '('
        if src[i + 1] == '?' && src[i + 2] == '<' && src[i + 3] != '=' && src[i + 3] != '!'
          j = i + 3
          j += 1 while j < len && name_char?(src[j])
          name = src[(i + 3)...j]
          unless name.empty?
            index += 1
            (result[name] ||= []) << index
          end
          i = j
        elsif src[i + 1] != '?'
          index += 1
        end
        i += 1
        next
      end

      i += 1
    end

    result
  end

  def names
    named_captures.keys
  end

  def ~
    self =~ $_
  end

  def source
    `self.$$source != null ? self.$$source : self.source`
  end

  def options
    # Flags would be nice to use with this, but still experimental - https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/RegExp/flags
    %x{
      if (self.uninitialized) {
        #{::Kernel.raise ::TypeError, 'uninitialized Regexp'}
      }
      var result = 0;
      // should be supported in IE6 according to https://msdn.microsoft.com/en-us/library/7f5z26w4(v=vs.94).aspx
      if (self.$$options != null ? self.$$options.includes('m') : self.multiline) {
        result |= #{MULTILINE};
      }
      if (self.$$options != null ? self.$$options.includes('i') : self.ignoreCase) {
        result |= #{IGNORECASE};
      }
      if (self.$$options != null ? self.$$options.includes('x') : false) {
        result |= #{EXTENDED};
      }
      return result;
    }
  end

  def casefold?
    `self.ignoreCase`
  end

  alias eql? ==
  alias to_s source
end

class MatchData
  # The tag the $~ assignment guard reads (Opal.gvars['~'] only stores nil or
  # a MatchData, and the check runs before the class is resolvable at boot).
  %x{ self.$$prototype.$$is_matchdata = true; }

  %x{
    // the digit value of a character in any radix (36 max), -1 for none
    function match_digit_value(c) {
      if (c >= '0' && c <= '9') return c.charCodeAt(0) - 48;
      if (c >= 'a' && c <= 'z') return c.charCodeAt(0) - 87;
      if (c >= 'A' && c <= 'Z') return c.charCodeAt(0) - 55;
      return -1;
    }

    // CRuby's strtold-shaped scan behind MatchData#integer_at: the number
    // must open with a decimal digit, digits stop at the first character
    // outside the radix, an '_' counts only between digits, and base 0
    // reads the 0x/0b/0o/0d prefixes or the octal leading zero
    function match_integer_at(s, base) {
      var n = s.length, i = 0, sign = 1, rad = base, digits = '', v, k, acc = 0;
      if (s[i] === '+' || s[i] === '-') {
        sign = s[i] === '-' ? -1 : 1;
        i++;
      }
      v = match_digit_value(s[i]);
      if (!(v >= 0 && v <= 9)) return Opal.nil;
      if (base === 0) {
        rad = 10;
        if (s[i] === '0') {
          var p = i + 1 < n ? s[i + 1].toLowerCase() : null;
          if (p === 'x') { rad = 16; i += 2; }
          else if (p === 'b') { rad = 2; i += 2; }
          else if (p === 'o') { rad = 8; i += 2; }
          else if (p === 'd') { rad = 10; i += 2; }
          else rad = 8;
        }
      }
      while (i < n) {
        v = match_digit_value(s[i]);
        if (v >= 0 && v < rad) { digits += s[i++]; continue; }
        if (s[i] === '_' && i + 1 < n) {
          var nv = match_digit_value(s[i + 1]);
          if (nv >= 0 && nv < rad) { i++; continue; }
        }
        break;
      }
      if (digits === '') return Opal.nil;
      for (k = 0; k < digits.length; k++) {
        acc = acc * rad + match_digit_value(digits[k]);
      }
      return sign * acc;
    }
  }

  attr_reader :post_match, :pre_match, :regexp, :string

  def initialize(regexp, match_groups, no_matchdata: false)
    $~          = self unless no_matchdata
    @regexp     = regexp
    @begin      = `match_groups.index`
    @string     = `match_groups.input`
    @pre_match  = `match_groups.input.slice(0, match_groups.index)`
    @post_match = `match_groups.input.slice(match_groups.index + match_groups[0].length)`
    @matches    = []

    %x{
      for (var i = 0, length = match_groups.length; i < length; i++) {
        var group = match_groups[i];

        if (group == null) {
          #{@matches}.push(nil);
        }
        else {
          #{@matches}.push(group);
        }
      }

      // Group positions in UTF-16 units ([-1, -1] for groups that did not
      // participate): the d flag ships them with the exec result, and the
      // regexp factories put d on every engine pattern. A compiled literal
      // carries no d, so re-run the match sticky at the same start: a
      // sticky attempt there is exactly what the global scan's leftmost
      // match chose, and it answers the indices.
      var indices = match_groups.indices;
      if (indices == null && match_groups.input != null &&
          typeof match_groups.index === 'number' &&
          regexp != null && regexp.source != null) {
        try {
          var rx = new RegExp(regexp.source,
            regexp.flags.replace('g', '').replace('y', '') + 'dy');
          rx.lastIndex = match_groups.index;
          var again = rx.exec(match_groups.input);
          if (again != null && again[0] === match_groups[0]) {
            indices = again.indices;
          }
        } catch {
          // positions stay unknown: begin/end answer from the whole match
        }
      }
      if (indices != null) { self.indices = indices; }
    }
  end

  def match(idx)
    if (match = self[idx])
      match
    elsif idx.is_a?(Integer) && idx >= length
      ::Kernel.raise ::IndexError, "index #{idx} out of matches"
    end
  end

  def match_length(idx)
    match(idx)&.length
  end

  # Ruby 4.1 MatchData#integer_at: the group's leading number as an Integer,
  # nil when the group did not participate, is out of matches, or opens with
  # no digit ("THX" answers nil, "0c" answers 0). The radix goes through
  # #to_int, 0 reads the prefixes, and anything outside 0 and 2..36 raises
  # ArgumentError 'invalid radix N' before the group is even looked up.
  def integer_at(idx, base = 10)
    base = `$coerce_to_or_raise(#{base}, Opal.Integer, "to_int")`
    if base != 0 && (base < 2 || base > 36)
      raise ::ArgumentError, "invalid radix #{base}"
    end
    value = self[idx]
    # an out-of-range or non-participating group reads nil (an out-of-range
    # index arrives as a hole in the matches array, so test nullish, not nil)
    return nil if `value == null || value === nil`
    `match_integer_at(String(#{value}), #{base})`
  end

  def [](*args)
    %x{
      if (args[0].$$is_string) {
        if (#{!regexp.names.include?(args[0])}) {
          #{::Kernel.raise ::IndexError, "undefined group name reference: #{args[0]}"}
        }
        return #{named_captures[args[0]]}
      }
      else {
        return #{@matches[*args]}
      }
    }
  end

  # group references: an Integer (through #to_int) or a group name. A
  # negative integer is out of matches (MatchData never counts from the
  # end), as is one past the group count; an unknown name is the name
  # reference error, matching MatchData#[].
  def group_number(idx)
    if `typeof #{idx} === 'string'`
      # Symbol is String here, so a name arrives either way
      name    = `String(#{idx})`
      indices = regexp.named_captures[name]
      raise(::IndexError, "undefined group name reference: #{name}") if indices.nil?
      # a repeated name answers the group of that name that captured,
      # the last one when several did; none answering keeps the first,
      # whose positions read [-1, -1] (the value reads nil)
      chosen = indices[0]
      indices.each do |i|
        chosen = i unless @matches[i].nil?
      end
      chosen
    else
      n = `$coerce_to_or_raise(#{idx}, Opal.Integer, "to_int")`
      raise(::IndexError, "index #{n} out of matches") if `n < 0 || n >= #{@matches}.length`
      n
    end
  end

  # UTF-16 units where the resolved group starts (nil when it did not
  # participate, or when positions are unknown past the whole match)
  def group_start(idx)
    n = group_number(idx)
    %x{
      if (self.indices != null) {
        var span = self.indices[n];
        return (span == null || span[0] === -1) ? Opal.nil : span[0];
      }
      return n === 0 ? self.begin : Opal.nil;
    }
  end

  def group_end(idx)
    n = group_number(idx)
    %x{
      if (self.indices != null) {
        var span = self.indices[n];
        return (span == null || span[1] === -1) ? Opal.nil : span[1];
      }
      return n === 0 ? self.begin + self.matches[0].length : Opal.nil;
    }
  end

  # Ruby position of a UTF-16 unit offset: characters count code points,
  # while the engine counts units
  def char_pos(units)
    %x{
      var s = self.string, n = 0, i = 0;
      while (i < units) { n++; i += s.codePointAt(i) > 0xffff ? 2 : 1; }
      return n;
    }
  end

  # the same in the encoding's bytes: the string is UTF-8 tagged here
  def byte_pos(units)
    %x{
      var s = self.string, b = 0, i = 0, cp;
      while (i < units) {
        cp = s.codePointAt(i);
        b += cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp > 0xffff ? 4 : 3;
        i += cp > 0xffff ? 2 : 1;
      }
      return b;
    }
  end

  def begin(n)
    u = group_start(n)
    u.nil? ? nil : char_pos(u)
  end

  def end(n)
    u = group_end(n)
    u.nil? ? nil : char_pos(u)
  end

  def offset(n)
    u1 = group_start(n)
    u2 = group_end(n)
    u1.nil? ? [nil, nil] : [char_pos(u1), char_pos(u2)]
  end

  def bytebegin(n)
    u = group_start(n)
    u.nil? ? nil : byte_pos(u)
  end

  def byteend(n)
    u = group_end(n)
    u.nil? ? nil : byte_pos(u)
  end

  def byteoffset(n)
    u1 = group_start(n)
    u2 = group_end(n)
    u1.nil? ? [nil, nil] : [byte_pos(u1), byte_pos(u2)]
  end

  # pattern-matching keys: a nil argument answers every named capture
  # (non-participating ones as nil); an Array stops at the first name the
  # pattern does not have, and answers {} when asked for more keys than
  # the pattern has names at all. A non-Symbol key cannot be told from a
  # Symbol here (Symbol is String), so those pass as names.
  def deconstruct_keys(keys = nil)
    # Opal lets a missing argument read undefined here; CRuby's arity
    # error comes first
    raise(::ArgumentError, 'wrong number of arguments (given 0, expected 1)') if `arguments.length === 0`
    named = regexp.named_captures
    return named_captures if keys.nil?
    unless keys.is_a?(::Array)
      # the message names the type like CRuby's C check (a Symbol reads
      # String here, Symbol being String at run time)
      name = if `keys.$$is_number`
               `Number.isInteger(keys) ? 'Integer' : 'Float'`
             else
               keys.class.name
             end
      raise(::TypeError, "wrong argument type #{name} (expected Array)")
    end
    return {} if keys.length > named.length

    out = {}
    keys.each do |key|
      indices = named[key]
      break if indices.nil?
      value = nil
      indices.each do |i|
        captured = @matches[i]
        value = captured unless captured.nil?
      end
      out[key] = value
    end
    out
  end

  def ==(other)
    return false unless ::MatchData === other

    `self.string == other.string` &&
      `self.regexp.toString() == other.regexp.toString()` &&
      `self.pre_match == other.pre_match` &&
      `self.post_match == other.post_match` &&
      `self.begin == other.begin`
  end

  def captures
    `#{@matches}.slice(1)`
  end

  # symbolize_names only matters where a Symbol can be told from a
  # String; Symbol is String here, so the keys answer both spellings
  def named_captures(symbolize_names: true)
    matches = captures
    regexp.named_captures.transform_values do |indices|
      # Onigmo answers a repeated name by the group of that name that
      # captured - when several did, the last one in the pattern.
      value = nil
      indices.each do |idx|
        captured = matches[idx - 1]
        value = captured unless captured.nil?
      end
      value
    end
  end

  def names
    regexp.names
  end

  def inspect
    %x{
      var str = "#<MatchData " + #{`#{@matches}[0]`.inspect};

      if (#{regexp.names.empty?}) {
        for (var i = 1, length = #{@matches}.length; i < length; i++) {
          str += " " + i + ":" + #{`#{@matches}[i]`.inspect};
        }
      }
      else {
        #{ named_captures.each do |k, v|
             %x{
               str += " " + #{k} + ":" + #{v.inspect}
             }
           end }
      }

      return str + ">";
    }
  end

  def length
    `#{@matches}.length`
  end

  def to_a
    @matches
  end

  def to_s
    `#{@matches}[0]`
  end

  # indices (through #to_int), group names and Ranges; an out-of-range
  # integer reads nil, a Range pads with nils past the last group, and a
  # Range element still negative after wrapping is CRuby's RangeError
  def values_at(*args)
    out = []

    args.each do |arg|
      if arg.is_a?(::Range)
        len = @matches.length
        b = arg.begin
        if b.nil?
          b = 0
        else
          b = `$coerce_to_or_raise(#{b}, Opal.Integer, "to_int")`
          b += len if b < 0
          raise(::RangeError, "#{arg} out of range") if b < 0
        end
        e = arg.end
        unless e.nil?
          e = `$coerce_to_or_raise(#{e}, Opal.Integer, "to_int")`
          e += len if e < 0
          raise(::RangeError, "#{arg} out of range") if e < 0
          while arg.exclude_end? ? b < e : b <= e
            out.push(b < len ? @matches[b] : nil)
            b += 1
          end
        else
          while b < len
            out.push(@matches[b])
            b += 1
          end
        end
      elsif `typeof #{arg} === 'string'`
        out.push(value_of_name(`String(#{arg})`))
      else
        index = `$coerce_to_or_raise(#{arg}, Opal.Integer, "to_int")`
        index += @matches.length if `index < 0`
        out.push(index < 0 ? nil : @matches[index])
      end
    end

    out
  end

  # the capture of a group name: for a repeated name the group that
  # captured, the last one when several did; none captured reads the
  # first group's nil
  def value_of_name(name)
    indices = regexp.named_captures[name]
    raise(::IndexError, "undefined group name reference: #{name}") if indices.nil?
    value = nil
    indices.each do |i|
      captured = @matches[i]
      value = captured unless captured.nil?
    end
    value.nil? ? @matches[indices[0]] : value
  end

  alias eql? ==
  alias size length
  alias deconstruct captures
end
