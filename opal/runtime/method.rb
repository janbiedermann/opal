# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: deny_frozen_access, prop, has_own, jsid, raise, ancestors, get_ancestors

module ::Opal
  # Method creation/deletion
  # ------------------------

  # Used to define methods on an object. This is a helper method, used by the
  # compiled source to define methods on special case objects when the compiler
  # can not determine the destination object, or the object is a Module
  # instance. This can get called by `Module#define_method` as well.
  #
  # ## Modules
  #
  # Any method defined on a module will come through this runtime helper.
  # The method is added to the module body, and the owner of the method is
  # set to be the module itself. This is used later when choosing which
  # method should show on a class if more than 1 included modules define
  # the same method. Finally, if the module is in `module_function` mode,
  # then the method is also defined onto the module itself.
  #
  # ## Classes
  #
  # This helper will only be called for classes when a method is being
  # defined indirectly; either through `Module#define_method`, or by a
  # literal `def` method inside an `instance_eval` or `class_eval` body. In
  # either case, the method is simply added to the class' prototype. A special
  # exception exists for `BasicObject` and `Object`. These two classes are
  # special because they are used in toll-free bridged classes. In each of
  # these two cases, extra work is required to define the methods on toll-free
  # bridged class' prototypes as well.
  #
  # ## Objects
  #
  # If a simple ruby object is the object, then the method is simply just
  # defined on the object as a singleton method. This would be the case when
  # a method is defined inside an `instance_eval` block.
  #
  # @param obj  [Object, Class] the actual obj to define method for
  # @param jsid [String] the JavaScript friendly method name (e.g. '$foo')
  # @param body [JS.Function] the literal JavaScript function used as method
  # @param blockopts [Object, Number] optional properties to set on the body
  # @return [null]
  def self.def(obj, jsid, body, blockopts)
    %x{
      $apply_blockopts(body, blockopts);

      // Special case for a method definition in the
      // top-level namespace: the def lands on Object as a PRIVATE method
      // (CRuby marks toplevel defs private at the definition site - the
      // frame visibility state starts private and a bare toplevel public
      // command flips it; define_method is not on this path, so a toplevel
      // define_method stays public as CRuby answers).
      if (obj === Opal.top) {
        var res = Opal.defn(Opal.Object, jsid, body);
        if (Opal.Object.$$private_toggle !== false) Opal.mark_private(Opal.Object, jsid);
        return res;
      }
      // if instance_eval is invoked on a module/class, it sets inst_eval_mod
      else if (!obj.$$eval && obj.$$is_a_module) {
        return Opal.defn(obj, jsid, body);
      }
      else {
        return Opal.defs(obj, jsid, body);
      }
    }
  end

  # Define method on a module or class (see Opal.def).
  def self.defn(mod, jsid, body, no_module_function)
    %x{
      $deny_frozen_access(mod);

      body.displayName = jsid;
      body.$$owner = mod;
      body.$$p = nil;

      var proto = mod.$$prototype;

      if (proto.hasOwnProperty('$$dummy')) {
        proto = proto.$$define_methods_on;
      }
      $prop(proto, jsid, body);

      // CRuby resets a redefined method's visibility: drop any earlier mark
      // on this table (the toggles and the initialize rule below re-mark)
      Opal.unmark_private(mod, jsid);
      Opal.unmark_protected(mod, jsid);
      Opal.unmark_public(mod, jsid);

      if (mod.$$is_module) {
        if (mod.$$module_function && !no_module_function) {
          // the toggle form makes both: the module copy AND the private
          // instance copy (CRuby's module_function def marks the instance
          // side private)
          Opal.defs(mod, jsid, body);
          Opal.mark_private(mod, jsid);
        }
        else if (mod.$$private_toggle || (no_module_function && mod.$$module_function)) {
          // an alias made under the module_function toggle gets the private
          // instance side but NO module copy (CRuby's "alias is not a
          // definition" rule the toggle specs pin)
          Opal.mark_private(mod, jsid);
        }
        else if (mod.$$protected_toggle) {
          Opal.mark_protected(mod, jsid);
        }

        let iclass;
        for (var i = 0, iclasses = mod.$$iclasses, length = iclasses.length; i < length; i++) {
          iclass = iclasses[i];
          $prop(iclass, jsid, body);
        }
      }
      else if (mod.$$private_toggle) {
        // a class body in the bare-private state: the def is private in CRuby
        Opal.mark_private(mod, jsid);
      }
      else if (mod.$$protected_toggle) {
        Opal.mark_protected(mod, jsid);
      }

      // initialize is private wherever a def defines it (CRuby's rule, and
      // it holds for modules too) - but NOT on singleton classes, where an
      // initialize (the module_function copy of one, `def o.initialize`) is
      // an ordinary public singleton method
      if (jsid === '$initialize' && !mod.$$singleton_of) {
        Opal.mark_private(mod, jsid);
      }

      // CRuby installs the copy hooks and respond_to_missing? private at
      // the definition site whatever the body's visibility toggle says (a
      // bare `public` before the def does not release them - only a named
      // public/protected command after it can); singleton defs stay public
      // (a probed `def o.respond_to_missing?` is a public singleton).
      if (!mod.$$singleton_of && (jsid === '$initialize_copy' || jsid === '$initialize_clone' ||
          jsid === '$initialize_dup' || jsid === '$respond_to_missing?')) {
        Opal.mark_private(mod, jsid);
      }

      // pinned visibility (the Kernel-function protocol): a name whose
      // visibility the runtime pins - CRuby keeps Kernel functions private
      // although corelib re-opens the Kernel module repeatedly, and each
      // re-definition would otherwise reset the mark to public
      if (Object.hasOwn(mod, '$$pin_names')) {
        var pv = mod.$$pin_names[jsid];
        if (pv === 'private') Opal.mark_private(mod, jsid);
        else if (pv === 'protected') Opal.mark_protected(mod, jsid);
      }

      const name = jsid.substr(1), singleton_of = mod.$$singleton_of;
      if (mod.$method_added && !mod.$method_added.$$stub && !singleton_of) {
        mod.$method_added(name);
      }
      else if (singleton_of && singleton_of.$singleton_method_added && !singleton_of.$singleton_method_added.$$stub) {
        singleton_of.$singleton_method_added(name);
      }

      return name;
    }
  end

  # Private-list bookkeeping (the *_instance_methods reporting). This is a
  # reporting-only model: Opal still has no visibility enforcement, so
  # respond_to? and dispatch stay permissive (the visibility filter family).
  # Class objects ride the JS prototype chain, so the list is always read
  # and written as an own property (Object.hasOwn).
  def self.mark_private(mod, jsid)
    %x{
      if (!Object.hasOwn(mod, '$$private_names')) mod.$$private_names = [];
      if (mod.$$private_names.indexOf(jsid) === -1) mod.$$private_names.push(jsid);
      if (Object.hasOwn(mod, '$$protected_names')) {
        var p = mod.$$protected_names.indexOf(jsid);
        if (p !== -1) mod.$$protected_names.splice(p, 1);
      }
      if (Object.hasOwn(mod, '$$public_names')) {
        var q = mod.$$public_names.indexOf(jsid);
        if (q !== -1) mod.$$public_names.splice(q, 1);
      }
      return null;
    }
  end

  def self.unmark_private(mod, jsid)
    %x{
      if (!Object.hasOwn(mod, '$$private_names')) return null;
      var i = mod.$$private_names.indexOf(jsid);
      if (i !== -1) mod.$$private_names.splice(i, 1);
      return null;
    }
  end

  def self.mark_protected(mod, jsid)
    %x{
      if (!Object.hasOwn(mod, '$$protected_names')) mod.$$protected_names = [];
      if (mod.$$protected_names.indexOf(jsid) === -1) mod.$$protected_names.push(jsid);
      if (Object.hasOwn(mod, '$$private_names')) {
        var p = mod.$$private_names.indexOf(jsid);
        if (p !== -1) mod.$$private_names.splice(p, 1);
      }
      if (Object.hasOwn(mod, '$$public_names')) {
        var q = mod.$$public_names.indexOf(jsid);
        if (q !== -1) mod.$$public_names.splice(q, 1);
      }
      return null;
    }
  end

  # A public CLONE mark (CRuby's entry copy): a visibility change of an
  # inherited method records the new visibility on the RECEIVER's table, so
  # the change shadows the ancestor's mark along the receiver's subtree
  # only. Public is the absence of a mark in the defining table, so a
  # publicized inherited name needs an explicit $$public_names entry.
  def self.mark_public(mod, jsid)
    %x{
      if (!Object.hasOwn(mod, '$$public_names')) mod.$$public_names = [];
      if (mod.$$public_names.indexOf(jsid) === -1) mod.$$public_names.push(jsid);
      if (Object.hasOwn(mod, '$$private_names')) {
        var p = mod.$$private_names.indexOf(jsid);
        if (p !== -1) mod.$$private_names.splice(p, 1);
      }
      if (Object.hasOwn(mod, '$$protected_names')) {
        var q = mod.$$protected_names.indexOf(jsid);
        if (q !== -1) mod.$$protected_names.splice(q, 1);
      }
      return null;
    }
  end

  def self.unmark_public(mod, jsid)
    %x{
      if (!Object.hasOwn(mod, '$$public_names')) return null;
      var i = mod.$$public_names.indexOf(jsid);
      if (i !== -1) mod.$$public_names.splice(i, 1);
      return null;
    }
  end

  # The live body behind a visibility-command clone (Module#public/private/
  # protected :name on an inherited name): CRuby's clone references the
  # original entry, so the definition it answers is the one currently at the
  # home table - found by walking mod's chain strictly below mod. Answers
  # undefined when the home entry is gone.
  def self.visibility_clone_body(mod, jsid)
    %x{
      var mods = Opal.ancestors(mod), i, p, f;
      for (i = mods.indexOf(mod) + 1; i < mods.length; i++) {
        p = mods[i].$$prototype;
        if (p && Object.hasOwn(p, jsid)) { f = Opal.effective_proto(mods[i])[jsid]; break; }
      }
      if (f === undefined || f.$$stub) return undefined;
      return f;
    }
  end

  # CRuby's effective visibility of a name at a class/module: walk the
  # Ruby ancestor order; the nearest table that either MARKS the name (a
  # def-site or clone mark) or owns its definition answers - a definition
  # in a nearer table resets visibility to public, a stub entry hides the
  # name (undefined). Answers [table, 'private'|'protected'|'public'] or
  # null when no lookup entry is reachable. With start_at_mod the walk
  # begins at mod's OWN position, skipping the modules prepended to mod -
  # CRuby's rb_export_method searches from RCLASS_ORIGIN, so a named
  # visibility command sees the class' own def before a prepended module's
  # (the "prepended module method to call super" pin).
  def self.resolve_visibility(mod, jsid, start_at_mod = false)
    %x{
      var mods = Opal.ancestors(mod), start = 0;
      if (start_at_mod) {
        var k = mods.indexOf(mod);
        if (k > 0) start = k;
      }
      for (var i = start; i < mods.length; i++) {
        var cmod = mods[i], proto = cmod.$$prototype;
        if (Object.hasOwn(proto, '$$dummy')) proto = proto.$$define_methods_on;
        if (Object.hasOwn(cmod, '$$private_names') && cmod.$$private_names.indexOf(jsid) !== -1)
          return [cmod, 'private'];
        if (Object.hasOwn(cmod, '$$protected_names') && cmod.$$protected_names.indexOf(jsid) !== -1)
          return [cmod, 'protected'];
        if (Object.hasOwn(cmod, '$$public_names') && cmod.$$public_names.indexOf(jsid) !== -1)
          return [cmod, 'public'];
        if (Object.hasOwn(proto, jsid)) {
          if (proto[jsid] && proto[jsid].$$stub) return null;
          return [cmod, 'public'];
        }
      }
      return null;
    }
  end

  def self.unmark_protected(mod, jsid)
    %x{
      if (!Object.hasOwn(mod, '$$protected_names')) return null;
      var i = mod.$$protected_names.indexOf(jsid);
      if (i !== -1) mod.$$protected_names.splice(i, 1);
      return null;
    }
  end

  # Define a singleton method on the given object (see Opal.def).
  def self.defs(obj, jsid, body, blockopts)
    %x{
      $apply_blockopts(body, blockopts);

      if (obj.$$is_string || obj.$$is_number) {
        $raise(Opal.TypeError, "can't define singleton");
      }
      // CRuby refuses with a FrozenError naming the receiver itself, before
      // the (sealed, and here frozen) singleton class is ever written to -
      // but nil/true/false are allowed special cases (CRuby answers
      // def nil.foo the method, FrozenError only for ordinary frozen
      // objects; numbers and symbols fall to "can't define singleton"
      // above).
      if (obj.$$frozen && obj !== nil && obj !== true && obj !== false) {
        $deny_frozen_access(obj);
      }
      return Opal.defn(Opal.get_singleton_class(obj), jsid, body);
    }
  end

  # Since JavaScript has no concept of modules, we create proxy classes
  # called `iclasses` that store copies of methods loaded. We need to
  # update them if we remove a method.
  def self.remove_method_from_iclasses(obj, jsid)
    %x{
      if (obj.$$is_module) {
        for (var i = 0, iclass, iclasses = obj.$$iclasses, length = iclasses.length; i < length; i++) {
          iclass = iclasses[i];
          delete iclass[jsid];
        }
      }
    }
  end

  # Called from #remove_method.
  def self.rdef(obj, jsid)
    %x{
      if (!$has_own(obj.$$prototype, jsid)) {
        $raise(Opal.NameError, "method '" + jsid.substr(1) + "' not defined in " + obj.$name());
      }

      delete obj.$$prototype[jsid];

      Opal.remove_method_from_iclasses(obj, jsid);

      if (obj.$$is_singleton) {
        if (obj.$$prototype.$singleton_method_removed && !obj.$$prototype.$singleton_method_removed.$$stub) {
          obj.$$prototype.$singleton_method_removed(jsid.substr(1));
        }
      }
      else {
        if (obj.$method_removed && !obj.$method_removed.$$stub) {
          obj.$method_removed(jsid.substr(1));
        }
      }
    }
  end

  # Called from #undef_method.
  def self.udef(obj, jsid)
    %x{
      if (!obj.$$prototype[jsid] || obj.$$prototype[jsid].$$stub) {
        $raise(Opal.NameError, "method '" + jsid.substr(1) + "' not defined in " + obj.$name());
      }

      Opal.add_stub_for(obj.$$prototype, jsid);

      Opal.remove_method_from_iclasses(obj, jsid);

      if (obj.$$is_singleton) {
        if (obj.$$prototype.$singleton_method_undefined && !obj.$$prototype.$singleton_method_undefined.$$stub) {
          obj.$$prototype.$singleton_method_undefined(jsid.substr(1));
        }
      }
      else {
        if (obj.$method_undefined && !obj.$method_undefined.$$stub) {
          obj.$method_undefined(jsid.substr(1));
        }
      }
    }
  end

  def self.alias(obj, name, old, definition_name = nil)
    %x{
      function is_method_body(body) {
            return (typeof(body) === "function" && !body.$$stub);
      }

      // Ruby 4.1 deprecated the two alias resolutions CRuby used to do
      // silently; both go through rb_warn_scheduled_deprecation, gated on
      // deprecation_warning_enabled() - $VERBOSE not nil AND
      // Warning[:deprecated] true (mspec turns the category on, the
      // complain matcher only lowers $VERBOSE to false) - and reach
      // Warning.warn with category :deprecated. Kernel#warn keeps the
      // $VERBOSE-nil part of that gate, so only the category is checked
      // here; 'warning: ' rides the message (Kernel#warn adds no prefix
      // without uplevel:).
      function warn_alias_deprecation(mesg) {
        var W = Opal.Warning;
        if (W != null && W['$[]'] && W['$[]']('deprecated') === true)
          Opal.Kernel.$warn('warning: ' + mesg +
            ' is deprecated and will be removed in Ruby 4.3');
      }

      // rb_class_path's answer: the name, or the #<Class:0x...>-style
      // inspect for an anonymous entry.
      function entry_label(entry) {
        var label = entry.$name();
        if (label == null || label === nil) label = entry.$inspect();
        return label.valueOf();
      }

      var id     = $jsid(name),
          old_id = $jsid(old),
          body,
          alias;

      // Aliasing on main means aliasing on Object...
      if (obj.$$prototype === undefined) {
        obj = Opal.Object;
      }

      body = obj.$$prototype[old_id];

      // When running inside #instance_eval the alias refers to class methods.
      if (obj.$$eval) {
        return Opal.alias(Opal.get_singleton_class(obj), name, old);
      }

      if (!is_method_body(body)) {
        var ancestor = obj.$$super;

        while (typeof(body) !== "function" && ancestor) {
          body     = ancestor[old_id];
          ancestor = ancestor.$$super;
        }

        if (!is_method_body(body) && obj.$$is_module) {
          // try to look into Object
          body = Opal.Object.$$prototype[old_id]
          if (is_method_body(body)) {
            // a module alias whose original only exists through the Object
            // fallback (to_s, !, object_id...) - deprecated in 4.1, gone in 4.3
            warn_alias_deprecation("the fallback to Object for alias of '" +
              old.valueOf() + "' in module '" + entry_label(obj) + "'");
          }
        }

        if (!is_method_body(body)) {
          $raise(Opal.NameError, "undefined method `" + old + "' for class `" + obj.$name() + "'")
        }
      }

      // The prepended-module deprecation names the module only when the
      // original entry sits in the aliasing entry's OWN prepend segment:
      // CRuby's rb_add_alias scans RCLASS_SUPER(target) up to the
      // definition window for the owner, so a module prepended to an
      // ANCESTOR stays silent (probed). A non-dummy prototype has no own
      // prepend segment (prepend makes it a dummy), and the walk stops at
      // the dummy's $$define_methods_on entry - the target's own methods -
      // never reaching the ancestors' embedded chains.
      if ($has_own(obj.$$prototype, '$$dummy')) {
        var own_entry = obj.$$prototype.$$define_methods_on,
            holder = Object.getPrototypeOf(obj.$$prototype);
        while (holder && holder !== own_entry && !Object.hasOwn(holder, old_id))
          holder = Object.getPrototypeOf(holder);
        if (holder && holder !== own_entry && holder.$$prepended === true)
          warn_alias_deprecation('aliasing ' + entry_label(obj) + '#' +
            old.valueOf() + ' defined in a prepended module ' +
            entry_label(holder.$$module));
      }

      // The definition-site name the source slot carries, read before the
      // unwrap below (an alias wrapper is what sits in the prototype).
      var src_stamp = body.$$original_name;

      // If the body is itself an alias use the original body
      // to keep the max depth at 1.
      if (body.$$alias_of) body = body.$$alias_of;

      // We need a wrapper because otherwise properties
      // would be overwritten on the original body.
      alias = Opal.wrap_method_body(body);

      // Try to make the browser pick the right name
      alias.displayName  = name;
      alias.$$alias_of   = body;
      alias.$$alias_name = name;
      // the slot name the alias was made from (UnboundMethod#super_method
      // searches the chain by the original definition's name)
      alias.$$source_name = old;

      // The definition-site name for Method#original_name: an alias chain
      // keeps the name the source slot carried (its own stamp, or the old
      // name when the source is a plain def), so foo/alias bar/alias baz
      // all answer foo, as in CRuby. The optional fourth argument is the
      // override CRuby's separate-definition pairs need - Kernel#is_a?
      // and Kernel#kind_of? share one implementation but each keeps its
      // own name there.
      alias.$$original_name = (definition_name === undefined || definition_name === nil) ?
        (src_stamp !== undefined ? src_stamp : old) : definition_name;

      // A reflective body reads the frame slot; the wrapper hands over the
      // name of this slot so __callee__ answers the name the call used.
      if (body.$$reflective) {
        alias.$$reflective_stamp = typeof name === "string" ? name : String(name);
      }

      // CRuby's alias is not a definition: under the module_function toggle
      // it gets the private marking (defn does it) but NO module copy
      // (the no_module_function flag).
      Opal.defn(obj, id, alias, true);

      // CRuby's alias entry carries the source's effective visibility at
      // the alias moment: aliasing a private method is private, aliasing
      // it before the `private :name` command is not (probed pair).
      var vis = Opal.resolve_visibility(obj, old_id);
      if (vis !== null && vis[1] !== 'public') {
        if (vis[1] === 'private') Opal.mark_private(obj, id);
        else Opal.mark_protected(obj, id);
      }

      return obj;
    }
  end

  def self.alias_native(obj, name, native_name)
    %x{
      var id   = $jsid(name),
          body = obj.$$prototype[native_name];

      if (typeof(body) !== "function" || body.$$stub) {
        $raise(Opal.NameError, "undefined native method `" + native_name + "' for class `" + obj.$name() + "'")
      }

      Opal.defn(obj, id, body);

      return obj;
    }
  end

  def self.wrap_method_body(body)
    %x{
      var wrapped = function() {
        var block = wrapped.$$p;

        wrapped.$$p = nil;

        // (a reflective body stamps the frame slot itself and takes the
        // name from the pending one: an alias calls the shared body, but
        // the call came in under this slot's name - see call_specials.mjs)
        if (wrapped.$$reflective_stamp !== undefined) {
          Opal.pending_method = wrapped.$$reflective_stamp;
        }

        return Opal.send(this, body, arguments, block);
      };

      // Assign the 'length' value with defineProperty because
      // in strict mode the property is not writable.
      // It doesn't work in older browsers (like Chrome 38), where
      // an exception is thrown breaking Opal altogether.
      try {
        Object.defineProperty(wrapped, 'length', { value: body.length });
      } catch {}

      wrapped.$$arity           = body.$$arity == null ? body.length : body.$$arity;
      wrapped.$$parameters      = body.$$parameters;
      wrapped.$$source_location = body.$$source_location;

      return wrapped;
    }
  end

  # Method arguments
  # ----------------

  # Arity count error dispatcher for methods
  #
  # @param actual [Fixnum] number of arguments given to method
  # @param expected [Fixnum] expected number of arguments
  # @param object [Object] owner of the method +meth+
  # @param meth [String] method name that got wrong number of arguments
  # @raise [ArgumentError]
  def self.ac(actual, expected, object, meth)
    %x{
      $raise(Opal.ArgumentError, 'wrong number of arguments (given ' + actual + ', expected ' + expected + ')')
    }
  end

  # Method iteration
  # ----------------

  def self.is_method(prop)
    `prop[0] === '$' && prop[1] !== '$'`
  end

  def self.instance_methods(mod)
    %x{
      var processed = { __proto__: null }, results = [], ancestors = $ancestors(mod);

      for (var i = 0, l = ancestors.length; i < l; i++) {
        var ancestor = ancestors[i],
            proto = ancestor.$$prototype;

        if (proto.hasOwnProperty('$$dummy')) {
          proto = proto.$$define_methods_on;
        }

        var props = Object.getOwnPropertyNames(proto);

        for (var j = 0, ll = props.length; j < ll; j++) {
          var prop = props[j];

          if (processed[prop]) {
            continue;
          }
          if (Opal.is_method(prop)) {
            var method = proto[prop];

            if (!method.$$stub) {
              // Module#instance_methods answers public and protected names
              // only; resolve each through the receiver's chain, so a private
              // mark - at the definition or as a clone override - drops it
              var rv = Opal.resolve_visibility(mod, prop);
              if (rv === null || rv[1] === 'private') {
                processed[prop] = true;
                continue;
              }
              var method_name = prop.slice(1);
              results.push(method_name);
            }
          }
          processed[prop] = true;
        }
      }

      return results;
    }
  end

  def self.own_instance_methods(mod)
    %x{
      var results = [],
          proto = mod.$$prototype;

      if (proto.hasOwnProperty('$$dummy')) {
        proto = proto.$$define_methods_on;
      }

      var props = Object.getOwnPropertyNames(proto);

      for (var i = 0, length = props.length; i < length; i++) {
        var prop = props[i];

        if (Opal.is_method(prop)) {
          var method = proto[prop];

          if (!method.$$stub && !(Object.hasOwn(mod, '$$private_names') && mod.$$private_names.indexOf(prop) !== -1)) {
            var method_name = prop.slice(1);
            results.push(method_name);
          }
        }
      }

      // a publicized inherited name (CRuby's clone entry) IS an entry of
      // this table: it belongs to the own public list too
      if (Object.hasOwn(mod, '$$public_names')) {
        for (var k = 0; k < mod.$$public_names.length; k++) {
          var pid = mod.$$public_names[k];
          if (!Opal.is_method(pid)) continue;
          if (Object.hasOwn(proto, pid) && proto[pid].$$stub) continue; // own undef hides it
          var pname = pid.slice(1);
          if (results.indexOf(pname) === -1) results.push(pname);
        }
      }

      return results;
    }
  end

  def self.methods(obj)
    `Opal.instance_methods(obj.$$meta || obj.$$class)`
  end

  def self.own_methods(obj)
    `obj.$$meta ? Opal.own_instance_methods(obj.$$meta) : []`
  end

  def self.receiver_methods(obj)
    %x{
      var mod = Opal.get_singleton_class(obj);
      var singleton_methods = Opal.own_instance_methods(mod);
      var instance_methods = Opal.own_instance_methods(mod.$$super);
      return [...singleton_methods, ...instance_methods];
    }
  end

  # The visibility the RECEIVER resolves a name with (public/private/
  # protected), or null when no lookup entry is reachable (or the entry is
  # a stub - the JS-level found-body check stays the caller's). The
  # singleton class answers through the meta when one exists (never
  # materializing it), the plain class otherwise.
  def self.receiver_visibility(obj, jsid)
    %x{
      var rv;
      var meta = obj.$$meta;
      if (meta != null && meta !== nil)
        rv = Opal.resolve_visibility(meta, jsid);
      else if (obj.$$class != null && obj.$$class !== nil)
        rv = Opal.resolve_visibility(obj.$$class, jsid);
      else
        return null;
      return rv === null ? null : rv[1];
    }
  end

  # Kernel#private_methods / #protected_methods: the visibility mark lists
  # along the receiver's singleton chain (all), or the singleton's own plus
  # the receiver class' own (the CRuby all=false shape: an included or
  # prepended module's marks stay out). Every candidate is reported only if
  # the receiver RESOLVES it with that visibility (a nearer public clone or
  # an undef/stub nearer in the chain drops the name).
  def self.receiver_visibility_methods(obj, kind, all)
    %x{
      var names = [], seen = #{{}};
      var list = kind === 'private' ? '$$private_names' : '$$protected_names';
      var collect = function (mod) {
        if (!Object.hasOwn(mod, list)) return;
        var marks = mod[list];
        for (var j = 0; j < marks.length; j++) {
          var id = marks[j], n = id.substr(1);
          if (Object.hasOwn(seen, n)) continue;
          seen[n] = true;
          var rv = Opal.resolve_visibility(singleton, id);
          if (rv !== null && rv[1] === kind) names.push(n);
        }
      };
      // A primitive (Integer/String/true/false/nil) can have no singleton
      // class: its lists come from its own class, never a materialized meta.
      var prim = typeof obj === 'number' || typeof obj === 'string' ||
        obj === true || obj === false || obj === nil;
      var singleton = obj.$$meta || (prim ? obj.$$class : Opal.get_singleton_class(obj));
      if (Opal.truthy(#{all})) {
        var mods = singleton.$ancestors();
        for (var m = 0; m < mods.length; m++) collect(mods[m]);
      } else {
        collect(singleton);
        if (prim) return names;
        // CRuby (probed 4.0.9): a class object's all=false list walks the
        // whole singleton superclass chain - a superclass' singleton marks
        // show on the subclass (ReflectSpecs' ds_pri pins it) - and ends on
        // the first non-singleton class in the chain (its own table only:
        // Object's Kernel methods stay out). For an ordinary object that
        // first non-singleton class is obj.$$class, already collected.
        var sup = singleton.$$super;
        while (sup != null && sup !== nil && sup.$$is_singleton) {
          collect(sup);
          sup = sup.$$super;
        }
        if (sup != null && sup !== nil) collect(sup);
        else collect(obj.$$class);
      }
      return names;
    }
  end

  # Super call
  # ----------

  # The prototype that actually holds a class's methods: for bridged
  # numeric subclasses (Integer/Float/Numeric share the native Number
  # table) that is the native table, redirected through the prepend dummy
  # when one has been made.
  def self.effective_proto(mod)
    %x{
      var proto = mod.$$prototype;
      if (mod.$$is_number_class && !$has_own(proto, '$$is_number')) {
        proto = #{::Number}.$$prototype;
      }
      if (proto.hasOwnProperty('$$dummy')) {
        proto = proto.$$define_methods_on;
      }
      return proto;
    }
  end

  # Super dispatcher
  def self.find_super(obj, mid, current_func, defcheck, allow_stubs)
    %x{
      var jsid = $jsid(mid), ancestors, ancestor, super_method, method_owner, current_index = -1, i;

      ancestors = $get_ancestors(obj);
      method_owner = current_func.$$owner;

      for (i = 0; i < ancestors.length; i++) {
        ancestor = ancestors[i];
        if (ancestor === method_owner || ($has_own(ancestor, '$$cloned_from') && ancestor.$$cloned_from.indexOf(method_owner) !== -1)) {
          current_index = i;
          break;
        }
      }

      for (i = current_index + 1; i < ancestors.length; i++) {
        ancestor = ancestors[i];
        var proto = Opal.effective_proto(ancestor);

        if (proto.hasOwnProperty(jsid)) {
          super_method = proto[jsid];
          break;
        }
      }

      if (!defcheck && super_method && super_method.$$stub && obj.$method_missing.$$pristine) {
        // method_missing hasn't been explicitly defined
        // the message stays lazy (nil): NoMethodError#message formats
        // "no superclass method" from the name and receiver. NB: pass the
        // constructor args through $raise (it builds klass.$new with all
        // but the first), never a prebuilt exception with $raise(exc, x) -
        // the two-arg form builds klass.$new(x) and throws the message away
        $raise(Opal.NoMethodError, nil, mid, [], Opal.hash({receiver: obj, super_method: true}));
      }

      return (super_method.$$stub && !allow_stubs) ? null : super_method;
    }
  end

  # Iter dispatcher for super in a block
  def self.find_block_super(obj, jsid, current_func, defcheck, implicit)
    %x{
      var call_jsid = jsid;

      if (!current_func) {
        $raise(Opal.RuntimeError, "super called outside of method");
      }

      if (implicit && current_func.$$define_meth) {
        $raise(Opal.RuntimeError,
          "implicit argument passing of super from method defined by define_method() is not supported. " +
          "Specify all arguments explicitly"
        );
      }

      if (current_func.$$def) {
        call_jsid = current_func.$$jsid;
      }

      return Opal.find_super(obj, call_jsid, current_func, defcheck);
    }
  end

  # The method protocol of defined?(recv.name) when the slot is missing
  # (CRuby's eval.c): ask the receiver's respond_to? whether it answers
  # respond_to_missing?, then ask respond_to_missing?(name, false) itself.
  # A respond_to? that takes exactly one positional parameter is the
  # deprecated signature: CRuby warns (only when the :deprecated category
  # is on) and then calls it with the single argument it declares - its C
  # dispatch never over-sends, so under our -A arity checks the argument
  # count must follow the signature.
  def self.defined_respond_to_p(recv, name)
    %x{
      var rt = recv['$respond_to?'];
      if (!rt || rt.$$stub) return false;

      // (takes_one, takes_two): what the signature can receive.
      function rt_arity(fn) {
        var p = fn.$$parameters;
        if (p) {
          var req = 0, others = 0, rest = false;
          for (var i = 0; i < p.length; i++) {
            switch (p[i][0]) {
              case 'req': req++; break;
              case 'block': break;
              case 'rest': case 'kwrest': rest = true; break;
              default: others++;
            }
          }
          return { one: req === 1 && !others && !rest,
                   two: rest || req + others >= 2 };
        }
        // compiled without -A: no parameter metadata, declared positionals only
        return { one: fn.length === 1, two: fn.length >= 2 };
      }

      var arity = rt_arity(rt);

      // The category gate comes first: CRuby never builds the message (no
      // #to_s, no class label) while :deprecated is off.
      if (arity.one && Opal.Warning && Opal.Warning['$[]']('deprecated') === true) {
        // CRuby labels a plain receiver by class ("Klass#") and one with a
        // singleton class by its inspect shape ("#<Object:0x...>."), never
        // through the receiver's own #to_s. CRuby's second line names the
        // respond_to? definition site ("respond_to? is defined here") with a
        // file:line stamp; our defs carry stamps only under
        // --enable-source-location, so the line goes out without a location -
        // mspec's complain matcher matches the signature text, not the site.
        var label;
        if (recv.$$meta) {
          label = '#<' + recv.$$class.$to_s() + ':0x' + Opal.id(recv).toString(16) + '>.';
        } else {
          label = recv.$$class.$to_s() + '#';
        }
        Opal.Kernel.$warn(label + 'respond_to?(:respond_to_missing?) uses the deprecated ' +
          'method signature, which takes one parameter\nrespond_to? is defined here');
      }

      var rtm = recv['$respond_to_missing?'];
      if (!rtm || rtm.$$stub) return false;

      var has_hook = arity.one ?
        recv['$respond_to?']('respond_to_missing?') :
        recv['$respond_to?']('respond_to_missing?', true);
      if (!has_hook) return false;
      return !!recv['$respond_to_missing?'](name, false);
    }
  end

  # The Kernel#__dir__ target (CRuby's f_current_dirname with
  # rb_current_realfilepath): the dirname of the file the calling code was
  # compiled from, expanded to a real path. An eval frame has no real file:
  # "(eval)" and the implicit "(eval at FILE:LINE)" marker answer nil, and
  # a caller-given filename (eval "...", nil, "foo.rb") stays as written,
  # dirname and all. A loaded file takes its realpath - and since a
  # requirable name has no extension, the .rb is put back for the probe.
  def self.dir_of_file(path, loaded = true)
    return nil if path == "(eval)"
    return nil if path.start_with?("(eval ") && path.end_with?(")")

    unless loaded
      return ::File.dirname(path)
    end

    real =
      begin
        ::File.realpath(path)
      rescue ::SystemCallError, ::NotImplementedError
        # (browser platforms answer NotImplementedError for realpath - the
        # expand_path fallback below is the honest dirname there)
        begin
          # (the JS concatenation, not "…#{}…" : this file boots before
          # runtime/string defines Opal.dstr, so the helper line here would
          # capture an undefined $dstr for the whole process)
          ::File.realpath(`String(#{path}) + ".rb"`)
        rescue ::SystemCallError, ::NotImplementedError
          ::File.expand_path(path)
        end
      end
    ::File.dirname(real)
  end

  # The allocator CRuby's clone/dup use (rb_obj_alloc): the receiver's class
  # own internal factory, never a user-level `def self.allocate`. A
  # module-ish object takes Module's factory, which builds the JavaScript
  # constructor that carries its method prototype; Class#clone/#dup have
  # their own paths for class objects.
  def self.internal_copy_allocate(obj)
    %x{
      var body = obj.$$is_a_module ? Opal.Module['$allocate'] : Opal.Class.$$prototype['$allocate'];
      return body.call(obj.$$class);
    }
  end

  def self.apply_blockopts(block, blockopts)
    %x{
      if (typeof(blockopts) === 'number') {
        block.$$arity = blockopts;
      }
      else if (typeof(blockopts) === 'object') {
        Object.assign(block, blockopts);
      }
    }
  end

  `var $apply_blockopts = Opal.apply_blockopts`
end

::Opal
