# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: raise, prop, Object, BasicObject, Class, Module, set_proto, allocate_class, const_get_name, const_set, has_own, ancestors, jsid, invoke_tracers_for_class, type_error, const_loc_key

module ::Opal
  %x{
    // CRuby names a non-Class superclass by its Ruby class for the
    // "superclass must be an instance of Class (given an instance of X)"
    // TypeError.
    function $superclass_label(superclass) {
      return (superclass.$$class && superclass.$$class.$$name) ||
        (superclass.constructor && superclass.constructor.name) ||
        typeof(superclass);
    }
  }

  def self.find_existing_class(scope, name)
    %x{
      // Try to find the class in the current scope
      var klass = $const_get_name(scope, name);

      // If the class exists in the scope, then we must use that
      if (klass) {
        // Make sure the existing constant is a class, or raise error
        if (!klass.$$is_class) {
          // CRuby appends the previous definition's site when it is known
          var msg = name + " is not a class";
          var loc = Opal.const_locations[$const_loc_key(scope, name)];
          if (loc) msg += "\n" + loc[0] + ":" + loc[1] + ": previous definition of " + name + " was here";
          $raise(Opal.TypeError, msg);
        }

        return klass;
      }
    }
  end

  def self.ensure_superclass_match(klass, superclass)
    %x{
      if (klass.$$super !== superclass) {
        $raise(Opal.TypeError, "superclass mismatch for class " + klass.$$name);
      }
    }
  end

  def self.klass(scope, superclass, name, loc)
    %x{
      var bridged;

      if (scope == null || scope === '::') {
        // Global scope
        scope = $Object;
      } else if (!scope.$$is_class && !scope.$$is_module) {
        // CRuby refuses a constant path whose base is not a class/module
        // (a plain object is not a cref; the old code silently re-scoped to
        // its class, which CRuby never does)
        $raise(Opal.TypeError, Opal.$inspect(scope) + " is not a class/module");
      }

      // CRuby refuses a metaclass as a superclass
      if (superclass != null && superclass.$$is_class && superclass.$$is_singleton) {
        $raise(Opal.TypeError, "can't make subclass of singleton class");
      }

      // If the superclass is not an Opal-generated class then we're bridging a native JS class
      if (
        superclass != null && (!superclass.hasOwnProperty || !superclass.hasOwnProperty('$$is_class'))
      ) {
        if (superclass.constructor && superclass.constructor.name == "Function") {
          bridged = superclass;
          superclass = $Object;
        } else {
          $raise(Opal.TypeError, "superclass must be an instance of Class (given an instance of " + $superclass_label(superclass) + ")");
        }
      }

      var klass = Opal.find_existing_class(scope, name);

      if (klass != null) {
        if (superclass) {
          // Make sure existing class has same superclass
          Opal.ensure_superclass_match(klass, superclass);
        }
      }
      else {
        // Class doesn't exist, create a new one with given superclass...

        // Not specifying a superclass means we can assume it to be Object
        if (superclass == null) {
          superclass = $Object;
        }

        // Create the class object (instance of Class)
        klass = $allocate_class(name, superclass);
        // no_warn: CRuby's class keyword never warns over an existing
        // (wrong-kind) constant, it raises with a "previous definition"
        // note instead.
        $const_set(scope, name, klass, loc == null ? null : loc[0], loc == null ? null : loc[1], true);

        // Call .inherited() hook with new class on the superclass
        if (superclass.$inherited) {
          superclass.$inherited(klass);
        }

        if (bridged) {
          Opal.bridge(bridged, klass);
        }
      }

      if (Opal.trace_class) { Opal.invoke_tracers_for('class', klass); }

      return klass;
    }
  end

  # Class variables
  # ---------------

  # Returns an object containing all pairs of names/values
  # for all class variables defined in provided +module+
  # and its ancestors.
  #
  # @param module [Module]
  # @return [Object]
  def self.class_variables(mod)
    %x{
      var ancestor, ancestors = $ancestors(mod), i, length = ancestors.length,
          result = {};

      for (i = length - 1; i >= 0; i--) {
        ancestor = ancestors[i];

        for (var cvar in ancestor.$$cvars) {
          result[cvar] = ancestor.$$cvars[cvar];
        }
      }

      return result;
    }
  end

  # Sets class variable with specified +name+ to +value+
  # in provided +module+
  #
  # @param module [Module]
  # @param name [String]
  # @param value [Object]
  def self.class_variable_set(mod, name, value)
    %x{
      var ancestor, ancestors = $ancestors(mod), i, length = ancestors.length;

      for (i = length - 2; i >= 0; i--) {
        ancestor = ancestors[i];

        if ($has_own(ancestor.$$cvars, name)) {
          ancestor.$$cvars[name] = value;
          return value;
        }
      }

      mod.$$cvars[name] = value;

      return value;
    }
  end

  # Gets class variable with specified +name+ from provided +module+
  #
  # @param module [Module]
  # @param name [String]
  def self.class_variable_get(mod, name, tolerant)
    %x{
      if ($has_own(mod.$$cvars, name))
        return mod.$$cvars[name];

      var ancestor, ancestors = $ancestors(mod), i, length = ancestors.length;

      for (i = 0; i < length; i++) {
        ancestor = ancestors[i];

        if ($has_own(ancestor.$$cvars, name)) {
          return ancestor.$$cvars[name];
        }
      }

      if (!tolerant)
        $raise(Opal.NameError, 'uninitialized class variable '+name+' in '+mod.$name());

      return nil;
    }
  end

  # Singleton classes
  # -----------------

  # Return the singleton class for the passed object.
  #
  # If the given object alredy has a singleton class, then it will be stored on
  # the object as the `$$meta` property. If this exists, then it is simply
  # returned back.
  #
  # Otherwise, a new singleton object for the class or object is created, set on
  # the object at `$$meta` for future use, and then returned.
  #
  # @param object [Object] the ruby object
  # @return [Class] the singleton class for object
  def self.get_singleton_class(object)
    %x{
      if (object.$$is_number) {
        $raise(Opal.TypeError, "can't define singleton");
      }

      // (a singleton class asked for outside an Opal.is_a chain walk is the
      // object's real one: CRuby's ObjectSpace yields it, even when boot or an
      // earlier walk had created it as hidden machinery)
      var asked = !(Opal._hidden_meta_depth || 0);

      if (object.$$meta) {
        if (asked) delete object.$$meta.$$hidden_meta;
        return object.$$meta;
      }

      // (metaclasses materialized while Opal.is_a computes its chain are
      // hidden machinery, not user-visible singleton classes, and so is the
      // super-metaclass chain this call builds under a directly asked one:
      // CRuby creates those lazily and never shows them to each_object)
      Opal._hidden_meta_depth = (Opal._hidden_meta_depth || 0) + 1;
      var meta;
      try {
        if (object.hasOwnProperty('$$is_class')) {
          meta = Opal.build_class_singleton_class(object);
        } else if (object.hasOwnProperty('$$is_module')) {
          meta = Opal.build_module_singleton_class(object);
        } else {
          meta = Opal.build_object_singleton_class(object);
        }
      } finally {
        Opal._hidden_meta_depth--;
      }

      if (!asked) meta.$$hidden_meta = true;
      return meta;
    }
  end

  # Class definition helper used by the compiler
  #
  # Defines or fetches a class (like `Opal.klass`) and, if a body callback is
  # provided, evaluates the class body via that callback passing `self` and the
  # updated `$nesting` array. The return value of the callback becomes the
  # value of the class expression; when no callback is given the expression
  # evaluates to `nil` (to match Ruby semantics for `class X; end`).
  def self.klass_def(scope, superclass, name, body, parent_nesting, file, line, qualified)
    %x{
      if (qualified) Opal.check_private_const(scope, name);
      var klass = Opal.klass(scope, superclass, name, file == null ? null : [file, line]);

      if (body != null) {
        var ret;
        // CRuby starts every class body with public visibility and leaves the
        // previous definition's visibility untouched when the body ends - the
        // visibility toggles are body-scope state, not permanent marks.
        var vis_p = klass.$$private_toggle, vis_r = klass.$$protected_toggle,
            vis_m = klass.$$module_function;
        klass.$$private_toggle = false;
        klass.$$protected_toggle = false;
        klass.$$module_function = false;
        try {
          if (body.length == 1) {
            ret = body(klass);
          }
          else {
            ret = body(klass, [klass, ...parent_nesting]);
          }
        }
        finally {
          klass.$$private_toggle = vis_p;
          klass.$$protected_toggle = vis_r;
          klass.$$module_function = vis_m;
        }

        if (Opal.trace_end) {
          if (ret && typeof ret.then === 'function') {
            return ret.then(function(value){ Opal.invoke_tracers_for('end', klass); return value; });
          } else {
            Opal.invoke_tracers_for('end', klass);
          }
        }

        return ret;
      } else {
        if (Opal.trace_end) { Opal.invoke_tracers_for('end', klass); }
      }

      return nil;
    }
  end

  # Helper to set $$meta on klass, module or instance
  def self.set_meta(obj, meta)
    %x{
      if (obj.hasOwnProperty('$$meta')) {
        obj.$$meta = meta;
      } else {
        $prop(obj, '$$meta', meta);
      }
      if (obj.$$frozen) {
        // If a object is frozen (sealed), freeze $$meta too.
        // No need to inject $$meta.$$prototype in the prototype chain,
        // as $$meta cannot be modified anyway.
        obj.$$meta.$freeze();
      } else {
        $set_proto(obj, meta.$$prototype);
      }
    }
  end

  # Build the singleton class for an existing class. Class object are built
  # with their singleton class already in the prototype chain and inheriting
  # from their superclass object (up to `Class` itself).
  #
  # NOTE: Actually in MRI a class' singleton class inherits from its
  # superclass' singleton class which in turn inherits from Class.
  #
  # @param klass [Class]
  # @return [Class]
  def self.build_class_singleton_class(klass)
    %x{
      if (klass.$$meta) {
        return klass.$$meta;
      }

      // The singleton_class superclass is the singleton_class of its superclass;
      // but BasicObject has no superclass (its `$$super` is null), thus we
      // fallback on `Class`.
      var superclass = klass === $BasicObject ? $Class : Opal.get_singleton_class(klass.$$super);

      var meta = $allocate_class(null, superclass, true);

      $prop(meta, '$$is_singleton', true);
      $prop(meta, '$$singleton_of', klass);
      Opal.set_meta(klass, meta);
      // Restoring ClassName.class
      $prop(klass, '$$class', $Class);

      return meta;
    }
  end

  def self.build_module_singleton_class(mod)
    %x{
      if (mod.$$meta) {
        return mod.$$meta;
      }

      var meta = $allocate_class(null, $Module, true);

      $prop(meta, '$$is_singleton', true);
      $prop(meta, '$$singleton_of', mod);
      Opal.set_meta(mod, meta);
      // Restoring ModuleName.class
      $prop(mod, '$$class', $Module);

      return meta;
    }
  end

  # Build the singleton class for a Ruby (non class) Object.
  #
  # @param object [Object]
  # @return [Class]
  def self.build_object_singleton_class(object)
    %x{
      var superclass = object.$$class,
          klass = $allocate_class(nil, superclass, true);

      $prop(klass, '$$is_singleton', true);
      $prop(klass, '$$singleton_of', object);

      delete klass.$$prototype.$$class;

      Opal.set_meta(object, klass);

      return klass;
    }
  end

  # Typechecking and typecasting
  # ----------------------------

  def self.coerce_to(object, type, method, args)
    %x{
      if (method === 'to_int' && type === Opal.Integer && object.$$is_number)
        return object < 0 ? Math.ceil(object) : Math.floor(object);

      if (method === 'to_str' && type === Opal.String && object.$$is_string)
        return object;

      if (Opal.is_a(object, type)) return object;

      // Fast path for the most common situation
      if ((object['$respond_to?'].$$pristine && object.$method_missing.$$pristine) || object['$respond_to?'].$$stub) {
        const body = object[$jsid(method)];
        if (body == null || body.$$stub) $type_error(object, type);
        return body.apply(object, args);
      }

      // CRuby's conversion protocols #funcall the method regardless of
      // visibility (probed: a private #to_ary is used by Array()/Array.new)
      // - the search must include private/protected entries.
      if (!object['$respond_to?'](method, true)) {
        $type_error(object, type);
      }

      if (args == null) args = [];
      return Opal.send(object, method, args);
    }
  end

  `const $coerce_to = Opal.coerce_to`

  def self.coerce_to_or_raise(object, type, method, args)
    coerced = `$coerce_to(object, type, method, args)`

    return coerced if type === coerced

    `Opal.Kernel.$raise($type_error(object, type, method, coerced))`
  end

  def self.coerce_to_or_nil(object, type, method, args)
    # include_all: the conversion protocols reach private methods (CRuby
    # probes the private #to_ary through Array()).
    return if `object['$respond_to?'].$$stub` || !object.respond_to?(method, true)

    coerced = `$coerce_to(object, type, method, args)`

    return coerced if type === coerced || coerced.nil?

    `Opal.Kernel.$raise($type_error(object, type, method, coerced))`
  end

  def self.respond_to(obj, jsid, include_all)
    %x{
      if (obj == null || !obj.$$class) return false;
      include_all = !!include_all;

      if (obj['$respond_to?'].$$pristine) {
        const body = obj[jsid];
        if (typeof(body) === "function" && !body.$$stub) {
          return true;
        }
        if (!obj['$respond_to_missing?'].$$pristine) {
          return Opal.send(obj, obj['$respond_to_missing?'], [jsid.substr(1), include_all]);
        }
      } else {
        return Opal.send(obj, obj['$respond_to?'], [jsid.substr(1), include_all]);
      }
    }
  end

  def self.is_a(object, klass)
    %x{
      if (klass != null && object.$$meta === klass || object.$$class === klass) {
        return true;
      }

      if (object.$$is_number && klass.$$is_number_class) {
        return (klass.$$is_integer_class) ? (object % 1) === 0 : true;
      }

      // (the chain below materializes virtual metaclasses for classes whose
      // singleton was never asked for; get_singleton_class marks them as
      // hidden machinery while this runs)
      Opal._hidden_meta_depth = (Opal._hidden_meta_depth || 0) + 1;
      try {
        var ancestors = $ancestors(object.$$is_class ? Opal.get_singleton_class(object) : (object.$$meta || object.$$class));
      } finally {
        Opal._hidden_meta_depth--;
      }

      return ancestors.indexOf(klass) !== -1;
    }
  end
end

::Opal
