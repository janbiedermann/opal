# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: prop, raise, Object, has_own, gvars

module ::Opal
  # Walk up the nesting array looking for the constant
  def self.const_lookup_nesting(nesting, name)
    %x{
      var i, ii, constant;

      if (nesting.length === 0) return;

      // If the nesting is not empty the constant is looked up in its elements
      // and in order. The ancestors of those elements are ignored.
      for (i = 0, ii = nesting.length; i < ii; i++) {
        constant = nesting[i].$$const[name];
        if (constant != null) {
          if (nesting[i].$$deprecated_constants && nesting[i].$$deprecated_constants[name])
            Opal.warn_deprecated_constant(nesting[i], name);
          return constant;
        } else if (nesting[i].$$autoload && nesting[i].$$autoload[name]) {
          return Opal.handle_autoload(nesting[i], name);
        }
      }
    }
  end

  # Walk up Object's ancestors chain looking for the constant,
  # but only if cref is missing or a module.
  def self.const_lookup_Object(cref, name)
    %x{
      if (cref == null || cref.$$is_module) {
        return Opal.const_lookup_ancestors($Object, name);
      }
    }
  end

  # Call const_missing if nothing else worked
  def self.const_missing(cref, name)
    `(cref || $Object)`.const_missing(name)
  end

  # True when the name is a real constant or a registered autoload, walking
  # the same chain as the lookups but without firing const_missing or the
  # autoload (Module#deprecate_constant's defined check).
  def self.const_defined_no_miss(cref, name)
    %x{
      var i, ii, mods;

      if (cref == null) mods = $ancestors($Object);
      else if (cref.$$is_module)
        mods = $ancestors(cref).concat([$Object]).concat($ancestors($Object));
      else mods = $ancestors(cref);

      for (i = 0, ii = mods.length; i < ii; i++) {
        if (mods[i].$$const && $has_own(mods[i].$$const, name)) return true;
        if (mods[i].$$autoload && mods[i].$$autoload[name]) return true;
      }
      return false;
    }
  end

  # The Module#const_source_location search: walks the same chain as the
  # lookups (own entry first, then the ancestors, then Object's chain for
  # a Module receiver; inherit false restricts to the receiver itself) and
  # answers the entry's definition stamp [file, line], [] for an entry with
  # no stamp (CRuby's answer for the C-defined core), or nil when nothing
  # is found. An unresolved autoload is read, never fired.
  def self.const_source_location(cref, name, inherit)
    %x{
      var i, ii, mods, mod, loc;

      if (cref == null || cref === '::') cref = $Object;

      if (!cref.$$is_module && !cref.$$is_class) {
        $raise(Opal.TypeError, cref.toString() + " is not a class/module");
      }

      if (inherit === false || inherit === nil) mods = [cref];
      else if (cref.$$is_module) mods = $ancestors(cref).concat($ancestors($Object));
      else mods = $ancestors(cref);

      for (i = 0, ii = mods.length; i < ii; i++) {
        mod = mods[i];

        if (mod.$$const && $has_own(mod.$$const, name)) {
          loc = mod.$$const_locs && mod.$$const_locs[name];
          return loc == null ? [] : loc;
        }
        if (mod.$$autoload && mod.$$autoload[name]) {
          loc = mod.$$autoload[name].loc;
          return loc == null ? [] : loc;
        }
      }

      return nil;
    }
  end

  # The deprecate_constant warning: category :deprecated, CRuby's
  # "constant <owner>::NAME is deprecated" shape. The message is built in
  # JS: a runtime-mode file has no $dstr helper for Ruby interpolation.
  def self.warn_deprecated_constant(owner, name)
    # the :deprecated category gate, read directly: a runtime-mode file
    # can't build a kwargs Hash literal for Kernel#warn
    return nil unless `Opal.Warning && Opal.Warning['$[]']('deprecated')`

    msg = `(() => { var label = owner.$name(); if (label == null || label === nil) label = owner.$inspect().valueOf(); else label = label.valueOf(); return 'warning: constant ' + label + '::' + name + ' is deprecated'; })()`
    ::Kernel.warn msg
  end

  def self.const_get_name(cref, name, check_priv)
    %x{
      if (cref) {
        if (cref.$$const[name] != null) {
          if (check_priv && cref.$$private_constants && cref.$$private_constants[name]) {
            Opal.const_priv_owner = cref;
            return Opal.const_priv_hit;
          }
          if (cref.$$deprecated_constants && cref.$$deprecated_constants[name])
            Opal.warn_deprecated_constant(cref, name);
          return cref.$$const[name];
        }
        if (cref.$$autoload && cref.$$autoload[name]) {
          return Opal.handle_autoload(cref, name);
        }
      }
    }
  end

  # Walk up the ancestors chain looking for the constant
  def self.const_lookup_ancestors(cref, name, check_priv)
    %x{
      var i, ii, ancestors;

      if (cref == null) return;

      ancestors = $ancestors(cref);

      for (i = 0, ii = ancestors.length; i < ii; i++) {
        if (ancestors[i].$$const && $has_own(ancestors[i].$$const, name)) {
          if (check_priv && ancestors[i].$$private_constants && ancestors[i].$$private_constants[name]) {
            Opal.const_priv_owner = ancestors[i];
            return Opal.const_priv_hit;
          }
          if (ancestors[i].$$deprecated_constants && ancestors[i].$$deprecated_constants[name])
            Opal.warn_deprecated_constant(ancestors[i], name);
          return ancestors[i].$$const[name];
        } else if (ancestors[i].$$autoload && ancestors[i].$$autoload[name]) {
          return Opal.handle_autoload(ancestors[i], name);
        }
      }
    }
  end

  def self.handle_autoload(cref, name)
    %x{
      // CRuby's rb_autoload_load: the entry (and its placeholder
      // constant) is dropped the moment the load defines the constant
      // ($const_set's autoload_delete above) or when the loaded file
      // failed to define it (rb_const_remove + the "Expected ... to
      // define ..." warning); a failed require leaves the entry armed so
      // the next read retries.
      var entry = cref.$$autoload && cref.$$autoload[name];
      if (!entry || entry.loaded && !entry.required) {
        if (entry && entry.exception) { throw entry.exception; }
        return;
      }
      if (!entry.loaded) {
        entry.loaded = true;
        try {
          // CRuby fires the autoload through main.require (the mspec mock
          // of main.require pins it); Opal.top's chain reaches Kernel#require
          // the same way, and a mock on the main singleton wins first.
          Opal.top.$require(entry.path);
        } catch (e) {
          entry.exception = e;
          throw e;
        }
        entry.required = true;
        if (cref.$$const[name] != null) {
          // the load defined the constant: $const_set already dropped the
          // entry (CRuby's rb_const_set runs autoload_delete over a
          // pending one); the return just hands the constant over
          return cref.$$const[name];
        }
        // the file loaded without defining the constant: CRuby removes the
        // placeholder and the entry, warns, and the read falls through to
        // const_missing (a later autoload call registers fresh)
        delete cref.$$autoload[name];
        if ($gvars.VERBOSE === true) {
          var label = cref === $Object ? '' : cref.$name() + '::';
          Opal.Kernel.$warn('Expected ' + entry.path + ' to define ' + label + name + " but it didn't\n");
        }
      }
    }
  end

  # Look for the constant just in the current cref or call `#const_missing`
  # The private_constant marker for the qualified-lookup gates: the entry
  # exists but a qualified read may not use it (Module#const_get and
  # const_defined? skip the check, bare/relative reads never run it). The
  # owner slot carries the defining class - CRuby's NameError #receiver is
  # the OWNER of the found entry, not the base of the path it was read
  # through (the PrivConstClassChild/PrivConstClass pins).
  `Opal.const_priv_hit = {}`

  # CRuby's private-constant NameError (variable.c "private constant
  # %2$s::%1$s referenced", ref = the OWNER of the found entry): the label
  # AND e.receiver are the defining class, e.name the constant name. Built
  # through Opal.NameError in JS: a ::NameError read would compile to the
  # $$$ const helper, which const.rb captures at BOOT (before boot.js sets
  # Opal.$$$), and the receiver slot is written as its plain ivar property
  # (corelib ivar storage).
  def self.raise_private_constant(owner, name)
    `(() => { var exc = Opal.NameError.$new('private constant ' + owner.toString() + '::' + name + ' referenced', name); exc.receiver = owner; return exc; })()`
  end

  # class C::Name / module C::Name: CRuby fetches the final segment of a
  # QUALIFIED definition path with the privacy check - a bare class name
  # never checks it (probed: bare `class X` for a private constant X answers
  # the "X is not a class" TypeError, not the privacy NameError).
  def self.check_private_const(mod, name)
    %x{
      if (mod == null || mod === '::') mod = $Object;
      if (!mod.$$is_module && !mod.$$is_class) return;

      var mods = $ancestors(mod);
      for (var i = 0; i < mods.length; i++) {
        var m = mods[i];
        if (m.$$const && $has_own(m.$$const, name)) {
          if (m.$$private_constants && m.$$private_constants[name])
            throw Opal.raise_private_constant(m, name);
          return;
        }
        if (m.$$autoload && m.$$autoload[name]) return;
      }
    }
  end

  def self.const_get_local(cref, name, skip_missing)
    %x{
      if (cref == null) return;

      if (cref === '::') cref = $Object;

      if (!cref.$$is_module && !cref.$$is_class) {
        $raise(Opal.TypeError, cref.toString() + " is not a class/module");
      }

      const result = Opal.const_get_name(cref, name);
      return result != null || skip_missing ? result : Opal.const_missing(cref, name);
    }
  end

  # Look for the constant relative to a cref or call `#const_missing` (when the
  # constant is prefixed by `::`).
  def self.const_get_qualified(cref, name, skip_missing, skip_private)
    %x{
      // skip_private rides the JS call convention: a Ruby-level or compiled
      // call leaves it Opal nil (JS-TRUTHY), so only an explicit true skips
      // the private-constant check.
      var result, cache, cached, current_version = Opal.const_cache_version, check_priv = skip_private !== true;

      if (name == null) {
        // A shortpath for calls like ::String => $$$("String")
        result = Opal.const_get_name($Object, cref, check_priv);

        if (result === Opal.const_priv_hit) {
          if (skip_missing) return;
          throw Opal.raise_private_constant(Opal.const_priv_owner, cref);
        }
        if (result != null) return result;
        return Opal.const_get_qualified($Object, cref, skip_missing, skip_private);
      }

      if (cref == null) return;

      if (cref === '::') cref = $Object;

      if (!cref.$$is_module && !cref.$$is_class) {
        $raise(Opal.TypeError, cref.toString() + " is not a class/module");
      }

      if ((cache = cref.$$const_cache) == null) {
        $prop(cref, '$$const_cache', { __proto__: null });
        cache = cref.$$const_cache;
      }
      cached = cache[name];

      if (cached == null || cached[0] !== current_version) {
        ((result = Opal.const_get_name(cref, name, check_priv))    != null) ||
        ((result = Opal.const_lookup_ancestors(cref, name, check_priv)) != null);

        if (result === Opal.const_priv_hit) {
          // a marked constant reads as NOT FOUND for the defined?/skip path
          // and as the NameError otherwise; the marker is never cached
          if (skip_missing) return;
          throw Opal.raise_private_constant(Opal.const_priv_owner, name);
        }
        cache[name] = [current_version, result];
      } else {
        result = cached[1];
      }

      return result != null || skip_missing ? result : Opal.const_missing(cref, name);
    }
  end

  # Look for the constant in the open using the current nesting and the nearest
  # cref ancestors or call `#const_missing` (when the constant has no :: prefix).
  def self.const_get_relative(nesting, name, skip_missing)
    %x{
      var cref = nesting[0], result, current_version = Opal.const_cache_version, cache, cached;

      if ((cache = nesting.$$const_cache) == null) {
        $prop(nesting, '$$const_cache', { __proto__: null });
        cache = nesting.$$const_cache;
      }
      cached = cache[name];

      if (cached == null || cached[0] !== current_version) {
        ((result = Opal.const_get_name(cref, name))              != null) ||
        ((result = Opal.const_lookup_nesting(nesting, name))     != null) ||
        ((result = Opal.const_lookup_ancestors(cref, name))      != null) ||
        ((result = Opal.const_lookup_Object(cref, name))         != null);

        cache[name] = [current_version, result];
      } else {
        result = cached[1];
      }

      return result != null || skip_missing ? result : Opal.const_missing(cref, name);
    }
  end

  # Get all the constants reachable from a given cref, by default will include
  # inherited constants.
  def self.constants(cref, inherit)
    %x{
      if (inherit == null) inherit = true;

      var module, modules = [cref], i, ii, constants = {}, constant;

      if (inherit) modules = [...modules, ...Opal.ancestors(cref)];
      if (inherit && cref.$$is_module) modules = [...modules, Opal.Object, ...Opal.ancestors(Opal.Object)];

      for (i = 0, ii = modules.length; i < ii; i++) {
        module = modules[i];

        // Do not show Objects constants unless we're querying Object itself
        if (cref !== $Object && module == $Object) break;

        for (constant in module.$$const) {
          // CRuby leaves private_constant names out of the listing (probed:
          // both on the owner and through a subclass' inherited walk)
          if (module.$$private_constants && module.$$private_constants[constant]) continue;
          constants[constant] = true;
        }
        if (module.$$autoload) {
          for (constant in module.$$autoload) {
            constants[constant] = true;
          }
        }
      }

      return Object.keys(constants);
    }
  end

  # Remove a constant from a cref.
  def self.const_remove(cref, name)
    %x{
      Opal.const_cache_version++;

      if (cref.$$const[name] != null) {
        // CRuby bug #20900: removing a deprecated constant warns like an
        // access does
        if (cref.$$deprecated_constants && cref.$$deprecated_constants[name])
          Opal.warn_deprecated_constant(cref, name);
        var old = cref.$$const[name];
        delete cref.$$const[name];
        return old;
      }

      if (cref.$$autoload && cref.$$autoload[name]) {
        delete cref.$$autoload[name];
        return nil;
      }

      $raise(Opal.NameError, "constant "+cref+"::"+name+" not defined");
    }
  end

  # Generates a function that is a curried const_get_relative.
  def self.const_get_relative_factory(nesting)
    %x{
      return function(name, skip_missing) {
        return Opal.$$(nesting, name, skip_missing);
      }
    }
  end

  %x{
    // For compatibility, let's copy properties from
    // earlier Opal.$$.

    for (var i in Opal.$$) {
      if ($has_own(Opal.$$, i)) {
        Opal.const_get_relative[i] = Opal.$$[i];
      }
    }

    // Setup some shortcuts to reduce compiled size
    Opal.$$ = Opal.const_get_relative;
    Opal.$$$ = Opal.const_get_qualified;
    Opal.$r = Opal.const_get_relative_factory;
  }

  # Ancestor utilities
  # ------------------

  def self.own_ancestors(mod)
    `[...mod.$$own_prepended_modules, mod, ...mod.$$own_included_modules]`
  end

  # The Array of ancestors for a given module/class
  def self.ancestors(mod)
    %x{
      if (!mod) { return []; }

      if (!$has_own(mod, '$$ancestors')) {
        $prop(mod, '$$ancestors', []);
        $prop(mod, '$$ancestors_cache_version', null);
      }

      if (mod.$$ancestors_cache_version === Opal.const_cache_version) {
        return mod.$$ancestors;
      }

      // Class entries come from the $$super chain (a bridged class like
      // Boolean shares its JS prototype with its subclasses, where a
      // $$class read off the chain would answer the wrong class). The
      // include/prepend segments come from the JS prototype chain below
      // each entry: walking THAT is what keeps a module's later
      // include/prepend visible in every class that embedded it
      // (propagate_included/propagate_prepended rebuild those chain
      // segments in place). A dummied (prepended) head contributes
      // nothing itself: its iclass copy in the segment carries the entry.
      var result = [], cur = mod;

      while (cur != null) {
        var proto = cur.$$prototype;

        if (!$has_own(proto, '$$dummy')) {
          result.push(cur);
        }

        for (proto = Object.getPrototypeOf(proto);
             proto != null && proto.hasOwnProperty('$$iclass');
             proto = Object.getPrototypeOf(proto)) {
          result.push(proto.$$module);
        }

        cur = cur.$$is_class ? cur.$$super : null;
      }

      mod.$$ancestors_cache_version = Opal.const_cache_version;
      mod.$$ancestors = result;

      return result;
    }
  end

  `var $ancestors = Opal.ancestors`

  def self.get_ancestors(obj)
    %x{
      if (obj.hasOwnProperty('$$meta') && obj.$$meta !== null) {
        return $ancestors(obj.$$meta);
      } else {
        return $ancestors(obj.$$class);
      }
    }
  end
end

::Opal
