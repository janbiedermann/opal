(function() {
  "use strict";

  // @note
  //   A few conventions for the documentation of this file:
  //   1. Always use "//" (in contrast with "/**/")
  //   2. The syntax used is Yardoc (yardoc.org), which is intended for Ruby (se below)
  //   3. `@param` and `@return` types should be preceded by `JS.` when referring to
  //      JavaScript constructors (e.g. `JS.Function`) otherwise Ruby is assumed.
  //   4. `nil` and `null` being unambiguous refer to the respective
  //      objects/values in Ruby and JavaScript
  //   5. This is still WIP :) so please give feedback and suggestions on how
  //      to improve or for alternative solutions
  //
  //   The way the code is digested before going through Yardoc is a secret kept
  //   in the docs repo (https://github.com/opal/docs/tree/master).

  // Detect the global object. globalThis is ES2020, part of the ES2024 target
  // (Chrome, Firefox, Safari, Node.js 22), so no fallback chain is needed.
  const global_object = globalThis;

  // Setup a dummy console object if missing
  if (global_object.console == null) {
    global_object.console = {};
  }

  let console;
  if (typeof(global_object.console) === 'object') {
    console = global_object.console;
  } else {
    console = {};
  }

  if (!('log' in console)) { console.log = function () {}; }
  if (!('warn' in console)) { console.warn = console.log; }

  if (typeof(global_object.Opal) !== 'undefined') {
    console.warn('Opal already loaded. Loading twice can cause troubles, please fix your setup.');
    return global_object.Opal;
  }

  var nil;

  // The actual class for BasicObject
  var BasicObject;

  // The actual Object class.
  // The leading underscore is to avoid confusion with window.Object()
  var _Object;

  // The actual Module class
  var Module;

  // The actual Class class
  var Class;

  // The Kernel module
  var Kernel;

  // The Opal object that is exposed globally
  var Opal = global_object.Opal = {};

  // This is a useful reference to global object inside ruby files
  Opal.global = global_object;

  // Configure runtime behavior with regards to require and unsupported features
  Opal.config = {
    missing_require_severity: 'error',        // error, warning, ignore
    experimental_features_severity: 'warning',// warning, ignore
    enable_stack_trace: true                  // true, false
  };

  // Minify common function calls
  var $call      = Function.prototype.call;
  var $bind      = Function.prototype.bind;
  var $has_own   = Object.hasOwn;
  var $set_proto = Object.setPrototypeOf;
  var $slice     = $call.bind(Array.prototype.slice);
  var $splice    = $call.bind(Array.prototype.splice);

  Opal.slice = $slice;
  Opal.splice = $splice;
  Opal.has_own = $has_own;
  Opal.set_proto = $set_proto;

  // Nil object id is always 4
  var nil_id = 4;

  // Generates even sequential numbers greater than 4
  // (nil_id) to serve as unique ids for ruby objects
  var unique_id = nil_id;

  // Return next unique id
  function $uid() {
    unique_id += 2;
    return unique_id;
  };
  Opal.uid = $uid;

  // Retrieve or assign the id of an object
  Opal.id = function(obj) {
    if (obj.$$is_number) return (obj * 2)+1;
    if (obj.$$id == null) {
      $prop(obj, '$$id', $uid());
      Opal.id_register(obj, obj.$$id);
    }
    return obj.$$id;
  };

  // Object-space tracking tables. object_id records an id -> object back-ref
  // so ObjectSpace._id2ref can answer the object again; Class#new/allocate
  // keeps a per-class WeakRef list of live instances for
  // ObjectSpace.each_object; and every allocated class/module is remembered
  // weakly for each_object(Class)/each_object(Module). The tables self-clean
  // through FinalizationRegistry where the engine has one.
  function $make_registry(cb) {
    if (typeof FinalizationRegistry === "function")
      return new FinalizationRegistry(cb);
    return { register: function () {}, unregister: function () {} };
  }

  var id_refs = new Map();
  var id_ref_registry = $make_registry(function (id) { id_refs.delete(id); });
  Opal.id_register = function (obj, id) {
    if (typeof obj !== "object" && typeof obj !== "function") return;
    id_refs.set(id, new WeakRef(obj));
    try { id_ref_registry.register(obj, id, obj); } catch {}
  };
  Opal.id_ref_get = function (id) {
    var r = id_refs.get(id);
    if (r === undefined) return undefined;
    var o = r.deref();
    if (o === undefined) { id_refs.delete(id); return undefined; }
    return o;
  };

  Opal.live_registry = $make_registry(function (entry) {
    var ls = entry.k.$$live;
    if (ls) { var i = ls.indexOf(entry.r); if (i >= 0) ls.splice(i, 1); }
  });

  Opal.all_modules = [];
  Opal.all_modules_registry = $make_registry(function (ref) {
    var ls = Opal.all_modules;
    var i = ls.indexOf(ref);
    if (i >= 0) ls.splice(i, 1);
  });

  // Reuse the same object for performance/memory sake
  var prop_options = {
    value: undefined,
    enumerable: false,
    configurable: true,
    writable: true
  };

  function $prop(object, name, initialValue) {
    if (typeof(object) === "string") {
      // Special case for:
      //   s = "string"
      //   def s.m; end
      // String class is the only class that:
      // + compiles to JS primitive
      // + allows method definition directly on instances
      // numbers, true, false and null do not support it.
      try { object[name] = initialValue; }
      catch (e) {
        if (Opal.raise)
          Opal.raise(Opal.FrozenError, "can't modify frozen String: '" + (object) +"'", new Map([["receiver", object]]));
        else throw e;
      }
    } else {
      prop_options.value = initialValue;
      Object.defineProperty(object, name, prop_options);
    }
  }

  Opal.prop = $prop;

  // Helpers
  // -----

  var $truthy = Opal.truthy = function(val) {
    return false !== val && nil !== val && undefined !== val && null !== val && (!(val instanceof Boolean) || true === val.valueOf());
  };

  Opal.falsy = function(val) {
    return !$truthy(val);
  };

  function $return_val(arg) {
    return function() {
      return arg;
    }
  }
  Opal.return_val = $return_val;

  // Constants
  // ---------
  //
  // For future reference:
  // - The Rails autoloading guide (http://guides.rubyonrails.org/v5.0/autoloading_and_reloading_constants.html)
  // - @ConradIrwin's 2012 post on “Everything you ever wanted to know about constant lookup in Ruby” (http://cirw.in/blog/constant-lookup.html)
  //
  // Legend of MRI concepts/names:
  // - constant reference (cref): the module/class that acts as a namespace
  // - nesting: the namespaces wrapping the current scope, e.g. nesting inside
  //            `module A; module B::C; end; end` is `[B::C, A]`

  // Initialize the top level constant cache generation counter
  Opal.const_cache_version = 1;

  // CRuby's class/module keywords reusing a constant of the wrong kind
  // ("class X" over a Module, "module X" over a Class) append the definition
  // site of the previous constant to the TypeError ("path/X.rb:40: previous
  // definition of X was here"). This registry carries ['file', line] stamps
  // for class and module definitions, keyed by the qualified name.
  Opal.const_locations = Object.create(null);

  // The registry key for a constant at (cref, name): the qualified path.
  // Answers null for an anonymous base, where no stable key exists.
  function $const_loc_key(cref, name) {
    if (cref === _Object) return name;
    if (!cref.$$is_module && !cref.$$is_class) return null;
    var base = cref.$$full_name != null && cref.$$full_name !== Opal.nil
      ? cref.$$full_name : (cref.$$name || '');
    if (base === '') return name;
    if (!base) return null;
    return base + '::' + name;
  }
  Opal.const_loc_key = $const_loc_key;

  // Opal's own corelib sources: the analogue of CRuby's C-defined core.
  // Module#const_source_location answers the empty location ([]) for the
  // constants they define, and never a corelib file/line stamp. (Not the
  // opal/ entry points: they only require, and the prefix would also
  // swallow spec/opal files, which load as "opal/core/...".)
  function $opal_core_file(file) {
    return file.startsWith("corelib/");
  }
  Opal.opal_core_file = $opal_core_file;

  // Register the constant on a cref and opportunistically set the name of
  // unnamed classes/modules. `file` and `line` are the definition stamp the
  // class/module keyword nodes and constant assignments pass (a per-file
  // temp plus a literal line at the call sites). `no_warn` comes from the
  // class/module keyword paths, which CRuby never warns through (a reopen
  // reuses the constant, and the wrong-kind case raises with no warning).
  function $const_set(cref, name, value, file, line, no_warn) {
    var new_const = true,
      prev_const_loc = null;

    if (cref == null || cref === '::') cref = _Object;

    // CRuby evaluates the whole assignment and then refuses with a TypeError
    // when the path's base isn't a class or module (never a JS crash)
    if (!cref.$$is_module && !cref.$$is_class) {
      Opal.raise(Opal.TypeError, cref.toString() + " is not a class/module");
    }

    // Remember where a class, module or constant was defined (CRuby's
    // "previous definition of X was here" line); a definition with no
    // stamp passed (the runtime paths) keeps the previous entry. The
    // per-module map answers Module#const_source_location, which CRuby
    // also gives an anonymous module (no qualified key exists there),
    // and keeps no entry for a definition CRuby cannot locate (the boot
    // classes: const_source_location answers [] for them, as for the C
    // core).
    if (typeof file === "string") {
      if (Object.hasOwn(cref, "$$const_locs")) prev_const_loc = cref.$$const_locs[name] ?? null;
      var loc_key = $const_loc_key(cref, name);
      if (loc_key != null) Opal.const_locations[loc_key] = [file, line];
      // The per-module map answers Module#const_source_location, which
      // CRuby also gives an anonymous module (no qualified key exists
      // there). Opal's own core (corelib/, opal/) is its C-core analogue:
      // those definitions get no entry, and const_source_location answers
      // [] for them, as CRuby does for the C-defined constants.
      if (!$opal_core_file(file)) {
        if (!Object.hasOwn(cref, "$$const_locs") && Object.isExtensible(cref))
          cref.$$const_locs = Object.create(null);
        if (cref.$$const_locs) cref.$$const_locs[name] = [file, line];
      }
    }

    if (value.$$is_a_module) {
      // Name unnamed modules. Rename a not-yet-permanent module when the
      // constant path it is assigned to is permanent (A::Y = m2::M names
      // it "A::Y", CRuby drops the anonymous head by re-rooting there)
      // or when its discoverable name is currently nil (m::N cleared with
      // set_temporary_name(nil) then m::M = re-names it M); an already
      // named module keeps its first path under an anonymous cref
      // (m::N = x then m::M = x leaves the name N).
      if (value.$$name == null || value.$$name === nil ||
          (Opal.has_permanent_name && !Opal.has_permanent_name(value) &&
           (Opal.has_permanent_name(cref) || value.$$temp_cleared === true))) {
        value.$$name = name;
        // a permanent path wins: re-root the module so the chain walks
        // to Object (the anonymous base is dropped, as in CRuby)
        if (Opal.has_permanent_name && Opal.has_permanent_name(cref) &&
            value.$$base_module !== cref &&
            value.$$base_module !== nil && value.$$base_module != null) {
          value.$$base_module = cref;
        }
        // a constant assignment revives the inspect-based name that a
        // cleared temporary name had silenced; a frozen module is
        // non-extensible, and an absent flag means the same as false
        if (value.$$temp_cleared === true) value.$$temp_cleared = false;
        if (Opal.invalidate_name_cache) Opal.invalidate_name_cache(value);
      }
      if (value.$$base_module == null || value.$$base_module === nil) value.$$base_module = cref;
    }

    cref.$$const ??= { __proto__: null };

    if (name in cref.$$const || ("$$autoload" in cref && name in cref.$$autoload)) {
      new_const = false;
      // CRuby's rb_const_set over an autoload placeholder drops the
      // pending entry (variable.c autoload_delete): a direct require of
      // the autoload file satisfies the constant and the entry is gone
      // afterwards - autoload? answers nil, and a later autoload call
      // registers fresh.
      if (cref.$$autoload && name in cref.$$autoload) delete cref.$$autoload[name];
    }

    // CRuby's rb_const_set warns on re-assigning an existing constant:
    // shown at $VERBOSE false or true (only nil silences it), located at
    // the assignment site, with a second line pointing at the previous
    // stamp. An autoload placeholder was never a value, so it does not
    // warn; the class/module keyword paths pass no_warn (a reopen never
    // comes through here with an entry, and the wrong-kind case raises
    // with a "previous definition" note instead of a warning).
    if (!no_warn && !new_const && typeof file === "string" && name in cref.$$const &&
        Opal.gvars != null && Opal.gvars.VERBOSE !== nil &&
        Opal.gvars.VERBOSE !== undefined) {
      var warning = Opal.Warning;
      if (warning) {
        var label = cref === _Object ? "" : cref.$name();
        if (label == null || label === nil) label = cref.$inspect().valueOf();
        else label = String(label);
        if (label !== "") label = label + "::";
        warning.$warn(`${file}:${line}: warning: already initialized constant ${label}${name}\n`);
        if (prev_const_loc != null)
          warning.$warn(`${prev_const_loc[0]}:${prev_const_loc[1]}: warning: previous definition of ${name} was here\n`);
      }
    }

    cref.$$const[name] = value;

    // Add a short helper to navigate constants manually.
    // @example
    //   Opal.$$.Regexp.$$.IGNORECASE
    if (cref === Opal && cref.$$) {
      // Opal is now the same as the Opal constant.
      // Unfortunately, we already use $$ function on Opal, so this simply
      // sets name on this function for compatibility.
      cref.$$[name] = value;
    }
    else {
      cref.$$ = cref.$$const;
    }

    Opal.const_cache_version++;

    // Expose top level constants onto the Opal object
    if (cref === _Object) Opal[name] = value;

    // Name new class directly onto current scope (Opal.Foo.Baz = klass)
    $prop(cref, name, value);

    // CRuby fires Module#const_added on every constant SET, re-definitions
    // included (probed: const_set over an existing name calls the hook
    // again); the class/module keyword reopen path never re-enters
    // $const_set, so it fires once per class definition as CRuby does.
    if (cref.$const_added && !cref.$const_added.$$pristine) {
      cref.$const_added(name);
    }

    return value;
  };

  Opal.const_set = $const_set;

  function descends_from_bridged_class(klass) {
    if (klass == null) return false;
    if (klass.$$bridge) return klass;
    if (klass.$$super) return descends_from_bridged_class(klass.$$super);
    return false;
  }

  // Modules & Classes
  // -----------------

  // A `class Foo; end` expression in ruby is compiled to call this runtime
  // method which either returns an existing class of the given name, or creates
  // a new class in the given `base` scope.
  //
  // If a constant with the given name exists, then we check to make sure that
  // it is a class and also that the superclasses match. If either of these
  // fail, then we raise a `TypeError`. Note, `superclass` may be null if one
  // was not specified in the ruby code.
  //
  // We pass a constructor to this method of the form `function ClassName() {}`
  // simply so that classes show up with nicely formatted names inside debuggers
  // in the web browser (or node/sprockets).
  //
  // The `scope` is the current `self` value where the class is being created
  // from. We use this to get the scope for where the class should be created.
  // If `scope` is an object (not a class/module), we simple get its class and
  // use that as the scope instead.
  //
  // @param scope        [Object] where the class is being created
  // @param superclass   [Class,null] superclass of the new class (may be null)
  // @param singleton    [Boolean,null] a true value denotes we want to allocate
  //                                    a singleton
  //
  // @return new [Class]  or existing ruby class
  //
  function $allocate_class(name, superclass, singleton) {
    var klass, bridged_descendant;

    if (bridged_descendant = descends_from_bridged_class(superclass)) {
      // Inheritance from bridged classes requires
      // calling original JS constructors
      klass = function() {
        var self = new ($bind.apply(bridged_descendant.$$constructor, $prepend_ary(null, arguments)))();

        // and replacing a __proto__ manually
        $set_proto(self, klass.$$prototype);
        return self;
      }
    } else {
      klass = function(){};
    }

    if (name && name !== nil) {
      $prop(klass, 'displayName', '::'+name);
    }

    $prop(klass, '$$name', name);
    $prop(klass, '$$constructor', klass);
    $prop(klass, '$$prototype', klass.prototype);
    $prop(klass, '$$const', {});
    $prop(klass, '$$is_class', true);
    $prop(klass, '$$is_a_module', true);
    $prop(klass, '$$super', superclass);
    $prop(klass, '$$cvars', {});
    $prop(klass, '$$own_included_modules', []);
    $prop(klass, '$$own_prepended_modules', []);
    $prop(klass, '$$subclasses', []);
    // These are lazily set where needed:
    // $prop(klass, '$$ancestors', []);
    // $prop(klass, '$$ancestors_cache_version', null);
    // $prop(klass, '$$cloned_from', []);

    $prop(klass.$$prototype, '$$class', klass);

    // By default if there are no singleton class methods
    // __proto__ is Class.prototype
    // Later singleton methods generate a singleton_class
    // and inject it into ancestors chain
    if (Opal.Class) {
      $set_proto(klass, Opal.Class.prototype);
    }

    if (superclass != null) {
      $set_proto(klass.$$prototype, superclass.$$prototype);

      if (singleton !== true) {
        // Let's not forbid GC from cleaning up our
        // subclasses.
        // First, let's clean up our array from empty objects.
        var i, subclass, rebuilt_subclasses = [];
        for (i = 0; i < superclass.$$subclasses.length; i++) {
          subclass = superclass.$$subclasses[i];
          if (subclass.deref() !== undefined) {
            rebuilt_subclasses.push(subclass);
          }
        }
        // Now, let's add our class.
        rebuilt_subclasses.push(new WeakRef(klass));
        superclass.$$subclasses = rebuilt_subclasses;
      }

      if (superclass.$$meta) {
        // If superclass has metaclass then we have explicitely inherit it.
        // (CRuby materializes such subclass metaclasses lazily, as virtual
        // classes ObjectSpace.each_object never yields - mark them hidden)
        var inherited_meta = Opal.build_class_singleton_class(klass);
        inherited_meta.$$hidden_meta = true;
      }
    }

    // (remember the class weakly for ObjectSpace.each_object(Class/Module))
    var klass_ref = new WeakRef(klass);
    Opal.all_modules.push(klass_ref);
    try { Opal.all_modules_registry.register(klass, klass_ref, klass); } catch {}

    return klass;
  };
  Opal.allocate_class = $allocate_class;

  // Define new module (or return existing module). The given `scope` is basically
  // the current `self` value the `module` statement was defined in. If this is
  // a ruby module or class, then it is used, otherwise if the scope is a ruby
  // object then that objects real ruby class is used (e.g. if the scope is the
  // main object, then the top level `Object` class is used as the scope).
  //
  // If a module of the given name is already defined in the scope, then that
  // instance is just returned.
  //
  // If there is a class of the given name in the scope, then an error is
  // generated instead (cannot have a class and module of same name in same scope).
  //
  // Otherwise, a new module is created in the scope with the given name, and that
  // new instance is returned back (to be referenced at runtime).
  //
  // @param  scope [Module, Class] class or module this definition is inside
  // @param  id   [String] the name of the new (or existing) module
  //
  // @return [Module]
  function $allocate_module(name, module) {
    var constructor = function(){};
    if (module == null) module = constructor;

    if (name)
      $prop(constructor, 'displayName', name+'.constructor');

    $prop(module, '$$name', name);
    $prop(module, '$$prototype', constructor.prototype);
    $prop(module, '$$const', {});
    $prop(module, '$$is_module', true);
    $prop(module, '$$is_a_module', true);
    $prop(module, '$$cvars', {});
    $prop(module, '$$iclasses', []);
    $prop(module, '$$own_included_modules', []);
    $prop(module, '$$own_prepended_modules', []);
    // These are lazily set where needed:
    // $prop(module, '$$ancestors', [module]);
    // $prop(module, '$$ancestors_cache_version', null);
    // $prop(module, '$$cloned_from', []);

    $set_proto(module, Opal.Module.prototype);

    // (remember the module weakly for ObjectSpace.each_object(Module))
    var module_ref = new WeakRef(module);
    Opal.all_modules.push(module_ref);
    try { Opal.all_modules_registry.register(module, module_ref, module); } catch {}

    return module;
  };
  Opal.allocate_module = $allocate_module;

  // Optimization for a costly operation of prepending '$' to method names
  var jsid_cache = new Map();
  function $jsid(name) {
    var jsid = jsid_cache.get(name);
    if (!jsid) {
      jsid = '$' + name;
      jsid_cache.set(name, jsid);
    }
    return jsid;
  }
  Opal.jsid = $jsid;

  function $prepend_ary(first, second) {
    if (!second.$$is_array) second = $slice(second);
    return [first, ...second];
  }
  Opal.prepend_ary = $prepend_ary;

  // Require system
  // --------------

  Opal.modules         = {};
  Opal.loaded_features = ['runtime/boot'];
  Opal.current_dir     = '.';
  Opal.require_table   = {'runtime/boot': true};

  Opal.expand_module_path = function(path) {
    path = path.toString();
    let abs = /^[a-zA-Z]:(?:\\|\/)|^[\/\\]/.test(path),
        i = 0, new_parts = [], new_path,
        part, parts = path.split(/[/\/]/);

    for (; i < parts.length; i++) {
      part = parts[i];

      if (
        (part === nil) ||
        (part == ''  && ((new_parts.length === 0) || abs)) ||
        (part == '.' && ((new_parts.length === 0) || abs))
      ) {
        continue;
      }
      if (part == '..') new_parts.pop();
      else new_parts.push(part);
    }
    if (!abs && parts[0] != '.') new_parts.unshift('.');
    new_path = new_parts.join('/');
    if (abs) new_path = '/' + new_path;
    return new_path;
  }

  Opal.normalize = function(path) {
    var parts, part, new_parts = [], SEPARATOR = '/';

    if (Opal.current_dir !== '.') {
      path = Opal.current_dir.replace(/\/*$/, '/') + path;
    }

    path = path.replace(/^\.\//, '');
    path = path.replace(/\.(rb|opal|js)$/, '');
    parts = path.split(SEPARATOR);

    for (var i = 0, ii = parts.length; i < ii; i++) {
      part = parts[i];
      if (part === '') continue;
      (part === '..') ? new_parts.pop() : new_parts.push(part)
    }

    return new_parts.join(SEPARATOR);
  };

  Opal.loaded = function(path) {
    path = Opal.normalize(path);

    if (Opal.require_table[path]) {
      return;
    }

    Opal.loaded_features.push(path);
    Opal.require_table[path] = true;
  };

  Opal.load_normalized = function(path) {
    Opal.loaded(path);

    var module = Opal.modules[path];

    if (module) {
      // CRuby's file frames each start at default toplevel visibility and
      // leave no residue behind: a bare `private`/`public` at the top of a
      // required file never leaks into the files loaded after it (the
      // language/fixtures/def.rb file-level `private` once poisoned every
      // later top-level define_method in the process). Save the Object
      // toggles, start the body at the default state, and restore.
      var $Object = Opal.Object,
          vis_p = $Object.$$private_toggle,
          vis_r = $Object.$$protected_toggle,
          vis_m = $Object.$$module_function;
      $Object.$$private_toggle = $Object.$$protected_toggle = $Object.$$module_function = undefined;
      try {
        var retval = module(Opal);
        if (retval instanceof Promise) {
          // A special case of require having an async top:
          // We will need to await it.
          return retval.then($return_val(true));
        }
      } finally {
        $Object.$$private_toggle = vis_p;
        $Object.$$protected_toggle = vis_r;
        $Object.$$module_function = vis_m;
      }
    }
    else {
      var severity = Opal.config.missing_require_severity;
      var message  = 'cannot load such file -- ' + path;

      if (severity === "error") {
        Opal.raise(Opal.LoadError, message);
      }
      else if (severity === "warning") {
        console.warn('WARNING: LoadError: ' + message);
      }
    }

    return true;
  };

  Opal.load = function(path) {
    path = Opal.normalize(path);

    // CRuby's load re-reads and re-executes the file every time; the loader
    // decides whether the registered module is stale (a rewritten tmp file
    // must run its new content, an unchanged file keeps its module).
    if (Opal.platform?.load_file) {
      Opal.platform.load_file(path);
    }

    return Opal.load_normalized(path);
  };

  Opal.require = function(path) {
    path = Opal.normalize(path);

    if (Opal.require_table[path]) {
      return false;
    }

    if (Opal.platform?.load_file && !Opal.modules[path]) {
      Opal.platform.load_file(path);
    }

    return Opal.load_normalized(path);
  };

  Opal.last_promise = null;
  Opal.promise_unhandled_exception = false;

  // CRuby flushes the stdio buffers at exit, including the plain fall-off-
  // the-end one. The Ruby-level write buffer (IO#write with sync off) only
  // reaches the fd through IO#flush, so the queue drain runs this hook.
  // (misc.rb's run_end_procs_and_exit covers the Kernel#exit path.) The
  // $stderr buffer rides along: Warning.warn writes through $gvars.stderr,
  // so a compile-time warning would otherwise never reach the fd on a
  // clean exit (the mspec END-in-method probe answers "").
  Opal.io_flush_at_queue_tail = function () {
    var gvars = Opal.gvars;
    if (!gvars) return;
    for (const stream of [gvars.stdout, gvars.stderr]) {
      if (stream && stream.$flush) {
        try { stream.$flush(); } catch { /* a broken pipe still exits */ }
      }
    }
  };

  // Queue
  // -----

  // Uncaught exception handling, shared by the synchronous and the queued
  // path: SystemExit runs the at_exit blocks, a listener takes over if there
  // is one, otherwise the at_exit blocks run with $! set to the exception
  // and its report goes out after the walk (CRuby's shutdown order), which
  // run_end_procs_and_exit performs. An exception reports once: the uncaught
  // path and the CLI's trailing Kernel#exit can both reach the walk with
  // the same exception.
  Opal.print_uncaught_exception = function (error) {
    if (error && error.$$at_exit_reported) return;
    if (error) error.$$at_exit_reported = true;
    var message = error;
    if (Opal.respond_to && Opal.respond_to(error, '$full_message')) {
      message = error.$full_message();
    }
    // terser strips console.* from the exe bundles; the human reports go
    // straight to the fd.
    if (typeof process !== 'undefined' && process.stderr) {
      process.stderr.write(String(message) + '\n');
    } else {
      console.error(String(message));
    }
  };

  function $uncaught_exception(error) {
    if (error instanceof Opal.SystemExit) {
      // exit() raises SystemExit; run the at_exit blocks and exit with
      // its status (as the former Ruby CLI did).
      return Opal.run_end_procs_and_exit(error);
    }
    if (!(error && error.$$is_exception)) {
      // A raw JS throw of a non-Error value (an x-string bridge or a JS
      // library throwing a string or a plain object): the shutdown machinery
      // sends .nil? to this argument and parks it in $!, so it must be
      // Ruby-shaped - `uncaught.$nil? is not a function` died inside the
      // error handler instead of reporting the program's death. Raw JS
      // Errors need nothing here: Exception is bridged to Error, so
      // Error.prototype already carries $$is_exception and #backtrace reads
      // the JS .stack.
      var message = error && error.message !== undefined && error.message !== null
        ? String(error.message)
        : String(error);
      var klass = Opal.RuntimeError || Opal.Exception;
      if (klass) {
        error = klass.$new(message);
      } else {
        // Too early for corelib to have loaded: report the JS error (its own
        // stack is the useful trace) and still end with status 1.
        Opal.print_uncaught_exception(error);
        Opal.promise_unhandled_exception = true;
        Opal.recorded_exit_status = 1;
        return;
      }
    }
    if (Opal.uncaught_exception_listener) {
      return Opal.uncaught_exception_listener(error);
    }
    // An uncaught SignalException: CRuby runs the at_exit blocks and then
    // dies by the signal itself (the wait status is 128+signo, not exit 1).
    // The bare SignalException class also suppresses the report; Interrupt
    // and other subclasses still print it. The signal number and its bare
    // name ride for run_end_procs_and_exit's tail.
    if (Opal.SignalException && error instanceof Opal.SignalException && error.signo) {
      var bare = null,
        list = Opal.platform.process_sig_list;
      if (list) {
        // the bare name for the OS kill: the list's first entry with that
        // number, like the Ruby-level Hash#key
        for (const ent of list) if (ent[1] === error.signo) { bare = ent[0]; break; }
      }
      if (bare) {
        Opal.signal_death = bare;
        if (error.$$class === Opal.SignalException) Opal.signal_death_quiet = true;
      }
    }
    // An uncaught exception: CRuby runs the at_exit blocks first (with $!
    // set to the exception) and prints the report after them, status 1.
    // The CLI's trailing Kernel#exit reaches the walk again after this one;
    // the recorded status keeps that second sequence at 1 unless a handler
    // asks for another status (CRuby's single exit_status through shutdown).
    Opal.recorded_exit_status = 1;
    // Abort further execution.
    Opal.promise_unhandled_exception = true;
    return Opal.run_end_procs_and_exit(new Opal.SystemExit(1), error);
  }

  // Run a block of code, but if it returns a Promise, don't run the next
  // one, but queue it.
  Opal.queue = function(proc) {
    if (Opal.last_promise) {
      // The async path is taken only if anything before returned a
      // Promise(V2).
      Opal.last_promise = Opal.last_promise.then(function() {
        if (!Opal.promise_unhandled_exception) return proc(Opal);
      }).catch($uncaught_exception).then(function () {
        if (!Opal.promise_unhandled_exception) Opal.io_flush_at_queue_tail();
      });
      return Opal.last_promise;
    }
    else {
      try {
        var ret = proc(Opal);
        if (ret instanceof Promise) {
          Opal.last_promise = ret.then(function () {
            if (!Opal.promise_unhandled_exception) Opal.io_flush_at_queue_tail();
          });
        } else {
          Opal.io_flush_at_queue_tail();
        }
        return ret;
      }
      catch (error) {
        return $uncaught_exception(error);
      }
    }
  }

  // Initialization
  // --------------
  Opal.BasicObject = BasicObject = $allocate_class('BasicObject', null);
  Opal.Object      = _Object     = $allocate_class('Object', Opal.BasicObject);
  Opal.Module      = Module      = $allocate_class('Module', Opal.Object);
  Opal.Class       = Class       = $allocate_class('Class', Opal.Module);
  Opal.Opal                      = $allocate_module('Opal', Opal);
  Opal.Kernel      = Kernel      = $allocate_module('Kernel');

  $set_proto(Opal.BasicObject, Opal.Class.$$prototype);
  $set_proto(Opal.Object, Opal.Class.$$prototype);
  $set_proto(Opal.Module, Opal.Class.$$prototype);
  $set_proto(Opal.Class, Opal.Class.$$prototype);

  // BasicObject can reach itself, avoid const_set to skip the $$base_module logic
  BasicObject.$$const.BasicObject = BasicObject;

  // Assign basic constants
  $const_set(_Object, "BasicObject",  BasicObject);
  $const_set(_Object, "Object",       _Object);
  $const_set(_Object, "Module",       Module);
  $const_set(_Object, "Class",        Class);
  $const_set(_Object, "Opal",         Opal);
  $const_set(_Object, "Kernel",       Kernel);

  // Fix booted classes to have correct .class value
  BasicObject.$$class = Class;
  _Object.$$class     = Class;
  Module.$$class      = Class;
  Class.$$class       = Class;
  Opal.$$class        = Module;
  Kernel.$$class      = Module;

  // Make Kernel#require immediately available as it's needed to require all the
  // other corelib files.
  $prop(_Object.$$prototype, '$require', Opal.require);

  // Early add_stubs; will be replaced by runtime/method_missing
  // At this stage only require and autoload are called.
  Opal.add_stubs = function() {};

  // Instantiate the main object
  Opal.top = new _Object();

  // Nil
  Opal.NilClass = $allocate_class('NilClass', Opal.Object);
  $const_set(_Object, 'NilClass', Opal.NilClass);
  nil = Opal.nil = new Opal.NilClass();
  nil.$$id = nil_id;
  // (the id -> object back-ref for nil, set before any object_id call runs)
  Opal.id_register(nil, nil_id);
  nil.call = nil.apply = function() { Opal.raise(Opal.LocalJumpError, 'no block given'); };
  nil.$$frozen = true;
  nil.$$comparable = false;
  Object.seal(nil);

  // If enable-file-source-embed compiler option is enabled, each module loaded will add its
  // sources to this object
  Opal.file_sources = {};

  return Opal;
})();
