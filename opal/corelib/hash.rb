# helpers: yield1, hash_clone, hash_delete, hash_get, hash_put, deny_frozen_access, freeze, opal32_init, opal32_add, hash_ids, cyclic_hash, coerce_to_or_nil, coerce_to_or_raise, send
# backtick_javascript: true
# use_strict: true

require 'corelib/enumerable'

# ---
# Internal properties:
#
# - $$keys     [Map<key-array>] optional Map of key arrays, used when objects are used as keys
# - $$proc        [Proc,null,nil] the default proc used for missing keys
# - key-array   [JS::Map] an element of a array that holds objects used as keys, `{ key_hash => [objects...] }`
class ::Hash < `Map`
  include ::Enumerable

  # Mark all hash instances as valid hashes (used to check keyword args, etc)
  `self.$$prototype.$$is_hash = true`

  `var $equal_pairs = []`

  def self.[](*argv)
    %x{
      let hash, argc = argv.length, arg, i;

      if (argc === 1) {
        hash = $coerce_to_or_nil(argv[0], Opal.Hash, "to_hash");
        if (hash !== nil) {
          return #{allocate.merge!(`hash`)};
        }

        argv = $coerce_to_or_nil(argv[0], Opal.Array, "to_ary");
        if (argv === nil) {
          #{::Kernel.raise ::ArgumentError, 'odd number of arguments for Hash'};
        }

        argc = argv.length;
        hash = #{allocate};

        // element TypeError/ArgumentError messages name the element's
        // class; Opal primitives answer no #class from a raw JS site,
        // and Symbol == String means a Symbol names as String (the
        // "elements that are not arrays" example stays filtered for it)
        let elem_name = function (v) {
          if (v === nil) return 'nil';
          if (typeof v === 'number' || typeof v === 'bigint') return 'Integer';
          if (typeof v === 'boolean') return v ? 'TrueClass' : 'FalseClass';
          if (typeof v === 'string' || v.$$is_string) return 'String';
          return v.$$class ? v.$$class.$to_s() : typeof v;
        };

        for (i = 0; i < argc; i++) {
          arg = argv[i];
          if (!arg.$$is_array)
            #{
              ::Kernel.raise ::ArgumentError,
              "wrong element type #{`elem_name(arg)`} at #{`i`} (expected array)"
            };
          if (arg.length === 1) {
            hash.$store(arg[0], nil);
          } else if (arg.length === 2) {
            hash.$store(arg[0], arg[1]);
          } else {
            #{::Kernel.raise ::ArgumentError, "invalid number of elements (#{`arg.length`} for 1..2)"};
          }
        }

        return hash;
      }

      if (argc % 2 !== 0) {
        #{::Kernel.raise ::ArgumentError, 'odd number of arguments for Hash'}
      }

      hash = #{allocate};

      for (i = 0; i < argc; i += 2) {
        hash.$store(argv[i], argv[i + 1]);
      }

      return hash;
    }
  end

  def self.allocate
    %x{
      let hash = new self.$$constructor();

      hash.$$none = nil;
      hash.$$proc = nil;

      return hash;
    }
  end

  # Opal has no hashes flagged as keywords (see Module#ruby2_keywords).
  def self.ruby2_keywords_hash?(hash)
    %x{
      if (!hash.$$is_hash) {
        #{::Kernel.raise ::TypeError, "wrong argument type #{hash.nil? ? 'nil' : hash.class} (expected Hash)"}
      }
      return !!hash.$$is_kwargs;
    }
  end

  # A copy of the hash (as a hash flagged as keywords); CRuby's copy keeps
  # the class, the ivars, the default value/proc and the identity flag.
  def self.ruby2_keywords_hash(hash)
    %x{
      if (!hash.$$is_hash) {
        #{::Kernel.raise ::TypeError, "wrong argument type #{hash.nil? ? 'nil' : hash.class} (expected Hash)"}
      }
      return Opal.ruby2_keywords_copy(hash);
    }
  end

  def self.try_convert(obj)
    `$coerce_to_or_nil(obj, Opal.Hash, "to_hash")`
  end

  def initialize(defaults = undefined, capacity = undefined, &block)
    %x{
      $deny_frozen_access(self);

      // Opal hands trailing kwargs (Hash.new(capacity: 42)) in as the
      // positional trailing hash, indistinguishable from a literal
      // default hash (Hash.new({foo: 1}) - CRuby 3.4+ keeps that as the
      // default). A hash whose only key is capacity: is the keyword
      // form; any other hash stays the default value, so CRuby's
      // "unknown keyword:" raises for kwargs stay unmatchable (filtered
      // as the hash/kwargs model gap).
      function $hash_only_capacity(h) {
        return h != null && h.$$is_hash && h['$size']() === 1 && h['$key?']('capacity');
      }
      if ($hash_only_capacity(defaults)) defaults = undefined;
      if (capacity !== undefined && capacity !== null) {
        if ($hash_only_capacity(capacity)) capacity = undefined;
        else if (capacity.$$is_hash)
          #{::Kernel.raise ::ArgumentError, 'unknown keyword'};
        else
          #{::Kernel.raise ::ArgumentError, 'wrong number of arguments (given 2, given 1)'};
      }

      if (defaults !== undefined && block !== nil) {
        #{::Kernel.raise ::ArgumentError, 'wrong number of arguments (1 for 0)'}
      }
      self.$$none = (defaults === undefined ? nil : defaults);
      self.$$proc = block;

      return self;
    }
  end

  def ==(other)
    %x{
      if (self === other) {
        return true;
      }

      if (!other.$$is_hash) {
        return false;
      }

      if (self.size !== other.size) {
        return false;
      }

      // a compare_by_identity hash never equals a plain one, in either
      // direction - CRuby's flag check in rb_hash_equal - except that two
      // empty hashes are equal regardless of the flag
      if (self.size !== 0 && !!self.$$by_identity !== !!other.$$by_identity) {
        return false;
      }

      // cycle guard: a pair already being compared is equal to itself
      for (let i = 0; i < $equal_pairs.length; i += 2) {
        if ($equal_pairs[i] === self && $equal_pairs[i + 1] === other) {
          return true;
        }
      }

      $equal_pairs.push(self, other);
      try {
        let other_value;
        for (let entry of self) {
          other_value = $hash_get(other, entry[0]);
          if (other_value === undefined || !entry[1]['$eql?'](other_value)) {
            return false;
          }
        }
        return true;
      } finally {
        $equal_pairs.pop();
        $equal_pairs.pop();
      }
    }
  end

  def >=(other)
    other = `$coerce_to_or_raise(#{other}, Opal.Hash, "to_hash")`

    %x{
      if (self.size < other.size) {
        return false;
      }
    }

    result = true

    other.each do |other_key, other_val| # rubocop:disable Style/HashEachMethods
      val = fetch(other_key, `null`)

      %x{
        if (val == null || val !== other_val) {
          result = false;
          return;
        }
      }
    end

    result
  end

  def >(other)
    other = `$coerce_to_or_raise(#{other}, Opal.Hash, "to_hash")`

    %x{
      if (self.size <= other.size) {
        return false;
      }
    }

    self >= other
  end

  def <(other)
    other = `$coerce_to_or_raise(#{other}, Opal.Hash, "to_hash")`
    other > self
  end

  def <=(other)
    other = `$coerce_to_or_raise(#{other}, Opal.Hash, "to_hash")`
    other >= self
  end

  def [](key)
    %x{
      let value = $hash_get(self, key);

      if (value !== undefined) {
        return value;
      }

      return self.$default(key);
    }
  end

  def []=(key, value)
    %x{
      $deny_frozen_access(self);

      $hash_put(self, key, value);
      return value;
    }
  end

  def assoc(object)
    %x{
      for (let entry of self) {
        if (#{`entry[0]` == object}) {
          return [entry[0], entry[1]];
        }
      }
      return nil;
    }
  end

  def clear
    %x{
      $deny_frozen_access(self);

      self.clear();
      if (self.$$keys)
        self.$$keys.clear();

      return self;
    }
  end

  def clone
    %x{
      let hash = self.$class().$new();
      $hash_clone(self, hash);
      return self["$frozen?"]() ? hash.$freeze() : hash;
    }
  end

  def compact
    %x{
      let hash = new Map();

      // (CRuby's compact carries the default value, the default_proc and
      // the compare_by_identity flag over to the new hash)
      hash.$$none = self.$$none;
      hash.$$proc = self.$$proc;
      if (self.$$by_identity === true)
        hash.$$by_identity = true;

      for (let entry of self) {
        if (entry[1] !== nil && entry[1] != null)
          $hash_put(hash, entry[0], entry[1]);
      }

      return hash;
    }
  end

  def compact!
    %x{
      $deny_frozen_access(self);

      let result = nil;

      for (let entry of self) {
        if (entry[1] === nil || entry[1] == null) {
          $hash_delete(self, entry[0]);
          result = self;
        }
      }

      return result;
    }
  end

  def compare_by_identity
    %x{
      $deny_frozen_access(self);

      if (!self.$$by_identity) {
        self.$$by_identity = true;

        if (self.size !== 0)
          Opal.hash_rehash(self);
      }

      return self;
    }
  end

  def compare_by_identity?
    `self.$$by_identity === true`
  end

  def default(key = undefined)
    %x{
      if (key !== undefined && self.$$proc !== nil && self.$$proc !== undefined) {
        return self.$$proc.$call(self, key);
      }
      if (self.$$none === undefined) {
        return nil;
      }
      return self.$$none;
    }
  end

  def default=(object)
    %x{
      $deny_frozen_access(self);

      self.$$proc = nil;
      self.$$none = object;

      return object;
    }
  end

  def default_proc
    %x{
      if (self.$$proc !== undefined) {
        return self.$$proc;
      }
      return nil;
    }
  end

  def default_proc=(default_proc)
    %x{
      $deny_frozen_access(self);

      let proc = default_proc;

      if (proc !== nil) {
        proc = $coerce_to_or_raise(proc, #{::Proc}, "to_proc");

        if (#{`proc`.lambda?} && Math.abs(#{`proc`.arity}) !== 2) {
          #{::Kernel.raise ::TypeError, 'default_proc takes two arguments'};
        }
      }

      self.$$none = nil;
      self.$$proc = proc;

      return default_proc;
    }
  end

  def delete(key, &block)
    %x{
      $deny_frozen_access(self);
      let value = $hash_delete(self, key);

      if (value !== undefined) {
        return value;
      }

      if (block !== nil) {
        return #{yield key};
      }

      return nil;
    }
  end

  def delete_if(&block)
    return enum_for(:delete_if) { size } unless block

    %x{
      $deny_frozen_access(self);

      for (let entry of self) {
        let obj = block(entry[0], entry[1]);

        if (obj !== false && obj !== nil) {
          $hash_delete(self, entry[0]);
        }
      }

      return self;
    }
  end

  def dig(key, *keys)
    item = self[key]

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

  def dup
    `$hash_clone(self, self.$class().$new())`
  end

  def each(&block)
    return enum_for(:each) { size } unless block

    %x{
      // A block with two parameters gets the key and the value directly, which
      // is what Opal.yield1 would end up doing with the pair array anyway.
      const pair = block.length === 2 && block.$$direct === true;
      for (let entry of self) {
        pair ? block(entry[0], entry[1]) : $yield1(block, [entry[0], entry[1]]);
      }
      return self;
    }
  end

  def each_key(&block)
    return enum_for(:each_key) { size } unless block

    %x{
      for (let entry of self) {
        block(entry[0]);
      }
      return self;
    }
  end

  def each_value(&block)
    return enum_for(:each_value) { size } unless block

    %x{
      for (let entry of self) {
        block(entry[1]);
      }
      return self;
    }
  end

  def empty?
    `self.size === 0`
  end

  def except(*keys)
    %x{
      // MRI always returns a plain Hash without a default or default proc
      // (but CRuby does carry the compare_by_identity flag over)
      let hash = new Map(), i;
      if (self.$$by_identity === true) hash.$$by_identity = true;

      for (let entry of self) {
        $hash_put(hash, entry[0], entry[1]);
      }

      for (i = 0; i < keys.length; i++) {
        $hash_delete(hash, keys[i]);
      }

      return hash;
    }
  end

  def except!(*keys)
    %x{
      for (let i = 0; i < keys.length; i++) self.$delete(keys[i]);
      return self;
    }
  end

  def fetch(key, defaults = undefined, &block)
    # CRuby warns before the lookup when both the default and a block are
    # given - the block supersedes the default (as Env#fetch does).
    warn('block supersedes default value argument') if `defaults !== undefined && typeof defaults !== "undefined"` && block_given?
    %x{
      let value = $hash_get(self, key);

      if (value !== undefined) {
        return value;
      }

      if (block !== nil) {
        return block(key);
      }

      if (defaults !== undefined) {
        return defaults;
      }
    }

    ::Kernel.raise ::KeyError.new("key not found: #{key.inspect}", key: key, receiver: self)
  end

  def fetch_values(*keys, &block)
    %x{
      const result = [];
      for (let i = 0; i < keys.length; i++) {
        result.push($send(self, 'fetch', [keys[i]], block));
      }
      return result;
    }
  end

  def flatten(level = 1)
    level = `$coerce_to_or_raise(level, Opal.Integer, "to_int")`

    %x{
      let result = [];

      for (let entry of self) {
        let key = entry[0], value = entry[1];
        result.push(key);

        if (value.$$is_array) {
          if (level === 1) {
            result.push(value);
            continue;
          }

          result = result.concat(#{`value`.flatten(`level - 2`)});
          continue;
        }

        result.push(value);
      }

      return result;
    }
  end

  def freeze
    return self if frozen?

    `$freeze(self)`
  end

  def has_key?(key)
    `$hash_get(self, key) !== undefined`
  end

  def has_value?(value)
    %x{
      let val, values = self.values();
      for (val of values) {
        if (#{`val` == value}) {
          return true;
        }
      }
      return false;
    }
  end

  def hash
    %x{
      // the chain of structures being hashed, shared with Array#hash and
      // Struct#hash; $cyclic_hash propagates up: see Array#hash.
      let hash_id = self.$object_id(),
          result = $opal32_init(),
          i, h,
          size = self.size, ary = new Int32Array(size);

      for (i = 0; i < $hash_ids.length; i++) {
        if ($hash_ids[i] === hash_id) return $cyclic_hash;
      }

      result = $opal32_add(result, 0x4);
      result = $opal32_add(result, size);

      try {
        $hash_ids.push(hash_id);
        i = 0;

        for (let entry of self) {
          // same chain as [0x70414952, key, value].$hash(), without the array
          let pair = $opal32_init();
          pair = $opal32_add(pair, 0xA);
          pair = $opal32_add(pair, 3);
          pair = $opal32_add(pair, 0x70414952);
          h = entry[0].$hash();
          if (h === $cyclic_hash) return $cyclic_hash;
          pair = $opal32_add(pair, h);
          h = entry[1].$hash();
          if (h === $cyclic_hash) return $cyclic_hash;
          pair = $opal32_add(pair, h);
          ary[i] = pair;
          i++;
        }

        ary = ary.sort();

        for (i = 0; i < ary.length; i++) {
          result = $opal32_add(result, ary[i]);
        }

        return result;
      } finally {
        $hash_ids.pop();
      }
    }
  end

  def index(object)
    %x{
      for (let entry of self) {
        if (#{`entry[1]` == object}) {
          return entry[0];
        }
      }
      return nil;
    }
  end

  def indexes(*args)
    %x{
      let result = [];

      for (let i = 0, length = args.length, key, value; i < length; i++) {
        key = args[i];
        value = $hash_get(self, key);

        if (value === undefined) {
          result.push(#{default});
          continue;
        }

        result.push(value);
      }

      return result;
    }
  end

  `var inspect_ids`

  def inspect
    %x{
      var top = (inspect_ids === undefined),
          result = [];
    }

    begin
      %x{
        if (top) {
          inspect_ids = new Set();
        }

        if (inspect_ids.has(self)) {
          return '{...}';
        }

        inspect_ids.add(self);

        for (let entry of self) {
          let value = #{Opal.inspect(`entry[1]`)},
              key = #{Opal.inspect(`entry[0]`)};

          // CRuby 3.4+ puts spaces around the arrow (symbol keys gain the
          // `key:` form, which Opal cannot answer: Symbol is String, so a
          // symbol key IS its string spelling)
          result.push(key + ' => ' + value);
        }

        return '{' + result.join(', ') + '}';
      }
      nil
    ensure
      `if (top) inspect_ids = undefined`
    end
  end

  def invert
    %x{
      let hash = new Map();

      for (let entry of self) {
        $hash_put(hash, entry[1], entry[0]);
      }

      return hash;
    }
  end

  def keep_if(&block)
    return enum_for(:keep_if) { size } unless block

    %x{
      $deny_frozen_access(self);

      for (let entry of self) {
        let obj = block(entry[0], entry[1]);

        if (obj === false || obj === nil) {
          $hash_delete(self, entry[0]);
        }
      }

      return self;
    }
  end

  def keys
    `Array.from(self.keys())`
  end

  def length
    `self.size`
  end

  def merge(*others, &block)
    %x{
      return $send(self.$dup(), 'merge!', others, block)
    }
  end

  def merge!(*others, &block)
    %x{
      $deny_frozen_access(self);

      let i, j, other, entry;
      for (i = 0; i < others.length; ++i) {
        other = $coerce_to_or_raise(others[i], Opal.Hash, "to_hash");

        if (block === nil) {
          for (entry of other) {
            $hash_put(self, entry[0], entry[1]);
          }
        } else {
          for (entry of other) {
            let val = $hash_get(self, entry[0]);

            if (val === undefined) {
              $hash_put(self, entry[0], entry[1]);
            } else {
              $hash_put(self, entry[0], block(entry[0], val, entry[1]));
            }
          }
        }
      }

      return self;
    }
  end

  def rassoc(object)
    %x{
      for (let entry of self) {
        if (#{`entry[1]` == object}) {
          return [entry[0], entry[1]];
        }
      }
      return nil;
    }
  end

  def rehash
    %x{
      $deny_frozen_access(self);
      return Opal.hash_rehash(self);
    }
  end

  def reject(&block)
    return enum_for(:reject) { size } unless block

    %x{
      let hash = new Map();
      if (self.$$by_identity === true) hash.$$by_identity = true;

      for (let entry of self) {
        let obj = block(entry[0], entry[1]);

        if (obj === false || obj === nil) {
          $hash_put(hash, entry[0], entry[1]);
        }
      }

      return hash;
    }
  end

  def reject!(&block)
    return enum_for(:reject!) { size } unless block

    %x{
      $deny_frozen_access(self);

      let result = nil;

      for (let entry of self) {
        let obj = block(entry[0], entry[1]);

        if (obj !== false && obj !== nil) {
          $hash_delete(self, entry[0]);
          result = self;
        }
      }

      return result;
    }
  end

  def replace(other)
    `$deny_frozen_access(self);`

    other = `$coerce_to_or_raise(#{other}, Opal.Hash, "to_hash")`

    %x{
      self.$clear();

      // CRuby's replace transfers the argument's compare_by_identity flag
      // (and drops self's own); set it before the puts so the keys get
      // bucketed in the right model
      self.$$by_identity = (other.$$by_identity === true);

      for (let entry of other) {
        $hash_put(self, entry[0], entry[1]);
      }
    }

    if other.default_proc
      self.default_proc = other.default_proc
    else
      self.default = other.default
    end

    self
  end

  def select(&block)
    return enum_for(:select) { size } unless block

    %x{
      let hash = new Map();
      if (self.$$by_identity === true) hash.$$by_identity = true;

      for (let entry of self) {
        let obj = block(entry[0], entry[1]);

        if (obj !== false && obj !== nil) {
          $hash_put(hash, entry[0], entry[1]);
        }
      }

      return hash;
    }
  end

  def select!(&block)
    return enum_for(:select!) { size } unless block

    %x{
      $deny_frozen_access(self);

      let result = nil;

      for (let entry of self) {
        let obj = block(entry[0], entry[1]);

        if (obj === false || obj === nil) {
          $hash_delete(self, entry[0]);
          result = self;
        }
      }

      return result;
    }
  end

  def shift
    %x{
      $deny_frozen_access(self);

      let first = self.entries().next();

      if (first.done) {
        return nil;
      }

      let key = first.value[0];

      return [key, $hash_delete(self, key)];
    }
  end

  def slice(*keys)
    %x{
      let result = new Map();
      if (self.$$by_identity === true) result.$$by_identity = true;

      for (let i = 0, length = keys.length; i < length; i++) {
        let key = keys[i], value = $hash_get(self, key);

        if (value !== undefined) {
          $hash_put(result, key, value);
        }
      }

      return result;
    }
  end

  def to_a
    `Array.from(self)`
  end

  def to_h(&block)
    if block
      %x{
        // the block gets the pair's key and value as two arguments (a
        // wrapped pair through Hash#each would show up as [[k, v]] to an
        // |*args| block); the collected array then runs Array#to_h's
        // element checks, as CRuby's does
        let result = [];
        for (let entry of self)
          result.push(block(entry[0], entry[1]));
        return result.$to_h();
      }
    end

    %x{
      if (self.$$class === Opal.Hash) {
        return self;
      }

      let hash = new Map();

      $hash_clone(self, hash);

      return hash;
    }
  end

  def to_hash
    self
  end

  def to_proc
    ->(key) { self[key] }
  end

  # (the keys_hash argument defaults to undefined, not nil: CRuby
  # distinguishes an omitted mapping from an explicit nil, and
  # transform_keys(nil) is a TypeError "no implicit conversion of nil
  # into Hash")
  def transform_keys(keys_hash = undefined, &block)
    return enum_for(:transform_keys) { size } if !block && `keys_hash === undefined`
    keys_hash = `$coerce_to_or_raise(keys_hash, Opal.Hash, 'to_hash')` if `keys_hash !== undefined`

    %x{
      let result = new Map();

      for (let entry of self) {
        let key = entry[0], value = entry[1], new_key;
        if (keys_hash !== nil && keys_hash !== undefined)
          new_key = $hash_get(keys_hash, key);
        if (new_key === undefined && block !== nil && block !== undefined)
          new_key = block(key);
        if (new_key === undefined)
          new_key = key // key not modified
        $hash_put(result, new_key, value);
      }

      return result;
    }
  end

  def transform_keys!(keys_hash = undefined, &block)
    return enum_for(:transform_keys!) { size } if !block && `keys_hash === undefined`
    keys_hash = `$coerce_to_or_raise(keys_hash, Opal.Hash, 'to_hash')` if `keys_hash !== undefined`

    %x{
      $deny_frozen_access(self);

      let modified_keys = new Map();

      // transform_keys! inserts new keys, so iterate over a snapshot: live
      // Map iteration would visit the re-added keys again.
      for (let entry of Array.from(self)) {
        let new_key;
        let key = entry[0], value = entry[1];
        if (keys_hash !== nil && keys_hash !== undefined)
          new_key = $hash_get(keys_hash, key);
        if (new_key === undefined && block !== nil && block !== undefined)
          new_key = block(key);
        if (new_key === undefined)
          continue; // key not modified
        if (!$hash_get(modified_keys, key))
          $hash_delete(self, key);
        $hash_put(self, new_key, value);
        $hash_put(modified_keys, new_key, true);
      }

      return self;
    }
  end

  def transform_values(&block)
    return enum_for(:transform_values) { size } unless block

    %x{
      let result = new Map();
      if (self.$$by_identity === true) result.$$by_identity = true;

      for (let entry of self)
        $hash_put(result, entry[0], block(entry[1]));

      return result;
    }
  end

  def transform_values!(&block)
    return enum_for(:transform_values!) { size } unless block

    %x{
      $deny_frozen_access(self);

      for (let entry of self) {
        self.set(entry[0], block(entry[1]));
      }

      return self;
    }
  end

  def values
    `Array.from(self.values())`
  end

  alias each_pair each
  alias eql? ==
  alias filter select
  alias filter! select!
  alias include? has_key?
  alias indices indexes
  alias key index
  alias key? has_key?
  alias member? has_key?
  alias size length
  alias store []=
  alias to_s inspect
  alias update merge!
  alias value? has_value?
  alias values_at indexes
end
