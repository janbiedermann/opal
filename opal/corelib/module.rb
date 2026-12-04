# helpers: truthy, coerce_to, coerce_to_or_raise, const_set, Object, return_ivar, assign_ivar, ivar, deny_frozen_access, freeze, prop, jsid, each_ivar, has_own
# backtick_javascript: true
# use_strict: true

class ::Module
  %x{
    function ensure_symbol_or_string(name) {
      // The typeof test is what keeps this usable during the corelib boot: a
      // string primitive has no $$is_string property until corelib/string
      // installs the bridge, and reaching for the String constant before that
      // dies in const_missing.
      if (typeof name === 'string' || name.$$is_string) {
        return name;
      };
      var converted_name = #{::Opal.try_convert(`name`, ::String, :to_str)};
      if (typeof converted_name === 'string' || converted_name.$$is_string) {
        return converted_name;
      } else if (converted_name === nil) {
        #{::Kernel.raise ::TypeError, "#{`name`} is not a symbol nor a string"}
      } else {
        #{::Kernel.raise ::TypeError, "can't convert #{`name`.class} to String (#{`name`.class}#to_str gives #{`converted_name`.class})"}
      }
    }

    function visibility_name(mod) {
      // CRuby 4 names the receiver in the visibility NameErrors: class 'C' /
      // module 'M', inspected when anonymous.
      var label = mod.$$is_class ? 'class' : 'module';
      var n = mod.$name();
      return (n === nil || n === '') ? Opal.$inspect(mod) : (label + " '" + String(n) + "'");
    }

    function find_own_or_inherited_slot(mod, name) {
      // walk the prototype chain for a real (non-stub) method slot; answers
      // the jsid or null
      function walk(o) {
        var id = $jsid(name);
        while (o && o !== Object.prototype) {
          var body = Object.hasOwn(o, id) ? o[id] : undefined;
          if (body !== undefined && !body.$$stub) return id;
          o = Object.getPrototypeOf(o);
        }
        return null;
      }
      var id = walk(mod.$$prototype);
      if (id !== null) return id;
      // CRuby's Kernel quirk: a method defined on Object answers the Kernel
      // visibility entry points too (Object contains Kernel) - the ruby/spec
      // Module fixtures pin it with public/protected/private across the two
      if (mod === Opal.Kernel) return walk(Opal.Object.$$prototype);
      return null;
    }

    function set_visibility(mod, name, target) {
      // CRuby's named visibility forms find the name through the lookup
      // chain, then change it in the nearest table: a name at the table's
      // OWN definition flips in place; an inherited one is COPIED into the
      // receiver ("clone") only when the visibility actually changes -
      // the "does not clone method from the ancestor" pins set the SAME
      // visibility in a child (a no-op), and the Method fixtures'
      // `public :abort, :exit` clone onto the fixture class, leaving
      // Kernel's own lists intact and covering only that class' subtree.
      var id = $jsid(name), rv = Opal.resolve_visibility(mod, id, true);
      // CRuby rb_export_method: when the RECEIVER IS A MODULE and the name
      // is not in its own lookup chain, the search falls back to Object
      // (Object contains Kernel) - the Module fixtures' private/public of
      // an Object-defined name through an anonymous module or through
      // Kernel land here; the found entry then clones onto the receiver.
      if (rv === null && mod.$$is_module)
        rv = Opal.resolve_visibility(Opal.Object, id);
      if (rv === null) {
        Opal.$raise(Opal.NameError, "undefined method '" + name + "' for " + visibility_name(mod));
      }
      if (rv[0] !== mod && rv[1] === target) return; // same visibility: no clone
      if (rv[0] !== mod) {
        // CRuby's clone copies the method ENTRY: the clone SHARES the
        // original definition (so the super_method walk skips both) and
        // dispatches through it live - a later redefinition at the original
        // home is seen through the clone (the ChildPrivateMethodMadePublic
        // pin). Opal's model of a shared definition is an alias-shaped
        // wrapper ($$alias_of) that re-resolves the slot at call time.
        var func = Opal.effective_proto(rv[0])[id];
        if (func !== undefined && !func.$$stub) {
          var tramp = function () {
            var f = Opal.visibility_clone_body(mod, id);
            if (f === undefined) {
              Opal.$raise(Opal.NameError, "undefined method '" + name + "' for " + visibility_name(mod));
            }
            f.$$p = tramp.$$p; tramp.$$p = nil;
            return f.apply(this, arguments);
          };
          tramp.$$alias_of = func;
          tramp.$$source_name = name;
          // the visibility command's clone keeps the definition's stamp
          // (the Method#source_location "visibility overridden in a
          // subclass" pin reads it through the subclass slot)
          if (func.$$source_location !== undefined) tramp.$$source_location = func.$$source_location;
          // the live-definition pair the super_method walk compares by
          tramp.$$vis_clone = [mod, id];
          Object.defineProperty(tramp, 'length', { value: func.length, configurable: true });
          if (func.$$arity !== undefined) tramp.$$arity = func.$$arity;
          if (func.$$parameters !== undefined) tramp.$$parameters = func.$$parameters;
          $prop(mod.$$prototype, id, tramp);
        }
      }
      if (target === 'private')
        Opal.mark_private(mod, id);
      else if (target === 'protected')
        Opal.mark_protected(mod, id);
      else if (rv[0] === mod) {
        // own definition (or own clone): public is the absence of a mark
        Opal.unmark_private(mod, id);
        Opal.unmark_protected(mod, id);
        Opal.unmark_public(mod, id);
      }
      else
        Opal.mark_public(mod, id);
    }

    function visibility_names(methods) {
      // CRuby 4's named visibility forms accept the names as one Array
      if (methods.length === 1 && methods[0] !== nil && methods[0].$$is_array)
        return methods[0];
      return methods;
    }

  }

  def self.allocate
    %x{
      // Ruby 4.1: Class itself has no allocator (ruby/spec pin; preview1
      // answers a singleton class). This Module singleton is what every
      // Module-subclass .new reaches through the singleton chain (CRuby
      // does it at C level), and it sits above Class#allocate there, so
      // the refusal belongs in this slot; Class.new arrives through the
      // per-class singleton new boot installs, never through here.
      if (self === Opal.Class)
        #{::Kernel.raise ::TypeError, 'allocator undefined for Class'};
      var module = Opal.allocate_module(nil, function(){});
      // Link the prototype of Module subclasses
      if (self !== Opal.Module) Object.setPrototypeOf(module, self.$$prototype);
      return module;
    }
  end

  def initialize(&block)
    module_exec(self, &block) if block_given?
  end

  def ===(object)
    return false if `object == null`

    `Opal.is_a(object, self)`
  end

  def <(other)
    unless ::Module === other
      ::Kernel.raise ::TypeError, 'compared with non class/module'
    end

    # class cannot be a descendant of itself
    %x{
      var working = self,
          ancestors,
          i, length;

      if (working === other) {
        return false;
      }

      for (i = 0, ancestors = Opal.ancestors(self), length = ancestors.length; i < length; i++) {
        if (ancestors[i] === other) {
          return true;
        }
      }

      for (i = 0, ancestors = Opal.ancestors(other), length = ancestors.length; i < length; i++) {
        if (ancestors[i] === self) {
          return false;
        }
      }

      return nil;
    }
  end

  def <=(other)
    equal?(other) || self < other
  end

  def >(other)
    unless ::Module === other
      ::Kernel.raise ::TypeError, 'compared with non class/module'
    end

    other < self
  end

  def >=(other)
    equal?(other) || self > other
  end

  def <=>(other)
    %x{
      if (self === other) {
        return 0;
      }
    }

    unless ::Module === other
      return nil
    end

    lt = self < other
    return nil if lt.nil?
    lt ? -1 : 1
  end

  def alias_method(newname, oldname)
    `$deny_frozen_access(self)`

    newname = `$coerce_to(newname, #{::String}, 'to_str')`
    oldname = `$coerce_to(oldname, #{::String}, 'to_str')`

    # CRuby's redefinition warning (verbose level): the alias discards an
    # own method whose ORIGINAL definition name differs from the aliased
    # method's. The spec pins: `alias_method :bar, :foo` twice over an
    # alias-of-foo target is silent, and so is repeating it after `foo`
    # was redefined in place — the original-name identity survives both.
    # (CRuby compares definition bodies deeper — the prepend case with
    # two same-named definitions warns there and answers silent here.)
    if $VERBOSE == true
      %x{
        var tid = '$' + newname.valueOf(), sid = '$' + oldname.valueOf();
        var old_body = Object.hasOwn(self.$$prototype, tid) ? self.$$prototype[tid] : undefined;
        if (old_body && !old_body.$$stub) {
          var src_body = self.$$prototype[sid];
          if ((old_body.$$original_name || newname) !== (src_body && src_body.$$original_name || oldname))
            #{::Kernel.warn("method redefined; discarding old #{newname}")}
        }
      }
    end

    `Opal.alias(self, newname, oldname)`

    self
  end

  def alias_native(mid, jsid = mid)
    `$deny_frozen_access(self)`

    `Opal.alias_native(self, mid, jsid)`

    self
  end

  def ancestors
    `Opal.ancestors(self)`
  end

  def append_features(includer)
    `$deny_frozen_access(includer)`

    `Opal.append_features(self, includer)`
    `Opal.record_includer(self, includer)`
    self
  end

  def attr_accessor(*names)
    # CRuby answers the reader and the writer of each name, in the order the
    # names were given.
    attr_reader(*names).zip(attr_writer(*names)).flatten
  end

  def attr(*args)
    %x{
      if (args.length == 2 && (args[1] === true || args[1] === false)) {
        #{warn 'optional boolean argument is obsoleted', uplevel: 1}

        var res = args[1] ? #{attr_accessor(`args[0]`)} : #{attr_reader(`args[0]`)};
        return res;
      }
    }

    attr_reader(*args)
  end

  def attr_reader(*names)
    %x{
      $deny_frozen_access(self);

      var proto = self.$$prototype;
      var defined_names = [];

      for (var i = names.length - 1; i >= 0; i--) {
        var name = ensure_symbol_or_string(names[i]),
            id   = $jsid(name),
            ivar = $ivar(name);

        var body = $return_ivar(ivar);

        // initialize the instance variable as nil
        Opal.prop(proto, ivar, nil);

        body.$$parameters = [];
        body.$$arity = 0;

        Opal.defn(self, id, body);

        defined_names.unshift(name);
      }
    }

    `defined_names`
  end

  def attr_writer(*names)
    %x{
      $deny_frozen_access(self);

      var proto = self.$$prototype;
      var defined_names = [];

      for (var i = names.length - 1; i >= 0; i--) {
        var name = ensure_symbol_or_string(names[i]),
            id   = $jsid(name + '='),
            ivar = $ivar(name);

        var body = $assign_ivar(ivar)

        body.$$parameters = [['req']];
        body.$$arity = 1;

        // initialize the instance variable as nil
        Opal.prop(proto, ivar, nil);

        Opal.defn(self, id, body);

        defined_names.unshift(name + '=');
      }
    }

    `defined_names`
  end

  def autoload(const, path, file = nil, line = nil)
    %x{
      // Kernel.autoload names the toplevel constant table (CRuby's Kernel
      // autoload runs against the cref, Object at the top level), not
      // Kernel's own table
      if (self === Opal.Kernel) self = Opal.Object;

      $deny_frozen_access(self);

      if (!#{Opal.const_name?(const)}) {
        #{::Kernel.raise ::NameError, "autoload must be constant name: #{const}"}
      }

      // CRuby's rb_get_path on the file argument: #to_path first, #to_str
      // as the fall-back, Opal.type_error naming the class otherwise.
      // (Primitives carry stub entries for both - guard $$stub.)
      if (typeof path !== 'string') {
        var to_path = path['$to_path'], to_str = path['$to_str'], coerced;
        if (to_path && !to_path.$$stub) {
          coerced = path['$to_path']();
          if (typeof coerced === 'string' || coerced.$$is_string) path = coerced;
          else Opal.type_error(path, 'String', 'to_path', coerced);
        } else if (to_str && !to_str.$$stub) {
          coerced = path['$to_str']();
          if (typeof coerced === 'string' || coerced.$$is_string) path = coerced;
          else Opal.type_error(path, 'String', 'to_str', coerced);
        } else {
          Opal.type_error(path, 'String');
        }
      }

      if (path == "") {
        #{::Kernel.raise ::ArgumentError, 'empty file name'}
      }

      if (!$has_own(self.$$const, #{const})) {
        if (!self.$$autoload) {
          self.$$autoload = {};
        }
        Opal.const_cache_version++;
        // the compiler stamps the call site (the trailing optional args)
        // so const_source_location can answer the autoload location while
        // the entry is unresolved
        self.$$autoload[#{const}] = { path: #{path}, loaded: false, required: false, exception: false,
          loc: typeof file === 'string' && !Opal.opal_core_file(file) ? [file, line] : null };

        if (self.$const_added && !self.$const_added.$$pristine) {
          self.$const_added(#{const});
        }
      }
      return nil;
    }
  end

  # Ruby 4.1: the file argument resolves against the directory of the
  # file the call is written in. CRuby reads that path from the calling
  # frame (rb_current_realfilepath); the compiler stamps it as this
  # method's third positional argument instead (the Builder/loader's
  # absolute_path where it has one, the requirable name otherwise - and
  # the "(eval..." name of a file-less string compile, which answers
  # CRuby's LoadError). The entry stores the RESOLVED absolute path, so
  # autoload? answers what CRuby does, and the registration itself is
  # Module#autoload's unchanged body.
  def autoload_relative(const, path, file = nil)
    %x{
      // the same #to_path / #to_str dance as Module#autoload (CRuby's
      // FilePathValue runs before the basepath check)
      if (typeof path !== 'string') {
        var to_path = path['$to_path'], to_str = path['$to_str'], coerced;
        if (to_path && !to_path.$$stub) {
          coerced = path['$to_path']();
          if (typeof coerced === 'string' || coerced.$$is_string) path = coerced;
          else Opal.type_error(path, 'String', 'to_path', coerced);
        } else if (to_str && !to_str.$$stub) {
          coerced = path['$to_str']();
          if (typeof coerced === 'string' || coerced.$$is_string) path = coerced;
          else Opal.type_error(path, 'String', 'to_str', coerced);
        } else {
          Opal.type_error(path, 'String');
        }
      }

      // no frame path for a string eval compiled without a file context
      // ("(eval)", "(eval at F:L)") - CRuby's rb_loaderror
      if (typeof file !== 'string' || file.charAt(0) === '(')
        #{::Kernel.raise ::LoadError, 'cannot infer basepath (autoload_relative called without file context)'};

      // CRuby's frozen check runs in rb_autoload_str, after the basepath
      // resolution; do it BEFORE resolving: File.expand_path answers a
      // relative base through Dir.pwd, whose autoload would try to
      // define Dir on the frozen receiver and die in JS, not FrozenError.
      $deny_frozen_access(self);

      var src = path;
      if (src.charAt(0) !== '/') {
        var d = file.lastIndexOf('/');
        src = (d === -1 ? '.' : file.slice(0, d)) + '/' + src;
      }
      // Cleaning a rooted path needs no Ruby File (and no Dir.pwd);
      // a relative one (a requirable-name context) goes through File.
      var resolved;
      if (src.charAt(0) === '/') {
        var out = [], parts = src.split('/');
        for (var i = 0; i < parts.length; i++) {
          var seg = parts[i];
          if (seg === '' || seg === '.') continue;
          if (seg === '..') out.pop();
          else out.push(seg);
        }
        resolved = '/' + out.join('/');
      } else {
        // (a JS body-local cannot be named inside #{} - that slot reads
        // as a Ruby call - so fold Dir.pwd into the path and clean it here)
        var out2 = [], parts2 = (#{::Dir.pwd} + '/' + src).split('/');
        for (var j = 0; j < parts2.length; j++) {
          var seg2 = parts2[j];
          if (seg2 === '' || seg2 === '.') continue;
          if (seg2 === '..') out2.pop();
          else out2.push(seg2);
        }
        resolved = '/' + out2.join('/');
      }

      // (const is a JS reserved word, so the slot is only reachable as #{const})
      return self['$autoload'](#{const}, resolved, file, Opal.nil);
    }
  end

  def autoload?(const)
    %x{
      // same toplevel-table redirect as autoload itself
      if (self === Opal.Kernel) self = Opal.Object;

      // CRuby's rb_autoload: the entry is spent once the constant exists
      // (a direct require of the autoload file satisfies it), and the
      // lookup reports nothing.
      if (self.$$const && self.$$const[#{const}] != null) return nil;

      if (self.$$autoload && self.$$autoload[#{const}] && !self.$$autoload[#{const}].required) {
        return self.$$autoload[#{const}].path;
      }

      var ancestors = self.$ancestors();

      for (var i = 0, length = ancestors.length; i < length; i++) {
        if (ancestors[i].$$autoload && ancestors[i].$$autoload[#{const}] && !ancestors[i].$$autoload[#{const}].required) {
          return ancestors[i].$$autoload[#{const}].path;
        }
      }
      return nil;
    }
  end

  def class_variables
    `Object.keys(Opal.class_variables(self))`
  end

  def class_variable_get(name)
    name = ::Opal.class_variable_name!(name)

    `Opal.class_variable_get(self, name, false)`
  end

  def class_variable_set(name, value)
    `$deny_frozen_access(self)`

    name = ::Opal.class_variable_name!(name)

    `Opal.class_variable_set(self, name, value)`
  end

  def class_variable_defined?(name)
    name = ::Opal.class_variable_name!(name)

    `$has_own(Opal.class_variables(self), name)`
  end

  def const_added(name)
  end
  ::Opal.pristine self, :const_added

  def remove_class_variable(name)
    `$deny_frozen_access(self)`

    name = ::Opal.class_variable_name!(name)

    %x{
      if ($has_own(self.$$cvars, name)) {
        var value = self.$$cvars[name];
        delete self.$$cvars[name];
        return value;
      } else {
        #{::Kernel.raise ::NameError, "cannot remove #{name} for #{self}"}
      }
    }
  end

  def constants(inherit = true)
    `Opal.constants(self, inherit)`
  end

  def self.constants(inherit = undefined)
    %x{
      if (inherit == null) {
        var nesting = [...(self.$$nesting || []), $Object],
            constant, constants = {},
            i, ii;

        for(i = 0, ii = nesting.length; i < ii; i++) {
          for (constant in nesting[i].$$const) {
            constants[constant] = true;
          }
        }
        return Object.keys(constants);
      } else {
        return Opal.constants(self, inherit)
      }
    }
  end

  def self.nesting
    `self.$$nesting || []`
  end

  # check for constant within current scope
  # if inherit is true or self is Object, will also check ancestors
  def const_defined?(name, inherit = true)
    name = Opal.const_name!(name)

    if `Opal.CONST_NAME_REGEXP`
      ::Kernel.raise ::NameError.new("wrong constant name #{name}", name) unless name =~ ::Opal::CONST_NAME_REGEXP
    end

    %x{
      var module, modules = [self], module_constants, i, ii;

      // Add up ancestors if inherit is true
      if (inherit) {
        modules = modules.concat(Opal.ancestors(self));

        // Add Object's ancestors if it's a module – modules have no ancestors otherwise
        if (self.$$is_module) {
          modules = modules.concat([$Object]).concat(Opal.ancestors($Object));
        }
      }

      for (i = 0, ii = modules.length; i < ii; i++) {
        module = modules[i];
        if (module.$$const[#{name}] != null) { return true; }
        if (module.$$autoload && module.$$autoload[#{name}] && !module.$$autoload[#{name}].required) {
          return true;
        }
      }

      return false;
    }
  end

  def const_get(name, inherit = true)
    name = Opal.const_name!(name)

    %x{
      if (name.indexOf('::') === 0 && name !== '::'){
        name = name.slice(2);
      }
    }

    if `name.indexOf('::') != -1 && name != '::'`
      return name.split('::').inject(self) { |o, c| o.const_get(c) }
    end

    if `Opal.CONST_NAME_REGEXP`
      ::Kernel.raise ::NameError.new("wrong constant name #{name}", name) unless name =~ ::Opal::CONST_NAME_REGEXP
    end

    %x{
      if (inherit) {
        return Opal.$$([self], name);
      } else {
        return Opal.const_get_local(self, name);
      }
    }
  end

  def const_missing(name)
    full_const_name = self == ::Object ? name : "#{self.name}::#{name}"

    ::Kernel.raise ::NameError.new("uninitialized constant #{full_const_name}", name)
  end

  def const_set(name, value, file = nil, line = nil)
    `$deny_frozen_access(self)`

    name = ::Opal.const_name!(name)

    if (`Opal.CONST_NAME_REGEXP` && name !~ ::Opal::CONST_NAME_REGEXP) || name.start_with?('::')
      ::Kernel.raise ::NameError.new("wrong constant name #{name}", name)
    end

    # the compiler stamps the call site (the trailing optional args) so
    # const_source_location answers where const_set assigned the constant
    `$const_set(self, name, value, file, line)`

    value
  end

  def const_source_location(name, inherit = true)
    name = Opal.const_name!(name)

    # the same name-form split as const_get: a String may name a path, and
    # the leading '::' searches the toplevel table (a Symbol carrying '::'
    # is CRuby's NameError - unreachable here, Symbol is String). The
    # whole string is what the NameError names.
    full = name
    ::Kernel.raise ::NameError.new("wrong constant name #{full}", full) if name == '::'
    base = self
    if name.start_with?('::')
      base = ::Object
      name = name[2..-1]
    end

    if name['::']
      parts = name.split('::')
      name = parts.pop
      parts.each do |segment|
        unless segment =~ ::Opal::CONST_NAME_REGEXP
          ::Kernel.raise ::NameError.new("wrong constant name #{full}", full)
        end
        base = base.const_get(segment)
      end
      return base.const_source_location(name, inherit)
    end

    unless name =~ ::Opal::CONST_NAME_REGEXP
      ::Kernel.raise ::NameError.new("wrong constant name #{full}", full)
    end

    loc = ::Opal.const_source_location(base, name, inherit)
    loc
  end

  # CRuby's per-constant privacy marks: the mark rides a per-module table
  # (the deprecate_constant shape) and the runtime's QUALIFIED lookups gate
  # on it (Opal.const_get_qualified / the class-definition path). Bare and
  # relative lookups, const_get/const_defined? and constant assignment all
  # reach marked constants, as in CRuby (probed 4.0.9).
  def private_constant(*names)
    `$deny_frozen_access(self)`

    names.each do |name|
      name = Opal.const_name!(name)

      # CRuby requires the name's OWN entry in the receiver (an inherited
      # name is the NameError, probed) - a registered autoload counts too
      unless `self.$$const && $has_own(self.$$const, name) || (self.$$autoload && self.$$autoload[name])`
        ::Kernel.raise ::NameError.new("constant #{self}::#{name} not defined", name)
      end

      %x{
        if (!self.$$private_constants) self.$$private_constants = Object.create(null);
        self.$$private_constants[name] = true;
        Opal.const_cache_version++;
      }
    end
  end

  def public_constant(*names)
    `$deny_frozen_access(self)`

    names.each do |name|
      name = Opal.const_name!(name)

      unless `self.$$const && $has_own(self.$$const, name) || (self.$$autoload && self.$$autoload[name])`
        ::Kernel.raise ::NameError.new("constant #{self}::#{name} not defined", name)
      end

      %x{
        if (self.$$private_constants && self.$$private_constants[name]) {
          delete self.$$private_constants[name];
          Opal.const_cache_version++;
        }
      }
    end
  end

  def deprecate_constant(*names)
    `$deny_frozen_access(self)`

    names.each do |name|
      name = Opal.const_name!(name)
      if `Opal.CONST_NAME_REGEXP`
        ::Kernel.raise ::NameError.new("wrong constant name #{name}", name) unless name =~ ::Opal::CONST_NAME_REGEXP
      end

      # CRuby checks ruby_const_defined: the name must exist (a real
      # constant or a registered autoload) without running const_missing
      # or firing the autoload itself
      unless `Opal.const_defined_no_miss(self, name)`
        ::Kernel.raise ::NameError.new("undefined constant #{name} for #{self}", name)
      end

      %x{
        if (!self.$$deprecated_constants) self.$$deprecated_constants = Object.create(null);
        self.$$deprecated_constants[name] = true;
      }
    end

    self
  end

  def define_method(name, method = undefined, &block)
    %x{
      $deny_frozen_access(self);

      if (method === undefined && block === nil)
        #{::Kernel.raise ::ArgumentError, 'tried to create a Proc object without a block'}

      // Ruby 4.1: a Proc carrying refinements can't be a method body - the
      // activation rides the proc's call frame, not the method's
      if ((method !== undefined && method.$$refined_mods) ||
          (block !== nil && block.$$refined_mods))
        #{::Kernel.raise ::ArgumentError, "can't define a method from a Proc with refinements"}

      name = ensure_symbol_or_string(name);
    }

    if `method !== undefined`
      # the Method case reaches the UnboundMethod branch below: its
      # unbound body is the same definition, and the wrapper keeps both
      # the identity and the source name
      method = method.unbind if method.is_a?(::Method)

      block = case method
              when ::Proc
                method

              when ::UnboundMethod
                # the wrapper keeps the same definition identity, as an alias
                # does, so Method#== still answers true between them, and
                # carries the source definition name for original_name
                `(() => { var b = method.$$method; return Object.assign(Opal.wrap_method_body(b), { $$alias_of: b.$$alias_of || b, $$original_name: b.$$original_name || #{method.name} }); })()`

              else
                ::Kernel.raise ::TypeError, "wrong argument type #{method.class} (expected Proc/Method/UnboundMethod)"
              end

      if `!method.$$is_proc`
        owner = method.owner
        if `owner.$$is_class` && !(self <= owner) # rubocop:disable Style/InverseMethods
          message = `owner.$$is_singleton` ? "can't bind singleton method to a different class" : "bind argument must be a subclass of #{owner}"
          ::Kernel.raise ::TypeError, message
        end
      end
    end

    %x{
      if (typeof(Proxy) !== 'undefined') {
        var meta = { __proto__: null };

        block.$$proxy_target = block
        block = new Proxy(block, {
          apply: function(target, self, args) {
            var old_name = target.$$jsid, old_lambda = target.$$is_lambda;
            target.$$jsid = name;
            target.$$is_lambda = true;
            // (a define_method method is a method frame: it stamps the
            // frame slot read by __callee__/__method__ in the block,
            // consuming the name an alias wrapper handed over)
            var old_cm = Opal.current_method, pend = Opal.pending_method;
            Opal.pending_method = undefined;
            Opal.current_method = pend === undefined ? (typeof name === "string" ? name : String(name)) : pend;
            try {
              return target.apply(self, args);
            } catch(e) {
              // an orphan thrower belongs to this block's dead definition
              // context: a break in a method body returns from the method
              if (e === target.$$brk || e === target.$$ret ||
                  (e && e.$thrower_type !== undefined && e.is_orphan)) return e.$v;
              throw e;
            } finally {
              target.$$jsid = old_name;
              target.$$is_lambda = old_lambda;
              Opal.current_method = old_cm;
            }
          }
        })
      }

      block.$$jsid        = name;
      block.$$s           = null;
      block.$$def         = block;
      block.$$define_meth = true;
      // (the frame slot is stamped by the wrapper above; an alias of this
      // method hands its own name over through Opal.pending_method)
      block.$$reflective  = true;

      return Opal.defn(self, $jsid(name), block);
    }
  end

  def freeze
    # Specialized version of freeze, because the $$base_module property needs to be
    # accessible despite the frozen status

    return self if frozen?

    %x{
      if (!$has_own(self, '$$base_module')) {
        $prop(self, '$$base_module', null);
      }
      if (!$has_own(self, '$$ancestors')) {
        $prop(self, '$$ancestors', []);
        $prop(self, '$$ancestors_cache_version', null);
      }
      if (!$has_own(self, '$$cloned_from')) {
        $prop(self, '$$cloned_from', []);
      }

      return $freeze(self);
    }
  end

  def remove_method(*names)
    %x{
      for (var i = 0; i < names.length; i++) {
        var name = ensure_symbol_or_string(names[i]);
        $deny_frozen_access(self);

        Opal.rdef(self, "$" + name);
      }
    }

    self
  end

  def singleton_class?
    `!!self.$$is_singleton`
  end

  def include(*mods)
    %x{
      for (var i = mods.length - 1; i >= 0; i--) {
        var mod = mods[i];

        if (!mod.$$is_module) {
          #{::Kernel.raise ::TypeError, "wrong argument type #{`mod`.class} (expected Module)"};
        }

        // CRuby refuses a refinement before append_features ever runs
        if (mod.$$is_refinement) {
          #{::Kernel.raise ::TypeError, 'Cannot include refinement'}
        }

        #{`mod`.append_features self};
        #{`mod`.included self};
      }
    }

    self
  end

  def included_modules
    `Opal.included_modules(self)`
  end

  def include?(mod)
    %x{
      if (!mod.$$is_module) {
        #{::Kernel.raise ::TypeError, "wrong argument type #{`mod`.class} (expected Module)"};
      }

      var i, ii, mod2, ancestors = Opal.ancestors(self);

      for (i = 0, ii = ancestors.length; i < ii; i++) {
        mod2 = ancestors[i];
        if (mod2 === mod && mod2 !== self) {
          return true;
        }
      }

      return false;
    }
  end

  def instance_method(name)
    %x{
      var meth = self.$$prototype[$jsid(name)];

      if (!meth || meth.$$stub) {
        #{::Kernel.raise ::NameError.new("undefined method `#{name}' for class `#{self.name}'", name)};
      }

      return #{::UnboundMethod.new(self, `meth.$$owner || #{self}`, `meth`, name)};
    }
  end

  # CRuby's visibility-aware Method fetch: the TypeError comes from the
  # name coercion, a private/protected resolution raises NameError, and a
  # missing name falls to instance_method's own message.
  def public_instance_method(name)
    %x{
      name = ensure_symbol_or_string(name);
      var rv = Opal.resolve_visibility(self, $jsid(name));
      if (rv !== null && rv[1] !== 'public')
        Opal.$raise(Opal.NameError,
          "method '" + name + "' for " + visibility_name(self) + " is " + rv[1]);
      return self.$instance_method(name);
    }
  end

  def instance_methods(include_super = true)
    %x{
      if ($truthy(#{include_super})) {
        return Opal.instance_methods(self);
      } else {
        return Opal.own_instance_methods(self);
      }
    }
  end

  def included(mod)
  end

  def extended(mod)
  end

  def extend_object(object)
    # CRuby's default extend_object (the C-level arm of rb_obj_extend)
    # is where the extend chain actually splices the module in: the
    # singleton inclusion happens here, through the same machinery as
    # include but WITHOUT dispatching append_features (that hook belongs
    # to Module#include only). An override that never calls super leaves
    # the object unchanged, as in CRuby.
    `$deny_frozen_access(object)`
    `Opal.append_features(self, #{object.singleton_class})`
    nil
  end

  def method_added(*)
  end

  def method_removed(*)
  end

  def method_undefined(*)
  end

  def module_eval(*args, &block)
    if block.nil? && `!!Opal.compile`
      ::Kernel.raise ::ArgumentError, 'wrong number of arguments (0 for 1..3)' unless (1..3).cover? args.size

      string, file, lineno = *args
      default_eval_options = { file: file || '(eval)', eval: true }
      # eval: coverage measures the string too; the guard reads the
      # registry, and a running session implies stdlib/coverage.rb is loaded
      if `Opal.coverage_eval_on()`
        string = ::Coverage.eval_coverage(string, file, lineno, default_eval_options)
      end
      compiling_options = __OPAL_COMPILER_CONFIG__.merge(default_eval_options)
      compiled = ::Opal.compile string, compiling_options
      block = ::Kernel.proc do
        %x{new Function("Opal,self", "return " + compiled)(Opal, self)}
      end
    elsif args.any?
      ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{args.size} for 0)" \
                                      "\n\n  NOTE:If you want to enable passing a String argument please add \"require 'opal-parser'\" to your script\n"
    end

    %x{
      var old = block.$$s,
          result,
          vis_p = self.$$private_toggle,
          vis_r = self.$$protected_toggle,
          vis_m = self.$$module_function;

      block.$$s = null;
      // a module_eval body is a fresh scope: CRuby starts it public and the
      // enclosing body's visibility toggles never reach into it
      self.$$private_toggle = false;
      self.$$protected_toggle = false;
      self.$$module_function = false;
      try {
        result = block.apply(self, [self]);
      } finally {
        self.$$private_toggle = vis_p;
        self.$$protected_toggle = vis_r;
        self.$$module_function = vis_m;
        block.$$s = old;
      }

      return result;
    }
  end

  def module_exec(*args, &block)
    %x{
      if (block === nil) {
        #{::Kernel.raise ::LocalJumpError, 'no block given'}
      }

      var block_self = block.$$s, result,
          vis_p = self.$$private_toggle,
          vis_r = self.$$protected_toggle,
          vis_m = self.$$module_function;

      block.$$s = null;
      self.$$private_toggle = false;
      self.$$protected_toggle = false;
      self.$$module_function = false;
      try {
        result = block.apply(self, args);
      } finally {
        self.$$private_toggle = vis_p;
        self.$$protected_toggle = vis_r;
        self.$$module_function = vis_m;
        block.$$s = block_self;
      }

      return result;
    }
  end

  # CRuby's optional inherit flag (third flag includes private methods, a 4.1
  # feature Opal has no method-visibility model for: private defs compile to
  # plain methods, so all three spellings answer the same lookup).
  def method_defined?(method, inherit = undefined, hidden = undefined)
    # Ruby 4.1 adds the third (hidden) argument; answering it faithfully
    # needs the private-mark lookup (the visibility family), so it is
    # accepted and ignored for now - the 4.1 pins stay filtered
    %x{
      var name = ensure_symbol_or_string(method);
      if (name === '')
        #{::Kernel.raise ::NameError, 'no method name given'};
      var id = $jsid(name);
      var o = self.$$prototype;
      var full = inherit === undefined || inherit === nil || inherit;
      while (o && o !== Object.prototype) {
        var body = Object.hasOwn(o, id) ? o[id] : undefined;
        if (body !== undefined && !body.$$stub)
          return true;
        if (!full)
          return false;
        o = Object.getPrototypeOf(o);
      }
      var objbody = Object.hasOwn(Object.prototype, id) ? Object.prototype[id] : undefined;
      return !!objbody && !objbody.$$stub;
    }
  end

  def public_method_defined?(method, inherit = undefined)
    %x{
      var name = ensure_symbol_or_string(method);
      if (name === '')
        #{::Kernel.raise ::NameError, 'no method name given'};
      var id = $jsid(name);
      if ($truthy(inherit === undefined || inherit === nil || inherit)) {
        var rv = Opal.resolve_visibility(self, id);
        return rv !== null && rv[1] === 'public';
      }
      if (Object.hasOwn(self, '$$public_names') && self.$$public_names.indexOf(id) !== -1)
        return true;
      if (Object.hasOwn(self, '$$private_names') && self.$$private_names.indexOf(id) !== -1)
        return false;
      return Object.hasOwn(self.$$protected_names || [], id) === false &&
        Object.hasOwn(self.$$prototype, id) && !self.$$prototype[id].$$stub;
    }
  end
  # private/protected now answer their own lists (the toggle/def tracking in
  # Opal.defn and the named forms below); the lookup side stays permissive
  # (no dispatch-visibility model, the filtered family).
  def private_method_defined?(method, inherit = undefined)
    %x{
      var name = ensure_symbol_or_string(method);
      if (name === '')
        #{::Kernel.raise ::NameError, 'no method name given'};
      var id = $jsid(name);
      if ($truthy(inherit === undefined || inherit === nil || inherit)) {
        var rv = Opal.resolve_visibility(self, id);
        return rv !== null && rv[1] === 'private';
      }
      return Object.hasOwn(self, '$$private_names') && self.$$private_names.indexOf(id) !== -1;
    }
  end

  def protected_method_defined?(method, inherit = undefined)
    %x{
      var name = ensure_symbol_or_string(method);
      if (name === '')
        #{::Kernel.raise ::NameError, 'no method name given'};
      var id = $jsid(name);
      if ($truthy(inherit === undefined || inherit === nil || inherit)) {
        var rv = Opal.resolve_visibility(self, id);
        return rv !== null && rv[1] === 'protected';
      }
      return Object.hasOwn(self, '$$protected_names') && self.$$protected_names.indexOf(id) !== -1;
    }
  end

  # The visibility-set helpers. Opal tracks the private (and protected)
  # NAMES per defining class as an own JS list; dispatch and respond_to?
  # stay permissive (the visibility model family stays filtered). The bare
  # forms arm the body-scope toggle that Opal.defn reads; class/module
  # bodies, module_eval and module_exec scopes reset the toggles.
  def private(*methods)
    %x{
      $deny_frozen_access(self);

      if (methods.length === 0) {
        self.$$private_toggle = true;
        self.$$protected_toggle = false;
        self.$$module_function = false;
        return nil;
      }

      for (var i = 0, names = visibility_names(methods), length = names.length; i < length; i++) {
        set_visibility(self, ensure_symbol_or_string(names[i]), 'private');
      }
      return methods.length === 1 ? methods[0] : methods;
    }
  end

  def public(*methods)
    %x{
      $deny_frozen_access(self);

      if (methods.length === 0) {
        self.$$private_toggle = false;
        self.$$protected_toggle = false;
        self.$$module_function = false;
        return nil;
      }

      for (var i = 0, names = visibility_names(methods), length = names.length; i < length; i++) {
        set_visibility(self, ensure_symbol_or_string(names[i]), 'public');
      }
      return methods.length === 1 ? methods[0] : methods;
    }
  end

  def protected(*methods)
    %x{
      $deny_frozen_access(self);

      if (methods.length === 0) {
        self.$$protected_toggle = true;
        self.$$private_toggle = false;
        self.$$module_function = false;
        return nil;
      }

      for (var i = 0, names = visibility_names(methods), length = names.length; i < length; i++) {
        set_visibility(self, ensure_symbol_or_string(names[i]), 'protected');
      }
      return methods.length === 1 ? methods[0] : methods;
    }
  end

  # CRuby's singleton-side visibility commands: the name resolves through
  # the singleton chain (a bare instance method is NOT in it - NameError),
  # and the change lands in the receiver's own singleton table.
  def private_class_method(*methods)
    %x{
      $deny_frozen_access(self);

      var names = visibility_names(methods);
      if (names.length === 0)
        return self;

      var sc = self.$singleton_class();
      for (var i = 0; i < names.length; i++)
        set_visibility(sc, ensure_symbol_or_string(names[i]), 'private');
      return self;
    }
  end

  def public_class_method(*methods)
    %x{
      $deny_frozen_access(self);

      var names = visibility_names(methods);
      if (names.length === 0)
        return self;

      var sc = self.$singleton_class();
      for (var i = 0; i < names.length; i++)
        set_visibility(sc, ensure_symbol_or_string(names[i]), 'public');
      return self;
    }
  end

  def private_instance_methods(all = true)
    %x{
      var names = [], seen = {}, m;
      if ($truthy(#{all})) {
        var mods = self.$ancestors();
        for (m = 0; m < mods.length; m++) {
          var mod = mods[m];
          if (!Object.hasOwn(mod, '$$private_names')) continue;
          for (var j = 0; j < mod.$$private_names.length; j++) {
            var id = mod.$$private_names[j], n = id.substr(1);
            if (Object.hasOwn(seen, n)) continue;
            seen[n] = true;
            // CRuby reports the name when the RECEIVER resolves it private:
            // a stub entry (an undef nearer in the chain) or a nearer
            // public/protected mark - the clone from `public :x` - drops it
            var rv = Opal.resolve_visibility(self, id);
            if (rv !== null && rv[1] === 'private') names.push(n);
          }
        }
      }
      else if (Object.hasOwn(self, '$$private_names')) {
        var list = self.$$private_names;
        for (m = 0; m < list.length; m++) {
          var id2 = list[m], n2 = id2.substr(1);
          // an own undef hides the name: CRuby's own table lists live entries
          if (Object.hasOwn(self.$$prototype, id2) && self.$$prototype[id2].$$stub) continue;
          names.push(n2);
        }
      }
      return names;
    }
  end

  def protected_instance_methods(all = true)
    %x{
      var names = [], seen = {}, m;
      if ($truthy(#{all})) {
        var mods = self.$ancestors();
        for (m = 0; m < mods.length; m++) {
          var mod = mods[m];
          if (!Object.hasOwn(mod, '$$protected_names')) continue;
          for (var j = 0; j < mod.$$protected_names.length; j++) {
            var id = mod.$$protected_names[j], n = id.substr(1);
            if (Object.hasOwn(seen, n)) continue;
            seen[n] = true;
            var rv = Opal.resolve_visibility(self, id);
            if (rv !== null && rv[1] === 'protected') names.push(n);
          }
        }
      }
      else if (Object.hasOwn(self, '$$protected_names')) {
        var list = self.$$protected_names;
        for (m = 0; m < list.length; m++) {
          var id2 = list[m], n2 = id2.substr(1);
          if (Object.hasOwn(self.$$prototype, id2) && self.$$prototype[id2].$$stub) continue;
          names.push(n2);
        }
      }
      return names;
    }
  end

  # CRuby's public list excludes private AND protected names; the old alias
  # in unsupported.rb answered instance_methods (public+protected).
  def public_instance_methods(all = true)
    instance_methods(all) - protected_instance_methods(all)
  end

  # Opal has no method-visibility model, so marking a method as a keyword
  # forwarder only records the flag (CRuby skips it, warning, for methods
  # that take keywords, post arguments, or no splat - Opal reads the same
  # shape from the -A $$parameters metadata when it exists). The runtime
  # keyword-flag semantics live in the call sites: $mark_kwargs flags the
  # **kwsplat copy and $to_a_r2k copies-and-unflags a flagged tail crossing
  # a *splat, independent of this marker.
  def ruby2_keywords(*names)
    names.each do |name|
      ::Kernel.raise ::TypeError, "#{name.inspect} is not a symbol nor a string" unless ::String === name
      body = `self.$$prototype[$jsid(name)]`
      unless body && `!body.$$stub`
        ::Kernel.raise ::NameError.new("undefined method `#{name}' for class `#{inspect}'", name)
      end
      # an alias slot forwards to the definition it wraps
      body = `body.$$alias_of || body`
      params = `body.$$parameters`
      if `params != undefined && !Opal.ruby2_keywords_shape(params)`
        ::Kernel.warn "Skipping set of ruby2_keywords flag for #{name} (method accepts keywords or post arguments or method does not accept argument splat)"
        next
      end
      `body.$$is_ruby2_keywords = true`
    end
    nil
  end

  def module_function(*methods)
    %x{
      // CRuby's entry point lives on Module and refuses classes by name
      // (a class's undef below answers the direct call as NoMethodError; the
      // bind-to-Class specs reach this body through the Module method).
      if (self.$$is_class) {
        Opal.$raise(Opal.TypeError, "module_function must be called for modules");
      }

      $deny_frozen_access(self);

      if (methods.length === 0) {
        // visibility is one mode in CRuby: the module_function toggle
        // replaces the private/protected default
        self.$$module_function = true;
        self.$$private_toggle = false;
        self.$$protected_toggle = false;
        return nil;
      }
      else {
        for (var i = 0, length = methods.length; i < length; i++) {
          var meth = ensure_symbol_or_string(methods[i]),
              id = $jsid(meth),
              // CRuby's module_function runs the named-private protocol per
              // name (rb_export_method: chain search, Object fallback for a
              // module receiver, then flip-in-place / clone / same-vis
              // no-op) and copies the FOUND body onto the singleton.
              rv = Opal.resolve_visibility(self, id);
          if (rv === null && self.$$is_module)
            rv = Opal.resolve_visibility(Opal.Object, id);
          if (rv === null) {
            Opal.$raise(Opal.NameError, "undefined method '" + meth + "' for " + visibility_name(self));
          }

          var func = Opal.effective_proto(rv[0])[id];
          if (func === undefined || func.$$stub) {
            Opal.$raise(Opal.NameError, "undefined method '" + meth + "' for " + visibility_name(self));
          }

          // CRuby's module_function :name makes the module copy AND marks the
          // instance-side method private - the mark only where the private
          // protocol actually changes the entry (a name the module RESOLVES
          // private already - require through Object - marks nothing)
          if (rv[1] !== 'private') Opal.mark_private(self, id);
          Opal.defs(self, id, func);
        }
        return methods.length === 1 ? methods[0] : methods;
      }
    }
  end

  def name
    %x{
      if (self.$$full_name) {
        return self.$$full_name;
      }

      // The base-module chain, ended by Object, by the first anonymous
      // module, or by a cycle (a self-referencing constant like
      // m::N::Back = m cycles the chain; without the guard the walk
      // below never stops).
      var chain = [], base = self, visited = [], cycle = false;

      while (base) {
        if (visited.indexOf(base) !== -1) { cycle = true; break; }
        visited.push(base);
        chain.push(base);
        if (base === $Object) break;
        if (base.$$name === nil || base.$$name == null) break;
        base = base.$$base_module;
      }

      var last = chain[chain.length - 1];

      // a named cycle (m::N::Back = m) is not permanent, but the walk
      // still carries temporary names (CRuby spells "m::N" below it)
      if (!cycle &&
          (last === $Object || (last.$$name !== nil && last.$$name != null))) {
        // a permanent path (Object, or a chain that ended at a null
        // base with every link named): temporary names are discarded
        var parts = [];
        for (var i = chain.length - 1; i >= 0; i--)
          if (chain[i] !== $Object || chain.length === 1) parts.push(chain[i].$$name);
        var permanent = parts.join('::').toString();
        if (Object.isExtensible(self)) self.$$full_name = permanent; // frozen: no cache
        return permanent;
      }

      // no permanent path: the nearest temporary name on the chain spells
      // the name (it already carries any '::' nesting); below it the short
      // constant names join on.
      for (i = 0; i < chain.length; i++) {
        var mod = chain[i];
        if (mod.$$temp_name != null) {
          var below = [];
          for (var j = i - 1; j >= 0; j--) below.push(chain[j].$$name);
          below.unshift(mod.$$temp_name);
          var spelled = below.join('::').toString();
          if (Object.isExtensible(self)) self.$$full_name = spelled; // frozen: no cache
          return spelled;
        }
      }

      if (chain[0].$$name === nil || chain[0].$$name == null) {
        // self is anonymous without a temporary name
        return nil;
      }

      // a temporary name once cleared (by set_temporary_name nil) leaves
      // the module anonymous: nil, until a constant assignment names it again
      for (i = 0; i < chain.length; i++)
        if (chain[i].$$temp_cleared) return nil;

      // named under an anonymous module: CRuby spells the anonymous head
      // like its inspect, "#<Module:0x...>::N". The format is spelled here
      // (not via #inspect): to_s calls name, and calling inspect from here
      // would recurse through it.
      var tail = [];
      for (i = chain.length - 2; i >= 0; i--) tail.push(chain[i].$$name);
      var head = last;
      return ('#<' + (head.$$is_module ? 'Module' : 'Class') + ':0x' +
        Opal.id(head).toString(16) + '>') + '::' + tail.join('::').toString();
    }
  end

  def set_temporary_name(name)
    %x{
      if (name !== nil && name !== undefined) {
        if (!name.$$is_string)
          name = $coerce_to_or_raise(name, Opal.String, 'to_str');
        name = String(name); // Ruby strings can be boxed: work on the primitive
        if (name === '')
          #{::Kernel.raise ::ArgumentError, 'empty class/module name'};
        if (/^(?:::)?([A-Z][A-Za-z0-9_]*::)*[A-Z][A-Za-z0-9_]*$/.test(name))
          #{::Kernel.raise ::ArgumentError,
            'the temporary name must not be a constant path to avoid confusion'};
      }

      if (Opal.has_permanent_name(self)) {
        #{::Kernel.raise ::RuntimeError, "can't change permanent name"};
      }

      self.$$temp_name = (name === nil || name === undefined) ? null : String(name);
      self.$$temp_cleared = (name === nil || name === undefined);
      Opal.invalidate_name_cache(self);
      return self;
    }
  end

  %x{
    // shared by name/set_temporary_name/const_set: the base-module chain
    // reaches Object with every link named -> the module carries a
    // permanent name.
    Opal.has_permanent_name = function (mod) {
      var visited = [];
      while (mod) {
        if (visited.indexOf(mod) !== -1) return false;
        visited.push(mod);
        if (mod === $Object) return true;
        if (mod.$$name === nil || mod.$$name == null) return false;
        mod = mod.$$base_module;
      }
      return false;
    };

    // a name (or a temporary name) just changed: drop the computed
    // $$full_name cache of the module and everything nested in it; an
    // absent $$full_name is already nothing cached (and a frozen module
    // cannot take a new property)
    Opal.invalidate_name_cache = function (mod, seen) {
      seen = seen || [];
      if (seen.indexOf(mod) !== -1) return;
      seen.push(mod);
      if (mod.$$full_name != null) mod.$$full_name = null;
      var consts = mod.$$const;
      if (consts)
        for (var name in consts)
          if (consts[name].$$is_a_module)
            Opal.invalidate_name_cache(consts[name], seen);
    };
  }

  def prepend(*mods)
    %x{
      if (mods.length === 0) {
        #{::Kernel.raise ::ArgumentError, 'wrong number of arguments (given 0, expected 1+)'}
      }

      for (var i = mods.length - 1; i >= 0; i--) {
        var mod = mods[i];

        if (!mod.$$is_module) {
          #{::Kernel.raise ::TypeError, "wrong argument type #{`mod`.class} (expected Module)"};
        }

        if (mod.$$is_refinement) {
          #{::Kernel.raise ::TypeError, 'Cannot prepend refinement'}
        }

        #{`mod`.prepend_features self};
        #{`mod`.prepended self};
      }
    }

    self
  end

  def prepend_features(prepender)
    %x{
      $deny_frozen_access(prepender);

      if (!self.$$is_module) {
        #{::Kernel.raise ::TypeError, "wrong argument type #{self.class} (expected Module)"};
      }

      Opal.prepend_features(self, prepender)
      Opal.record_includer(self, prepender)
    }
    self
  end

  def descendants
    %x{
      // CRuby 4.1: everything that reaches self through include, prepend
      // or inheritance - the reverse edges recorded at append_features/
      // prepend_features, walked transitively together with the subclass
      // tree. Singleton classes, refinements and prepend's internal nodes
      // never answer (no edges are recorded for them). Classes answer this
      // from the subclass tree alone (corelib/class.rb).
      var out = [], seen = new Set(), queue = [self], i, d, list, lists;
      while (queue.length > 0) {
        var mod = queue.shift();
        lists = [mod.$$includers, mod.$$subclasses];
        for (var l = 0; l < 2; l++) {
          list = lists[l];
          if (list === undefined) continue;
          for (i = 0; i < list.length; i++) {
            d = list[i].deref();
            if (d === undefined || seen.has(d)) continue;
            seen.add(d);
            out.push(d);
            queue.push(d);
          }
        }
      }
      return out;
    }
  end

  def prepended(mod)
  end

  def remove_const(name)
    `$deny_frozen_access(self)`

    `Opal.const_remove(self, name)`
  end

  def to_s
    `Opal.Module.$name.call(self)` || "#<#{`self.$$is_module ? 'Module' : 'Class'`}:0x#{__id__.to_s(16)}>"
  end

  def undef_method(*names)
    %x{
      for (var i = 0; i < names.length; i++) {
        var name = ensure_symbol_or_string(names[i]);
        $deny_frozen_access(self);

        Opal.udef(self, "$" + name);
      }
    }

    self
  end

  def instance_variables
    consts = constants
    %x{
      var result = [];

      $each_ivar(self, function(name) {
        if (name !== 'constructor' && !#{consts.include?(`name`)}) {
          result.push('@' + name);
        }
      });

      return result;
    }
  end

  def initialize_copy(other)
    %x{
      function copyInstanceMethods(from, to) {
        var i, method_names = Opal.own_instance_methods(from);
        for (i = 0; i < method_names.length; i++) {
          var name = method_names[i],
              jsid = $jsid(name),
              body = from.$$prototype[jsid],
              wrapped = Opal.wrap_method_body(body);

          wrapped.$$jsid = name;
          Opal.defn(to, jsid, wrapped);
        }
      }

      function copyIncludedModules(from, to) {
        var modules = from.$$own_included_modules;
        for (var i = modules.length - 1; i >= 0; i--) {
          Opal.append_features(modules[i], to);
        }
      }

      function copyPrependedModules(from, to) {
        var modules = from.$$own_prepended_modules;
        for (var i = modules.length - 1; i >= 0; i--) {
          Opal.prepend_features(modules[i], to);
        }
      }

      copyInstanceMethods(other, self);
      copyIncludedModules(other, self);
      copyPrependedModules(other, self);
      $prop(self, '$$cloned_from', $has_own(other, '$$cloned_from') ? [...other.$$cloned_from, other] : [other]);
    }
    copy_class_variables(other)
    copy_constants(other)
  end

  def initialize_dup(other)
    super
    # Unlike other classes, Module's singleton methods are copied on Object#dup.
    copy_singleton_methods(other)
  end

  def copy_class_variables(other)
    %x{
      for (var name in other.$$cvars) {
        self.$$cvars[name] = other.$$cvars[name];
      }
    }
  end

  def copy_constants(other)
    %x{
      var name, other_constants = other.$$const;

      for (name in other_constants) {
        $const_set(self, name, other_constants[name]);
      }
    }
  end

  def refine(klass, &block)
    refinement_module, m, klass_id = self, nil, nil
    %x{
      klass_id = Opal.id(klass);
      self.$$refine_modules ??= { __proto__: null };
      if (self.$$refine_modules[klass_id] === undefined) {
        m = self.$$refine_modules[klass_id] = #{::Refinement.new};
      }
      else {
        m = self.$$refine_modules[klass_id];
      }
      m.refinement_module = refinement_module
      m.refined_class = klass
    }
    m.class_exec(&block)
    m
  end

  def refinements
    %x{
      var refine_modules = self.$$refine_modules, hash = #{{}};;
      if (refine_modules === undefined) return hash;
      for (var id in refine_modules) {
        hash['$[]='](refine_modules[id].refined_class, refine_modules[id]);
      }
      return hash;
    }
  end

  # Compiler overrides this method
  def using(mod)
    ::Kernel.raise 'Module#using is not permitted in methods'
  end

  alias class_eval module_eval
  alias class_exec module_exec
  alias inspect to_s

  %x{
    // CRuby's Module instance protocol is private: the hook methods and the
    // visibility entry points. Marked directly (not through #private) so a
    // name Opal lacks cannot raise at boot.
    var module_privs = ['append_features', 'const_added', 'extend_object', 'extended',
      'included', 'initialize_clone', 'method_added', 'method_removed', 'method_undefined',
      'module_function', 'prepend_features', 'prepended', 'private', 'protected',
      'public', 'refine', 'remove_const', 'ruby2_keywords', 'using'];
    for (var i = 0; i < module_privs.length; i++)
      Opal.mark_private(self, '$' + module_privs[i]);
  }
end

class ::Refinement < ::Module
  %x{
    // The marker the include/prepend/extend guards read. CRuby also removed the
    // Refinement#include and Refinement#prepend entry points entirely, so they
    // answer a TypeError naming the removal rather than reaching Module.
    self.$$prototype.$$is_refinement = true;
  }

  # CRuby's undef_method of the include hooks on Refinement (the
  # "Refinement#append_features is not defined" family: the stub entries hide
  # Module's entries in the private_instance_methods walks).
  undef_method :append_features, :extend_object, :prepend_features

  # CRuby 3.4 renamed Refinement#refined_class to #target and removed the old
  # name; the value still rides on the internal property.
  def target
    `self.refined_class === undefined ? nil : self.refined_class`
  end

  def include(*args)
    ::Kernel.raise ::TypeError, 'Refinement#include has been removed'
  end

  def prepend(*args)
    ::Kernel.raise ::TypeError, 'Refinement#prepend has been removed'
  end

  def inspect
    if @refinement_module
      "#<refinement:#{@refined_class.inspect}@#{@refinement_module.inspect}>"
    else
      super
    end
  end
end
