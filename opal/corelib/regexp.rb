# helpers: coerce_to, prop, freeze, annotate_regexp, escape_metacharacters, str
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
          #{::Kernel.raise ::TypeError, "can't convert #{`object`.class} to Regexp (#{`object`.class}#to_regexp gives #{`converted`.class})"}
        }
        return nil;
      }
    end

    def new(regexp, options = undefined)
      %x{
        if (regexp.$$is_regexp) {
          return $annotate_regexp(new RegExp(regexp), regexp.$$source, regexp.$$options);
        }

        regexp = Opal.coerce_to_or_raise(regexp, Opal.String, "to_str");

        if (regexp[regexp.length - 1] === '\\' && regexp[regexp.length - 2] !== '\\') {
          #{::Kernel.raise ::RegexpError, "too short escape sequence: /#{regexp}/"}
        }

        if (options === undefined || #{!options}) {
          options = 'u';
        }
        else if (options.$$is_number) {
          var temp = 'u';
          if (#{IGNORECASE} & options) { temp += 'i'; }
          if (#{MULTILINE}  & options) { temp += 'm'; }
          if (#{EXTENDED}   & options) { temp += 'x'; }
          options = temp;
        }
        else if (!options.$$is_string) {
          options = 'iu';
        }

        var result = Opal.transform_regexp(regexp, options);
        // keep the pattern's encoding on the shown source, as CRuby's
        // Regexp carries the encoding of its pattern string
        var shown = $str($escape_metacharacters(regexp), regexp['$encoding']());
        return Opal.annotate_regexp(new RegExp(result[0], result[1]), shown, options);
      }
    end

    alias compile new
    alias quote escape
  end

  def ==(other)
    return false unless ::Regexp === other

    # the sources are Strings: compare them with Ruby semantics, boxed
    # sources would otherwise fail a raw JavaScript identity check
    options == other.options && source == other.source
  end

  def ===(string)
    `#{match(`Opal.coerce_to_or_nil(string, Opal.String, "to_str")`)} !== nil`
  end

  def =~(string)
    match(string) && $~.begin(0)
  end

  def freeze
    # Specialized version of freeze, because the $$gm and $$g properties need to be set
    # especially for RegExp.

    return self if frozen?

    %x{
      if (!self.hasOwnProperty('$$g')) { $prop(self, '$$g', null); }

      return $freeze(self);
    }
  end

  def inspect
    # Use a regexp to extract the regular expression and the optional mode modifiers from the string.
    # In the regular expression, escape any front slash (not already escaped) with a backslash.
    %x{
      var regexp_pattern = self.$source();
      var regexp_flags = self.$$options != null ? self.$$options : self.flags;
      regexp_flags = regexp_flags.replace('u', '');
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
  NAME_CHARS = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-'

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
          j += 1 while j < len && NAME_CHARS.include?(src[j])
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

  def offset(n)
    %x{
      if (n !== 0) {
        #{::Kernel.raise ::ArgumentError, 'MatchData#offset only supports 0th element'}
      }
      return [self.begin, self.begin + self.matches[n].length];
    }
  end

  def ==(other)
    return false unless ::MatchData === other

    `self.string == other.string` &&
      `self.regexp.toString() == other.regexp.toString()` &&
      `self.pre_match == other.pre_match` &&
      `self.post_match == other.post_match` &&
      `self.begin == other.begin`
  end

  def begin(n)
    %x{
      if (n !== 0) {
        #{::Kernel.raise ::ArgumentError, 'MatchData#begin only supports 0th element'}
      }
      return self.begin;
    }
  end

  def end(n)
    %x{
      if (n !== 0) {
        #{::Kernel.raise ::ArgumentError, 'MatchData#end only supports 0th element'}
      }
      return self.begin + self.matches[n].length;
    }
  end

  def captures
    `#{@matches}.slice(1)`
  end

  def named_captures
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

  def values_at(*args)
    %x{
      var i, a, index, values = [];

      for (i = 0; i < args.length; i++) {

        if (args[i].$$is_range) {
          a = #{`args[i]`.to_a};
          a.unshift(i, 1);
          Array.prototype.splice.apply(args, a);
        }

        index = Opal.coerce_to_or_raise(args[i], Opal.Integer, "to_int");

        if (index < 0) {
          index += #{@matches}.length;
          if (index < 0) {
            values.push(nil);
            continue;
          }
        }

        values.push(#{@matches}[index]);
      }

      return values;
    }
  end

  alias eql? ==
  alias size length
end
