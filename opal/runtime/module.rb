# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: prop, raise, Object, allocate_module, const_get_name, const_lookup_ancestors, ancestors, const_set, set_proto, has_own, const_loc_key

module ::Opal
  %x{
    // TracePoint support
    // ------------------
    //
    // Support for `TracePoint.trace(:class) do ... end` and `:end`
    Opal.trace_class = false;
    Opal.tracers_for_class = [];

    Opal.trace_end = false;
    Opal.tracers_for_end = [];
  }

  # Unified tracer invoker for TracePoint events backed by Opal.tracers_for_<event>
  # @param event [String,Symbol] e.g., 'class' or 'end'
  # @param klass_or_module [Module,Class]
  def self.invoke_tracers_for(event, klass_or_module)
    %x{
      var key = 'tracers_for_' + event,
          list = Opal[key] || [],
          i, ii, tracer;

      for(i = 0, ii = list.length; i < ii; i++) {
        tracer = list[i];
        // annotate current event for the callback
        tracer.trace_object = klass_or_module;
        tracer.block.$call(tracer);
      }
    }
  end

  # Module definition helper used by the compiler
  #
  # Defines or fetches a module (like `Opal.module`) and, if a body callback is
  # provided, evaluates the module body via that callback passing `self` and the
  # updated `$nesting` array. The return value of the callback becomes the
  # value of the module expression; when no callback is given the expression
  # evaluates to `nil`.
  # The +file+ and +line+ arguments (one file-level temp and a literal line
  # at each call site) build the ['file', line] stamp the constant registry
  # keeps for CRuby's "previous definition of X was here" TypeError line.
  def self.module_def(scope, name, body, parent_nesting, file, line, qualified)
    %x{
      if (qualified) Opal.check_private_const(scope, name);
      var module = Opal.module(scope, name, file == null ? null : [file, line]);

      if (body != null) {
        var ret;
        // body-scope visibility state, as in class bodies (klass_def)
        var vis_p = module.$$private_toggle, vis_r = module.$$protected_toggle,
            vis_m = module.$$module_function;
        module.$$private_toggle = false;
        module.$$protected_toggle = false;
        module.$$module_function = false;
        try {
          if (body.length == 1) {
            ret = body(module);
          }
          else {
            ret = body(module, [module, ...parent_nesting]);
          }
        }
        finally {
          module.$$private_toggle = vis_p;
          module.$$protected_toggle = vis_r;
          module.$$module_function = vis_m;
        }

        if (Opal.trace_end) {
          if (ret && typeof ret.then === 'function') {
            return ret.then(function(value){ Opal.invoke_tracers_for('end', module); return value; });
          } else {
            Opal.invoke_tracers_for('end', module);
          }
        }

        return ret;
      } else {
        if (Opal.trace_end) { Opal.invoke_tracers_for('end', module); }
      }

      return nil;
    }
  end

  def self.find_existing_module(scope, name)
    %x{
      var module = $const_get_name(scope, name);
      if (module == null && scope === $Object)
        module = $const_lookup_ancestors($Object, name);

      if (module) {
        if (!module.$$is_module && module !== $Object) {
          // CRuby appends the previous definition's site when it is known
          var msg = name + " is not a module";
          var prev = Opal.const_locations[$const_loc_key(scope, name)];
          if (prev) msg += "\n" + prev[0] + ":" + prev[1] + ": previous definition of " + name + " was here";
          $raise(Opal.TypeError, msg);
        }
      }

      return module;
    }
  end

  # The +loc+ argument is the ['file', line] definition stamp kept for
  # CRuby's "previous definition of X was here" TypeError line.
  def self.module(scope, name, loc)
    %x{
      var module;

      if (scope == null || scope === '::') {
        // Global scope
        scope = $Object;
      } else if (!scope.$$is_class && !scope.$$is_module) {
        // CRuby refuses a constant path whose base is not a class/module
        $raise(Opal.TypeError, Opal.$inspect(scope) + " is not a class/module");
      }

      module = Opal.find_existing_module(scope, name);

      if (module == null) {
        // Module doesnt exist, create a new one...
        module = $allocate_module(name);
        // no_warn: CRuby's module keyword never warns over an existing
        // (wrong-kind) constant, it raises with a "previous definition"
        // note instead.
        $const_set(scope, name, module, loc == null ? null : loc[0], loc == null ? null : loc[1], true);
      }

      if (Opal.trace_class) { Opal.invoke_tracers_for('class', module); }

      return module;
    }
  end

  # Include & Prepend
  # -----------------

  def self.is_root(proto)
    `proto.hasOwnProperty('$$iclass') && proto.hasOwnProperty('$$root')`
  end

  def self.own_included_modules(mod)
    %x{
      var result = [], module, proto;
      if ($has_own(mod.$$prototype, '$$dummy')) {
        proto = Object.getPrototypeOf(mod.$$prototype.$$define_methods_on);
      } else {
        proto = Object.getPrototypeOf(mod.$$prototype);
      }

      while (proto) {
        if (proto.hasOwnProperty('$$class')) {
          // superclass
          break;
        }
        module = Opal.proto_to_module(proto);
        if (module) {
          result.push(module);
        }
        proto = Object.getPrototypeOf(proto);
      }

      return result;
    }
  end

  def self.own_prepended_modules(mod)
    %x{
      var result = [], module, proto = Object.getPrototypeOf(mod.$$prototype);

      if (mod.$$prototype.hasOwnProperty('$$dummy')) {
        while (proto) {
          if (proto === mod.$$prototype.$$define_methods_on) {
            break;
          }

          module = Opal.proto_to_module(proto);
          if (module) {
            result.push(module);
          }

          proto = Object.getPrototypeOf(proto);
        }
      }

      return result;
    }
  end

  # The actual inclusion of a module into a class.
  #
  # ## Class `$$parent` and `iclass`
  #
  # To handle `super` calls, every class has a `$$parent`. This parent is
  # used to resolve the next class for a super call. A normal class would
  # have this point to its superclass. However, if a class includes a module
  # then this would need to take into account the module. The module would
  # also have to then point its `$$parent` to the actual superclass. We
  # cannot modify modules like this, because it might be included in more
  # then one class. To fix this, we actually insert an `iclass` as the class'
  # `$$parent` which can then point to the superclass. The `iclass` acts as
  # a proxy to the actual module, so the `super` chain can then search it for
  # the required method.
  #
  # @param module [Module] the module to include
  # @param includer [Module] the target class to include module into
  # @return [null]

  # The reverse edges of Module#descendants: the classes and modules that
  # directly include or prepend this module. Recorded at the
  # append_features/prepend_features methods, the single seams every
  # include/prepend runs through; extend targets a singleton class and
  # refinements refuse the public forms, and descendants never answers
  # those, so no edge is kept for them.
  def self.record_includer(mod, includer)
    %x{
      if (includer.$$singleton_of !== undefined && includer.$$singleton_of !== nil) return;
      if (mod.$$is_refinement || includer.$$is_refinement) return;
      var list = mod.$$includers || (mod.$$includers = []);
      var rebuilt = [], i, ref, d, found = false;
      for (i = 0; i < list.length; i++) {
        ref = list[i];
        d = ref.deref();
        if (d === undefined) continue;
        if (d === includer) { found = true; continue; }
        rebuilt.push(ref);
      }
      if (found) return;
      rebuilt.push(new WeakRef(includer));
      mod.$$includers = rebuilt;
    }
  end

  def self.append_features(mod, includer)
    %x{
      var module_ancestors = $ancestors(mod);
      var iclasses = [];

      if (module_ancestors.indexOf(includer) !== -1) {
        $raise(Opal.ArgumentError, 'cyclic include detected');
      }

      // CRuby: including a module already present in the receiver's
      // ancestor chain changes nothing. (New modules an already-included
      // module gains later reach every chain that embedded it through
      // propagate_included at the time that include happens, not by
      // re-including.)
      if ($ancestors(includer).indexOf(mod) !== -1) {
        return null;
      }

      // copies of the includer already embedded in other chains, updated
      // below once this include lands (classes have none: no $$iclasses)
      var embedded = includer.$$iclasses ? includer.$$iclasses.slice(0) : [];

      for (var i = 0, length = module_ancestors.length; i < length; i++) {
        var ancestor = module_ancestors[i], iclass = Opal.create_iclass(ancestor);
        $prop(iclass, '$$included', true);
        iclasses.push(iclass);
      }
      var chain = Opal.chain_iclasses(iclasses),
          start_chain_after,
          end_chain_on;

      // includer -> chain.first -> ...chain... -> chain.last -> includer.parent
      start_chain_after = includer.$$prototype;
      if ($has_own(start_chain_after, '$$dummy')) {
        start_chain_after = start_chain_after.$$define_methods_on;
      }
      end_chain_on = Object.getPrototypeOf(start_chain_after);

      $set_proto(start_chain_after, chain.first);
      $prop(chain.first, '$$chain_parent', start_chain_after);
      $set_proto(chain.last, end_chain_on);
      if (end_chain_on != null && end_chain_on.hasOwnProperty('$$iclass')) {
        $prop(end_chain_on, '$$chain_parent', chain.last);
      }

      // A module object's singleton class inherits from the module object
      // in CRuby, so an include into the module shows in its singleton's
      // ancestors (the `extend self` + later `include` shape). Opal models
      // the singleton as a separate chain, so mirror the include onto it -
      // through Opal.append_features directly, which keeps the
      // append_features hook off the metaclass path. Only for module
      // objects: class objects' singletons chain through the superclass'
      // singleton, which already carries the module.
      if (includer.$$is_module && !includer.$$is_class && includer.$$meta &&
          $ancestors(includer.$$meta).indexOf(mod) === -1) {
        // Opal.$append_features, not the $append_features helper: the
        // method slot on ::Opal is live at call time, the boot-time
        // helper binding reads the undefined Opal.append_features slot
        Opal.$append_features(mod, includer.$$meta);
      }

      // recalculate own_included_modules cache
      includer.$$own_included_modules = Opal.own_included_modules(includer);

      Opal.const_cache_version++;

      // CRuby's model keeps a module's own includes visible everywhere it
      // was embedded: b.include(a); a.include(x) shows x in b's ancestors
      // and dispatch. Rebuild the segment below each embedded copy of the
      // includer with the includer's (now grown) chain.
      Opal.propagate_included(includer, embedded);
    }
  end

  def self.prepend_features(mod, prepender)
    %x{
      function flush_methods_in_proto(proto) {
        var props = Object.getOwnPropertyNames(proto);

        for (var i = 0; i < props.length; i++) {
          var prop = props[i];
          if (Opal.is_method(prop)) {
            delete proto[prop];
          }
        }
      }

      // Here we change the ancestors chain from
      //
      //   prepender
      //      |
      //    parent
      //
      // to:
      //
      // dummy(prepender)
      //      |
      //  iclass(module)
      //      |
      // iclass(prepender)
      //      |
      //    parent
      var module_ancestors = $ancestors(mod);
      var iclasses = [];

      if (module_ancestors.indexOf(prepender) !== -1) {
        $raise(Opal.ArgumentError, 'cyclic prepend detected');
      }

      // CRuby ignores prepending the same module to the same class again;
      // a module that only reaches the chain through an embedded module
      // (b.include(a); a.prepend(m)) is a real prepend for b, though.
      if (prepender.$$own_prepended_modules.indexOf(mod) !== -1) {
        return null;
      }

      var embedded = prepender.$$iclasses ? prepender.$$iclasses.slice(0) : [];

      for (var i = 0, length = module_ancestors.length; i < length; i++) {
        var ancestor = module_ancestors[i], iclass = Opal.create_iclass(ancestor);
        $prop(iclass, '$$prepended', true);
        iclasses.push(iclass);
      }

      // Bridged numeric subclasses (Integer/Float) share the native
      // Number.prototype table: primitive property lookups walk that table,
      // not the empty Ruby prototype shell, so the prepend chain must be
      // inserted there (the shared table is the same model approximation
      // the shared operator method table already makes).
      var prep_proto = prepender.$$prototype;
      if (prepender.$$is_number_class && !$has_own(prep_proto, '$$is_number')) {
        prep_proto = #{::Number}.$$prototype;
      }

      var chain = Opal.chain_iclasses(iclasses),
          dummy_prepender = prep_proto,
          previous_parent = Object.getPrototypeOf(dummy_prepender),
          prepender_iclass,
          start_chain_after,
          end_chain_on;

      if (dummy_prepender.hasOwnProperty('$$dummy')) {
        // The module already has some prepended modules
        // which means that we don't need to make it "dummy"
        prepender_iclass = dummy_prepender.$$define_methods_on;
      } else {
        // Making the module "dummy"
        prepender_iclass = Opal.create_dummy_iclass(prepender, prep_proto);
        flush_methods_in_proto(prep_proto);
        $prop(dummy_prepender, '$$dummy', true);
        $prop(dummy_prepender, '$$define_methods_on', prepender_iclass);

        // Converting
        //   dummy(prepender) -> previous_parent
        // to
        //   dummy(prepender) -> iclass(prepender) -> previous_parent
        $set_proto(dummy_prepender, prepender_iclass);
        $prop(prepender_iclass, '$$chain_parent', dummy_prepender);
        $set_proto(prepender_iclass, previous_parent);
        if (previous_parent != null && previous_parent.hasOwnProperty('$$iclass')) {
          $prop(previous_parent, '$$chain_parent', prepender_iclass);
        }
      }

      // First prepend for this receiver: the module may already sit in the
      // chain because it was prepended to an embedded module or included
      // directly - CRuby inserts it at the front again regardless.
      start_chain_after = dummy_prepender;

      // next $$root or prepender_iclass or non-$$iclass
      end_chain_on = Object.getPrototypeOf(dummy_prepender);
      while (end_chain_on != null) {
        if (
          end_chain_on.hasOwnProperty('$$root') ||
          end_chain_on === prepender_iclass ||
          !end_chain_on.hasOwnProperty('$$iclass')
        ) {
          break;
        }

        end_chain_on = Object.getPrototypeOf(end_chain_on);
      }

      $set_proto(start_chain_after, chain.first);
      $prop(chain.first, '$$chain_parent', start_chain_after);
      $set_proto(chain.last, end_chain_on);
      if (end_chain_on != null && end_chain_on.hasOwnProperty('$$iclass')) {
        $prop(end_chain_on, '$$chain_parent', chain.last);
      }

      // recalculate own_prepended_modules cache
      prepender.$$own_prepended_modules = Opal.own_prepended_modules(prepender);

      Opal.const_cache_version++;

      // CRuby updates every copy of the prepended-to module that other
      // chains already embedded: a.prepend(m) must show up in b when b
      // included a before the prepend (b.ancestors == [b, m, a, ...]).
      Opal.propagate_prepended(mod, prepender, embedded);
    }
  end

  # iclasses are JavaScript classes that are injected into
  # the prototype chain, carrying all module methods.

  def self.create_iclass(mod)
    %x{
      var iclass = Opal.create_dummy_iclass(mod);

      if (mod.$$is_module) {
        mod.$$iclasses.push(iclass);
      }

      return iclass;
    }
  end

  # Dummy iclass doesn't receive updates when the module gets a new method.
  # from_proto overrides where the method copy comes from (the bridged
  # numeric classes keep their table on the native prototype).
  def self.create_dummy_iclass(mod, from_proto = undefined)
    %x{
      var iclass = {},
          proto = from_proto === undefined ? mod.$$prototype : from_proto;

      if (proto.hasOwnProperty('$$dummy')) {
        proto = proto.$$define_methods_on;
      }

      var props = Object.getOwnPropertyNames(proto),
          length = props.length, i;

      for (i = 0; i < length; i++) {
        var prop = props[i];
        $prop(iclass, prop, proto[prop]);
      }

      $prop(iclass, '$$iclass', true);
      $prop(iclass, '$$module', mod);

      return iclass;
    }
  end

  def self.chain_iclasses(iclasses)
    %x{
      var length = iclasses.length, first = iclasses[0];

      $prop(first, '$$root', true);

      if (length === 1) {
        return { first: first, last: first };
      }

      var previous = first;

      for (var i = 1; i < length; i++) {
        var current = iclasses[i];
        $set_proto(previous, current);
        $prop(current, '$$chain_parent', previous);
        previous = current;
      }

      return { first: iclasses[0], last: iclasses[length - 1] };
    }
  end

  # A module that grows its own chain must update the copies of it that
  # other chains embedded earlier (CRuby's subclass-copy model): rebuild
  # the segment below each embedded copy with a fresh copy of the module's
  # (now longer) ancestor chain.
  def self.propagate_included(mod, embedded)
    %x{
      if (embedded.length === 0) { return; }

      // the segment of mod's own chain that hangs below its methods entry:
      // exactly what must hang below each copy of mod in other chains
      var proto = mod.$$prototype;
      if (proto.hasOwnProperty('$$dummy')) {
        proto = proto.$$define_methods_on;
      }
      var mods = [], p = Object.getPrototypeOf(proto);
      while (p != null && p.hasOwnProperty('$$iclass')) {
        if (p.$$module) { mods.push(p.$$module); }
        p = Object.getPrototypeOf(p);
      }
      if (mods.length === 0) { return; }

      for (var i = 0, ic, fresh, f, tail, orphan; i < embedded.length; i++) {
        ic = embedded[i];
        if (ic.$$dead) { continue; }

        // the old segment below the copy runs to the next root or class
        tail = Object.getPrototypeOf(ic);
        while (tail != null && tail.hasOwnProperty('$$iclass') && !Opal.is_root(tail)) {
          tail = Object.getPrototypeOf(tail);
        }
        for (orphan = Object.getPrototypeOf(ic); orphan != null && orphan !== tail;) {
          if (orphan.hasOwnProperty('$$iclass')) { $prop(orphan, '$$dead', true); }
          orphan = Object.getPrototypeOf(orphan);
        }

        // NOT $$root: these copies continue the embedded segment, they do
        // not start a sibling one, so the next propagation can replace them
        fresh = [];
        for (f = 0; f < mods.length; f++) {
          var icl = Opal.create_iclass(mods[f]);
          $prop(icl, '$$included', true);
          fresh.push(icl);
        }
        for (f = 1; f < fresh.length; f++) {
          $set_proto(fresh[f - 1], fresh[f]);
          $prop(fresh[f], '$$chain_parent', fresh[f - 1]);
        }

        $set_proto(ic, fresh[0]);
        $prop(fresh[0], '$$chain_parent', ic);
        $set_proto(fresh[fresh.length - 1], tail);
        if (tail != null && tail.hasOwnProperty('$$iclass')) {
          $prop(tail, '$$chain_parent', fresh[fresh.length - 1]);
        }
      }
    }
  end

  # The same for a module that gets prepended to: every chain embedding a
  # copy of the prepended-to module gets the prepended module's chain put
  # in front of that copy (b.include(a); a.prepend(m) => b sees [b, m, a]).
  def self.propagate_prepended(mod, prepender, embedded)
    %x{
      if (embedded.length === 0) { return; }

      var ancestors = $ancestors(mod);

      for (var i = 0, ic, parent, fresh, f; i < embedded.length; i++) {
        ic = embedded[i];
        if (ic.$$dead) { continue; }

        parent = ic.$$chain_parent;
        if (parent == null) { continue; }

        fresh = [];
        for (f = 0; f < ancestors.length; f++) {
          var icl = Opal.create_iclass(ancestors[f]);
          $prop(icl, '$$prepended', true);
          fresh.push(icl);
        }
        for (f = 1; f < fresh.length; f++) {
          $set_proto(fresh[f - 1], fresh[f]);
          $prop(fresh[f], '$$chain_parent', fresh[f - 1]);
        }

        $set_proto(parent, fresh[0]);
        $prop(fresh[0], '$$chain_parent', parent);
        $set_proto(fresh[fresh.length - 1], ic);
        $prop(ic, '$$chain_parent', fresh[fresh.length - 1]);
      }
    }
  end

  def self.proto_to_module(proto)
    %x{
      if (proto.hasOwnProperty('$$dummy')) {
        return;
      } else if (proto.hasOwnProperty('$$iclass')) {
        return proto.$$module;
      } else if (proto.hasOwnProperty('$$class')) {
        return proto.$$class;
      }
    }
  end

  def self.included_modules(main_module)
    %x{
      var result = [], mod = null, proto = Object.getPrototypeOf(main_module.$$prototype);

      for (; proto && Object.getPrototypeOf(proto); proto = Object.getPrototypeOf(proto)) {
        mod = Opal.proto_to_module(proto);
        if (mod && mod.$$is_module && proto.$$iclass && proto.$$included) {
          result.push(mod);
        }
      }

      return result;
    }
  end
end

::Opal
