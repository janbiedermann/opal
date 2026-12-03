// The debuggee-side value serializer for the `opal` adapter (VSDEBUG.md
// §11 B3): one expression injected over CDP right after attach (and
// re-sent on every pause until Opal exists), defining Opal.dbg. Rendering
// goes through Ruby's own #inspect (never a re-implementation in the
// adapter), capped in size; containers answer lazy entry lists
// (name/repr/expandable) that the adapter expands by path, so a 10k-
// element Array costs one bounded call until the user clicks it. Hash
// pairs go through Ruby #to_a: corelib's Hash keeps object keys in a side
// $$keys map (AGENTS.md hash model), and JS iteration of the Map would
// show what the Ruby Hash does not. Struct members are NOT flagged on the
// instance (no $$is_struct in corelib) - the class carries
// $$struct_members. Plain-object expansion reads ivars as *plain* JS
// properties (Opal's ivar model) - no Ruby sends, no side effects.

export const DEBUG_HELPERS_SRC = `(function () {
  if (typeof Opal === "undefined" || !Opal.nil) return;
  if (Opal.dbg) return;
  var NIL = Opal.nil;
  function cap(s) { s = String(s); return s.length > 400 ? s.slice(0, 400) + "\\u2026" : s; }
  function klassName(v) {
    try { return v && v.$$class && v.$$class.$name ? (v.$$class.$name() || null) : null; } catch (e) { return null; }
  }
  function isStruct(v) { return !!(v && v.$$class && v.$$class.$$struct_members); }
  var dbg = {
    CAP: 50,
    expandable: function (v) {
      if (!v || v === NIL) return false;
      if (v.$$is_array) return v.length > 0;
      if (v.$$is_string) return false;
      if (v.$$is_hash) return v.size > 0;
      if (isStruct(v)) return v.$members ? v.$members().length > 0 : true;
      if (typeof v !== "object" && typeof v !== "function") return false;
      return Object.keys(v).some(function (k) { return k.charCodeAt(0) !== 36; }); // an ivar: expandable
    },
    repr: function (v) {
      if (v === NIL) return "nil";
      if (v === undefined) return "undefined";
      try { if (typeof v.$inspect === "function" && !v.$inspect.$$stub) return cap(v.$inspect()); } catch (e) { return cap(klassName(v) || String(v)); }
      return cap(String(v));
    },
    // One call renders a whole {name: value} object (the adapter builds
    // the literal from a frame's local-variable names).
    render: function (obj) {
      var out = [], k;
      for (k in obj) out.push({ name: k, key: k, repr: this.repr(obj[k]), exp: this.expandable(obj[k]) ? 1 : 0 });
      return out;
    },
    entries: function (v) {
      var out = [], total = 0, i, pair, k;
      if (!v || v === NIL) return { entries: out, total: 0 };
      if (v.$$is_array) {
        total = v.length;
        for (i = 0; i < v.length && i < this.CAP; i += 1)
          out.push({ name: String(i), key: String(i), repr: this.repr(v[i]), exp: this.expandable(v[i]) ? 1 : 0 });
      } else if (isStruct(v)) {
        var a = v.$to_a ? v.$to_a() : [];
        var members = v.$members ? v.$members() : [];
        total = a.length;
        for (i = 0; i < a.length && i < this.CAP; i += 1)
          out.push({ name: String(members[i] != null ? members[i] : i), key: String(i), repr: this.repr(a[i]), exp: this.expandable(a[i]) ? 1 : 0 });
      } else if (v.$$is_hash) {
        var pairs = v.$to_a();
        total = pairs.length;
        for (i = 0; i < pairs.length && i < this.CAP; i += 1) {
          pair = pairs[i];
          out.push({ name: this.repr(pair[0]), key: this.repr(pair[0]), repr: this.repr(pair[1]), exp: this.expandable(pair[1]) ? 1 : 0 });
        }
      } else if (typeof v === "object" || typeof v === "function") {
        var keys = Object.keys(v).filter(function (k) { return k.charCodeAt(0) !== 36; }); // drop $$ internals
        total = keys.length;
        for (i = 0; i < keys.length && i < this.CAP; i += 1) {
          k = keys[i];
          out.push({ name: "@" + k, key: k, repr: this.repr(v[k]), exp: this.expandable(v[k]) ? 1 : 0 });
        }
      }
      return { entries: out, total: total };
    },
    // B4: run one compiled console program. The adapter passes a thunk
    // whose parameter shadows the unreachable bare Opal (AGENTS.md:
    // inside a compiled app frame the name is the Opal.queue callback's
    // parameter, out of the closure context); self and the Ruby locals
    // stay free variables of the paused frame. A Ruby raise is swallowed
    // HERE, so the $! stack bookkeeping must pair it with pop_exception
    // (AGENTS.md) - raw V8 errors were never pushed, and they answer the
    // bare bridged Exception as $$class with a native constructor.
    run: function (fn) {
      try {
        var v = fn(globalThis.Opal);
        // puts/print in the console must land NOW, not at a later flush
        // boundary (the IO buffer would otherwise hold it, AGENTS.md).
        try { var so = globalThis.Opal.gvars && globalThis.Opal.gvars.stdout; if (so && so.$flush) so.$flush(); } catch (e) {}
        return { ok: this.repr(v) };
      } catch (e) {
        var klass = null;
        try { klass = e && e.$$class && e.$$class.$name ? e.$$class.$name() : null; } catch (x) {}
        try {
          if (e && e.$$class && e.$$class.$$is_class &&
              (e.$$class !== globalThis.Opal.Exception || (e.constructor && e.constructor.name === "klass")))
            globalThis.Opal.pop_exception(e);
        } catch (p) {}
        if (klass && e.$$class !== globalThis.Opal.Exception) {
          var msg = "";
          try { msg = typeof e.$message === "function" && !e.$message.$$stub ? String(e.$message()) : String(e.message || ""); } catch (x) {}
          return { err: cap(klass + (msg ? ": " + msg : "")) };
        }
        return { err: cap(String(e)) }; // raw JavaScript error
      }
    },
    // B5: describe the raise at the runtime funnel's entry (arguments of
    // Opal.raise). CRuby's normalization is mirrored: nil/string argument
    // raises RuntimeError with it as the message, a bare re-raise repeats
    // $!, an instance carries its own class, a class raises itself. The
    // ancestor-name chain lets a "StandardError" filter catch a KeyError.
    raiseInfo: function (args) {
      try {
        var a = args && args.length ? args[0] : undefined;
        var o = globalThis.Opal;
        var klass = null;
        if (a === undefined || a === NIL) {
          var g = o.gvars && o.gvars["!"];
          klass = (g && g !== NIL && g.$$class) ? g.$$class : o.RuntimeError;
        } else if (a.$$is_class || a.$$is_module) klass = a;
        else if (a.$$class) klass = a.$$class;
        else klass = o.RuntimeError;
        var name = klass && klass.$name ? String(klass.$name()) : "RuntimeError";
        var chain = (klass && klass.$ancestors)
          ? klass.$ancestors().map(function (m) { return String(m.$name ? m.$name() : ""); }).filter(Boolean)
          : [name];
        var message = "";
        try {
          // Interpolated messages are BOXED Strings (Opal.dstr), so no
          // typeof test may gate them; String() unwraps both shapes.
          var m = undefined;
          if (typeof a === "string" || (a && a.$$is_string)) m = a;
          else if (args.length > 1 && args[1] != null) m = args[1];
          else if (a && typeof a.$message === "function" && !a.$message.$$stub) m = a.$message();
          if (m !== undefined && m !== null && m !== NIL) message = String(m);
        } catch (e) {}
        return { name: name, chain: chain, message: message };
      } catch (e) { return { name: "RuntimeError", chain: ["RuntimeError"], message: "" }; }
    },
    // Re-resolve a nested value by the path the adapter echoes back:
    // array/struct index, hash key matched by its rendered form, or a
    // plain ivar name.
    at: function (root, path) {
      var v = root, i, j, pairs;
      for (i = 0; i < path.length && v && v !== NIL; i += 1) {
        var p = path[i];
        if (v.$$is_array) v = v[Number(p)];
        else if (isStruct(v) && v.$to_a) v = v.$to_a()[Number(p)];
        else if (v.$$is_hash) {
          pairs = v.$to_a();
          v = null;
          for (j = 0; j < pairs.length; j += 1)
            if (this.repr(pairs[j][0]) === p) { v = pairs[j][1]; break; }
        } else if (typeof v === "object" || typeof v === "function") v = v[p];
        else v = null;
      }
      return v === undefined ? NIL : v;
    },
  };
  Opal.dbg = dbg;
})()`;
