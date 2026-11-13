# backtick_javascript: true
# helpers: coerce_to_or_raise, yield1, hash_ids, cyclic_hash, deny_frozen_access, hash_put

require 'corelib/enumerable'

class ::Struct
  include ::Enumerable

  def self.new(*args, keyword_init: nil, **rest, &block)
    # CRuby keeps keyword_init: as the only keyword Struct.new accepts and
    # routes a positional trailing Hash to the members (where the to_str
    # coercion fails); Opal folds both spellings into the kwargs bucket,
    # so anything that is not keyword_init: becomes a trailing member.
    args.push(rest) if rest.any?

    const_name = args.first
    unless const_name.nil?
      if const_name.class == ::String && const_name[0].downcase == const_name[0]
        # Fast track so that we skip needlessly going thru exceptions
        # in most cases. Only an uppercase LETTER starts a constant name,
        # so lowercase names and digits/underscores alike stay in args as
        # members.
        const_name = nil
      else
        begin
          const_name = ::Opal.const_name!(const_name)
          args.shift
        rescue ::TypeError, ::NameError
          # not a constant name: it stays in args as a member
          const_name = nil
        end
      end
    else
      # Struct.new(nil, ...) names nothing and nil is no member either
      args.shift
    end

    args.map do |arg|
      `$coerce_to_or_raise(arg, Opal.String, "to_str")`
    end

    klass = ::Class.new(self) do
      args.each { |arg| define_struct_attribute(arg) }

      class << self
        def new(*args, **kwargs)
          instance = allocate
          `#{instance}.$$data = {}`
          instance.initialize(*args, **kwargs)
          instance
        end

        alias_method :[], :new

        # CRuby answers members/keyword_init? on the Struct.new products
        # (and, through the singleton chain, their subclasses), never on
        # Struct itself or on direct subclasses of it, so they live here
        # rather than on the Struct class.
        def members
          `self.$$struct_members`
        end

        def keyword_init?
          `self.$$keyword_init`
        end
      end
    end

    klass.module_eval(&block) if block

    # a memberless product still carries an (empty) member list
    `if (!klass.$$struct_members) { klass.$$struct_members = []; }`

    # keyword_init? answers nil for an unspecified keyword_init:, true for a
    # truthy one, false for false (nil normalizes to the unspecified form)
    `klass.$$keyword_init = #{keyword_init.nil? ? nil : (keyword_init ? true : false)}`

    if const_name
      # the constant lands in the receiver's namespace: Struct.new(:name)
      # defines Struct::Name, a subclass's .new(name) defines it in the
      # subclass (CRuby's Struct.new on subclasses)
      self.const_set(const_name, klass)
    end

    klass
  end

  def self.define_struct_attribute(name)
    if self == ::Struct
      ::Kernel.raise ::ArgumentError, 'you cannot define attributes to the Struct class'
    end

    `if (!self.$$struct_members) { self.$$struct_members = []; }`
    members = `self.$$struct_members`

    # CRuby refuses a repeated member name in one struct class
    if members.include?(name)
      ::Kernel.raise ::ArgumentError, "duplicate member: #{name}"
    end
    members << name

    define_method name do
      `self.$$data[name]`
    end

    define_method "#{name}=" do |value|
      `$deny_frozen_access(self)`
      `self.$$data[name] = value`
    end
  end

  def self.inherited(klass)
    # a subclass of a struct class starts from a copy of the member list
    # (define_struct_attribute on it must not grow the parent's array);
    # Struct itself has none
    %x{
      if (self.$$struct_members) {
        klass.$$struct_members = self.$$struct_members.slice(0);
        klass.$$keyword_init = self.$$keyword_init;
      }
    }
  end

  def initialize(*args, **kwargs)
    members = `self.$$class.$$struct_members || []`

    if `#{self.class}.$$keyword_init`
      if `args.length !== 0`
        if `args.length === 1 && kwargs.size === 0 && args[0] !== undefined && args[0].$$is_hash`
          # the accepted `Klass.new({name: "elefant"})` spelling
          kwargs = args[0]
        else
          ::Kernel.raise ::ArgumentError, "wrong number of arguments (given #{args.length}, expected 0)"
        end
      end

      extra = kwargs.keys - members
      if extra.any?
        ::Kernel.raise ::ArgumentError, "unknown keywords: #{extra.join(', ')}"
      end

      %x{
        for (let i = 0, length = members.length; i < length; i++) {
          self.$$data[members[i]] = kwargs['$[]'](members[i]);
        }
      }
    else
      if `kwargs.size !== 0`
        if `args.length === 0`
          # CRuby 3.4+ initializes a plain struct's members by name when
          # the call passed keyword arguments alone (unknown keys are an
          # error). Opal's argument mechanism cannot tell that call form
          # from a positional trailing Hash (Ruby 4 keeps the Hash in the
          # positional slot), so the hash's keys decide: all of them are
          # member names -> the keyword form, any other key -> the
          # positional form (a Hash value going to a member).
          extra = kwargs.keys - members
          if extra.empty?
            %x{
              for (let i = 0, length = members.length; i < length; i++) {
                self.$$data[members[i]] = kwargs['$[]'](members[i]);
              }
            }

            return
          end
        end

        args.push(kwargs)
      end

      if args.length > members.length
        ::Kernel.raise ::ArgumentError, 'struct size differs'
      end

      %x{
        for (let i = 0, length = members.length; i < length; i++) {
          self.$$data[members[i]] = args[i] === undefined ? nil : args[i];
        }
      }
    end
  end

  def initialize_copy(from)
    %x{
      self.$$data = {}
      var keys = Object.keys(from.$$data), i, max, name;
      for (i = 0, max = keys.length; i < max; i++) {
        name = keys[i];
        self.$$data[name] = from.$$data[name];
      }
    }
  end

  def members
    self.class.members
  end

  def hash
    %x{
      // Struct#hash builds a fresh array on every call, so no array repeats
      // and Array#hash alone cannot see a cycle closed by a Struct: the
      // Struct itself has to join the chain Array#hash and Hash#hash use.
      let i, h, hash_id = self.$object_id();

      for (i = 0; i < $hash_ids.length; i++) {
        if ($hash_ids[i] === hash_id) return $cyclic_hash;
      }

      $hash_ids.push(hash_id);

      try {
        h = [self.$$class, self.$to_a()].$hash();
        return h === $cyclic_hash ? $cyclic_hash : h;
      } finally {
        $hash_ids.pop();
      }
    }
  end

  def [](name)
    if ::Integer === name
      # the members and their count are asked three times over otherwise
      members = `self.$$class.$$struct_members || []`
      size = members.size

      ::Kernel.raise ::IndexError, "offset #{name} too small for struct(size:#{size})" if name < -size
      ::Kernel.raise ::IndexError, "offset #{name} too large for struct(size:#{size})" if name >= size

      name = members[name]
    elsif ::String === name
      %x{
        if(!self.$$data.hasOwnProperty(name)) {
          #{::Kernel.raise ::NameError.new("no member '#{name}' in struct", name)}
        }
      }
    else
      ::Kernel.raise ::TypeError, "no implicit conversion of #{name.class} into Integer"
    end

    name = `$coerce_to_or_raise(name, Opal.String, "to_str")`
    `self.$$data[name]`
  end

  def []=(name, value)
    # CRuby's writers and []= refuse a frozen struct before anything else
    `$deny_frozen_access(self)`
    members = `self.$$class.$$struct_members || []`

    if ::Integer === name
      size = members.size

      ::Kernel.raise ::IndexError, "offset #{name} too small for struct(size:#{size})" if name < -size
      ::Kernel.raise ::IndexError, "offset #{name} too large for struct(size:#{size})" if name >= size

      name = members[name]
    elsif ::String === name
      ::Kernel.raise ::NameError.new("no member '#{name}' in struct", name) unless members.include?(name.to_sym)
    else
      ::Kernel.raise ::TypeError, "no implicit conversion of #{name.class} into Integer"
    end

    name = `$coerce_to_or_raise(name, Opal.String, "to_str")`
    `self.$$data[name] = value`
  end

  def ==(other)
    return false unless other.instance_of?(self.class)

    %x{
      var recursed1 = {}, recursed2 = {};

      function _eqeq(struct, other) {
        var key, a, b;

        recursed1[#{`struct`.__id__}] = true;
        recursed2[#{`other`.__id__}] = true;

        for (key in struct.$$data) {
          a = struct.$$data[key];
          b = other.$$data[key];

          if (#{::Struct === `a`}) {
            if (!recursed1.hasOwnProperty(#{`a`.__id__}) || !recursed2.hasOwnProperty(#{`b`.__id__})) {
              if (!_eqeq(a, b)) {
                return false;
              }
            }
          } else {
            if (!#{`a` == `b`}) {
              return false;
            }
          }
        }

        return true;
      }

      return _eqeq(self, other);
    }
  end

  def eql?(other)
    return false unless other.instance_of?(self.class)

    %x{
      var recursed1 = {}, recursed2 = {};

      function _eqeq(struct, other) {
        var key, a, b;

        recursed1[#{`struct`.__id__}] = true;
        recursed2[#{`other`.__id__}] = true;

        for (key in struct.$$data) {
          a = struct.$$data[key];
          b = other.$$data[key];

          if (#{::Struct === `a`}) {
            if (!recursed1.hasOwnProperty(#{`a`.__id__}) || !recursed2.hasOwnProperty(#{`b`.__id__})) {
              if (!_eqeq(a, b)) {
                return false;
              }
            }
          } else {
            if (!#{`a`.eql?(`b`)}) {
              return false;
            }
          }
        }

        return true;
      }

      return _eqeq(self, other);
    }
  end

  def each(&block)
    return enum_for(:each) { size } unless block_given?

    %x{
      const members = self.$$class.$$struct_members || [];

      for (let i = 0, length = members.length; i < length; i++) {
        $yield1(block, self.$$data[members[i]]);
      }

      return self;
    }
  end

  def each_pair(&block)
    return enum_for(:each_pair) { size } unless block_given?

    %x{
      const members = self.$$class.$$struct_members || [];

      for (let i = 0, length = members.length; i < length; i++) {
        $yield1(block, [members[i], self.$$data[members[i]]]);
      }

      return self;
    }
  end

  def length
    `(self.$$class.$$struct_members || []).length`
  end

  def to_a
    %x{
      const members = self.$$class.$$struct_members || [],
            result = new Array(members.length);

      for (let i = 0, length = members.length; i < length; i++) {
        result[i] = self.$$data[members[i]];
      }

      return result;
    }
  end

  `var inspect_stack = []`

  %x{
    // The "name=value" pieces of Struct#inspect: reading $$data directly
    // avoids a [] call per member, which is most of that method's time.
    function inspect_pairs(struct) {
      const members = struct.$$class.$$struct_members || [],
            out = [];

      for (let i = 0, length = members.length; i < length; i++) {
        out.push(members[i] + '=' + Opal.$inspect(struct.$$data[members[i]]));
      }

      return out;
    }
  }

  def inspect
    result = '#<struct '

    if `inspect_stack`.include? __id__
      result + ':...>'
    else
      `inspect_stack` << __id__
      pushed = true

      # CRuby spells the class name from the class's stored path, never
      # through #name (the specs override it), and answers NULL for names
      # starting with '#' (a struct nested in an anonymous class/module).
      # Opal.Module.$name.call bypasses the method override the same way.
      class_name = `Opal.Module.$name.call(self.$$class)`
      if ::Struct === self && class_name && !class_name.start_with?('#')
        result += "#{class_name} "
      end

      result += `inspect_pairs(self)`.join ', '

      result += '>'

      result
    end
  ensure
    `inspect_stack.pop()` if pushed
  end

  def to_h(&block)
    if block_given?
      # CRuby yields each pair as two arguments (so a |*args| block sees
      # [name, value], not a wrapped array); calling the block with both
      # values gives exactly that, and Array#to_h then builds the hash
      # (its wrong-element/wrong-length errors are the ones CRuby shows).
      %x{
        const members = self.$$class.$$struct_members || [],
              result = new Array(members.length);

        for (let i = 0, length = members.length; i < length; i++) {
          result[i] = block.$call(members[i], self.$$data[members[i]]);
        }

        return result['$to_h']();
      }
    end

    %x{
      const members = self.$$class.$$struct_members || [],
            hash = new Map();

      for (let i = 0, length = members.length; i < length; i++) {
        // member names are plain strings, so this is what $hash_put does for them
        hash.set(members[i], self.$$data[members[i]]);
      }

      return hash;
    }
  end

  def deconstruct_keys(keys)
    return to_h if keys.nil?

    unless keys.is_a?(::Array)
      ::Kernel.raise ::TypeError, "wrong argument type #{keys.class} (expected Array or nil)"
    end

    # CRuby folds the whole walk when more keys than members arrive
    return {} if keys.length > length

    %x{
      // CRuby walks the keys and STOPS at the first member name that is
      // not in the struct or position number that is out of range - it
      // answers the hash accumulated so far. Non number, non name keys go
      // through #to_int (the $coerce_to_or_raise messages are CRuby's).
      var members = self.$$class.$$struct_members || [],
          size = members.length,
          hash = new Map(),
          i, key, idx, name;

      for (i = 0; i < keys.length; i++) {
        key = keys[i];

        if (key.$$is_number) {
          idx = key;
        } else if (key.$$is_string) {
          if (members.indexOf(key) === -1) { break; }
          name = key;
        } else {
          idx = $coerce_to_or_raise(key, Opal.Integer, 'to_int');
        }

        if (idx !== undefined) {
          if (idx >= size || idx < -size) { break; }
          name = members[idx < 0 ? idx + size : idx];
        }

        $hash_put(hash, key, self.$$data[name]);
      }

      return hash;
    }
  end

  def values_at(*args)
    %x{
      // CRuby's struct values_at: bare integers out of range raise,
      // Range elements past the end answer nil (Array's own model), and a
      // negative Range begin that does not fit the struct is a RangeError
      // naming the range.
      var members = self.$$class.$$struct_members || [],
          len = members.length,
          result = [], j, elem, i, start, finish, idx;

      for (j = 0; j < args.length; j++) {
        elem = args[j];

        if (elem.$$is_range) {
          start = elem.begin === nil ? 0 : elem.begin;
          finish = elem.end === nil ? len - 1 : elem.end;

          if (start < 0) {
            start += len;
            if (start < 0) {
              #{::Kernel.raise ::RangeError, "#{`elem`} out of range"}
            }
          }

          if (finish < 0) { finish += len; }
          if (elem.excl && elem.end !== nil) { finish--; }
          if (start > finish) { continue; }

          for (i = start; i <= finish; i++) {
            result.push(i < len ? self.$$data[members[i]] : nil);
          }
        } else if (elem.$$is_number) {
          idx = elem;

          if (idx >= len) {
            #{::Kernel.raise ::IndexError, "offset #{`elem`} too large for struct(size:#{`len`})"}
          }
          if (idx < -len) {
            #{::Kernel.raise ::IndexError, "offset #{`elem`} too small for struct(size:#{`len`})"}
          }
          if (idx < 0) { idx += len; }

          result.push(self.$$data[members[idx]]);
        } else {
          #{::Kernel.raise ::TypeError, "no implicit conversion of #{`elem`.class} into Integer"}
        }
      }

      return result;
    }
  end

  def dig(key, *keys)
    item = if `key.$$is_string && self.$$data.hasOwnProperty(key)`
             `self.$$data[key] || nil`
           elsif `key.$$is_number`
             # CRuby also digs by member position; an index out of range
             # answers nil (no IndexError from dig)
             members = `self.$$class.$$struct_members`
             idx = key
             if members && (idx >= 0 ? idx < members.length : idx >= -members.length)
               idx += members.length if idx < 0
               `self.$$data[members[idx]] || nil`
             end
           end

    %x{
      if (item === nil || keys.length === 0) {
        return item;
      }
    }

    unless item.respond_to?(:dig)
      ::Kernel.raise ::TypeError, "#{item.class} does not have #dig method"
    end

    item.dig(*keys)
  end

  alias size length
  alias to_s inspect
  alias values to_a
end
