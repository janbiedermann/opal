# backtick_javascript: true
# use_strict: true

# regexp matches
%x{$gvars['&'] = $gvars['~'] = $gvars['`'] = $gvars["'"] = nil}

# The gvar assignment model (CRuby's rb_gvar setters). The globals below get
# real accessor properties on Opal.gvars: validation at assignment, aliases
# sharing one slot, and the deprecation/no-effect warnings.
%x{
  var $gvar_warn_once = new Set();
  // (helpers are exposed on Opal right away: the boot writes below go through
  // the accessors, and other corelib files bind them with `# helpers:` at
  // boot, when those function declarations below are already hoisted)
  Opal.gvar_type_name = $gvar_type_name;
  Opal.gvar_set_stdin = $gvar_set_stdin;
  Opal.gvar_set_child_status = $gvar_set_child_status;
  Opal.gvar_string_value = $gvar_string_value;
  Opal.gvar_set_line = $gvar_set_line;
  // backing slots for the accessor gvars (the $gvars keys hold accessors,
  // so the values live here - reading the accessor key would recurse)
  var $rs_value = '\n', $ors_value = nil, $ofs_value = nil,
      $dot_line_value = 0, $ignore_case_value = false,
      $fs_semicolon_value = nil, $match_value = nil;

  // CRuby's rb_deprecate_gvar: warn once per call site through the
  // :deprecated category ("non-nil '$/' is deprecated").
  function $warn_gvar(message) {
    var W = Opal.Warning;
    if (W && W['$[]']('deprecated')) W.$warn(message);
  }

  function $gvar_deprecate(name) {
    // One warning per Ruby call site (CRuby's rb_deprecate_gvar dedups per
    // node). The site is the joined caller-frame window: engines name and
    // number frames differently (a fixed index or a file-name filter
    // collides different call sites on Firefox), the joined window keys
    // them apart on every engine - the shape $gvar_ignore_effect uses.
    var site = '<gvar>';
    try {
      var st = new Error().stack.split('\n');
      if (st.length > 3) site = st.slice(2, 6).map(function (l) { return l.trim(); }).join('|');
    } catch { /* keep the generic key */ }
    var key = name + '@' + site;
    if ($gvar_warn_once.has(key)) return;
    $gvar_warn_once.add(key);
    // Warning.warn is the single sink and gates the category itself; a
    // raw-JS call passes (message, nil category) positionally. CRuby's
    // line reads "warning: non-nil '$,' is deprecated" (the location
    // prefix is the one thing Opal warnings don't carry).
    $warn_gvar("warning: non-nil '" + name + "' is deprecated\n");
  }

  function $gvar_type_name(v) {
    if (v === nil || v === undefined) return 'NilClass';
    if (typeof v === 'number')
      return Number.isInteger(v) ? 'Integer' : 'Float';
    if (typeof v === 'boolean') return v ? 'true' : 'false';
    var n = v.$class().$name();
    return n === 'Number' ? 'Integer' : n;
  }

  // CRuby 4's gbeg_line/gbeg: a non-String is refused with no #to_str send
  // ("value of $/ must be String"); a String is stored frozen (a frozen,
  // ivar-less String is kept as it stands, anything else is dup'd into a
  // plain frozen String).
  function $gvar_string_value(name, value) {
    if (value === nil || value === undefined) return value;
    if (typeof value === 'string') return value;
    if (value.$$is_string) {
      if (value.$$frozen && !(value.$$ivars && Object.keys(value.$$ivars).length))
        return value;
      var copy = value.$dup();
      copy.$freeze();
      return copy;
    }
    Opal.$raise(Opal.TypeError, 'value of ' + name + ' must be String');
  }

  // CRuby's rb_set_last_read: #to_int coercion (Integer, not Integer ->
  // TypeError), floats truncated.
  function $gvar_set_line(value) {
    if (typeof value === 'number') {
      $dot_line_value = isFinite(value) ? Math.floor(value) : 0;
      return value;
    }
    if (value === nil || value === undefined) { $dot_line_value = 0; return value; }
    var fn = value['$to_int'];
    var got;
    if (typeof fn === 'function' && !fn.$$stub) {
      got = value.$to_int();
    } else {
      got = value;
    }
    if (typeof got !== 'number') {
      Opal.$raise(Opal.TypeError, "can't convert " + $gvar_type_name(value) +
        " to Integer (" + $gvar_type_name(value) + "#to_int gives " +
        $gvar_type_name(got) + ')');
    }
    $dot_line_value = Math.floor(got);
    return value;
  }

  function $gvar_alias(name, target) {
    Object.defineProperty($gvars, name, {
      configurable: true,
      enumerable: true,
      get: function () { return $gvars[target]; },
      set: function (v) { $gvars[target] = v; }
    });
  }

  // $/ and $-0 share one slot (CRuby's rb_last_line), with the deprecation
  // warning and the String model on both spellings.
  function $gvar_set_rs(name, value) {
    if (name === '$/' || name === '$-0') {
      if (value !== nil && value !== undefined) $gvar_deprecate(name);
    }
    $rs_value = $gvar_string_value(name, value);
  }
  Object.defineProperty($gvars, '/', {
    configurable: true, enumerable: true,
    get: function () { return $rs_value; },
    set: function (v) { $gvar_set_rs('$/', v); }  });
  Object.defineProperty($gvars, '-0', {
    configurable: true, enumerable: true,
    get: function () { return $rs_value; },
    set: function (v) { $gvar_set_rs('$-0', v); }
  });

  // $\ and $,: same String model; assigning non-nil is deprecated.
  Object.defineProperty($gvars, '\\', {
    configurable: true, enumerable: true,
    get: function () { return $ors_value; },
    set: function (v) {
      if (v !== nil && v !== undefined) $gvar_deprecate('$\\');
      $ors_value = $gvar_string_value('$\\', v);
    }
  });
  Object.defineProperty($gvars, ',', {
    configurable: true, enumerable: true,
    get: function () { return $ofs_value; },
    set: function (v) {
      if (v !== nil && v !== undefined) $gvar_deprecate('$,');
      $ofs_value = $gvar_string_value('$,', v);
    }
  });

  // $.: Integer coercion model, always readable as an Integer.
  Object.defineProperty($gvars, '.', {
    configurable: true, enumerable: true,
    get: function () {
      return $dot_line_value === undefined ? 0 : $dot_line_value;
    },
    set: function (v) { $gvar_set_line(v); }
  });

  // $=: no longer effective, warns on both sides; keeps the assigned value.
  function $gvar_ignore_effect(name) {
    // One warning per Ruby call site. The site is the caller-frame window
    // of the stack: engines number frames differently (V8's caller line is
    // not SpiderMonkey's), so a single fixed index collides different call
    // sites on Firefox - the joined window keys them apart on every engine.
    var site = '<gvar>';
    try {
      var st = new Error().stack.split('\n');
      if (st.length > 3) site = st.slice(2, 6).map(function (l) { return l.trim(); }).join('|');
    } catch { /* keep the generic key */ }
    var key = name + '@' + site;
    if ($gvar_warn_once.has(key)) return;
    $gvar_warn_once.add(key);
    $warn_gvar("variable '" + name + "' is no longer effective\n");
  }
  Object.defineProperty($gvars, '=', {
    configurable: true, enumerable: true,
    get: function () {
      $gvar_ignore_effect('$=');
      return $ignore_case_value === undefined ? false : $ignore_case_value;
    },
    set: function (v) {
      $gvar_ignore_effect('$=');
      $ignore_case_value = v;
    }
  });

  // $;: assigning non-nil is deprecated (the value is still kept).
  Object.defineProperty($gvars, ';', {
    configurable: true, enumerable: true,
    get: function () { return $fs_semicolon_value; },
    set: function (v) {
      if (v !== nil && v !== undefined) $gvar_deprecate('$;');
      $fs_semicolon_value = v;
    }
  });

  // $~: only nil or a MatchData may be stored.
  Object.defineProperty($gvars, '~', {
    configurable: true, enumerable: true,
    get: function () { return $match_value; },
    set: function (v) {
      if (v === nil || v === undefined || v.$$is_matchdata) {
        $match_value = v;
        return;
      }
      Opal.$raise(Opal.TypeError, 'wrong argument type ' + $gvar_type_name(v) +
        ' (expected MatchData)');
    }
  });

  // Read-only globals: assignment raises NameError (CRuby's rb_gvar_readonly;
  // $stdin is writable but its $< spelling is not, and the corelib sets $?
  // through $gvar_set_child_status).
  function $gvar_readonly_set(name) {
    Opal.$raise(Opal.NameError, name + ' is a read-only variable');
  }
  for (const ro of [['-a', '$-a'], ['-l', '$-l'], ['-p', '$-p'],
                    ['-I', '$-I'], ['<', '$<'], ['?', '$?'], ['FILENAME', '$FILENAME']]) {
    (function (key, label) {
      var slot = '$ro_' + key;
      Object.defineProperty($gvars, key, {
        configurable: true, enumerable: true,
        // the getter never answers nullish: a plain read of $X compiles to
        // `$gvars.X ??= nil`, and a nullish read would run this very setter
        get: function () { var v = $gvars[slot]; return v === undefined ? nil : v; },
        set: function () { $gvar_readonly_set(label); }
      });
    })(ro[0], ro[1]);
  }
  // corelib writes into the read-only slots ($?, $<) go through these:
  function $gvar_set_child_status(v) { $gvars['$ro_?'] = v; }
  function $gvar_set_stdin(v) { $gvars['$ro_<'] = v; }
  Opal.gvar_set_stdin = $gvar_set_stdin;

  // $stdin/$stdout/$stderr: CRuby's assignment gates are asymmetric -
  // $stdout=/$stderr= check for a public #write (rb_get_std* "must have
  // write method, X given", nil raises too), while $stdin= accepts ANY
  // object (probes: $stdin = 5 answers 5; ARGF then sends #readline and
  // answers its NoMethodError). $stdin keeps its own slot: the read-only
  // $< ($gvars['$ro_<'], ARGF) is a different variable.
  Object.defineProperty($gvars, 'stdin', {
    configurable: true, enumerable: true,
    get: function () { return $gvars['$stdin_value']; },
    set: function (v) { $gvars['$stdin_value'] = v; }
  });
  Object.defineProperty($gvars, 'stdout', {
    configurable: true, enumerable: true,
    get: function () {
      var v = $gvars['$stdout_value'];
      // boot writes ($gvars.stdout = ...) may precede this defineProperty in
      // another file's body: fall back to the pre-accessor plain key.
      return v === undefined ? Opal.nil : v;
    },
    set: function (v) {
      if (v === nil || v === undefined || !(typeof v.$write === 'function' && !v.$write.$$stub)) {
        Opal.$raise(Opal.TypeError, '$stdout must have write method, ' +
          Opal.gvar_type_name(v) + ' given');
      }
      $gvars['$stdout_value'] = v;
    }
  });
  Object.defineProperty($gvars, 'stderr', {
    configurable: true, enumerable: true,
    get: function () {
      var v = $gvars['$stderr_value'];
      // (corelib/kernel.rb's Warning.warn writes $gvars.stderr at boot,
      // before io.rb's ::STDERR line reaches this module)
      return v === undefined ? Opal.nil : v;
    },
    set: function (v) {
      if (v === nil || v === undefined || !(typeof v.$write === 'function' && !v.$write.$$stub)) {
        Opal.$raise(Opal.TypeError, '$stderr must have write method, ' +
          Opal.gvar_type_name(v) + ' given');
      }
      $gvars['$stderr_value'] = v;
    }
  });

  // $VERBOSE stores only nil/true/false (CRuby's rb_verbose_set); nil means
  // "silence all warnings" and must stay nil for the Kernel#warn gate.
  Object.defineProperty($gvars, 'VERBOSE', {
    configurable: true, enumerable: true,
    get: function () {
      var v = $gvars['$verbose_value'];
      return v === undefined ? nil : v;
    },
    set: function (v) {
      if (v === nil || v === undefined) $gvars['$verbose_value'] = nil;
      else $gvars['$verbose_value'] = (v === false) ? false : true;
    }
  });

  // $stderr's accessor (CRuby's write-method gate) lives in corelib/io.rb,
  // next to the ::STDERR boot write.

  // Aliases following the target in both directions.
  $gvar_alias('-d', 'DEBUG');
  $gvar_alias('-v', 'VERBOSE');
  $gvar_alias('-w', 'VERBOSE');
}

# requires
%x{
  // (Opal.loaded_features is seeded by boot.js before this runs)
  Object.defineProperty($gvars, '"', {
    configurable: true, enumerable: true,
    get: function () { return Opal.loaded_features; },
    set: function () { $gvar_readonly_set('$"'); }
  });
  // $LOADED_FEATURES names the same array; the gvar itself is read-only too.
  Object.defineProperty($gvars, 'LOADED_FEATURES', {
    configurable: true, enumerable: true,
    get: function () { return Opal.loaded_features; },
    set: function () { $gvar_readonly_set('$LOADED_FEATURES'); }
  });

  // $0/$: read as their canonical spellings too.
  Object.defineProperty($gvars, 'PROGRAM_NAME', {
    configurable: true, enumerable: true,
    get: function () { return $gvars['0']; },
    set: function (v) { $gvars['0'] = v; }
  });
}
# In CRuby that array *is* the require bookkeeping: dropping a feature from
# $LOADED_FEATURES also drops the cache entry, so the next require loads the
# file again (the library/coverage specs lean on that re-require). Opal keys
# the cache by the normalized name, which is what the deleted path stands
# for once the leading "/" and the extension are dropped; the list holds
# that same normalized name, so an absolute path deletes both.
%x{
  // the entries dropped from the list also lose their require_table mark
  // ($LOADED_FEATURES.delete and #replace both run this)
  Opal.loaded_features_dropped = function (paths) {
    for (const item of paths) {
      var name = Opal.normalize(String(item));
      delete Opal.require_table[name];
      if (name !== String(item)) {
        for (var i = Opal.loaded_features.length - 1; i >= 0; i--) {
          if (Opal.loaded_features[i] === name) Opal.loaded_features.splice(i, 1);
        }
      }
    }
  };
}
def $LOADED_FEATURES.delete(item)
  out = super
  %x{ Opal.loaded_features_dropped([item]); }
  out
end
# #replace is the other hand mspec uses to rewind the list (the autoload
# "satisfied by require" specs): the features the replace removed lose their
# require_table entry too, so a later require of one re-runs the file.
def $LOADED_FEATURES.replace(other)
  %x{
    var kept = new Set(other);
    var removed = Opal.loaded_features.filter(function (f) { return !kept.has(f); });
    Opal.loaded_features_dropped(removed);
  }
  super
  self
end
# $:, $LOAD_PATH and $-I name one array (CRuby's load_path feature); the
# variables themselves are read-only, the array is mutable.
%x{
  Opal.load_path = [];
  function $gvar_load_path_set(name) {
    Opal.$raise(Opal.NameError, name + ' is a read-only variable');
  }
  for (const lp of [['LOAD_PATH', '$LOAD_PATH'], [':', '$:'], ['-I', '$-I']]) {
    (function (key, label) {
      Object.defineProperty($gvars, key, {
        configurable: true, enumerable: true,
        get: function () { return Opal.load_path; },
        set: function () { $gvar_load_path_set(label); }
      });
    })(lp[0], lp[1]);
  }
}

# $LOAD_PATH#resolve_feature_path (CRuby's LoadPath helper): the first entry
# of the load path holding the feature, as [extension, path]; nil if none.
class Array
  def resolve_feature_path(feature)
    return nil if feature.nil?
    feature = feature.to_str unless `typeof feature === "string"`
    return nil if feature.nil?
    each do |dir|
      base = ::File.join(dir.to_s, feature)
      return ["rb", "#{base}.rb"] if ::File.exist?("#{base}.rb")
      return [base[base.lastIndexOf(".") + 1..], base] if ::File.exist?(base)
    end
    nil
  end
end

# split lines ($/ starts as "\n" in the accessor's backing slot; assigning
# it at boot would fire the deprecation warning CRuby only fires on use)
$, = nil
$. = 0
# $0 coerces through #to_str/#to_path (CRuby's rb_progname)
%x{
  Object.defineProperty($gvars, '0', {
    configurable: true, enumerable: true,
    get: function () {
      var v = $gvars['$progname_value'];
      return v === undefined ? nil : v;
    },
    set: function (v) {
      if (v === nil || v === undefined) {
        // CRuby's rb_progname refuses nil with the same TypeError
        Opal.$raise(Opal.TypeError, "can't convert NilClass into String");
      }
      var str = (typeof v === 'string') ? v : Opal.coerce_to_or_nil(v, Opal.String, 'to_str');
      if (str === nil || str === undefined) str = Opal.coerce_to_or_nil(v, Opal.String, 'to_path');
      if (str === nil || str === undefined) {
        Opal.$raise(Opal.TypeError, "can't convert " + $gvar_type_name(v) + ' into String');
      }
      $gvars['$progname_value'] = str;
    }
  });
}
$0 = `Opal.platform.argv[0]`
$$ = `Opal.platform.getpid ? Opal.platform.getpid() : nil`
`Opal.gvar_set_child_status(nil)`
$* = ::ARGV = `Opal.platform.argv.slice(1)`

$VERBOSE = false
$DEBUG   = false
$SAFE    = 0
