# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: prop, raise, uid, return_val, pop_exception

module ::Opal
  # Support for #freeze
  # -------------------

  # Common #freeze runtime support
  def self.freeze(obj)
    %x{
      $prop(obj, "$$frozen", true);

      // set $$id
      if (!obj.hasOwnProperty('$$id')) { $prop(obj, '$$id', $uid()); }

      if (obj.hasOwnProperty('$$meta')) {
        // freeze $$meta if it has already been set
        obj.$$meta.$freeze();
      } else {
        // ensure $$meta can be set lazily, $$meta is frozen when set in runtime.js
        $prop(obj, '$$meta', null);
      }

      // $$comparable is used internally and set multiple times
      // defining it before sealing ensures it can be modified later on
      if (!obj.hasOwnProperty('$$comparable')) { $prop(obj, '$$comparable', null); }

      // a frozen Proc (a JS function) must stay callable: Proc#call writes
      // $$p on it, and a sealed object rejects NEW properties - so give it
      // the slot now (undefined behaves exactly like the absent one)
      if (typeof obj === 'function' && !Object.hasOwn(obj, '$$p')) {
        obj.$$p = undefined;
      }

      // seal the Object
      Object.seal(obj);

      return obj;
    }
  end

  # Freeze props, make setters of instance variables throw FrozenError
  def self.freeze_props(obj)
    %x{
      var own_props = Object.keys(obj), own_props_length = own_props.length, i, prop, desc,
        dp_template = {
          get: null,
          set: function (_val) { Opal.deny_frozen_access(obj); },
          enumerable: true
        };

      for (i = 0; i < own_props_length; i++) {
        prop = own_props[i];

        if (prop[0] === '$') continue;

        desc = Object.getOwnPropertyDescriptor(obj, prop);

        if (desc && desc.writable) {
          dp_template.get = $return_val(desc.value);
          Object.defineProperty(obj, prop, dp_template);
        }
      }
    }
  end

  # Helper that can be used from methods
  def self.deny_frozen_access(obj)
    %x{
      // nil/true/false/Integer/Float are always frozen in CRuby, but a JS
      // primitive carries no $$frozen flag, so name them here - without this a
      // write to one dies with a bare JS TypeError ("Cannot create property...")
      // that escapes every Ruby rescue.
      if (obj.$$frozen || obj === nil || typeof obj === 'boolean' || typeof obj === 'number') {
        var $cls = typeof obj === 'number' ? (Number.isInteger(obj) ? 'Integer' : 'Float') : obj.$class();
        // CRuby names the class and renders the receiver with #inspect; when
        // that raises or answers a non-String it writes "..." instead (the
        // redefined-inspect spec pins this).
        var $val;
        try {
          var $inspected = obj.$inspect();
          $val = (typeof $inspected === 'string' || ($inspected && $inspected.$$is_string))
            ? String($inspected)
            : '...';
        } catch ($err) {
          $pop_exception($err);
          $val = '...';
        }
        $raise(Opal.FrozenError, "can't modify frozen " + $cls + ": " + $val, new Map([["receiver", obj]]));
      }
    }
  end
end

::Opal
