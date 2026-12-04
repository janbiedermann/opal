# backtick_javascript: true
# helpers: respond_to, truthy, raise, yield1, deny_frozen_access, coerce_to_or_raise, is_a, gvars, kernel

module ::ObjectSpace
  module_function

  %x{
    // (CRuby's finalizer table holds the target objects strongly until the
    // VM exits, and its shutdown step runs every remaining finalizer - even
    // finalizers defined by a running finalizer join that sweep. A JS
    // FinalizationRegistry cannot offer that (its callback may never run),
    // so the emulation is: entries stay registered, and the exit paths
    // (misc.rb's run_end_procs_and_exit and await.rb's Kernel#exit) call
    // Opal.run_finalizers after the at_exit blocks, as CRuby does.)
    var callers = {}, finalizer_entries = [];

    function add_caller(id, value) {
      callers[id] = callers[id] || [];
      callers[id].push(value);
    }
    function delete_callers(id) {
      delete callers[id];
    }

    Opal.run_finalizers = function () {
      if (Opal.finalizers_ran) return;
      Opal.finalizers_ran = true;
      var i = 0;
      while (i < finalizer_entries.length) {
        var entry = finalizer_entries[i++];
        var list = callers[entry.id];
        if (list === undefined) continue; // undefined by undefine_finalizer
        for (var j = 0; j < list.length; j++) {
          try {
            list[j]['$call'](entry.id);
          } catch (e) {
            // (CRuby reports the dying finalizer - even the SystemExit of an
            // exit called inside one - and carries on with the sweep)
            if ($gvars.VERBOSE !== nil && $gvars.VERBOSE !== undefined) {
              var msg = "warning: Exception in finalizer " + list[j].$inspect();
              if (typeof process === "object" && process.stderr) {
                process.stderr.write(String(msg.valueOf()) + "\n");
                try {
                  process.stderr.write(
                    String(e.$message().valueOf()) + " (" + e.$class().$to_s() + ")\n");
                } catch (e2) {}
              } else {
                $Kernel.$warn(msg);
              }
            }
          }
        }
      }
      finalizer_entries.length = 0;
      callers = {};
    };
  }

  def define_finalizer(obj, aproc = undefined, &block)
    %x{
      if ($truthy(block)) aproc = block;
      if (!$truthy(aproc)) aproc = #{::Kernel.proc};
      if (!$respond_to(aproc, '$call')) {
        #{::Kernel.raise ::ArgumentError, "Wrong type argument #{aproc.class} (should be callable)"};
      }
      // (CRuby refuses finalizers on immediates: Integer, nil, true, false)
      if (obj.$$is_number || obj === nil || obj === true || obj === false) {
        #{::Kernel.raise ::ArgumentError, "cannot define finalizer for #{obj.class}"};
      }
      // (CRuby warns when a bound-method finalizer would keep the target
      // alive through its receiver; a proc's closure is opaque in JS -
      // the capture-time self is never stamped on the function - and
      // Method objects hold @receiver as a plain JS property)
      if (aproc.receiver === obj)
        #{::Kernel.warn "warning: finalizer references object to be finalized"};
      var id = #{obj.__id__};
      // (CRuby registers one finalizer per callable: Proc#== is the original
      // body's identity, so a p.dup pair dedupes and the answer carries the
      // stored callable)
      var list = callers[id];
      if (list) {
        for (var i = 0; i < list.length; i++) {
          if (list[i]['$=='](aproc)) return [0, list[i]];
        }
      } else {
        // (the table holds the object strongly until exit, as CRuby's does)
        finalizer_entries.push({ obj: obj, id: id });
      }
      add_caller(id, aproc);
      return [0, aproc];
    }
  end

  def undefine_finalizer(obj)
    %x{
      // (CRuby's undefine_finalizer is a modification: it raises on a frozen
      // object and leaves that object's finalizers in place)
      $deny_frozen_access(obj);
      var id = #{obj.__id__};
      delete_callers(id);
      return obj;
    }
  end

  # CRuby 4.0 deprecated _id2ref; it answers the object the id was read from
  # (object_id registers an id -> object back-reference, see boot.js) and
  # raises RangeError for an id that names no live object. Booleans and small
  # Integers carry formula ids, so they invert without the table.
  def _id2ref(object_id)
    warn 'warning: ObjectSpace._id2ref is deprecated; use ObjectSpace::WeakMap or WeakRef instead'
    object_id = `$coerce_to_or_raise(object_id, Opal.Integer, "to_int")`
    obj = `Opal.id_ref_get(object_id)`
    return obj if `obj !== undefined`
    return false if object_id == 0
    return true if object_id == 2
    n = (object_id - 1) / 2
    return n if `Number.isInteger(n) && (n | 0) === n`
    bn = `Opal.number_id_back === undefined ? undefined : Opal.number_id_back.get(object_id)`
    return bn if `bn !== undefined`
    raise RangeError, 'could not find an object by object id'
  end

  # CRuby's garbage_collect starts a GC and answers nil; the keywords and the
  # block are accepted and otherwise ignored (node offers no GC handle).
  def garbage_collect(full_marking: false, **kwargs, &block)
    nil
  end

  # each_object(klass) walks the live objects of klass and its descendants:
  # the instances the runtime created through Class#allocate (tracked in
  # per-class WeakRef lists) and, when klass is Class or Module, the classes
  # and modules themselves (boot.js remembers every allocation weakly). With
  # no argument it answers every such object. CRuby's walk also covers
  # literal-backed values (Strings, Arrays, ...), which Opal cannot see.
  def each_object(klass = nil, &block)
    return enum_for(:each_object, klass) unless block_given?
    %x{
      var objs = [];
      function collect(k) {
        var ls = k.$$live;
        if (ls) for (var i = 0; i < ls.length; i++) {
          var o = ls[i].deref();
          if (o !== undefined) objs.push(o);
        }
        var subs = k.$$subclasses || [];
        for (var j = 0; j < subs.length; j++) {
          var sub = subs[j].deref();
          if (sub !== undefined) collect(sub);
        }
      }
      // (Opal.all_modules grows as classes and hidden metaclasses are
      // created - an is_a? check inside the walk's own block materializes
      // virtual metaclasses - so every loop snapshots its length; CRuby's
      // heap walk never yields those either.)
      if (klass === nil || klass === undefined) {
        var ms = Opal.all_modules, nms = ms.length;
        for (var a = 0; a < nms; a++) {
          var k0 = ms[a].deref();
          if (k0 === undefined || k0.$$hidden_meta) continue;
          objs.push(k0);
          var ls0 = k0.$$live;
          if (ls0) for (var b = 0; b < ls0.length; b++) {
            var o0 = ls0[b].deref();
            if (o0 !== undefined) objs.push(o0);
          }
        }
      } else if (klass === Opal.Class) {
        var ms2 = Opal.all_modules, n2 = ms2.length;
        for (var d = 0; d < n2; d++) {
          var k2 = ms2[d].deref();
          if (k2 !== undefined && k2.$$is_class && !k2.$$hidden_meta) objs.push(k2);
        }
      } else if (klass === Opal.Module) {
        var ms3 = Opal.all_modules, n3 = ms3.length;
        for (var e = 0; e < n3; e++) {
          var m3 = ms3[e].deref();
          if (m3 !== undefined && !m3.$$hidden_meta) objs.push(m3);
        }
      } else if (klass.$$is_singleton) {
        // (CRuby's walk for a singleton class answers the objects whose own
        // (virtual) singleton chain reaches it: the class it is attached to,
        // that class's descendants, and the singleton classes of instances
        // of those. Opal.is_a models exactly that chain through
        // get_singleton_class. The list length is snapshotted: is_a creates
        // hidden virtual metaclasses as it walks, and CRuby does not yield
        // those.)
        var ms4 = Opal.all_modules;
        var n0 = ms4.length;
        for (var f = 0; f < n0; f++) {
          var k4 = ms4[f].deref();
          if (k4 !== undefined && !k4.$$hidden_meta && $is_a(k4, klass)) objs.push(k4);
        }
        var n1 = ms4.length;
        for (var g = 0; g < n1; g++) {
          var k5 = ms4[g].deref();
          if (k5 === undefined) continue;
          var ls5 = k5.$$live;
          if (!ls5) continue;
          for (var h = 0; h < ls5.length; h++) {
            var o5 = ls5[h].deref();
            if (o5 !== undefined && $is_a(o5, klass)) objs.push(o5);
          }
        }
      } else {
        collect(klass);
      }
      var count = 0;
      for (var n = 0; n < objs.length; n++) {
        count++;
        $yield1(block, objs[n]);
      }
      return count;
    }
  end

  class self::WeakMap
    include ::Enumerable

    %x{
      // (JS WeakMaps are opaque, so iteration keeps its own insertion-ordered
      // entry list. Object keys/values ride in WeakRefs: CRuby drops a
      // WeakMap entry when the key or the value is collected, and the walks
      // below sweep the dead entries away. Primitives cannot be WeakRef'd -
      // Opal Strings are primitives, and values are often numbers - so they
      // are stored plainly and never sweep out.)
      function wm_is_prim(x) {
        return typeof x !== "object" || x === null;
      }
      function wm_sweep(entries) {
        for (let i = entries.length - 1; i >= 0; i--) {
          const e = entries[i];
          if ((e.kr && e.kr.deref() === undefined) ||
              (e.vr && e.vr.deref() === undefined))
            entries.splice(i, 1);
        }
      }
      function wm_find(entries, key) {
        for (let i = 0; i < entries.length; i++) {
          const e = entries[i];
          if (e.kr) {
            const k = e.kr.deref();
            if (k !== undefined && k === key) return e;
          } else if (e.k === key) return e;
        }
        return undefined;
      }
      function wm_key(e) { return e.kr ? e.kr.deref() : e.k; }
      function wm_val(e) { return e.vr ? e.vr.deref() : e.v; }
    }

    def initialize
      @entries = `[]`
    end

    def [](p1)
      %x{
        var e = wm_find(#{ @entries }, p1);
        return e === undefined ? nil : wm_val(e);
      }
    end

    def []=(p1, p2)
      %x{
        var entries = #{ @entries };
        var e = wm_find(entries, p1);
        if (e === undefined) {
          e = {};
          if (wm_is_prim(p1)) e.k = p1; else e.kr = new WeakRef(p1);
          if (wm_is_prim(p2)) e.v = p2; else e.vr = new WeakRef(p2);
          entries.push(e);
        } else {
          // key matches (same primitive or same object): replace the value,
          // keeping the key's storage shape
          if (wm_is_prim(p2)) { e.v = p2; e.vr = undefined; }
          else { e.vr = new WeakRef(p2); e.v = undefined; }
        }
        return p2;
      }
    end

    def include?(p1)
      %x{
        return wm_find(#{ @entries }, p1) !== undefined;
      }
    end

    def delete(p1, &block)
      %x{
        var entries = #{ @entries };
        var e = wm_find(entries, p1);
        if (e !== undefined) {
          entries.splice(entries.indexOf(e), 1);
          return wm_val(e);
        }
        if (block !== nil && block !== undefined) return $yield1(block, p1);
        return nil;
      }
    end

    def each(&block)
      %x{
        var entries = #{ @entries };
        wm_sweep(entries);
        if (block === nil || block === undefined) {
          // (CRuby's C each: no block answers self when empty and raises
          // LocalJumpError once there is anything to yield)
          if (entries.length === 0) return self;
          $raise(Opal.LocalJumpError, 'no block given');
        }
        for (let i = 0; i < entries.length; i++)
          $yield1(block, [wm_key(entries[i]), wm_val(entries[i])]);
        return self;
      }
    end

    def each_key(&block)
      %x{
        var entries = #{ @entries };
        wm_sweep(entries);
        if (block === nil || block === undefined) {
          if (entries.length === 0) return self;
          $raise(Opal.LocalJumpError, 'no block given');
        }
        for (let i = 0; i < entries.length; i++)
          $yield1(block, wm_key(entries[i]));
        return self;
      }
    end

    def each_value(&block)
      %x{
        var entries = #{ @entries };
        wm_sweep(entries);
        if (block === nil || block === undefined) {
          if (entries.length === 0) return self;
          $raise(Opal.LocalJumpError, 'no block given');
        }
        for (let i = 0; i < entries.length; i++)
          $yield1(block, wm_val(entries[i]));
        return self;
      }
    end

    def keys
      %x{
        var entries = #{ @entries };
        wm_sweep(entries);
        var out = [];
        for (let i = 0; i < entries.length; i++) out.push(wm_key(entries[i]));
        return out;
      }
    end

    def values
      %x{
        var entries = #{ @entries };
        wm_sweep(entries);
        var out = [];
        for (let i = 0; i < entries.length; i++) out.push(wm_val(entries[i]));
        return out;
      }
    end

    def size
      %x{
        var entries = #{ @entries };
        wm_sweep(entries);
        return entries.length;
      }
    end

    # (CRuby's alias pairs: one method under two names, and Method#==
    # compares the resolved body, so an alias keeps one body for both lookups)
    alias length size
    alias each_pair each

    alias member? include?
    alias key? include?

    def inspect
      %x{
        var entries = #{ @entries };
        wm_sweep(entries);
        var pairs = [];
        for (let i = 0; i < entries.length; i++) {
          // (Opal.$inspect: the JS inspect function - Opal.inspect is the Ruby method)
          pairs.push(Opal.$inspect(wm_key(entries[i])) + " => " + Opal.$inspect(wm_val(entries[i])));
        }
        var head = "#<ObjectSpace::WeakMap:0x" + #{__id__.to_s(16)};
        return pairs.length ? head + ": " + pairs.join(", ") + ">" : head + ">";
      }
    end
  end
end
