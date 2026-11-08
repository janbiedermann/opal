# backtick_javascript: true
# helpers: coerce_to_or_raise, hash_put

class StringScanner
  # The strscan version this port models (CRuby 4.0's bundled strscan).
  # mspec's version_is guards read this constant to pick the behavior
  # blocks of that gem version.
  Version = '3.1.6'.freeze

  class Error < ::StandardError
  end

  attr_reader :string, :matched

  def initialize(string, fixed_anchor: false)
    # CRuby's strscan counts bytes and characters: pos, peek, rest_size,
    # skip, match?, exist?, scan_full and search_full all answer bytes,
    # and charpos counts characters plus the in-character byte offset
    # a byte-wise pos= / scan_byte left behind. The regex engine here
    # works on JavaScript strings, where an offset counts UTF-16 units:
    # 𠀀 (U+20000) is 4 UTF-8 bytes, 2 units and 1 Ruby character, so
    # the scan pointer is kept in three coordinates: @pos the character
    # (code point) index of the current character, @u its UTF-16 unit
    # offset in @s (what the engine slices and anchors on) and
    # @pos_bytes the authoritative byte offset, with @mid the byte
    # offset inside the current character (only pos=/scan_byte style
    # calls land mid-character). @s_length and @s_bytesize cache the
    # Ruby #length/#bytesize of @s for the eos?/rest/peek/terminate
    # hot paths (@s is a primitive string, so only initialize/string=/
    # << change it). @s is the primitive string the engine works on
    # (@string stays the object the reader answers, a String subclass
    # instance included). @match is the last match record: a JS exec
    # result array (named groups in .groups) or [text] for the byte/
    # character scans; nil answers "no current match". @mstart is where
    # that match began in units (pre_match/post_match slice it),
    # @prev_* the position before the last operation, the record unscan
    # rewinds to and every failed or clearing operation drops.
    @string       = coerced = `$coerce_to_or_raise(string, Opal.String, "to_str")`
    @s            = `typeof #{coerced} === 'object' ? #{coerced}['$to_s']() : #{coerced}`
    @s_length     = @s.length
    @s_bytesize   = @s.bytesize
    @pos          = 0
    @u            = 0
    @mid          = 0
    @pos_bytes    = 0
    @matched      = nil
    @match        = nil
    @mstart       = nil
    @prev_pos     = nil
    @prev_u       = nil
    @prev_mid     = nil
    @prev_bytes   = nil
    @fixed_anchor = !!fixed_anchor
  end

  def self.must_C_version
    self
  end

  def beginning_of_line?
    `#{@u} === 0 || #{@s}.charCodeAt(#{@u} - 1) === 10`
  end

  def pos
    @pos_bytes
  end

  alias pointer pos

  def charpos
    @pos + @mid
  end

  def pos=(newpos)
    newpos = `$coerce_to_or_raise(newpos, Opal.Integer, "to_int")`
    total  = @s_bytesize
    newpos += total if newpos < 0
    raise(::RangeError, 'argument out of range') if newpos < 0 || newpos > total

    # walk whole code points counting UTF-8 bytes, landing mid-character
    # when the offset falls inside one (CRuby's byte-based seek)
    %x{
      var s = #{@s}, i = 0, c = 0, acc = 0, cp, bl;
      while (acc < newpos) {
        cp = s.codePointAt(i);
        bl = cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp > 0xffff ? 4 : 3;
        if (acc + bl > newpos) break;
        acc += bl;
        i   += bl === 4 ? 2 : 1;
        c++;
      }
      self.pos       = c;
      self.u         = i;
      self.mid       = newpos - acc;
      self.pos_bytes = newpos;
    }
    newpos
  end

  alias pointer= pos=

  # not a method of strscan 3.1.6 (CRuby answers NoMethodError for it),
  # kept as the documented extension newer strscan releases gained: it
  # jumps to a code point boundary, counting characters not units
  def charpos=(newpos)
    newpos = `$coerce_to_or_raise(newpos, Opal.Integer, "to_int")`
    total  = @s_length
    newpos += total if newpos < 0
    raise(::RangeError, 'argument out of range') if newpos < 0 || newpos > total

    %x{
      var s = #{@s}, i = 0, b = 0, cp;
      for (var c = 0; c < newpos; c++) {
        cp = s.codePointAt(i);
        b += cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp > 0xffff ? 4 : 3;
        i += cp > 0xffff ? 2 : 1;
      }
      self.pos       = newpos;
      self.u         = i;
      self.mid       = 0;
      self.pos_bytes = b;
    }
    newpos
  end

  def fixed_anchor?
    `#{@fixed_anchor}`
  end

  def string=(newstring)
    @string = newstring = `$coerce_to_or_raise(newstring, Opal.String, "to_str")`
    @s      = `typeof #{newstring} === 'object' ? #{newstring}['$to_s']() : #{newstring}`
    @s_length   = @s.length
    @s_bytesize = @s.bytesize
    reset
    @string
  end

  def scan(pattern)
    result = anchored_match(pattern)
    return scan_failed if result.nil?

    text = `result[0]`
    note_match(result, text)
    advance(@pos + char_count(text), @u + `text.length`, 0,
      @pos_bytes + text.bytesize - @mid)

    text
  end

  def scan_full(pattern, advance_p, convert_to_str_p)
    result = anchored_match(pattern)
    return scan_failed if result.nil?

    text = `result[0]`
    span = text.bytesize - @mid
    note_match(result, text)
    if `!!#{advance_p}`
      advance(@pos + char_count(text), @u + `text.length`, 0, @pos_bytes + span)
    end

    `#{convert_to_str_p}` ? text : span
  end

  def scan_until(pattern)
    result = search_match(pattern)
    return scan_failed if result.nil?

    text = `#{@s}.slice(#{@u}, #{@u} + result.index + result[0].length)`
    span = text.bytesize - @mid
    note_match(result, `result[0]`, @u + `result.index`)
    advance(@pos + char_count(text), @u + `text.length`, 0, @pos_bytes + span)

    text
  end

  def search_full(pattern, advance_p, convert_to_str_p)
    result = search_match(pattern)
    return scan_failed if result.nil?

    text = `#{@s}.slice(#{@u}, #{@u} + result.index + result[0].length)`
    span = text.bytesize - @mid
    note_match(result, `result[0]`, @u + `result.index`)
    if `!!#{advance_p}`
      advance(@pos + char_count(text), @u + `text.length`, 0, @pos_bytes + span)
    end

    `#{convert_to_str_p}` ? text : span
  end

  def check(pattern)
    result = anchored_match(pattern)
    return scan_failed if result.nil?

    note_match(result, `result[0]`)

    `result[0]`
  end

  def check_until(pattern)
    result = search_match(pattern)
    return scan_failed if result.nil?

    text = `#{@s}.slice(#{@u}, #{@u} + result.index + result[0].length)`
    note_match(result, `result[0]`, @u + `result.index`)

    text
  end

  def skip(pattern)
    result = anchored_match(pattern)
    return scan_failed if result.nil?

    text = `result[0]`
    span = text.bytesize - @mid
    note_match(result, text)
    advance(@pos + char_count(text), @u + `text.length`, 0, @pos_bytes + span)

    span
  end

  def skip_until(pattern)
    result = search_match(pattern)
    return scan_failed if result.nil?

    text = `#{@s}.slice(#{@u}, #{@u} + result.index + result[0].length)`
    span = text.bytesize - @mid
    note_match(result, `result[0]`, @u + `result.index`)
    advance(@pos + char_count(text), @u + `text.length`, 0, @pos_bytes + span)

    span
  end

  def match?(pattern)
    result = anchored_match(pattern)
    return scan_failed if result.nil?

    text = `result[0]`
    note_match(result, text)

    text.bytesize - @mid
  end

  def exist?(pattern)
    # since strscan 3.1.1 a String pattern is searched as a plain substring
    if pattern.is_a?(::String)
      ptext = `String(#{pattern})`
      idx   = `#{@s}.indexOf(#{ptext}, #{@u})`
      return scan_failed if `idx < 0`
      found = `#{@s}.slice(#{@u}, idx + #{ptext}.length)`
      note_match(`[#{ptext}]`, ptext, idx)
      found.bytesize - @mid
    else
      result = search_match(pattern)
      return scan_failed if result.nil?

      found = `#{@s}.slice(#{@u}, #{@u} + result.index + result[0].length)`
      note_match(result, `result[0]`, @u + `result.index`)
      found.bytesize - @mid
    end
  end

  def peek(length)
    length = `$coerce_to_or_raise(length, Opal.Integer, "to_int")`
    raise(::ArgumentError, 'negative length given') if length < 0
    raise(::RangeError, 'bignum too big to convert into `long`') if length > 0x7fff_ffff

    # bytes from the scan pointer, whole characters only: a cut inside a
    # multi-byte character cannot be represented by a JavaScript string
    # (CRuby answers raw partial bytes there; the pointer mid-character
    # keeps the character intact here)
    %x{
      var rem = #{length} + #{@mid}, i = #{@u}, s = #{@s}, out = '', cp, bl;
      while (rem > 0 && i < s.length) {
        cp = s.codePointAt(i);
        bl = cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp > 0xffff ? 4 : 3;
        if (bl > rem) break;
        out += s.slice(i, i + (bl === 4 ? 2 : 1));
        rem -= bl;
        i   += bl === 4 ? 2 : 1;
      }
      return out;
    }
  end

  def peek_byte
    ch = @s[@pos]
    return nil if ch.nil?
    ch.bytes[@mid]
  end

  def scan_byte
    ch = @s[@pos]
    return scan_failed if ch.nil?
    b = ch.bytes[@mid]

    note_match(`[#{ch}]`, ch)
    step_byte(ch)

    b
  end

  def get_byte
    ch = @s[@pos]
    return scan_failed if ch.nil?
    b = ch.bytes[@mid]

    note_match(`[#{ch}]`, ch)
    step_byte(ch)

    b.chr
  end

  def getch
    ch = @s[@pos]
    return scan_failed if ch.nil?

    span = ch.bytesize - @mid
    note_match(`[#{ch}]`, ch)
    advance(@pos + 1, @u + `ch.length`, 0, @pos_bytes + span)

    ch
  end

  def scan_integer(base: 10)
    # CRuby's strscan refuses non-ASCII-compatible scanned strings here
    unless @string.encoding.ascii_compatible?
      raise(::Encoding::CompatibilityError, "ASCII incompatible encoding: #{@string.encoding.name}")
    end
    case base
    when 10
      return nil if scan(::Regexp.new('[+-]?[0-9]+')).nil?
      @matched.to_i
    when 16
      # the pattern backtracks: "0x" alone answers 0, like CRuby's
      return nil if scan(::Regexp.new('[+-]?(?:0x)?[0-9a-fA-F]+')).nil?
      `parseInt(#{@matched}, 16)`
    else
      raise(::ArgumentError, "Unsupported integer base: #{base.inspect}, expected 10 or 16")
    end
  end

  def [](idx)
    return nil if @match.nil?

    if `typeof #{idx} === 'string'`
      group_by_name(`String(#{idx})`)
    else
      group_by_index(idx)
    end
  end

  def captures(*args)
    return nil if @matched.nil?
    return groups_array if args.empty?
    pick_values(args)
  end

  def values_at(*args)
    return [] if args.empty?
    return nil if @matched.nil?
    pick_values(args)
  end

  def named_captures
    hash = {}
    %x{
      var groups = #{@match} == null ? null : #{@match}.groups;
      if (groups != null) {
        for (var name in groups) {
          if (Object.hasOwn(groups, name)) {
            $hash_put(hash, name, groups[name] == null ? Opal.nil : groups[name]);
          }
        }
      }
    }
    hash
  end

  def size
    return nil if @match.nil?
    # CRuby's count includes the whole-match group, like MatchData#size
    `#{@match}.length`
  end

  def matched_size
    return nil if @matched.nil?
    @matched.bytesize
  end

  def matched?
    !@matched.nil?
  end

  def pre_match
    return nil if @matched.nil?
    `#{@s}.slice(0, #{@mstart})`
  end

  def post_match
    return nil if @matched.nil?
    `#{@s}.slice(#{@mstart} + #{@matched}.length)`
  end

  def reset
    @pos        = 0
    @u          = 0
    @mid        = 0
    @pos_bytes  = 0
    @matched    = nil
    @match      = nil
    @mstart     = nil
    @prev_pos   = nil
    @prev_u     = nil
    @prev_mid   = nil
    @prev_bytes = nil
    self
  end

  def rest
    return '' if eos?
    `#{@s}.slice(#{@u})`
  end

  def rest?
    @pos_bytes < @s_bytesize
  end

  def rest_size
    return 0 if @pos_bytes >= @s_bytesize
    @s_bytesize - @pos_bytes
  end

  def eos?
    @pos_bytes >= @s_bytesize
  end

  def terminate
    @match      = nil
    @matched    = nil
    @mstart     = nil
    @prev_pos   = nil
    @prev_u     = nil
    @prev_mid   = nil
    @prev_bytes = nil
    @pos        = @s_length
    @u          = `#{@s}.length`
    @mid        = 0
    @pos_bytes  = @s_bytesize
    self
  end

  def unscan
    raise(::StringScanner::Error, 'unscan failed: previous match record not exist') if @prev_pos.nil?

    @pos        = @prev_pos
    @u          = @prev_u
    @mid        = @prev_mid
    @pos_bytes  = @prev_bytes
    @prev_pos   = nil
    @prev_u     = nil
    @prev_mid   = nil
    @prev_bytes = nil
    @match      = nil
    @matched    = nil
    @mstart     = nil

    self
  end

  def <<(str)
    @string = @string + `$coerce_to_or_raise(str, Opal.String, "to_str")`
    @s      = `typeof #{@string} === 'object' ? #{@string}['$to_s']() : #{@string}`
    @s_length   = @s.length
    @s_bytesize = @s.bytesize
    self
  end

  alias concat <<
  alias bol? beginning_of_line?

  INSPECT_LENGTH = 5

  def inspect
    return '#<StringScanner fin>' if eos?

    # CRuby's window: INSPECT_LENGTH bytes around the scan pointer cut
    # byte-wise (a multi-byte character may be cut), escaped like
    # String#dump, with "..." where the window skipped bytes
    bs  = @s.bytes
    pb  = @pos_bytes
    lba = bs[[pb - INSPECT_LENGTH, 0].max, pb < INSPECT_LENGTH ? pb : INSPECT_LENGTH]
    rba = bs[pb, INSPECT_LENGTH]
    a   = (pb > INSPECT_LENGTH ? '...' : '') + escape_bytes(lba)
    b   = escape_bytes(rba) + (bs.length - pb > INSPECT_LENGTH ? '...' : '')

    if pb == 0
      "#<StringScanner 0/#{bs.length} @ \"#{b}\">"
    else
      "#<StringScanner #{pb}/#{bs.length} \"#{a}\" @ \"#{b}\">"
    end
  end

  private

  # code points in a JavaScript string: the engine counts UTF-16 units,
  # an astral character is 2 units but one character
  def char_count(text)
    %x{
      var n = 0, i = 0, len = text.length;
      while (i < len) { n++; i += text.codePointAt(i) > 0xffff ? 2 : 1; }
      return n;
    }
  end

  # record a successful operation: @match the group record, @matched its
  # text, @mstart the unit offset where the match began (defaults to the
  # pointer), @prev_* the position this operation started from
  def note_match(result, text, mstart = @u)
    @prev_pos   = @pos
    @prev_u     = @u
    @prev_mid   = @mid
    @prev_bytes = @pos_bytes
    @match      = result
    @matched    = text
    @mstart     = mstart
  end

  def advance(pos, u, mid, pos_bytes)
    @pos       = pos
    @u         = u
    @mid       = mid
    @pos_bytes = pos_bytes
  end

  # one byte consumed: the pointer moves through the character's bytes
  def step_byte(ch)
    @mid += 1
    if @mid >= ch.bytesize
      @pos += 1
      @u   += `ch.length`
      @mid  = 0
    end
    @pos_bytes += 1
  end

  # a failed match: the match state and the unscan record are both dropped
  def scan_failed
    @matched    = nil
    @match      = nil
    @mstart     = nil
    @prev_pos   = nil
    @prev_u     = nil
    @prev_mid   = nil
    @prev_bytes = nil
    nil
  end

  # a Regexp for the pattern (a String is a literal since strscan 3.1.1);
  # anything else is CRuby's TypeError
  def pattern_to_regexp(pattern)
    return pattern if pattern.is_a?(::Regexp)
    return ::Regexp.new(::Regexp.escape(pattern)) if pattern.is_a?(::String)
    raise(::TypeError, "wrong argument type #{pattern.class} (expected Regexp)")
  end

  # anchored match at the scan pointer; result.index is absolute in @s
  def anchored_match(pattern)
    pattern = pattern_to_regexp(pattern)
    %x{
      var p = pattern, result;
      if (#{@fixed_anchor}) {
        // sticky: the match must begin exactly at the pointer, evaluated
        // on the whole string, so ^ and \A keep their real line/string
        // meanings there
        var rx = new RegExp(p.source, p.flags.indexOf('y') >= 0 ? p.flags : p.flags + 'y');
        rx.lastIndex = #{@u};
        result = rx.exec(#{@s});
      } else {
        var rx2 = new RegExp('^(?:' + p.source + ')', p.flags.replace('y', ''));
        result = rx2.exec(#{@s}.slice(#{@u}));
        if (result !== null) { result.index += #{@u}; }
      }
      return result === null ? Opal.nil : result;
    }
  end

  # unanchored search from the scan pointer; result.index is relative to @u
  def search_match(pattern)
    pattern = pattern_to_regexp(pattern)
    `new RegExp(pattern.source, pattern.flags.replace('y', '')).exec(#{@s}.slice(#{@u})) || Opal.nil`
  end

  def group_by_name(name)
    groups = `#{@match}.groups`
    raise(::IndexError, "undefined group name reference: #{name}") if `groups == null || !Object.hasOwn(groups, #{name})`
    v = `groups[#{name}]`
    `v === undefined || v === null` ? nil : v
  end

  def group_by_index(idx)
    idx = `$coerce_to_or_raise(idx, Opal.Integer, "to_int")`
    %x{
      var match = #{@match};
      if (idx < 0) { idx += match.length; }
      if (idx < 0 || idx >= match.length) { return Opal.nil; }
      return match[idx] == null ? Opal.nil : match[idx];
    }
  end

  def groups_array
    %x{
      var match = #{@match}, out = [];
      for (var i = 1; i < match.length; i++) {
        out.push(match[i] == null ? Opal.nil : match[i]);
      }
      return out;
    }
  end

  def pick_values(args)
    args.map do |arg|
      if `typeof #{arg} === 'string'`
        group_by_name(`String(#{arg})`)
      else
        group_by_index(arg)
      end
    end
  end

  # CRuby escapes the window like String#dump would: printable ASCII as is,
  # " and \ backslash-escaped, \t \n \r short forms, everything else \xHH
  # with upper-case hex digits
  def escape_bytes(bytes)
    out = ''
    bytes.each do |b|
      if `b >= 0x20 && b <= 0x7e && b !== 0x22 && b !== 0x5c`
        out += b.chr
      elsif b == 0x22
        out += '\\"'
      elsif b == 0x5c
        out += '\\\\'
      elsif b == 0x09
        out += '\\t'
      elsif b == 0x0a
        out += '\\n'
      elsif b == 0x0d
        out += '\\r'
      else
        out += '\\x' + `b.toString(16).padStart(2, '0').toUpperCase()`
      end
    end
    out
  end
end
