# helpers: type_error, coerce_to, coerce_to_or_raise, raise, rescue, pop_exception, dstr
# backtick_javascript: true
# use_strict: true

module ::Opal
  def self.coerce_to!(object, type, method, *args)
    `$coerce_to_or_raise(object, type, method, args)`
  end

  def self.coerce_to?(object, type, method, *args)
    `Opal.coerce_to_or_nil(object, type, method, args)`
  end

  def self.try_convert(object, type, method)
    %x{
      if ($truthy(type['$==='](object))) return object;
      if ($truthy(object['$respond_to?'](method))) return object.$__send__(method);
      return nil;
    }
  end

  def self.compare(a, b)
    %x{
      var cmp = a['$<=>'](b);
      if (cmp === nil) {
        $raise(Opal.ArgumentError, 'comparison of ' + a.$class()['$to_s']() + ' with ' + b.$class()['$to_s']() + ' failed');
      }
      return cmp;
    }
  end

  def self.destructure(args)
    %x{
      if (args.length == 1) {
        return args[0];
      }
      else if (args.$$is_array) {
        return args;
      }
      else {
        var args_ary = new Array(args.length);
        for(var i = 0, l = args_ary.length; i < l; i++) { args_ary[i] = args[i]; }

        return args_ary;
      }
    }
  end

  def self.respond_to?(obj, method, include_all = false)
    %x{
      if (obj == null || !obj.$$class) {
        return false;
      }
    }

    obj.respond_to?(method, include_all)
  end

  def self.instance_variable_name!(name)
    name = `$coerce_to_or_raise(#{name}, Opal.String, "to_str")`

    # CRuby's is_ident_char: an @ (not @@) followed by ASCII word characters
    # or any non-ASCII one (a "💙" is a name character there), no leading digit
    unless `(function () { var n = #{name}; if (n.charCodeAt(0) !== 64) return false; var t = n.slice(1); return t.length > 0 && t.charCodeAt(0) !== 64 && !/^\d/.test(t) && /^[\w\u0080-\uffff]+$/.test(t) })()`
      ::Kernel.raise ::NameError.new("'#{name}' is not allowed as an instance variable name", name)
    end

    name
  end

  # CRuby's rb_check_funcall (vm_eval.c), the shape every implicit-conversion
  # probe uses (Kernel#String's to_str/to_s, rb_to_id's to_str, ...): an
  # overridden respond_to? (or respond_to_missing?) gates the call, the
  # default one is never consulted (vm_respond_to answers "considered
  # responded", so an object whose only answer is method_missing still gets
  # the send). A real method body's raises ride out untouched; only the
  # NoMethodError of a missing-method dispatch is rescued, exactly as
  # check_funcall_missing wraps method_missing in rb_rescue2 - and the raw
  # JavaScript catch must pair it with $pop_exception or $! leaks and a later
  # bare raise re-throws this very object (mspec reports it under a foreign
  # example's name). Answers JavaScript undefined when nothing ran.
  def self.check_funcall(obj, name)
    %x{
      var slot = obj['$' + name],
          rt = obj['$respond_to?'],
          rtm = obj['$respond_to_missing?'];
      // CRuby's vm_respond_to: when neither respond_to? nor respond_to_missing?
      // is redefined it answers "considered responded" without any send, so the
      // call goes out even though respond_to? would say false (an object whose
      // only answer is method_missing - the mspec mock pins).
      var basic = (rt === undefined || rt.$$stub || rt.$$pristine === true) &&
        (rtm === undefined || rtm.$$stub || rtm.$$pristine === true);
      if (!basic && !Opal.truthy(Opal.send(obj, 'respond_to?', [name, true]))) return undefined;
      if (slot !== undefined && !slot.$$stub) return Opal.send(obj, slot, []);
      try {
        // name dispatch: the method_missing stub of the missing name answers
        // the miss (a non-function argument to Opal.send would be a silent no-op)
        return Opal.send(obj, name, []);
      } catch (e) {
        if (e && e.$$is_exception && e.$$class && Opal.is_a(e, Opal.NoMethodError)) {
          // $pop_exception pairs the raise only when this JavaScript catch
          // swallows the error; a re-throw leaves that bookkeeping to the
          // compiled rescue that will handle it (popping before re-throwing
          // leaves the outer handler with an empty $! stack)
          $pop_exception(e);
          return undefined;
        }
        throw e;
      }
    }
  end

  # The class name a conversion message prints. Opal has no Integer/Float
  # class names to print (both are the bridged Number), so those answer their
  # own names by shape.
  def self.class_name_of(obj)
    %x{
      if (obj && obj.$$is_number) return Number.isInteger(obj) ? "Integer" : "Float";
      return String(obj.$$class ? obj.$$class.$to_s() : typeof obj);
    }
  end

  # CRuby's rb_to_id, the name check of the method-name family (Kernel#method,
  # #public_method, #respond_to?, Module#instance_method, ...): a
  # String/Symbol passes, anything answering #to_str through the
  # rb_check_funcall shape is converted (a non-String answer names both
  # classes, an overridden respond_to? veto answers the inspect form, and a
  # nil answer counts as no conversion), and anything else answers
  # "X is not a symbol nor a string".
  def self.method_name!(name)
    return name if `typeof name === 'string' || (name && name.$$is_string)`
    %x{
      // (the runtime-mode slot answers as Opal.$class_name_of, the jsid form)
      var cname = Opal.$class_name_of(name),
          n = Opal.$check_funcall(name, 'to_str');
      if (n !== undefined && n !== nil) {
        if (typeof n === 'string' || (n && n.$$is_string)) return n;
        $raise(Opal.TypeError, "can't convert " + cname + " to String (" +
          cname + "#to_str gives " + Opal.$class_name_of(n) + ")");
      }
      $raise(Opal.TypeError, Opal.$inspect(name) + ' is not a symbol nor a string');
    }
  end

  def self.class_variable_name!(name)
    name = `$coerce_to_or_raise(#{name}, Opal.String, "to_str")`

    if `name.length < 3 || name.slice(0,2) !== '@@'`
      ::Kernel.raise ::NameError.new("`#{name}' is not allowed as a class variable name", name)
    end

    name
  end

  def self.const_name?(const_name)
    %x{
      if (typeof const_name !== 'string') {
        const_name = $coerce_to_or_raise(const_name, Opal.String, "to_str");
      }

      return #{const_name}[0] === #{const_name}[0].toUpperCase()
    }
  end

  def self.const_name!(const_name)
    const_name = `$coerce_to_or_raise(const_name, Opal.String, "to_str")` if defined? ::String

    %x{
      if (!const_name || const_name.length === 0 || const_name[0] != const_name[0].toUpperCase()) {
        #{raise ::NameError, "wrong constant name #{const_name}"}
      }
    }

    const_name
  end

  # @private
  # Mark some methods as pristine in order to apply optimizations when they
  # are still in their original form. This could probably be moved to
  # the `Opal.def()` JS API, but for now it will stay manual.
  #
  # @example
  #
  #   Opal.pristine Array, :allocate, :copy_instance_variables, :initialize_dup
  #
  #   class Array
  #     def dup
  #       %x{
  #         if (
  #           self.$allocate.$$pristine &&
  #           self.$copy_instance_variables.$$pristine &&
  #           self.$initialize_dup.$$pristine
  #         ) return self.slice(0);
  #       }
  #
  #       super
  #     end
  #   end
  #
  # @param owner_class [Class] the class owning the methods
  # @param method_names [Array<Symbol>] the list of methods names to mark
  # @return [nil]
  def self.pristine(owner_class, *method_names)
    %x{
      var method_name, method;
      for (var i = method_names.length - 1; i >= 0; i--) {
        method_name = method_names[i];
        method = owner_class.$$prototype[Opal.jsid(method_name)];

        if (method && !method.$$stub) {
          method.$$pristine = true;
        }
      }
    }
    nil
  end

  `var inspect_stack = []`

  # Performs a safe call to inspect for any value, whether
  # native or Opal-wrapped.
  #
  # @param value [Object]
  # @return [String]
  def self.inspect(value = undefined)
    # We use an `#inspect` name, but when someone calls just
    # `Opal.inspect` we should return "Opal".
    %x{
      if (arguments.length === 0) return 'Opal';

      var pushed = false;
      try {
        if (value === null) {
          // JS null value
          return 'null';
        }
        else if (value === undefined) {
          // JS undefined value
          return 'undefined';
        }
        else if (value.$$class === undefined) {
          // JS object / other value that is not bridged
          return Object.prototype.toString.apply(value);
        }
        else if (typeof value.$inspect !== 'function' || value.$inspect.$$stub) {
          // BasicObject and friends
          return $dstr("#<", value.$$class, ":0x", value.$__id__().$to_s(16), ">");
        }
        else if (inspect_stack.indexOf(value.$__id__()) !== -1) {
          // inspect recursing inside inspect to find out about the
          // same object
          return $dstr("#<", value.$$class, ":0x", value.$__id__().$to_s(16), ">");
        }
        else {
          // anything supporting Opal
          inspect_stack.push(value.$__id__());
          pushed = true;
          return value.$inspect();
        }
      } catch ($err) {
        if ($rescue($err, [Opal.Exception])) {
          try {
            return $dstr("#<", value.$$class, ":0x", value.$__id__().$to_s(16), ">");
          } finally { $pop_exception($err); }
        } else {
          throw $err;
        }
      } finally {
        if (pushed) inspect_stack.pop();
      }
    }
  end
end
