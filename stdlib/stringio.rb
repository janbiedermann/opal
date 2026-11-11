# helpers: coerce_to_or_raise, str, deny_frozen_access, raise
# backtick_javascript: true

`/*eslint no-unsafe-finally: "off"*/`

class StringIO
  include ::Enumerable

  MAX_LENGTH = `Number.MAX_SAFE_INTEGER` # that would be bytes
  VERSION = "3.2.0" # CRuby 4.0 ships stringio 3.2.0

  def self.open(string = nil, mode = nil, **opts, &block)
    # Creates a new IO object, via IO.new with the given arguments.
    # With no block given, returns the IO object.
    # With a block given, calls the block with the IO object and returns the block’s value.
    io  = new(string, mode, **opts)
    return io unless block_given?
    res = nil
    begin
      res = yield(io)
    ensure
      `io.string = nil`
      `io.string_is_valid = true`
      io.close rescue nil
    end
    res
  end

  %x{
    function check_readable(io) {
      if (io.closed === "read" || io.closed === "both" ) { #{raise IOError, 'closed for reading'} }
    }

    function check_writable(io) {
      if (io.closed === "write" || io.closed === "both" ) { #{raise IOError, 'closed for writing'} }
    }

    function check_open(io) {
      if (io.closed === "both") #{raise IOError, 'closed stream'};
    }

    // Bring the backend string back in sync with the buffer. CRuby's
    // StringIO shares the string's memory, so a #write or #truncate rewrites
    // the very String the stream was built from; io.string therefore answers
    // that same object (#truncate "does not create a copy of the underlying
    // string"). A boxed mutable backend is rewritten in place through the
    // $$chars slot (corelib/string's mutable-boxed model); a frozen one is
    // never rewritten (CRuby leaves a frozen backend untouched), and a
    // primitive, which cannot be rewritten, is replaced.
    function commit_string(io) {
      var s = io.string;
      if (s != null && typeof s === 'object' && s.$$frozen === true) {
        io.string_is_valid = true;
        return;
      }
      var built, buffer = io.buffer, enc = io.ext_enc;
      if (enc === nil || enc == null) {
        built = buffer.$get_raw_string(0, nil, #{::Encoding::BINARY}, false);
        // (a write never retags the string: keep the tag it already had)
        if (s && s.encoding && s.encoding.name) Opal.set_encoding(built, s.encoding.name);
      } else {
        // Decode the bytes with the external encoding, but when they aren't
        // valid in it keep them as they are: a StringIO that received binary
        // data must not lose the bytes a decoder can't read, and CRuby only
        // tags the bytes with that encoding without checking them.
        try {
          built = enc['$decode!'](buffer);
        } catch {
          built = buffer.$get_raw_string(0, nil, #{::Encoding::BINARY}, false);
          Opal.set_encoding(built, enc.$name());
        }
      }
      // In-place rewrite is safe for the ASCII-compatible tags whose corelib
      // readers go through valueOf; an UTF-16/32-style Encoding#bytes or
      // #byte_at still reads the native JS views (length/charCodeAt), which
      // stay stale on a rewritten $$chars box, so those streams keep getting
      // a freshly built string object, as they did before.
      var tag = (enc !== nil && enc != null) ? enc : (s != null ? s.encoding : null);
      var inplace = typeof s === 'object' && s !== null &&
        (tag == null || tag === nil || tag['$ascii_compatible?']() === true);
      if (inplace) {
        Opal.set_string_data(s, built.valueOf());
        s.encoding = built.encoding;
        s.binary_encoding = built.binary_encoding ?? built.encoding;
      } else {
        io.string = built;
      }
      io.string_is_valid = true;
    }

    function get_string(io, enc) {
      if (!io.string_is_valid) commit_string(io);
      return io.string;
    }

    // A read's out_string buffer argument: CRuby coerces it through #to_str
    // and refuses a frozen buffer before the closed-stream and length checks
    // run (the same order as corelib/io.rb's do_sysread).
    function check_read_buffer(out_string) {
      if (out_string === nil || out_string === undefined) return nil;
      var buf = $coerce_to_or_raise(out_string, Opal.String, 'to_str');
      if (typeof buf === 'string')
        $raise(Opal.FrozenError, 'can\'t modify frozen String: "' + buf + '"', new Map([['receiver', buf]]));
      $deny_frozen_access(buf);
      return buf;
    }

    // Hand the read bytes over to the given buffer, dropping its previous
    // content; the buffer keeps its own encoding tag (stringio >= 3.1.2).
    function fill_read_buffer(buf, content) {
      Opal.set_string_data(buf, content == null ? '' : (typeof content === 'string' ? content : content.valueOf()));
      return buf;
    }

    // True when the character starting at pos of the buffer is not a whole
    // character in the external encoding: a continuation byte, an invalid
    // lead byte, or a character the buffer ends in the middle of. CRuby's
    // each_codepoint raises ArgumentError ("invalid byte sequence in UTF-8")
    // on those, while getc reads the bytes one at a time.
    function invalid_char_start(io, pos, enc) {
      var size = io.buffer.$size();
      if (pos >= size) return false;
      var name = (enc && enc.$name) ? enc.$name() : 'UTF-8';
      var multibyte = {
        'UTF-8': 1, 'UTF-16LE': 1, 'UTF-16BE': 1, 'UTF-32LE': 1, 'UTF-32BE': 1,
        'EUC-JP': 1, 'Shift_JIS': 1, 'Windows-31J': 1, 'SJIS': 1, 'SJIS-Win': 1, 'GB18030': 1
      };
      if (!multibyte[name]) return false;
      var b = io.buffer.data_view.getUint8(pos);
      if (b <= 0x7f) return false;
      var len = char_len(enc, io.buffer.data_view, pos, size);
      if (name === 'UTF-8') {
        var need = b >= 0xc2 && b <= 0xdf ? 2 : (b >= 0xe0 && b <= 0xef ? 3 : (b >= 0xf0 && b <= 0xf4 ? 4 : 1));
        if (need === 1) return true;
        return len < need;
      }
      return len === 1;
    }

    // Push bytes back before the current position, growing and shifting the
    // string when they do not fit: the shared body of #ungetc and of
    // #ungetbyte given a String.
    function unget_bytes(io, bytes) {
      var len = bytes.length;
      if (len === 0) return;
      var size = io.buffer.$size();
      if (io.pos > size) {
        // the position is past the end: pad the string with \000 up to it
        io.buffer.$resize(io.pos);
        io.buffer.$clear(0, size, io.buffer.$size() - size);
        const dvp = io.buffer.data_view;
        for (let j = 0; j < len; j++) dvp.setUint8(io.pos - len + j, bytes[j]);
        io.pos = io.pos - len;
      } else {
        const off = Math.max(io.pos - len, 0);
        if (len > io.pos) {
          // more bytes than there is room before the position: the string
          // grows and the excess is prepended
          io.buffer.$resize(size + len - io.pos);
          const dv = io.buffer.data_view;
          for (let j = size - 1; j >= 0; j--) dv.setUint8(j + len - io.pos, dv.getUint8(j));
        }
        const dvw = io.buffer.data_view;
        for (let j = 0; j < len; j++) dvw.setUint8(off + j, bytes[j]);
        io.pos = off;
      }
    }

    // code for '\r' is 13, code for '\n' is 10
    function is_sep(sep_bytes, sep_len, data_view, pos, check_rn) {
      let byte = data_view.getUint8(pos);
      if (check_rn && 13 === byte && 10 === data_view.getUint8(pos + 1)) {
        return true;
      }
      if (sep_bytes[0] === byte) {
        for (let i = 1; i < sep_len; i++) {
          if (sep_bytes[i] !== data_view.getUint8(pos + i)) return false;
        }
        return true;
      }
      return false;
    }

    // The byte length of the character whose first byte is at pos of the
    // buffer, read through the external encoding the way CRuby's Onigmo
    // scanner does: continuation bytes and bytes that are not a character
    // in that encoding count as one-byte units, an incomplete character
    // runs to the end of the buffer, and a character whose lead byte was
    // passed (pos before the character start) is never taken.
    function char_len(enc, dv, pos, size) {
      if (pos >= size) return 0;
      let name = (enc && enc.$name) ? enc.$name() : 'UTF-8';
      switch (name) {
        case 'UTF-8': {
          let b0 = dv.getUint8(pos);
          if (b0 <= 0x7F) return 1;
          let n = b0 >= 0xC2 && b0 <= 0xDF ? 2 : (b0 >= 0xE0 && b0 <= 0xEF ? 3 : (b0 >= 0xF0 && b0 <= 0xF4 ? 4 : 1));
          if (n === 1) return 1; // continuation byte or invalid lead: one byte
          let end = Math.min(pos + n, size);
          for (let i = pos + 1; i < end; i++) {
            let b = dv.getUint8(i);
            if (b < 0x80 || b > 0xBF) return 1;
          }
          return end - pos;
        }
        case 'UTF-16LE':
        case 'UTF-16BE': {
          if (pos + 1 >= size) return 1;
          let hi = name === 'UTF-16LE' ? dv.getUint16(pos, true) : dv.getUint16(pos, false);
          if (hi >= 0xD800 && hi <= 0xDBFF && pos + 3 < size) {
            let lo = name === 'UTF-16LE' ? dv.getUint16(pos + 2, true) : dv.getUint16(pos + 2, false);
            if (lo >= 0xDC00 && lo <= 0xDFFF) return 4;
          }
          return 2;
        }
        case 'UTF-32LE':
        case 'UTF-32BE':
          return Math.min(4, size - pos);
        case 'Shift_JIS':
        case 'Windows-31J':
        case 'SJIS-Win':
        case 'SJIS': {
          let b0 = dv.getUint8(pos);
          if ((b0 >= 0x81 && b0 <= 0x9F) || (b0 >= 0xE0 && b0 <= 0xFC)) {
            return Math.min(2, size - pos);
          }
          return 1;
        }
        case 'EUC-JP': {
          let b0 = dv.getUint8(pos);
          if (b0 >= 0xA1 && b0 <= 0xFE) return Math.min(2, size - pos);
          if (b0 === 0x8E) return Math.min(3, size - pos);
          if (b0 === 0x8F) return Math.min(4, size - pos);
          return 1;
        }
        case 'GB18030': {
          let b0 = dv.getUint8(pos);
          if (b0 >= 0x81 && b0 <= 0xFE) {
            let b1 = dv.getUint8(pos + 1);
            if (b1 >= 0x30 && b1 <= 0x39) return Math.min(4, size - pos);
            return Math.min(2, size - pos);
          }
          return 1;
        }
      }
      return 1; // single-byte charsets and binary
    }

    // Slice bytes out of the buffer and label them with the encoding without
    // transcoding: CRuby's stringio never decodes on a whole-stream read, it
    // hands out the raw bytes tagged with the external encoding.
    function punned(buffer, offset, length, enc) {
      let slice = buffer.$slice(offset, length);
      let string = #{::Encoding::BINARY}.$decode(slice);
      if (enc && enc !== nil && enc !== #{::Encoding::BINARY}) Opal.set_encoding(string, enc.$name());
      return string;
    }

    // A length read hands out bytes: decode them when they are characters in
    // the external encoding (Opal compares strings by character), and label
    // the result binary the way CRuby's stringio tags its length reads; bytes
    // that aren't valid in the encoding are kept as they are.
    function binary_read(buffer, offset, length, ext) {
      let slice = buffer.$slice(offset, length);
      let string;
      if (ext && ext !== nil && ext.$name() !== 'ASCII-8BIT') {
        try {
          string = ext['$decode!'](slice);
        } catch {
          string = #{::Encoding::BINARY}.$decode(slice);
        }
      } else {
        string = #{::Encoding::BINARY}.$decode(slice);
      }
      if (string.encoding != #{::Encoding::BINARY}) Opal.set_encoding(string, 'ASCII-8BIT');
      return string;
    }
  }

  def initialize(str = nil, mode = nil, **opts)
    # Returns a new StringIO instance formed from string and mode.
    warn 'warning: StringIO::new() does not take block; use StringIO::open() instead' if block_given?
    raise(ArgumentError, 'opts must be a Hash') unless opts.is_a?(::Hash)
    if mode.is_a?(::Hash)
      opts = mode
      mode = nil
    end

    @autoclose = !!opts.fetch(:autoclose, true)

    # whether the given backend is a frozen string for CRuby (Opal's
    # primitive strings are its frozen literals) - the mode checks below
    # need it before self.string= boxes it
    frozen_input = !str.nil? && `typeof str === 'string' || str.$$frozen === true`

    self.string = str

    @close_on_exec = true
    @sync = false

    @path = opts[:path]
    flags = opts[:flags]

    if opts[:open_args]
      # :open_args can be used with the class methods IO.read and IO.write
      opts[:open_args].each do |arg|
        if arg
          if arg.is_a?(String)
            mode = arg
          elsif arg.is_a?(Hash)
            @binmode = arg[:binmode] if arg.key?(:binmode)
            ext_enc = arg[:encoding] if arg.key?(:encoding)
            flags = arg[:flags] if arg.key?(:flags)
            mode = arg[:mode] if arg.key?(:mode)
          end
        end
      end
    end

    mode = `$coerce_to_or_raise(mode, Opal.String, "to_str")` rescue mode
    if mode.is_a?(String)
      raise(ArgumentError, 'mode given twice') if opts[:mode]
    elsif mode
      flags = `$coerce_to_or_raise(mode, Opal.Integer, "to_int")`
      mode = nil
    end
    unless mode
      if opts.key?(:mode)
        mode = opts[:mode]
        mode = `$coerce_to_or_raise(mode, Opal.String, "to_str")` rescue mode
        unless mode.is_a?(::String)
          flags = `$coerce_to_or_raise(mode, Opal.Integer, "to_int")`
          mode = nil
        end
      end
    end
    # an explicit mode or flags Integer turns off the frozen-string mode
    # downgrade (CRuby then refuses a frozen backend with EACCES instead)
    mode_specified = !(mode.nil? && flags.nil?)
    mode = 'r+' unless mode

    raise(ArgumentError, 'mode is a empty string') if mode.empty?

    mode, ext_enc, int_enc = mode.split(':') if mode&.include?(':')
    binmode = mode.include?('b')
    textmode = mode.include?('t') # only used for args checking

    raise(ArgumentError, 'mode given multiple times') if (binmode || textmode) && (opts.key?(:binmode) || opts.key?(:textmode))

    @binmode = binmode || !!opts[:binmode]
    textmode = textmode || !!opts[:textmode]

    raise(ArgumentError, 'choose either binmode or textmode') if @binmode && textmode

    truncate = false
    if mode.include?('r') && !mode.match?(/[wa+]/)
      @opened = :read
      @closed = :write
    elsif mode.match?(/[wa]/) && !mode.match?(/[r+]/)
      @opened = :write
      @closed = :read
      truncate = true if mode.include?('w')
    elsif mode.include?('w') # w+, at, and similar duplex write spellings
      truncate = true
      @opened = :duplex
      @closed = false
    else
      @opened = :duplex
      # a re-initialize (StringIO#reopen) must undo a read/write close
      @closed = false
    end

    if flags
      # the access bits model the mode when it is given as an Integer of flags
      access = flags & 3
      @opened = access == 0 ? :read : (access == 1 ? :write : :duplex)
      @closed = access == 0 ? :write : (access == 1 ? :read : false)
      truncate = true if (flags & ::IO::TRUNC) != 0
    end

    # A frozen string cannot be the backend of a writable stream. CRuby
    # answers Errno::EACCES for a frozen string with an explicit write-mode
    # (its shared buffer cannot be written), and a bare FrozenError when only
    # the truncate bit asks for a write (IO::TRUNC with read access). With no
    # mode at all the string defaults to r+, and a frozen string is then
    # simply taken read-only instead of refusing. Opal's primitive strings are
    # CRuby's frozen literals - both spellings answer frozen? true here, and
    # the specs that ask for a writable backend always pass a boxed +"...".
    if frozen_input
      if !mode_specified
        @opened = :read
        @closed = :write
      elsif @opened == :write || @opened == :duplex
        raise Errno::EACCES, 'Permission denied'
      elsif truncate
        raise ::FrozenError, "can't modify frozen String: #{@string.inspect}"
      end
    end

    if truncate
      # CRuby truncates the backend string in place: it stays the stream's
      # string, and the given object sees the truncation too.
      @buffer.resize(0)
      `commit_string(self)`
      rewind
    end

    @mode = mode

    raise(ArgumentError, 'external encoding given multiple times') if ext_enc && (opts.key?(:encoding) || opts.key?(:external_encoding))

    if ext_enc.nil?
      ext_enc = opts[:external_encoding]
      if opts.key?(:encoding)
        if opts.key?(:external_encoding)
          STDERR.puts "warning: Ignoring encoding parameter '#{opts[:encoding].upcase}': external_encoding is used"
        elsif opts.key?(:internal_encoding)
          STDERR.puts "warning: Ignoring encoding parameter '#{opts[:encoding].upcase}': internal_encoding is used"
        else
          ext_enc = opts[:encoding]
        end
      end
    end

    enc_def_ext = ::Encoding.default_external
    enc_def_int = ::Encoding.default_internal

    if ext_enc && !ext_enc.is_a?(::Encoding)
      ext_enc = `$coerce_to_or_raise(ext_enc, Opal.String, "to_str")`
      ext_enc, int_enc = ext_enc.split(':') if ext_enc.include?(':')
      ext_enc = ::Encoding.find(ext_enc)
    end

    if opts.key?(:internal_encoding)
      raise(ArgumentError, 'internal encoding given multiple times') if int_enc
      int_enc = opts[:internal_encoding]
    end

    @ext_enc = if ext_enc || (enc_def_int.nil? && mode == 'r')
                  @ext_enc_follows_string = false
                  ext_enc
                elsif @binmode
                  @ext_enc_follows_string = false
                  ::Encoding::BINARY
                else
                  # with no encoding asked for, CRuby's stringio derives the
                  # external encoding from the string - and keeps deriving it,
                  # so external_encoding follows later retags of the backend
                  @ext_enc_follows_string = true
                  @string.encoding
                end

    if int_enc && !int_enc.is_a?(::Encoding)
      int_enc = `$coerce_to_or_raise(int_enc, Opal.String, "to_str")`
      int_enc = ::Encoding.find(int_enc) unless int_enc == '-'
    end
    @int_enc = if int_enc && (int_enc == '-' || int_enc == @ext_enc)
                  nil
                elsif int_enc
                  int_enc
                elsif enc_def_ext == enc_def_int || @ext_enc == ::Encoding::BINARY
                  nil
                else
                  enc_def_int
                end

    nl = opts[:newline]
    @write_lsep = if nl == :cr
                    "\r"
                  elsif nl == :crlf
                    "\r\n"
                  else
                    "\n"
                  end
  end

  def <<(object)
    # Writes the given object to self, which must be opened for writing (see Access Modes);
    # returns self; if object is not a string, it is converted via method to_s:
    write(object)
    self
  end

  def binmode
    # Sets the data mode in self to binary mode
    `check_open(self)`
    @ext_enc = ::Encoding::BINARY
    @ext_enc_follows_string = false
    @int_enc = nil
    @binmode = true
    self
  end

  def close
    # Closes the stream for both reading and writing if open for either or both; returns nil.
    return if closed?
    @closed = :both
    @pid = nil
    nil
  end

  def close_read
    # Closes the stream for reading if open for reading; returns nil
    raise ::IOError if @opened == :write
    return if @closed == :read || closed?
    return close if @closed == :write || @opened == :read
    @closed = :read
    nil
  end

  def close_write
    # Closes the stream for writing if open for writing; returns nil.
    raise ::IOError if @opened == :read
    return if @closed == :write || closed?
    flush
    return close if @closed == :read || @opened == :write
    @closed = :write
    nil
  end

  def closed?
    # Returns true if the stream is closed for both reading and writing, false otherwise.
    @closed == :both
  end

  def closed_read?
    # Returns true if self is closed for reading, false otherwise.
    @closed == :read || closed?
  end

  def closed_write?
    # Returns true if self is closed for writing, false otherwise.
    @closed == :write || closed?
  end

  def each(sep = $/, limit = nil, chomp: false)
    # Calls the block with each remaining line read from the stream; returns self.
    if !sep.nil? && limit.nil? && !sep.is_a?(::String)
      # a non-String separator in the first position is the limit
      begin
        limit = `$coerce_to_or_raise(sep, Opal.Integer, "to_int")`
        sep = $/
      rescue ::TypeError
        sep = `$coerce_to_or_raise(sep, Opal.String, "to_str")`
      end
    end
    limit = `$coerce_to_or_raise(limit, Opal.Integer, "to_int")` if !limit.nil? && !limit.is_a?(::Integer)
    raise(ArgumentError, "if limit is given, it must be greater than 0") if limit && limit < 1
    # convert the separator once, the loop must not convert it per line
    sep = `$coerce_to_or_raise(sep, Opal.String, "to_str")` if !sep.nil? && !sep.is_a?(::String)

    return enum_for(:each, sep, limit, chomp: chomp) unless block_given?

    global_last_line = $_ # this does not seem right, but makes specs pass, maybe it is right

    got_text = false
    while (line = gets(sep, limit, chomp: chomp))
      next if !got_text && sep == '' && line =~ /\A\n+\z/
      got_text = true
      yield(line)
    end

    $_ = global_last_line
    self
  end

  def each_byte
    # Calls the given block with each byte (0..255) in the stream; returns self.
    return enum_for :each_byte unless block_given?
    while (byte = getbyte)
      yield(byte)
    end
    self
  end

  def each_char(&block)
    # With a block given, calls the block with each remaining character in the stream
    return enum_for :each_char unless block_given?
    while (chr = getc)
      yield(chr)
    end
    self
  end

  def each_codepoint(&block)
    # With a block given, calls the block with each remaining codepoint in the stream
    return enum_for(:each_codepoint) unless block_given?
    while true
      invalid = `invalid_char_start(self, self.pos, self.ext_enc) === true`
      if invalid
        enc = @ext_enc || ::Encoding::UTF_8
        raise ArgumentError, "invalid byte sequence in #{enc.name}"
      end
      chr = getc
      break if chr.nil?
      yield(chr.ord)
    end
    self
  end

  alias each_line each

  def eof
    # Returns true if the stream is positioned at its end, false otherwise;
    `check_readable(self)`
    @eof
  end

  alias eof? eof

  def external_encoding
    # Returns the Encoding object that represents the encoding of the stream,
    # or nil if the stream is in write mode and no encoding is specified.
    # When the encoding was never asked for it is the underlying string's,
    # and it keeps tracking that string.
    return @string.encoding if @ext_enc_follows_string
    @ext_enc
  end

  def fcntl
    # Raises NotImplementedError.
    raise ::NotImplementedError
  end

  def fileno
    # Returns nil. Just for compatibility to IO.
    nil
  end

  def flush
    # Returns an object itself. Just for compatibility to IO.
    self
  end

  def fsync
    # Returns 0. Just for compatibility to IO.
    0
  end

  def getbyte
    # Reads and returns the next 8-bit byte from the stream; see Byte IO.
    `check_readable(self)`
    s = @buffer.size
    return nil if @eof || @pos >= s
    byte = `self.buffer.data_view.getUint8(self.pos)`
    @pos += 1
    @eof = true if @pos >= s
    byte
  end

  def getc
    # Reads and returns the next character from the stream; see Character IO.
    `check_readable(self)`
    s = @buffer.size
    return nil if @eof || @pos >= s
    c = %x{
      (function () {
        const dv = self.buffer.data_view;
        const enc = self.ext_enc;
        const codec = enc && enc !== nil && enc.$name() !== 'ASCII-8BIT';
        const len = Math.max(char_len(enc, dv, self.pos, s), 1);
        try {
          const slice = self.buffer.$slice(self.pos, len);
          const str = codec ? enc['$decode!'](slice)
                             : #{::Encoding::BINARY}.$decode(slice);
          self.pos += len;
          return str;
        } catch {
          // not a character in the external encoding: CRuby reads such bytes
          // one at a time, tagged but untouched
          const str = #{::Encoding::BINARY}.$decode(self.buffer.$slice(self.pos, 1));
          if (codec) Opal.set_encoding(str, enc.$name());
          self.pos += 1;
          return str;
        }
      })()
    }
    @eof = true if @pos >= s
    c
  end

  def gets(sep = $/, limit = nil, chomp: false)
    # Reads and returns a line from the stream; assigns the return value to $_.
    `check_readable(self)`
    return $_ = nil if @eof

    paragraph_mode = [false]

    if sep
      if limit.nil? && !sep.is_a?(::String)
        if sep.respond_to?(:to_int)
          limit = sep.to_int
          sep = $/
        else
          sep = `$coerce_to_or_raise(sep, Opal.String, "to_str")`
        end
      elsif sep == ''
        sep = $/
        paragraph_mode[0] = true
      else
        sep = `$coerce_to_or_raise(sep, Opal.String, "to_str")`
      end
    end

    limit = limit.nil? ? `Infinity` : `$coerce_to_or_raise(limit, Opal.Integer, "to_int")`
    if limit < 0
      limit = `Infinity`
    elsif limit == 0
      return `$str('', self.ext_enc)`
    end

    # get separator as bytes in external encoding
    if sep
      sep_bytes = `$str(sep, self.ext_enc)`.bytes
      sep_len = sep_bytes.size
    else
      sep_len = 0
    end
    buffer_size = @buffer.size
    start_pos = @pos
    found_sep = false
    dv = `self.buffer.data_view`
    enc = @ext_enc

    if paragraph_mode[0]
      # a paragraph starts after the separators that lead the stream; a record
      # then ends only at a run of two or more separators (below)
      `while (start_pos < buffer_size && is_sep(sep_bytes, sep_len, dv, start_pos, false)) start_pos += sep_len`
      if start_pos >= buffer_size
        @eof = true
        return $_ = nil
      end
    end

    # the ceiling: a limited read never returns more bytes than the limit
    ceiling = `limit === Infinity ? buffer_size : Math.min(start_pos + limit, buffer_size)`
    scan_end = ceiling

    i = start_pos
    sep_pos = nil
    if sep
      %x{
        let check_rn = (sep === '\n') ? true : false;
        let para = paragraph_mode[0];
        for (; i < scan_end; i++) {
          if (is_sep(sep_bytes, sep_len, dv, i, check_rn)) {
            let k = i + sep_len; // end of the first separator
            if (check_rn && 13 === dv.getUint8(k - 1) && 10 === dv.getUint8(k)) k++;
            if (para) {
              // a paragraph ends only after a run of two or more separators;
              // the whole run belongs to the record, a lone separator is
              // ordinary content to scan past
              let m = k;
              while (m < scan_end && is_sep(sep_bytes, sep_len, dv, m, check_rn)) {
                m += sep_len;
                if (check_rn && 13 === dv.getUint8(m - 1) && 10 === dv.getUint8(m)) m++;
              }
              if (m > k) { found_sep = true; sep_pos = i; i = m; break; }
              i = k - 1;
              continue;
            }
            found_sep = true; sep_pos = i; i = k; break;
          }
        }
      }
    else
      i = scan_end
    end

    # the cut point: a read ended by a separator stops at its exact byte end,
    # truncated at the ceiling when the separator runs past the limit; a read
    # cut by the limit takes whole characters, stopping at the first character
    # boundary at or above the ceiling. Bytes that don't start a character
    # (continuation or invalid) are units of one, so a position in the middle
    # of a character that started before the current position only ever reads
    # single bytes.
    if found_sep
      cut = `Math.min(i, ceiling)`
    else
      cut = start_pos
      %x{
        while (cut < ceiling) cut += char_len(enc, dv, cut, buffer_size) || 1;
      }
    end

    str_end = found_sep && chomp ? sep_pos : cut
    line = @buffer.get_raw_string(start_pos, `str_end - start_pos`, enc, false)
    @pos = cut
    @eof = true if @pos >= buffer_size

    unless line.nil?
      if @int_enc
        line = line.encode(@int_enc, invalid: :replace, undef: :replace)
      end

      @lineno += 1
    end

    $. = @lineno
    $_ = line unless sep == ' '
    line
  end

  def inspect
    "#<StringIO:0x#{object_id.to_s(16)}>"
  end

  def internal_encoding
    # Returns the Encoding of the internal string if conversion is specified.
    # Otherwise returns nil.
    @int_enc
  end

  def isatty
    # Returns false. Just for compatibility to IO.
    false
  end

  def length
    # Returns the size of the buffer string.
    @buffer.size
  end

  def lineno
    # Returns the current line number for the stream.
    `check_readable(self)`
    @lineno
  end

  def lineno=(number)
    # Sets and returns the line number for the stream.
    `check_readable(self)`
    number = `$coerce_to_or_raise(number, Opal.Integer, "to_int")` unless number.is_a?(::Numeric)
    number = number.floor if number.is_a?(::Float)
    @lineno = number
  end

  def pid
    # Returns nil. Just for compatibility to IO.
    nil
  end

  def pos
    # Returns the current position (in bytes); see Position.
    @pos
  end

  def pos=(number)
    # Sets the current position (in bytes); see Position.
    `check_open(self)`
    number = `$coerce_to_or_raise(number, Opal.Integer, "to_int")`
    raise(Errno::EINVAL, "position must be >= 0") if number < 0
    @eof = false if @eof && number < @pos
    @eof = true if number >= @buffer.size
    @pos = number
  end

  def pread(maxlen, offset, out_string = nil)
    # Behaves like IO#readpartial, except that it:
    # - Reads at the given offset (in bytes).
    # - Disregards, and does not modify, the stream’s position (see Position).
    # - Bypasses any user space buffering in the stream.
    # A given out_string is filled and answered, tagged binary like CRuby's.
    buf = `check_read_buffer(out_string)`
    `check_readable(self)`
    raise(::EOFError) if @eof
    raise(::ArgumentError, 'invalid length') if maxlen && maxlen < 0
    res = @buffer.get_raw_string(offset, maxlen, @ext_enc)
    `if (buf !== nil) {
       fill_read_buffer(buf, res);
       Opal.set_encoding(buf, 'ASCII-8BIT');
       return buf;
     }
     return res`
  end

  def print(*objects)
    # Writes the given objects to the stream; returns nil.
    # Appends the output record separator $OUTPUT_RECORD_SEPARATOR ($\),
    # if it is not nil. See Line IO.
    `check_writable(self)`
    if objects.empty?
      write $_
    else
      objects.each do |object|
        object = `$coerce_to_or_raise(object, Opal.String, "to_s")`
        write object
      end
    end
    write $\ if $\
    nil
  end

  def printf(format_string, *objects)
    # Formats and writes objects to the stream.
    write format(format_string, *objects)
    nil
  end

  def putc(object)
    # Writes a character to the stream.
    `check_writable(self)`
    c = if object.is_a?(::String)
          object[0]
        else
          raise(TypeError, 'object of wrong type') unless object.respond_to?(:to_int)
          object = object.to_int
          code = `object & 0xff`
          code.chr
        end
    syswrite c
    object
  end

  def puts(*args)
    # Writes the given objects to the stream, which must be open for writing; returns nil.
    # Writes a newline after each that does not already end with a newline sequence.
    # If called without arguments, writes a newline.
    `check_writable(self)`
    if args.empty?
      write @write_lsep
    else
      args.each do |arg|
        arg = `$coerce_to_or_raise(arg, Opal.Array, "to_ary")` rescue arg
        if arg.is_a?(Array)
          unless arg.empty?
            ary = arg.flatten rescue arg
            ary.each do |a|
              if a == arg
                write("[...]" + @write_lsep)
              else
                puts a
              end
            end
          end
        else
          # puts prints to_s's String, and the default object form when
          # to_s answers something else (CRuby's rb_io_puts fallback to inspect)
          line = `(arg === nil || arg == null) ? '' : Opal.to_s(arg)`
          line += @write_lsep unless line.end_with?("\n")
          write(line)
        end
      end
    end
    nil
  end

  def read(length = nil, out_string = nil)
    # Reads bytes from the stream; the stream must be opened for reading:
    # If length is nil, reads all bytes using the stream’s data mode.
    # Otherwise reads up to length bytes in binary mode.
    # Returns a string (either a new string or the given out_string, which
    # keeps its own encoding tag) containing the bytes read.
    # The encoding of the string depends on both length and out_string.
    buf = `check_read_buffer(out_string)`
    `check_readable(self)`

    if length.nil?
      if @eof
        return `buf !== nil ? fill_read_buffer(buf, '') : $str('', self.ext_enc)`
      end
      length = `Infinity`
    else
      length = `$coerce_to_or_raise(length, Opal.Integer, "to_int")`
      raise(ArgumentError, "negative length #{length} given") if length < 0
      return `buf !== nil ? fill_read_buffer(buf, '') : $str('', #{::Encoding::BINARY})` if length == 0
      if @eof
        `if (buf !== nil) fill_read_buffer(buf, '')`
        return nil
      end
    end

    s = @buffer.size
    read_len = `Math.min(length, s - self.pos)`
    return `buf !== nil ? fill_read_buffer(buf, '') : $str('', #{::Encoding::BINARY})` if read_len == 0 # @eof
    res = `length === Infinity ? punned(self.buffer, self.pos, read_len, self.ext_enc) : binary_read(self.buffer, self.pos, read_len, self.ext_enc)`
    @pos = @pos + read_len
    @eof = true if pos >= s
    `buf !== nil ? fill_read_buffer(buf, res) : res`
  end

  def readbyte
    # Reads and returns the next byte (in range 0..255) from the stream;
    # raises EOFError if already at end-of-stream.
    `check_readable(self)`
    b = getbyte
    raise ::EOFError if @eof
    b
  end

  def readchar
    # Reads and returns the next 1-character string from the stream; raises EOFError if already at end-of-stream.
    `check_readable(self)`
    c = getc
    raise ::EOFError if @eof
    if @binmode
      `$str(c, #{::Encoding::BINARY})`
    elsif @int_enc
      `$str(c, self.int_enc)`
    elsif @ext_enc
      `$str(c, self.ext_enc)`
    else
      c
    end
  end

  def readline(*args)
    # Reads a line as with IO#gets, but raises EOFError if already at end-of-stream.
    ::Kernel.raise(::EOFError, 'end of file reached') if @eof
    gets(*args)
  end

  def readlines(sep = $/, limit = nil, chomp: false)
    # Reads and returns all remaining line from the stream; does not modify $_.
    global_last_line = $_
    if !sep.nil? && limit.nil? && !sep.is_a?(::String)
      begin
        limit = `$coerce_to_or_raise(sep, Opal.Integer, "to_int")`
        sep = $/
      rescue ::TypeError
        sep = `$coerce_to_or_raise(sep, Opal.String, "to_str")`
      end
    end
    limit = `$coerce_to_or_raise(limit, Opal.Integer, "to_int")` if !limit.nil? && !limit.is_a?(::Integer)
    limit = nil if limit && limit < 0
    res = each(sep, limit, chomp: chomp).to_a
    $_ = global_last_line unless sep == $/
    res
  end

  def readpartial(maxlen, out_string = nil)
    # Reads up to maxlen bytes from the stream; returns a string (either a
    # new string or the given out_string, which keeps its own encoding tag
    # and loses its previous content, including on the EOFError path).
    buf = `check_read_buffer(out_string)`
    # CRuby's readpartial reports a closed stream with its own message
    raise IOError, 'not opened for reading' if closed? || @closed == :read
    maxlen = `$coerce_to_or_raise(maxlen, Opal.Integer, "to_int")`
    raise(ArgumentError, "negative length #{maxlen} given") if maxlen < 0
    return `buf !== nil ? fill_read_buffer(buf, '') : $str('', #{::Encoding::BINARY})` if maxlen == 0
    raise IOError, 'not opened for reading' if @closed == :read || closed?
    sysread(maxlen, buf)
  end

  def read_nonblock(maxlen, out_string = nil, exception: true)
    # Reads at most maxlen bytes from the stream in a non-blocking way; with
    # no data available it raises EOFError (or returns nil when exception:
    # false). A given out_string is filled (or cleared at EOF) and answered.
    buf = `check_read_buffer(out_string)`
    `check_readable(self)`
    if maxlen.nil?
      if @eof || @pos >= @buffer.size
        `if (buf !== nil) fill_read_buffer(buf, '')`
        return nil unless exception
        raise ::EOFError, 'end of file reached'
      end
      res = read(nil)
      return `buf !== nil ? fill_read_buffer(buf, res) : res`
    end
    maxlen = `$coerce_to_or_raise(maxlen, Opal.Integer, "to_int")`
    raise(ArgumentError, "negative length #{maxlen} given") if maxlen < 0
    return `buf !== nil ? fill_read_buffer(buf, '') : $str('', #{::Encoding::BINARY})` if maxlen == 0
    if @eof || @pos >= @buffer.size
      `if (buf !== nil) fill_read_buffer(buf, '')`
      return nil unless exception
      raise ::EOFError, 'end of file reached'
    end
    res = read(maxlen)
    `buf !== nil ? fill_read_buffer(buf, res) : res`
  end

  def reopen(other = nil, mode = nil, **opts)
    if other && mode
      # the mode is a String or an Integer of flags - initialize parses
      # both, including the frozen-backend EACCES/FrozenError rules and the
      # in-place truncation of the given string
      other = `$coerce_to_or_raise(other, #{::StringIO}, "to_strio")` rescue other
      string = if other.is_a?(::StringIO)
                  other.string
                else
                  `$coerce_to_or_raise(other, Opal.String, "to_str")`
                end
      initialize(string, mode, **opts)
    elsif other.is_a?(::String)
      self.string = other
      @mode = 'r+'
      @closed = false
      @opened = :duplex
      rewind
    elsif other
      other = `$coerce_to_or_raise(other, #{::StringIO}, "to_strio")`
      self.string = other.string
      @mode = 'r+'
      @closed = false
      @opened = :duplex
      rewind
    else
      @mode = 'r+'
      @closed = false
      @opened = :duplex
      rewind
    end
    self
  end

  def rewind
    # Repositions the stream to its beginning, setting both the position and the line number to zero.
    @eof = false
    @lineno = 0
    @pos = 0
  end

  def seek(offset, whence = ::IO::SEEK_SET)
    # Seeks to the position given by integer offset (see Position) and constant whence.
    `check_open(self)`
    sz = @buffer.size
    offset = `$coerce_to_or_raise(offset, Opal.Integer, "to_int")`
    if whence == ::IO::SEEK_SET || whence == :SET
      raise Errno::EINVAL, 'wrong value for offset' if offset < 0
      new_pos = offset
    elsif whence == ::IO::SEEK_CUR || whence == :CUR
      new_pos = @pos + offset
    elsif whence == ::IO::SEEK_END || whence == :END
      new_pos = sz + offset
    elsif whence
      raise Errno::EINVAL, 'wrong value for whence'
    end
    # new_pos = sz if new_pos > sz
    # @eof = true if new_pos == sz
    @pos = new_pos
    0
  end

  def set_encoding(ext_enc, int_enc = nil, **enc_opts)
    if int_enc.is_a?(Hash)
      enc_opts = int_enc
      int_enc = nil
    end

    is_stdio = @fd && @fd < 3
    enc_def_int = ::Encoding.default_internal
    @ext_enc = if ext_enc.nil?
                 ::Encoding.default_external
               elsif ext_enc.is_a?(::Encoding)
                 ext_enc
               else
                 ext_enc = `$coerce_to_or_raise(ext_enc, Opal.String, "to_str")`
                 ext_enc, int_enc = ext_enc.split(':') if int_enc.nil?
                 ::Encoding.find(ext_enc)
               end
    int_enc = if int_enc.nil? && (enc_def_int.nil? || is_stdio)
                nil
              elsif int_enc.nil?
                enc_def_int
              elsif int_enc.is_a?(::Encoding)
                int_enc
              else
                int_enc = `$coerce_to_or_raise(int_enc, Opal.String, "to_str")`
                ::Encoding.find(int_enc)
              end
    @int_enc = int_enc == @ext_enc ? nil : int_enc
    @ext_enc_follows_string = false
    # CRuby retags the shared backend string, unless it is frozen; the
    # buffer's bytes keep their own tagging and the string getter decodes
    # them with the new external encoding.
    `if (!(self.string != null && typeof self.string === 'object' && self.string.$$frozen === true) && typeof self.string !== 'string' && self.ext_enc != null && self.ext_enc !== nil) {
       Opal.set_encoding(self.string, self.ext_enc.$name());
       self.string.binary_encoding = self.ext_enc;
     }`
    @string_is_valid = false
    self
  end

  def set_encoding_by_bom
    # If the stream begins with a BOM (byte order marker),
    # consumes the BOM and sets the external encoding accordingly;
    # returns the result encoding if found, or nil otherwise
    return nil if @opened == :write || @closed == :read || closed?
    # CRuby only raises on a frozen stream, whatever the mode or encodings
    raise ::FrozenError, "can't modify frozen StringIO: #{inspect}" if frozen?

    encoding = nil

    # get the first upto 4 bytes
    bom = []
    @buffer.each_byte(0, `Math.min(4, self.buffer.$size())`) do |byte|
      bom << byte
    end

    if bom.size == 4
      # check for 4 byte BOMS
      encoding = case bom
                when [0x00, 0x00, 0xFE, 0xFF] then ::Encoding::UTF_32BE
                when [0xFF, 0xFE, 0x00, 0x00] then ::Encoding::UTF_32LE
                when [0xDD, 0x73, 0x66, 0x73] then false # UTF-EBCDIC
                when [0x84, 0x31, 0x95, 0x33] then false # GB18030
                else nil
                end
      bom.pop if encoding.nil? # 4 -> 3
    end

    if bom.size == 3
      # check for 3 byte BOMS
      encoding = case bom
                when [0xEF, 0xBB, 0xBF] then ::Encoding::UTF_8
                when [0x2B, 0x2F, 0x76] then false # UTF-7
                when [0xF7, 0x64, 0x4C] then false # UTF-1
                when [0x0E, 0xFE, 0xFF] then false # SCSU
                when [0xFB, 0xEE, 0x28] then false # BOCU-1
                else nil
                end
      bom.pop if encoding.nil? # 3 -> 2
    end

    if bom.size == 2
      # check for 2 byte BOMS
      encoding = case bom
                when [0xFE, 0xFF] then ::Encoding::UTF_16BE
                when [0xFF, 0xFE] then ::Encoding::UTF_16LE
                else nil
                end
    end

    if encoding
      # if @ext_enc == encoding
      #   raise raise(ArgumentError, "encoding is set to #{@ext_enc.name} already")
      # end
      @pos = bom.size
      @ext_enc = encoding
      return encoding
    end

    nil
  end

  alias size length

  def string
    # Returns underlying string
    `get_string(self, self.ext_enc)`
  end

  def string=(other_string)
    # Assigns the underlying string as other_string, and sets position to zero;
    # returns other_string
    @string = other_string ? `$coerce_to_or_raise(other_string, Opal.String, "to_str")` : `$str('', #{::Encoding.default_external})`
    # A primitive backend is Opal's immutable literal; CRuby's stringio
    # always works on a mutable string of its own, and the buffer commits
    # rewrite that object in place, so box it now and keep it as #string.
    `if (typeof self.string === 'string') self.string = Opal.str(self.string, self.string.encoding)`
    # CRuby's stringio keeps a mutable string and views it; Opal strings can
    # not be viewed byte-wise, so the backend lives in a writable Storage of
    # its own and #commit_string rewrites the boxed @string from it.
    @buffer = ::IO::Buffer.new(@string.bytesize)
    @buffer.set_string(@string)
    @string_is_valid = true
    rewind
    other_string
  end

  def sync
    # Returns true; implemented only for compatibility with other stream classes
    true
  end

  def sync=(p1)
    # Returns the argument unchanged. Just for compatibility to IO.
    p1
  end

  def sysread(length = nil, out_string = nil)
    # Reads bytes from the stream; the stream must be opened for reading:
    # If maxlen is nil, reads all bytes using the stream’s data mode.
    # Otherwise reads up to maxlen bytes in binary mode.
    # Returns a string (either a new string or the given out_string, which
    # keeps its own encoding tag and loses its previous content) containing
    # the bytes read.
    # The encoding of the string depends on both maxlen and out_string.
    buf = `check_read_buffer(out_string)`

    `check_readable(self)`

    if length.nil?
      if @eof
        return `buf !== nil ? fill_read_buffer(buf, '') : $str('', self.ext_enc)`
      end
      length = `Infinity`
    else
      length = `$coerce_to_or_raise(length, Opal.Integer, "to_int")`
      raise(ArgumentError, "negative length #{length} given") if length < 0
      return `buf !== nil ? fill_read_buffer(buf, '') : $str('', #{::Encoding::BINARY})` if length == 0
      if @eof || @pos >= @buffer.size
        `if (buf !== nil) fill_read_buffer(buf, '')`
        raise ::EOFError, 'end of file reached'
      end
    end

    s = @buffer.size
    read_len = `Math.min(length, s - self.pos)`
    return `buf !== nil ? fill_read_buffer(buf, '') : $str('', #{::Encoding::BINARY})` if read_len == 0 # @eof
    res = `length === Infinity ? punned(self.buffer, self.pos, read_len, self.ext_enc) : binary_read(self.buffer, self.pos, read_len, self.ext_enc)`
    @pos = @pos + read_len
    @eof = true if @pos >= s
    `buf !== nil ? fill_read_buffer(buf, res) : res`
  end

  def write_nonblock(string, exception: true)
    # Writes the given string to the stream like #syswrite does; StringIO is
    # never blocked, so the write always completes and #write_nonblock only
    # accepts the exception: option for interface compatibility.
    syswrite(string)
  end

  def syswrite(string)
    # Writes the given string to the underlying buffer string.
    # The stream must be opened for writing. If the argument is not a string,
    # it will be converted to a string using to_s.
    # Returns the number of bytes written.
    `check_writable(self)`
    @pos = @buffer.size if @mode.include?('a')
    string = `$coerce_to_or_raise(string, Opal.String, "to_s")`
    if @ext_enc && string.encoding != @ext_enc && string.encoding != ::Encoding::BINARY
      string = string.encode(@ext_enc)
    end
    string_buffer = ::IO::Buffer.for(string)
    string_buffer_size = string_buffer.size
    max = @pos + string_buffer_size
    @buffer.resize(max) if max > @buffer.size
    @buffer.copy(string_buffer, @pos, string_buffer_size)
    `commit_string(self)`
    @pos += string_buffer_size
    string_buffer_size
  end

  alias tell pos

  def truncate(len)
    # Truncates the buffer string to at most integer bytes.
    # The stream must be opened for writing.
    `check_writable(self)`
    len = `$coerce_to_or_raise(len, Opal.Integer, "to_int")`
    raise(::Errno::EINVAL, 'negative length') if len < 0
    @buffer.resize(len)
    `commit_string(self)`
    0
  end

  alias tty? isatty

  def ungetbyte(b)
    # Pushes back (“unshifts”) an 8-bit byte onto the stream; see Byte IO.
    # A String argument pushes back all of its bytes, growing the string
    # before the position the way #ungetc does; a numeric argument is
    # constrained to its low byte (CRuby's NUM2CHR). (The parameter is not
    # named byte: the compiler escapes that name, hiding it from x-strings.)
    if b.is_a?(::String)
      `unget_bytes(self, b.$bytes())`
      `commit_string(self)`
      @eof = false
      return nil
    end
    return nil if b.nil?
    if b.is_a?(::Numeric)
      return nil if b < 0
      b = b & 0xff
    end
    @pos = @pos > 0 ? @pos - 1 : @pos
    @buffer.set_byte(@pos, b)
    `commit_string(self)`
    nil
  end

  def ungetc(c)
    # Pushes back (“unshifts”) a character or integer onto the stream;
    # see Character IO.
    `check_readable(self)`
    str = `$coerce_to_or_raise(c, Opal.String, "to_str")`
    `unget_bytes(self, str.$bytes())`
    `commit_string(self)`
    @eof = false
    nil
  end

  def write(*strings)
    # Writes each of the given objects to self, which must be opened for writing (see Access Modes);
    # returns the total number bytes written; each of objects that is not a string is converted via method to_s.
    `check_writable(self)`
    total_wsize = 0
    strings.each do |str|
      next if str.nil?
      total_wsize += syswrite(str)
    end
    total_wsize
  end
end
