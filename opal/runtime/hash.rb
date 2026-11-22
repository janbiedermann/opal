# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: raise, slice, splice, has_own

module ::Opal
  # Hashes
  # ------

  # Experiments have shown, that using new Map([[1,2]]) inline is rather slow
  # compared to using new Map() in combination with .set(1,2), because the former
  # creates a new Array for each pair and then discards it. Using .set though
  # would increase the size of the generated code. So lets use a compromise and
  # use a helper function, which allows the compiler to generate compact code
  # and at the same time provides the performance improvement of using .set
  # with a overall smaller overhead than creating arrays for each pair.
  # For primitive keys:
  def self.hash_new(*args)
    %x{
      let h = new Map();
      for (let i = 0; i < args.length; i += 2) {
        h.set(args[i], args[i + 1]);
      }
      return h;
    }
  end

  # The same as above, except for complex keys:
  def self.hash_new2(*args)
    %x{
      let h = new Map();
      for (let i = 0; i < args.length; i += 2) {
        Opal.hash_put(h, args[i], args[i + 1]);
      }
      return h;
    }
  end

  # Keyword-form call arguments (the compiler's KeywordHashNode sites) build
  # their Hash through the flagged variants, so a def or block declaring
  # `**nil` can tell `m(a: 1)` from the positional `m({a: 1})` and raise
  # CRuby's "no keywords accepted" ArgumentError. The flag never rides on a
  # user-owned Hash (mark_kwargs duplicates first), so a Hash the program
  # passes positionally is never mistaken for keywords.
  def self.hash_new_kw(*args)
    %x{
      var h = Opal.hash_new.apply(null, arguments);
      h.$$is_kwargs = true;
      return h;
    }
  end

  def self.hash_new2_kw(*args)
    %x{
      var h = Opal.hash_new2.apply(null, arguments);
      h.$$is_kwargs = true;
      return h;
    }
  end

  # The **hash (kwsplat) call site: mark the callee's kwargs. to_hash answers
  # the user's own Hash, so the flag goes on a copy - and an already flagged
  # Hash is copied again (CRuby never hands one flagged Hash to two calls).
  def self.mark_kwargs(hash)
    %x{
      if (hash != null && hash.$$is_hash)
        return Opal.ruby2_keywords_copy(hash);
      return hash;
    }
  end

  # ** in a Hash literal or a call argument list: Ruby 3.4 expands any nil
  # value (the **nil marker or a nil-valued expression) to nothing, before
  # the to_hash conversion that every other non-Hash goes through.
  def self.kwsplat(value)
    %x{
      if (value == null || value === Opal.nil) return new Map();
      return Opal.to_hash(value);
    }
  end

  # Copy a flag-marked Hash: the flag never rewrites the caller's own
  # Hash - boundaries (the **kwsplat mark, a marked body's splat,
  # Hash.ruby2_keywords_hash) pass a copy. The copy keeps the class, the
  # instance variables, the default value/proc and the identity flag.
  def self.ruby2_keywords_copy(hash)
    %x{
      var h = hash.$dup();
      h['$copy_instance_variables'](hash);
      h.$$is_kwargs = true;
      return h;
    }
  end

  # Whether a Method/Proc#parameters list is a keyword forwarder: an
  # argument splat, no post-required parameters after it (Opal spells them
  # req too) and no keyword parameters. The -A metadata answers undefined
  # when absent, and then the shape goes unchecked.
  def self.ruby2_keywords_shape(params)
    %x{
      if (params == null) return true;
      var seenRest = false;
      for (var i = 0; i < params.length; i++) {
        var t = params[i][0];
        if (t === 'rest') {
          if (i > 0 && params[i - 1][0] === 'req') return false;
          seenRest = true;
        } else if (t === 'req' || t === 'opt' || t === 'key' || t === 'keyreq' || t === 'keyrest') {
          if (t === 'req' || t === 'opt') {
            // required/optional parameters bound after the splat are the
            // post arguments CRuby refuses the flag for
            if (seenRest) return false;
          } else {
            return false;
          }
        }
      }
      return seenRest;
    }
  end

  # A *splat call argument list (the compiler emits this for SplatNode):
  # CRuby copies a flagged trailing Hash as it leaves one call through the
  # splat and UNFLAGS the copy: the flag marks "came from a kwargs call
  # site", and it does not survive a delegation through an unmarked *args.
  # The caller's own flagged Hash is never rewritten.
  def self.to_a_r2k(value)
    %x{
      var arr = Opal.to_a(value);
      if (arr != null) {
        var last = arr[arr.length - 1];
        if (last != null && last.$$is_hash && last.$$is_kwargs)
          arr[arr.length - 1] = Opal.hash2_copy_unflagged(last);
      }
      return arr;
    }
  end

  # The plain (unflagged) Hash copy the splat crossing hands out: the
  # caller's flagged Hash is never rewritten.
  def self.hash2_copy_unflagged(hash)
    %x{
      var h = hash.$dup();
      h['$copy_instance_variables'](hash);
      return h;
    }
  end

  def self.hash_clone(from_hash, to_hash)
    %x{
      to_hash.$$none = from_hash.$$none;
      to_hash.$$proc = from_hash.$$proc;
      // (CRuby's dup/clone/to_h carry the compare_by_identity flag over -
      // set it before the pairs are put, hash_put reads it)
      if (from_hash.$$by_identity === true)
        to_hash.$$by_identity = true;

      for (let entry of from_hash) {
        Opal.hash_put(to_hash, entry[0], entry[1]);
      }

      return to_hash;
    }
  end

  def self.hash_put(hash, key, value)
    %x{
      let type = typeof key;
      if (type === "string" || type === "symbol" || type === "number" || type === "boolean" || type === "bigint") {
        hash.set(key, value)
      } else if (key.$$is_string) {
        hash.set(key.valueOf(), value);
      } else {
        if (!hash.$$keys)
          hash.$$keys = new Map();

        let key_hash = key.$$is_string ? key.valueOf() : (hash.$$by_identity ? Opal.id(key) : key.$hash()),
            keys = hash.$$keys;

        if (!keys.has(key_hash)) {
          keys.set(key_hash, [key]);
          hash.set(key, value);
          return;
        }

        let objects = keys.get(key_hash);

        for (let object of objects) {
          if (key === object || key['$eql?'](object)) {
            hash.set(object, value);
            return;
          }
        }

        objects.push(key);
        hash.set(key, value);
      }
    }
  end

  def self.hash_get(hash, key)
    %x{
      let type = typeof key;
      if (type === "string" || type === "symbol" || type === "number" || type === "boolean" || type === "bigint") {
        return hash.get(key)
      } else if (hash.$$keys) {
        let key_hash = key.$$is_string ? key.valueOf() : (hash.$$by_identity ? Opal.id(key) : key.$hash()),
            objects = hash.$$keys.get(key_hash);

        if (objects !== undefined) {
          for (let object of objects) {
            if (key === object || key['$eql?'](object))
              return hash.get(object);
          }
        } else if (key.$$is_string) {
          return hash.get(key_hash);
        }
      } else if (key.$$is_string) {
        return hash.get(key.valueOf());
      }
    }
  end

  def self.hash_delete(hash, key)
    %x{
      let type = typeof key, value;
      if (type === "string" || type === "symbol" || type === "number" || type === "boolean" || type === "bigint") {
        value = hash.get(key);
        hash.delete(key);
        return value;
      } else if (hash.$$keys) {
        let key_hash = key.$$is_string ? key.valueOf() : (hash.$$by_identity ? Opal.id(key) : key.$hash()),
            objects = hash.$$keys.get(key_hash);

        if (objects !== undefined) {
          for (let i = 0; i < objects.length; i++) {
            let object = objects[i];
            if (key === object || key['$eql?'](object)) {
              objects.splice(i, 1);
              if (objects.length === 0)
                hash.$$keys.delete(key_hash);
              value = hash.get(object);
              hash.delete(object);
              return value;
            }
          }
        } else if (key.$$is_string) {
          value = hash.get(key_hash);
          hash.delete(key_hash);
          return value;
        }
      } else if (key.$$is_string) {
        value = hash.get(key.valueOf());
        hash.delete(key.valueOf());
        return value;
      }
    }
  end

  def self.hash_rehash(hash)
    %x{
      let keys = hash.$$keys;

      // CRuby rebuilds the table by walking the entries in insertion
      // order and re-inserting them: on a Ruby-level collision the FIRST
      // key object survives and the LAST value wins (this used to drop
      // the old key and keep the new one, which flipped the surviving
      // key of a collided group).
      keys = hash.$$keys = keys || new Map();
      keys.clear();

      let entries = Array.from(hash);

      for (let entry of entries) {
        let key = entry[0],
            type = typeof key;

        if (type === "string" || type === "symbol" || type === "number" || type === "boolean" || type === "bigint")
          continue; // nothing to rehash

        let key_hash = key.$$is_string ? key.valueOf() : (hash.$$by_identity ? Opal.id(key) : key.$hash());

        if (!keys.has(key_hash)) {
          keys.set(key_hash, [key]);
          continue;
        }

        let objects = keys.get(key_hash),
            collided = false;

        for (let object of objects) {
          if (key === object || key['$eql?'](object)) {
            // fold this entry's value into the survivor (Map.set keeps
            // the survivor's slot and position) and drop this key
            if (key !== object) {
              hash.set(object, entry[1]);
              hash.delete(key);
            }
            collided = true;
            break;
          }
        }

        if (!collided)
          objects.push(key);
      }

      return hash;
    }
  end

  def self.hash(*args)
    %x{
      let args_length = args.length,
        hash,
        i,
        length,
        key,
        value;

      if (args_length === 1 && args[0].$$is_hash) {
        return args[0];
      }

      hash = new Map();

      if (args_length === 1) {
        let arg = args[0];

        if (arg.$$is_array) {
          length = arg.length;

          for (i = 0; i < length; i++) {
            if (arg[i].length !== 2) {
              $raise(Opal.ArgumentError, 'value not of length 2: ' + arg[i].$inspect());
            }

            key = arg[i][0];
            value = arg[i][1];

            Opal.hash_put(hash, key, value);
          }

          return hash;
        } else {
          for (key in arg) {
            if ($has_own(arg, key)) {
              value = arg[key];

              Opal.hash_put(hash, key, value);
            }
          }

          return hash;
        }
      }

      if (args_length % 2 !== 0) {
        $raise(Opal.ArgumentError, 'odd number of arguments for Hash');
      }

      for (i = 0; i < args_length; i += 2) {
        key = args[i];
        value = args[i + 1];

        Opal.hash_put(hash, key, value);
      }

      return hash;
    }
  end

  # Primitives for handling parameters
  def self.ensure_kwargs(kwargs)
    %x{
      if (kwargs == null) {
        return new Map();
      } else if (kwargs.$$is_hash) {
        return kwargs;
      } else {
        $raise(Opal.ArgumentError, 'expected kwargs');
      }
    }
  end

  # The block (iter) shape: a positional argument can land in the inlined
  # kwargs slot (the block dispatch helpers apply argument lists whole), and
  # CRuby ignores it - keywords arrive only flagged. Never raise here.
  def self.ensure_kwargs_soft(kwargs)
    %x{
      if (kwargs != null && kwargs.$$is_hash && kwargs.$$is_kwargs) {
        return kwargs;
      }
      return new Map();
    }
  end

  # CRuby names ALL missing required keywords in one ArgumentError, with the
  # symbol spelling, before any kwarg is read: 'missing keyword: :a' for one,
  # 'missing keywords: :a, :b' for more, in definition order.
  def self.check_kwargs(kwargs, names)
    %x{
      var missing = [];
      for (var i = 0; i < names.length; i++) {
        if (Opal.hash_get(kwargs, names[i]) === undefined) {
          missing.push(':' + names[i]);
        }
      }
      if (missing.length === 1) {
        $raise(Opal.ArgumentError, 'missing keyword: ' + missing[0]);
      } else if (missing.length > 1) {
        $raise(Opal.ArgumentError, 'missing keywords: ' + missing.join(', '));
      }
    }
  end

  def self.get_kwarg(kwargs, key)
    %x{
      let kwarg = Opal.hash_get(kwargs, key);
      if (kwarg === undefined) {
        $raise(Opal.ArgumentError, 'missing keyword: '+key);
      }
      return kwarg;
    }
  end

  # Used for extracting keyword arguments from arguments passed to
  # JS function.
  #
  # @param parameters [Array]
  # @return [Hash] or undefined

  def self.extract_kwargs(parameters)
    %x{
      let kwargs = parameters.at(-1);
      if (kwargs != null && Opal.respond_to(kwargs, '$to_hash', true)) {
        $splice(parameters, parameters.length - 1);
        return kwargs;
      }
    }
  end

  # The block (iter) shape of the above: CRuby never converts a yielded
  # positional Hash into keywords, so only the flagged keyword-form Hashes
  # ($hash_new_kw / $mark_kwargs answers) may leave the argument list for
  # the kwargs slot. An unflagged tail stays a positional value.
  def self.extract_kwargs_soft(parameters)
    %x{
      let kwargs = parameters.at(-1);
      if (kwargs != null && kwargs.$$is_kwargs) {
        $splice(parameters, parameters.length - 1);
        return kwargs;
      }
    }
  end

  # Used to get a list of rest keyword arguments. Method takes the given
  # keyword args, i.e. the hash literal passed to the method containing all
  # keyword arguments passed to method, as well as the used args which are
  # the names of required and optional arguments defined. This method then
  # just returns all key/value pairs which have not been used, in a new
  # hash literal.
  #
  # @param given_args [Hash] all kwargs given to method
  # @param used_args [Object<String: true>] all keys used as named kwargs
  # @return [Hash]

  def self.kwrestargs(given_args, used_args)
    %x{
      let map = new Map();

      for (let entry of given_args) {
        if (!used_args[entry[0]]) {
          Opal.hash_put(map, entry[0], entry[1]);
        }
      }

      return map;
    }
  end

  # Helpers for extracting kwsplats
  # Used for: { **h }
  def self.to_hash(value)
    %x{
      if (value.$$is_hash) {
        return value;
      }
      else if (value['$respond_to?']('to_hash', true)) {
        let hash = value.$to_hash();
        if (hash.$$is_hash) {
          return hash;
        }
        else {
          $raise(Opal.TypeError, "Can't convert " + value.$$class +
            " to Hash (" + value.$$class + "#to_hash gives " + hash.$$class + ")");
        }
      }
      else {
        $raise(Opal.TypeError, "no implicit conversion of " + value.$$class + " into Hash");
      }
    }
  end

  # Opal32-checksum algorithm for #hash
  # -----------------------------------

  def self.opal32_init = 0x4f70616c

  # The chain of structures being hashed by #hash, shared by Array, Hash and
  # Struct so that a cycle is seen whichever type closes it. Empty between
  # calls; corelib binds it with `# helpers: hash_ids`.
  %x{
    Opal.hash_ids = [];
    // The hash of a structure that contains a cycle, shared so that a cyclic
    // array and a cyclic hash holding it agree. A property, not a method:
    // corelib binds it with `# helpers: cyclic_hash`.
    Opal.cyclic_hash = 0x01010101;
  }

  %x{
    function $opal32_ror(n, d) {
      return (n << d)|(n >>> (32 - d));
    };
  }

  def self.opal32_add(hash, next_value)
    %x{
      hash ^= next_value;
      hash = $opal32_ror(hash, 1);
      return hash;
    }
  end
end

::Opal
