# backtick_javascript: true

class ::NilClass
  def __marshal__(buffer)
    buffer.append('0')
  end
end

class ::Boolean
  def __marshal__(buffer)
    if `self == true`
      buffer.append('T')
    else
      buffer.append('F')
    end
  end
end

class ::Integer
  def __marshal__(buffer)
    if self >= -0x40000000 && self < 0x40000000
      buffer.append('i')
      buffer.write_fixnum(self)
    else
      buffer.append('l')
      buffer.write_bignum(self)
    end
  end
end

class ::Float
  def __marshal__(buffer)
    buffer.save_link(self)
    buffer.append('f')
    buffer.write_float(self)
  end
end

class ::String
  def __marshal__(buffer)
    buffer.save_link(self)
    # CRuby precedes any String whose encoding is neither ASCII-8BIT nor
    # dummy with TYPE_IVAR ('I') and follows the body with an ivar section
    # holding the synthetic ivar first: the symbol E answering F (US-ASCII)
    # or T (UTF-8), or the symbol encoding answering the encoding name
    # (w_encoding), merged with any real ivars under one count.
    enc_ivar = buffer.dump_encoding_ivar?(self)
    ivars = instance_variables
    buffer.append('I') if enc_ivar || !ivars.empty?
    buffer.write_extends(self)
    buffer.write_user_class(::String, self)
    buffer.append('"')
    buffer.write_string(self)
    if enc_ivar || !ivars.empty?
      buffer.write_fixnum(ivars.length + (enc_ivar ? 1 : 0))
      buffer.write_encoding_ivar(self) if enc_ivar
      ivars.each do |ivar_name|
        buffer.append_symbol(ivar_name)
        buffer.write(instance_variable_get(ivar_name))
      end
    end
  end
end

class ::Array
  def __marshal__(buffer)
    buffer.save_link(self)
    buffer.write_ivars_prefix(self)
    buffer.write_extends(self)
    buffer.write_user_class(::Array, self)
    buffer.append('[')
    buffer.write_array(self)
    buffer.write_ivars_suffix(self)
  end
end

class ::Hash
  def __marshal__(buffer)
    if default_proc
      ::Kernel.raise ::TypeError, "can't dump hash with default proc"
    end

    buffer.save_link(self)
    buffer.write_ivars_prefix(self)
    buffer.write_extends(self)
    buffer.write_user_class(Hash, self)
    # CRuby marks a compare_by_identity Hash with C:\tHash: the marker both
    # tells the loader to re-apply compare_by_identity and interns "Hash"
    # into the symbol link table
    if compare_by_identity?
      buffer.append('C')
      buffer.append_symbol('Hash')
    end
    if default
      buffer.append('}')
      buffer.write_hash(self)
      buffer.write(default)
    else
      buffer.append('{')
      buffer.write_hash(self)
    end
    buffer.write_ivars_suffix(self)
  end
end

class ::Regexp
  def __marshal__(buffer)
    buffer.save_link(self)
    buffer.write_ivars_prefix(self)
    buffer.write_extends(self)
    buffer.write_user_class(::Regexp, self)
    buffer.append('/')
    buffer.write_regexp(self)
    buffer.write_ivars_suffix(self)
  end
end

class ::Proc
  def __marshal__(buffer)
    ::Kernel.raise ::TypeError, "no _dump_data is defined for class #{self.class}"
  end
end

class ::Method
  def __marshal__(buffer)
    ::Kernel.raise ::TypeError, "no _dump_data is defined for class #{self.class}"
  end
end

class ::MatchData
  def __marshal__(buffer)
    ::Kernel.raise ::TypeError, "no _dump_data is defined for class #{self.class}"
  end
end

class ::Module
  def __marshal__(buffer)
    unless `Opal.has_permanent_name && Opal.has_permanent_name(self)`
      ::Kernel.raise ::TypeError, "can't dump anonymous module #{inspect}"
    end

    buffer.save_link(self)
    buffer.append('m')
    buffer.write_module(self)
  end
end

class ::Class
  def __marshal__(buffer)
    unless `Opal.has_permanent_name && Opal.has_permanent_name(self)`
      ::Kernel.raise ::TypeError, "can't dump anonymous class #{inspect}"
    end

    if singleton_class?
      ::Kernel.raise ::TypeError, "singleton class can't be dumped"
    end

    buffer.save_link(self)
    buffer.append('c')
    buffer.write_class(self)
  end
end

class ::BasicObject
  def __marshal__(buffer)
    buffer.save_link(self)
    buffer.write_extends(self)
    buffer.append('o')
    buffer.write_object(self)
  end
end

class ::Range
  def __marshal__(buffer)
    buffer.save_link(self)
    buffer.write_extends(self)
    buffer.append('o')
    buffer.append_symbol(buffer.class_symbol(self.class))
    buffer.write_fixnum(3)
    buffer.append_symbol('excl')
    buffer.write(exclude_end?)
    buffer.append_symbol('begin')
    buffer.write(self.begin)
    buffer.append_symbol('end')
    buffer.write(self.end)
  end
end

class ::Struct
  def __marshal__(buffer)
    buffer.save_link(self)
    buffer.write_ivars_prefix(self)
    buffer.write_extends(self)
    buffer.append('S')
    buffer.append_symbol(buffer.class_symbol(self.class))
    buffer.write_fixnum(length)
    each_pair do |attr_name, value|
      buffer.append_symbol(attr_name)
      buffer.write(value)
    end
    buffer.write_ivars_suffix(self)
  end
end

module ::Marshal
  class self::WriteBuffer
    attr_reader :buffer

    def initialize(object, limit = nil)
      @object = object
      @limit = limit
      @depth = 0
      @buffer = ''
      @cache = []
      @symbol_cache = []
      @extends = ::Hash.new { |h, k| h[k] = [] }
      append(version)
    end

    def write(object = @object)
      # CRuby's maxdepth guard (w_object): the depth counts the nested
      # write chain and raises past the limit; a nil or negative limit
      # never binds
      if @limit.nil? || @limit < 0
        write_entry(object)
      else
        @depth += 1
        raise ::ArgumentError, 'exceed depth limit' if @depth > @limit
        begin
          write_entry(object)
        ensure
          @depth -= 1
        end
      end

      `Opal.str(#{@buffer}, "BINARY")`
    end

    def write_entry(object)
      if idx = @cache.index(object.object_id)
        write_object_link(idx)
      elsif object.respond_to?(:marshal_dump, true)
        write_usr_marshal(object)
      elsif object.respond_to?(:_dump, true)
        write_userdef(object)
      else
        case object
        when nil, true, false, ::Proc, ::Method, ::MatchData, ::Range, ::Struct,
             ::Data, ::Array, ::Class, ::Module, ::Hash, ::Regexp
          object.__marshal__(self)
        when ::Integer
          ::Integer.instance_method(:__marshal__).bind(object).call(self)
        when ::Float
          ::Float.instance_method(:__marshal__).bind(object).call(self)
        when ::String
          ::String.instance_method(:__marshal__).bind(object).call(self)
        else
          ::BasicObject.instance_method(:__marshal__).bind(object).call(self)
        end
      end

      `Opal.str(#{@buffer}, "BINARY")`
    end

    def write_fixnum(n)
      %x{
        var s;

        if (n == 0) {
          s = String.fromCharCode(n);
        } else if (n > 0 && n < 123) {
          s = String.fromCharCode(n + 5);
        } else if (n < 0 && n > -124) {
          s = String.fromCharCode(256 + n - 5);
        } else {
          s = "";
          var cnt = 0;
          for (var i = 0; i < 4; i++) {
            var b = n & 255;
            s += String.fromCharCode(b);
            n >>= 8
            cnt += 1;
            if (n === 0 || n === -1) {
              break;
            }
          }
          var l_byte;
          if (n < 0) {
            l_byte = 256 - cnt;
          } else {
            l_byte = cnt;
          }
          s = String.fromCharCode(l_byte) + s;
        }
        #{append(`s`)}
      }
    end

    def write_bignum(n)
      sign = n > 0 ? '+' : '-'
      append(sign)

      num = n > 0 ? n : -n

      arr = []
      while num > 0
        arr << (num & 0xffff)
        num = (num / 0x10000).floor
      end

      write_fixnum(arr.size)

      arr.each do |x|
        append(`String.fromCharCode(x & 0xff)`)
        append(`String.fromCharCode(#{(x / 0x100).floor})`)
      end
    end

    def write_string(s)
      write_fixnum(s.length)
      append(s)
    end

    # whether a String dumps through the TYPE_IVAR form because of its
    # encoding (CRuby's w_encoding; ASCII-8BIT and dummy encodings never
    # carry one)
    def dump_encoding_ivar?(object)
      enc = object.encoding
      !enc.nil? && !enc.dummy? && enc != ::Encoding::ASCII_8BIT
    end

    # the synthetic encoding ivar CRuby's w_encoding writes into a
    # String's ivar section (the count belongs to the section, not here)
    def write_encoding_ivar(object)
      enc = object.encoding
      if enc == ::Encoding::US_ASCII || enc == ::Encoding::UTF_8
        append_symbol('E')
        append(enc == ::Encoding::US_ASCII ? 'F' : 'T')
      else
        append_symbol('encoding')
        # the name is an ivar VALUE object, so it carries its own
        # TYPE_STRING byte before write_string's length (w_encoding)
        append('"')
        write_string(enc.name)
      end
    end

    def append_symbol(sym)
      # structural names (class names, ivar names, member names) intern into
      # the symbol link table, a repeat is written as ';' + its index; data
      # Symbols go through write (a String in Opal, Symbol and String are one
      # class) and never reach here
      idx = @symbol_cache.index(sym)
      unless idx.nil?
        append(';')
        write_fixnum(idx)
        return
      end
      @symbol_cache.push(sym)
      append(':')
      write_fixnum(sym.length)
      append(sym)
    end

    def write_array(a)
      write_fixnum(a.length)
      a.each do |item|
        write(item)
      end
    end

    def write_hash(h)
      write_fixnum(h.length)
      h.each do |key, value|
        write(key)
        write(value)
      end
    end

    def write_object(obj)
      singleton = obj.singleton_class
      unless singleton.instance_methods(false).empty? && singleton.instance_variables.empty?
        ::Kernel.raise ::TypeError, 'singleton can\'t be dumped'
      end
      append_symbol(class_symbol(obj.class))
      write_ivars_suffix(obj, true)
    end

    # the class name a stream carries: CRuby refuses to dump anything
    # anchored at an anonymous class ("can't dump anonymous class
    # #<Class:0x...>" / "...#<Module:0x...>" for an anonymous extension)
    def class_symbol(klass)
      unless `Opal.has_permanent_name && Opal.has_permanent_name(klass)`
        ::Kernel.raise ::TypeError, "can't dump anonymous class #{klass.inspect}"
      end
      canonical_name(klass)
    end

    def write_class(klass)
      write_string(canonical_name(klass))
    end

    def write_module(mod)
      write_string(canonical_name(mod))
    end

    def write_regexp(regexp)
      write_string(regexp.to_s)
      append(`String.fromCharCode(#{regexp.options})`)
    end

    def write_float(f)
      if f.equal?(::Float::INFINITY)
        write_string('inf')
      elsif f.equal?(-::Float::INFINITY)
        write_string('-inf')
      elsif f.equal?(::Float::NAN)
        write_string('nan')
      else
        # CRuby's rb_float_to_str is the shortest round-trip form, which
        # is JavaScript's own rendering (1e-5, 98743561239011); only the
        # sign of -0.0 differs, since JS String(-0) drops it
        write_string(`Object.is(#{f}, -0) ? '-0' : String(#{f})`)
      end
    end

    def write_ivars_suffix(object, force = false)
      if object.instance_variables.empty? && !force
        return
      end

      write_fixnum(object.instance_variables.length)
      object.instance_variables.each do |ivar_name|
        append_symbol(ivar_name)
        write(object.instance_variable_get(ivar_name))
      end
    end

    def write_extends(object)
      singleton_mods = object.singleton_class.ancestors.reject { |mod| mod.is_a?(Class) }
      class_mods = object.class.ancestors.reject { |mod| mod.is_a?(Class) }
      own_mods = singleton_mods - class_mods
      unless own_mods.empty?
        own_mods.each do |mod|
          append('e')
          append_symbol(class_symbol(mod))
        end
      end
    end

    def write_user_class(klass, object)
      unless object.class.equal?(klass)
        append('C')
        append_symbol(class_symbol(object.class))
      end
    end

    # the constant path the marshal format names the class by: the real
    # constant name, ignoring a `def self.name` override
    def canonical_name(klass)
      ::Module.instance_method(:name).bind_call(klass)
    end

    def write_object_link(idx)
      append('@')
      write_fixnum(idx)
    end

    def save_link(object)
      @cache << object.object_id
    end

    def write_usr_marshal(object)
      klass = object.class
      unless `Opal.has_permanent_name && Opal.has_permanent_name(klass)`
        ::Kernel.raise ::TypeError, "can't dump anonymous class #{klass.inspect}"
      end
      # the object itself joins the link table before its payload, so
      # payload values can link back to it
      save_link(object)
      value = object.marshal_dump
      append('U')
      append_symbol(canonical_name(klass))
      write(value)
    end

    def write_userdef(object)
      value = object.send(:_dump, 0)

      unless value.is_a?(::String)
        ::Kernel.raise ::TypeError, '_dump() must return string'
      end

      klass = object.class
      unless `Opal.has_permanent_name && Opal.has_permanent_name(klass)`
        ::Kernel.raise ::TypeError, "can't dump anonymous class #{klass.inspect}"
      end

      write_ivars_prefix(value)
      append('u')
      append_symbol(canonical_name(klass))
      write_string(value)
      write_ivars_suffix(value)
      # the ivar objects of the dumped string precede the object itself
      save_link(object)
    end

    def write_ivars_prefix(object)
      unless object.instance_variables.empty?
        append('I')
      end
    end

    def append(s)
      `#{@buffer} += #{s}`
    end

    def version
      `String.fromCharCode(#{MAJOR_VERSION}, #{MINOR_VERSION})`
    end
  end
end
