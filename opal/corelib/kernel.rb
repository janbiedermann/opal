# helpers: truthy, coerce_to, coerce_to_or_nil, coerce_to_or_raise, respond_to, Opal, deny_frozen_access, freeze, freeze_props, jsid, each_ivar, slice, platform, gvars, send, pop_exception
# use_strict: true
# backtick_javascript: true

module ::Kernel
  %x{
    // CRuby's Kernel functions are private instance methods AND public
    // singletons on the Kernel module (the Kernel.sleep / Kernel.raise form).
    // This helper does both; the mark applies even when Opal lacks the method
    // (CRuby's lists name it anyway), the singleton only when the slot
    // exists. Files that define or replace one later (corelib/binding.rb,
    // corelib/file_test.rb, corelib/unsupported.rb, stdlib/pathname.rb,
    // stdlib/pp.rb, stdlib/opal-parser.rb) call it at their end so the
    // pin and mark stay in step. The singleton FORWARDS to the instance
    // slot at call time: stdlib/await.rb replaces Kernel#exit with its
    // async version long after this file boots, and a snapshotted body
    // would hand the CLI's trailing ::Kernel.exit (cli/program.mjs's
    // buildStr("::Kernel.exit", "(exit)")) the old sync walk - which
    // block.call-s without joining and $platform.exit(1)s mid-run.
    Opal.kernel_function = function (name, vis) {
      var id = '$' + name;
      // the pin survives later corelib re-definitions (Opal.defn re-applies
      // it after its reset; corelib/complex/base.rb and corelib/rational/
      // base.rb re-open Kernel AFTER this file's list runs, for instance)
      if (!Object.hasOwn(Opal.Kernel, '$$pin_names')) Opal.Kernel.$$pin_names = {};
      Opal.Kernel.$$pin_names[id] = vis || 'private';
      Opal.mark_private(Opal.Kernel, id);
      var body = Object.hasOwn(Opal.Kernel.$$prototype, id) ? Opal.Kernel.$$prototype[id] : undefined;
      if (body !== undefined && !body.$$stub) {
        var fwd = function () {
          var fn = Opal.Kernel.$$prototype[id];
          // Opal hands blocks to a &block def through the slot's $$p
          // property, so a forwarder must carry it over to the body.
          if (fwd.$$p !== undefined) { fn.$$p = fwd.$$p; fwd.$$p = undefined; }
          return fn.apply(this, arguments);
        };
        if (body.$$parameters) fwd.$$parameters = body.$$parameters;
        if (body.$$arity != null) fwd.$$arity = body.$$arity;
        if (body.$$original_name !== undefined) fwd.$$original_name = body.$$original_name;
        if (body.$$source_name !== undefined) fwd.$$source_name = body.$$source_name;
        Opal.defs(Opal.Kernel, id, fwd);
        if (body.$$alias_of) {
          // mirror the instance alias chain on the singletons, so
          // resolve_method_body unwraps both to one object (the alias
          // specs compare Kernel.method(:fail) with Kernel.method(:raise)).
          var proto = Opal.Kernel.$$prototype, target = body.$$alias_of, oldid = null;
          var pnames = Object.getOwnPropertyNames(proto);
          for (var k = 0; k < pnames.length; k++) if (proto[pnames[k]] === target) { oldid = pnames[k]; break; }
          if (oldid) Object.defineProperty(fwd, '$$alias_of', {
            configurable: true,
            get: function () { return Opal.Kernel[oldid]; }
          });
        }
      }
      return Opal.nil;
    };
  }

  # Opal specific convenience method to be aliased to, to save some code, e.g:
  #   alias fancy_method __not_implemented__
  def __not_implemented__(*args)
    raise ::NotImplementedError
  end

  if `$platform.process_spawn`
    def `(cmdline)
      # Returns the $stdout output from running command in a subshell; sets global variable $? to the process status.
      cmdline = `$coerce_to_or_raise(#{cmdline}, Opal.String, "to_str")`
      out = `$platform.process_spawn(cmdline.toString(), [], { shell: true, stdio: 'pipe', wait: true })`

      status = `out.status > 128 ? out.status - 128 : out.status`
      pid = `out.pid == null ? nil : out.pid`
      `Opal.gvar_set_child_status(#{::Process::Status.new(`{ status: status, flags: 4 }`, pid)})`

      if `out.status == 126 || out.status == 127` ||
         (`$platform.windows` && `out.stderr.includes("is not recognized as an internal or external command")`)
        # Windows sadly returns only status code 1 if the command does not exist, so we need to check stderr
        raise ::Errno::ENOENT, cmdline
      end

      $stderr.write(`out.stderr`) if `out.stderr`
      if `out.stdout_raw`
        # Bytes the default external encoding cannot read: keep them as
        # they came (one character per byte) and only label the string,
        # with binary_encoding staying BINARY so .b/.bytes answer the
        # stream's bytes - as io/buffer.rb's decode_buffer does for IO.
        %x{
          var bin = #{::Encoding::BINARY}, s = new String(out.stdout);
          s.binary_encoding = bin;
          Opal.set_encoding(s, bin);
          Opal.set_encoding(s, #{::Encoding.default_external});
        }
        `s`
      else
        `Opal.str(out.stdout, #{::Encoding.default_external})`
      end
    end
  else
    alias :` __not_implemented__
  end

  # No =~ here: CRuby 3.0+ removed Object#=~ - a bare object answering
  # `x =~ y` gets a NoMethodError for '=~' (NilClass owns its own =~).
  def !~(obj)
    !(self =~ obj)
  end

  def ===(other)
    # CRuby's case equality is rb_obj_equal: the identity test first, then the
    # #== dispatch - it never sends #object_id or #equal? to the receiver.
    `self === other || $send(self, "==", [other])`
  end

  def <=>(other)
    %x{
      // set guard for infinite recursion
      self.$$comparable = true;

      var x = #{self == other};

      if (x && x !== nil) {
        return 0;
      }

      return nil;
    }
  end

  def Array(object)
    # Returns an array converted from object.
    %x{
      var coerced;

      if (object === nil) {
        return [];
      }

      if (object.$$is_array) {
        return object;
      }

      coerced = $coerce_to_or_nil(object, Opal.Array, "to_ary");
      if (coerced !== nil) { return coerced; }

      coerced = $coerce_to_or_nil(object, Opal.Array, "to_a");
      if (coerced !== nil) { return coerced; }

      return [object];
    }
  end

  # Complex - is in corelib/complex/base.rb

  def Float(value, exception: true)
    # Returns value converted to a float.
    %x{
      var str;

      // CRuby validates the keyword strictly: only true/false pass (nil
      // gets the expected-true-or-false ArgumentError here, unlike the
      // spawn options), anything else too. The message composes in plain
      // JS: this file's x-strings bind no $raise/$inspect helpers, and a
      // Ruby-level interpolation of a JS-side value hits the .$name parse
      // trap. #to_s on the value stands in for inspect (the spec matches
      // the message by /expected true or false/).
      if (!(exception === true || exception === false)) {
        var exc_lbl = (exception === nil || exception === undefined) ? 'nil' : String(exception.$to_s ? exception.$to_s() : exception);
        Opal.$raise(Opal.ArgumentError, "expected true or false as exception: " + exc_lbl);
      }

      if (value === nil) {
        if (exception !== false) {
          #{::Kernel.raise ::TypeError, "can't convert nil into Float"}
        } else {
          return nil;
        }
      }

      if (value.$$is_string) {
        str = value.toString();

        str = str.replace(/(\d)_(?=\d)/g, '$1');

        // Hexadecimal floats: 0xHEX[.HEX][pEXP], the fraction a CRuby 3.4+
        // form, the p binary exponent with a DECIMAL exponent (Infinity/0 on
        // overflow/underflow, both from Math.pow). A p with no exponent
        // digits ("0x1p") and a bare 0xp ("0xp1") simply miss the match.
        var hx = str.match(/^\s*([-+]?)0[xX]([0-9a-fA-F]+)?(?:\.([0-9a-fA-F]*))?([pP]([-+]?[0-9]+))?\s*$/);
        if (hx && (hx[2] !== undefined || (hx[3] !== undefined && hx[3].length > 0))) {
          var v = (hx[2] !== undefined ? parseInt(hx[2], 16) : 0) +
              (hx[3] && hx[3].length ? parseInt(hx[3], 16) / Math.pow(16, hx[3].length) : 0);
          if (hx[5] !== undefined) v = v * Math.pow(2, parseInt(hx[5], 10));
          return hx[1] === '-' ? -v : v;
        }

        // CRuby 3.4+ also accepts the trailing-dot form ("10.", "10.e5"),
        // but still no bare "." and no "10..0"
        if (!/^\s*[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?\s*$/.test(str)) {
          if (exception !== false) {
            #{::Kernel.raise ::ArgumentError, "invalid value for Float(): \"#{value}\""}
          } else {
            return nil;
          }
        }

        return parseFloat(str);
      }

      if (exception !== false) {
        return $coerce_to_or_raise(value, #{::Float}, "to_f");
      } else {
        return $coerce_to(value, #{::Float}, 'to_f');
      }
    }
  end

  def Hash(arg)
    # Returns a hash converted from object.
    return {} if arg.nil? || arg == []
    return arg if ::Hash === arg
    `$coerce_to_or_raise(arg, Opal.Hash, "to_hash")`
  end

  def Integer(value, base = undefined, exception: true)
    # Returns an integer converted from object.
    %x{
      var i, str, base_digits;

      if (#{exception} !== true && #{exception} !== false) {
        #{::Kernel.raise ::ArgumentError, "expected true or false as exception: #{exception.inspect}"}
      }

      if (!value.$$is_string) {
        if (base !== undefined) {
          // an explicit base needs a String or a to_str: CRuby skips the
          // to_int/to_i path entirely there
          if (!#{value.respond_to?(:to_str)}) {
            if (exception) {
              #{::Kernel.raise ::ArgumentError, 'base specified for non string value'}
            } else {
              return nil;
            }
          }
        } else {
          if (value === nil) {
            if (exception) {
              #{::Kernel.raise ::TypeError, "can't convert nil into Integer"}
            } else {
              return nil;
            }
          }
          if (value.$$is_number) {
            if (value === Infinity || value === -Infinity || isNaN(value)) {
              if (exception) {
                #{::Kernel.raise ::FloatDomainError, value}
              } else {
                return nil;
              }
            }
            return Math.floor(value);
          }
          // CRuby's order is to_int, then to_str, then to_i, and the
          // "(Klass#to_i gives X)" parenthetical only appears when that
          // conversion was actually attempted
          if (#{value.respond_to?(:to_int)}) {
            i = #{value.to_int};
            if (Opal.is_a(i, #{::Integer})) {
              return i;
            }
          }
          if (!#{value.respond_to?(:to_str)}) {
            if (#{value.respond_to?(:to_i)}) {
              i = #{value.to_i};
              if (Opal.is_a(i, #{::Integer})) {
                return i;
              }
              if (exception) {
                var bad = (i === nil || i === undefined) ? 'nil' : String(i.$$class);
                #{::Kernel.raise ::TypeError, "can't convert #{value.class} into Integer (#{value.class}#to_i gives #{`bad`})"}
              } else {
                return nil;
              }
            }
            if (exception) {
              #{::Kernel.raise ::TypeError, "can't convert #{value.class} into Integer"}
            } else {
              return nil;
            }
          }
        }
        // a to_str object goes through the string path below
        str = #{value.to_str};
        if (!str.$$is_string) {
          if (exception) {
            #{::Kernel.raise ::TypeError, "can't convert #{value.class} to String (#{value.class}#to_str gives #{`str`.class})"}
          } else {
            return nil;
          }
        }
        value = str;
      }

      if (base === undefined) {
        base = 0;
      } else {
        base = $coerce_to(base, #{::Integer}, 'to_int');
        if (base === 1 || base < 0 || base > 36) {
          if (exception) {
            #{::Kernel.raise ::ArgumentError, "invalid radix #{base}"}
          } else {
            return nil;
          }
        }
      }

      // CRuby's "0" (with any surrounding whitespace or sign) answers 0;
      // the octal-flag rewrite below would strip the lone digit and leave
      // an unparseable string
      if (/^\s*[+-]?0\s*$/.test(value)) {
        return 0;
      }

      str = value.toLowerCase();

      str = str.replace(/(\d)_(?=\d)/g, '$1');

      str = str.replace(/^(\s*[+-]?)(0[bodx]?)/, function (_, head, flag) {
        switch (flag) {
        case '0b':
          if (base === 0 || base === 2) {
            base = 2;
            return head;
          }
          // no-break
        case '0':
        case '0o':
          if (base === 0 || base === 8) {
            base = 8;
            return head;
          }
          // no-break
        case '0d':
          if (base === 0 || base === 10) {
            base = 10;
            return head;
          }
          // no-break
        case '0x':
          if (base === 0 || base === 16) {
            base = 16;
            return head;
          }
          // no-break
        }
        if (exception) {
          #{::Kernel.raise ::ArgumentError, "invalid value for Integer(): \"#{value}\""}
        } else {
          return nil;
        }
      });

      base = (base === 0 ? 10 : base);

      base_digits = '0-' + (base <= 10 ? base - 1 : '9a-' + String.fromCharCode(97 + (base - 11)));

      if (!(new RegExp('^\\s*[+-]?[' + base_digits + ']+\\s*$')).test(str)) {
        if (exception) {
          #{::Kernel.raise ::ArgumentError, "invalid value for Integer(): \"#{value}\""}
        } else {
          return nil;
        }
      }

      i = parseInt(str, base);

      if (isNaN(i)) {
        if (exception) {
          #{::Kernel.raise ::ArgumentError, "invalid value for Integer(): \"#{value}\""}
        } else {
          return nil;
        }
      }

      return i;
    }
  end

  # JSON - is in stdlib/json.rb

  # Pathname - is in stdlib/pathname.rb

  # Rational - is in corelib/rational/base.rb

  def String(str)
    %x{
      // CRuby 4's Kernel#String (rb_String, object.c) over rb_check_funcall:
      // a String (subclass included) answers as-is with NO send; else
      // #to_str (rb_check_string_type) then #to_s (rb_convert_type_with_id),
      // each through Opal.$check_funcall (the respond_to? gate, and only the
      // NoMethodError of a missing-method dispatch rescued). A String answer
      // is taken; a non-String non-nil #to_str answer raises the mismatch
      // form and falls to #to_s; a non-String #to_s answer (nil included,
      // which names NilClass) raises it outright; no conversion at all raises
      // "can't convert X into String" (to_s is past the IMPLICIT_CONVERSIONS
      // index, so NOT the implicit wording).
      if (typeof str === 'string' || str.$$is_string) return str;
      var cname = Opal.$class_name_of(str);
      function mismatch (method, r) {
        Opal.$raise(Opal.TypeError, "can't convert " + cname + " to String (" + cname + "#" + method +
          " gives " + Opal.$class_name_of(r) + ")");
      }
      var r = Opal.$check_funcall(str, 'to_str');
      if (r !== undefined) {
        if (typeof r === 'string' || r.$$is_string) return r;
        if (r !== nil) mismatch('to_str', r);
      }
      r = Opal.$check_funcall(str, 'to_s');
      if (r !== undefined) {
        if (typeof r === 'string' || r.$$is_string) return r;
        mismatch('to_s', r);
      }
      Opal.$raise(Opal.TypeError, "can't convert " + cname + " into String");
    }
  end

  # URI - is not implemented yet

  def abort(msg = nil)
    # Terminates execution immediately, effectively by calling Kernel.exit(false).
    ::Process.abort(msg)
  end

  def at_exit(&block)
    # Converts block to a Proc object (and therefore binds it at the point of call)
    # and registers it for execution when the program exits.
    # If multiple handlers are registered,
    # they are executed in reverse order of registration.
    raise(::ArgumentError, 'called without a block') unless block_given?
    $__at_exit__ ||= []
    $__at_exit__ << block
    block
  end

  # autoload - early stage is in corelib/main.rb and normal stage is in corelib/module.rb

  # autoload? - is in corelib/module.rb

  # binding - is in corelib/binding.rb

  # block_given? - the compiler special-forms every plain and self-form
  # call (nodes/call_specials.mjs reads the enclosing frame's block slot at
  # compile time); this slot only exists for the Kernel.block_given?
  # singleton pin, send(:block_given?) and the visibility listings, so it
  # answers whether its OWN call carried a block. The kernel_fun pin marks
  # it private and copies it to the Kernel singleton.

  def block_given?(&block)
    block != nil
  end

  # CRuby's eval.c aliases iterator? to the same C body (the Method ==
  # pair holds), and the kernel_fun pin lists it too.
  alias iterator? block_given?

  # callcc - is obsolete and we don't have a 'continuation' module

  # CRuby defines the frame reflections as real (private) methods too: they
  # answer the running method name for the shapes that bypass the compiler
  # special (send "__callee__", eval of a receiver-qualified call). The
  # frame slot is stamped by reflective defs and the define_method wrapper;
  # these readers deliberately do not stamp it themselves.
  def __callee__
    `Opal.current_method === undefined ? nil : Opal.current_method`
  end

  def __method__
    `Opal.current_method === undefined ? nil : Opal.current_method`
  end

  # CRuby has a real __dir__ method as well: the compiler expands a bare call
  # site (the special form), while the shapes that reach this body
  # (Kernel.__dir__, send) read the calling frame's file and take its real
  # directory. An eval frame ("(eval)" or "(eval at FILE:LINE)") has no file
  # and answers nil, as CRuby does.
  def __dir__
    frame = caller(1, 1)
    return nil if frame.nil? || frame.empty?
    ::Opal.dir_of_file(frame[0].sub(/:(-?\d+)(:in .*)?\z/, ''))
  end

  def caller(start = 1, length = nil)
    # Returns the current execution stack—an array containing strings in the form file:line or file:line: in `method'.
    %x{
      var stack, frames, s, len, en, rg;

      // the capture point: mark the probe error live, Exception#backtrace
      // answers nil for never-raised errors now
      var err = new Error();
      err.$$bt_live = true;
      // CRuby's C caller is absent from its visible list; Opal's JS def is
      // not, and splat calls add send-helper frames on top of it. V8 lists
      // the innermost frames first: drop everything up to and including the
      // frame labelled `caller` (the def's body, or Opal's send helper for
      // it, which carries the same label), so what remains starts at the
      // frame that called caller - CRuby's caller(0) entry point
      var raw = String(err.stack).split("\n");
      for (var ri = 1; ri < raw.length; ri++) {
        if (raw[ri].match(/(?:in [`']|at\s+|^\s*)\$?caller(?=[`'@\s(]|$)/)) {
          err.stack = raw[0] + "\n" + raw.slice(ri + 1).join("\n");
          break;
        }
      }
      stack = err.$backtrace();
      // correct_backtrace has already dropped the runtime machinery, the
      // Kernel#raise/fail defs and this method's own frame: the list is
      // CRuby's visible list, and start/length count over it (caller(0)
      // answers the frame that called caller, as CRuby's caller(0) does)
      frames = stack;

      if (start.$$is_range) {
        // CRuby's Range form resolves the endpoints against the available
        // list, like Array#[begin..end]; begin nil is 0, end nil runs to
        // the end; a start past the end answers nil (checked below)
        rg = start;
        s = rg.begin === nil ? 0 : $coerce_to_or_raise(rg.begin, Opal.Integer, 'to_int', []);
        if (s < 0) { s += frames.length; if (s < 0) s = 0; }
        if (rg.end === nil) {
          len = -1;
        } else {
          en = $coerce_to_or_raise(rg.end, Opal.Integer, 'to_int', []);
          if (en < 0) en += frames.length;
          len = en - s + (rg['$exclude_end?']() ? 0 : 1);
          if (len < 0) len = 0;
        }
      } else {
        s = $coerce_to_or_raise(start, Opal.Integer, 'to_int', []);
        if (s < 0) {
          #{::Kernel.raise ::ArgumentError, "negative level (#{`s`})"}
        }
        if (length === nil || length === undefined) {
          len = -1;
        } else {
          len = $coerce_to_or_raise(length, Opal.Integer, 'to_int', []);
          if (len < 0) {
            #{::Kernel.raise ::ArgumentError, "negative size (#{`len`})"}
          }
        }
      }

      // omitting exactly what is available answers [], more than that nil
      // (CRuby's rb_get_backtrace_args through rb_range_beg_len)
      if (s > frames.length) return nil;
      return frames.slice(s, len < 0 ? undefined : s + len);
    }
  end

  def caller_locations(*args)
    # Returns the current execution stack—an array containing backtrace location objects.
    # nil for a start past the end, as CRuby does; nil.map would die
    caller(*args)&.map do |loc|
      ::Thread::Backtrace::Location.new(loc)
    end
  end

  def catch(tag = nil)
    # catch executes its block. If throw is not called, the block executes normally
    # and catch returns the value of the last expression evaluated.
    # If throw(tag2, val) is called, Ruby searches up its stack for a catch block
    # whose tag has the same object_id as tag2. When found, the block stops
    # executing and returns val (or nil if no second argument was given to throw).
    #
    # CRuby's throw is a control-flow jump rather than an exception: no rescue
    # clause sees it (see Kernel#throw and Opal.rescue) and a *raised*
    # UncaughtThrowError is never taken by catch, so this handler cannot be a
    # Ruby-level rescue clause - it is a raw JS catch that takes only the
    # flagged jump for its own tag. The tag stack is what Kernel#throw reads
    # to know whether a matching catch is active; every frame pops its own tag
    # in the finally, so an unwinding jump leaves the stack right behind it.
    tag ||= ::Object.new
    %x{
      var tags = Opal.catch_tags || (Opal.catch_tags = []);
      var catch_tag = #{tag};
      tags.push(catch_tag);
      try {
        return #{yield(tag)};
      } catch (e) {
        if (e != null && e.$$throw_flow && (catch_tag === e.tag || catch_tag['$=='](e.tag))) {
          $pop_exception(e);
          return e.$value();
        }
        throw e;
      } finally {
        tags.pop();
      }
    }
  end

  # chomp - not supported

  # chop - not supported

  def class
    # Returns the class of obj.
    `self.$$class`
  end

  def clone(freeze: nil)
    # Produces a shallow copy of obj—the instance variables of obj are copied, but not the objects they reference.
    unless freeze.nil? || freeze == true || freeze == false
      raise ArgumentError, "unexpected value for freeze: #{::Opal.class_name_of(freeze)}"
    end

    # CRuby's dup/clone allocate through the C-level allocator: a
    # user-level `def self.allocate` on the class is never consulted, so
    # neither may these (the internal factory of the class only).
    copy = ::Opal.internal_copy_allocate(self)

    copy.copy_instance_variables(self)
    copy.copy_singleton_methods(self)
    copy.initialize_clone(self, freeze: freeze)

    if freeze == true || (freeze.nil? && frozen?)
      copy.freeze
    end

    copy
  end

  def define_singleton_method(name, method = undefined, &block)
    # Defines a public singleton method in the receiver.
    singleton_class.define_method(name, method, &block)
  end

  # eval - is in corelib/unsupported.rb

  def exec(*argv)
    # Replaces the current process by doing one of the following:
    #   Passing string command_line to the shell.
    #   Invoking the executable at exe_path.
    ::Process.exec(*argv)
  end

  def exit(status = true)
    # Initiates termination of the Ruby script by raising SystemExit; the exception may be caught.
    # Returns exit status status to the underlying operating system.
    ::Process.exit(status)
  end

  def exit!(status = false)
    # Exits the process immediately; no exit handlers are called.
    # Returns exit status status to the underlying operating system.
    ::Process.exit!(status)
  end

  # fail - aliased to raise below

  def fork(&block)
    # Creates a child process.
    ::Process.fork(&block)
  end

  # format - is in corelib/kernel/format.rb

  def frozen?
    # Returns the freeze status of obj.
    %x{
      switch (typeof(self)) {
      case "string":
      case "symbol":
      case "number":
      case "boolean":
        return true;
      case "object":
      case "function":
        return (self.$$frozen || false);
      default:
        return false;
      }
    }
  end

  # gem - not supported yet

  def gets(*args)
    # Returns (and assigns to $_) the next line from the list of files in ARGV (or $*), or from standard input.
    ::ARGF.gets(*args)
  end

  def global_variables
    # Returns an array of the names of global variables - CRuby names them
    # with the leading $ (Opal's gvars table keeps it off the keys).
    `Object.keys(Opal.gvars).map(function (name) { return '$' + name; })`
  end

  # gsub - not supported

  # iterator? - deprecated, not supported

  # j - in stdlib/json.rb

  # jj - in stdlib/json.rb; not

  def lambda(&block)
    # Equivalent to Proc.new, except the resulting Proc objects check the
    # number of parameters passed when called. A bare lambda (no block at
    # all) is CRuby's ArgumentError, not a TypeError on the nil slot; the
    # lambda(&obj) conversion shape is answered by the compiler's special
    # form (Opal.lambda_amp), the only place that can tell a &-conversion
    # from a literal block.
    unless block
      ::Kernel.raise ::ArgumentError, 'tried to create Proc object without a block'
    end
    `Opal.lambda(block)`
  end

  def load(file)
    # Loads and executes the Ruby program in the file filename.
    file = `$coerce_to_or_raise(#{file}, Opal.String, "to_str")`
    `Opal.load(#{file})`
  end

  # local_variables - handled by the compiler

  def loop
    # Repeatedly executes the block.
    return enum_for(:loop) { ::Float::INFINITY } unless block_given?

    while true
      begin
        yield
      rescue ::StopIteration => e
        return e.result
      end
    end

    self
  end

  def open(obj, *args, &block)
    # Creates an IO object connected to the given file.
    if obj.respond_to?(:to_open)
      obj = obj.to_open(*args)
      return yield obj if block_given?
      obj
    elsif obj.is_a?(Numeric)
      raise TypeError
    else
      # CRuby's rb_f_open counts POSITIONAL arguments before dispatching
      # File.new: rb_io_s_open passes them through rb_class_new_instance_kw,
      # so the keyword-FORM hash leaves the count while a positional one
      # stays in it (the arity message counts the path, hence 1..3).
      pos = args.length
      pos -= 1 if `pos > 0 && args[pos - 1] != null && args[pos - 1].$$is_hash && args[pos - 1].$$is_kwargs`
      if `pos + 1 > 3`
        raise ArgumentError, "wrong number of arguments (given #{pos + 1}, expected 1..3)"
      end
      ::File.open(obj, *args, &block)
    end
  end

  def pp(*objs)
    # CRuby's Kernel#pp lazy-requires 'pp', and pp.rb then replaces this
    # definition with the real pretty-printer. The require runs through
    # Opal.require in an x-string: a Ruby-level `require` (even with a
    # computed name) would either pull the pretty printer into every
    # build or print a "Cannot handle dynamic require" warning.
    %x{ Opal.require('pp'); }
    pp(*objs)
  end

  def p(*args)
    # For each object obj, executes: $stdout.write(obj.inspect, "\n")
    # (CRuby's rb_p_write: the write goes to $stdout's #write - one send
    # with both strings, two sends when write takes exactly one argument;
    # 'puts' is never dispatched, so a $stdout object's own #puts is not
    # consulted either.)
    %x{
      var out = $gvars.stdout;
      var w = out['$write'];
      var arity = w && w.$$arity !== undefined ? w.$$arity : (w ? w.length : 0);
      for (let i = 0; i < args.length; i++) {
        var inspected = args[i].$inspect();
        if (typeof w === 'function' && !w.$$stub && arity === 1) {
          out.$write(inspected);
          out.$write('\n');
        } else {
          out.$write(inspected, '\n');
        }
      }
      // (CRuby's rb_p flushes when the answer went to a File-typed stdout -
      // that is what makes $stdout = f; p x readable before the close)
      if (out['$is_a?'](Opal.File)) out.$flush();
      return args.length > 1 ? args : (args[0] ?? nil);
    }
  end

  # pp - is in stdlib/pp.rb

  # pretty_inspect - is in stdlib/pp.rb

  # The Kernel#print/puts/putc family re-emits through the $stdout gvar.
  # CRuby's rb_f_puts/rb_f_putc split on identity: when the receiver *is*
  # $stdout (the case a plain send would bounce back into this method),
  # IO's own implementation runs on the object - it drives #write, so it
  # works on an IO or on any object answering #write. Kernel#print
  # (rb_f_print) never dispatches at all: the IO print algorithm always
  # runs on $stdout, sending it #write.

  def print(*strs)
    # Equivalent to $stdout.print(*objects)
    `return Opal.IO.$$prototype['$print'].apply($gvars.stdout, strs)`
  end

  # printf - is in corelib/kernel/format.rb

  def proc(&block)
    # Equivalent to Proc.new.
    unless block
      ::Kernel.raise ::ArgumentError, 'tried to create Proc object without a block'
    end

    # CRuby answers the very Proc when the block came from one
    # (proc(&a_lambda) keeps the lambda? flag; a wrapped literal block is
    # proc-style already), so only the captured-block slot gets cleared.
    `block.$$p = nil`
    block
  end

  def putc(object)
    # Equivalent to: $stdout.putc(int) - the rb_f_putc identity split above.
    if `this === $gvars.stdout`
      `Opal.IO.$$prototype['$putc'].call(this, object)`
    else
      $stdout.putc(object)
    end
  end

  def puts(*strs)
    # Equivalent to $stdout.puts(objects) - the rb_f_puts identity split
    # above: an object with an own #puts wins the forward, a bare writer
    # reaches this method again with itself as $stdout and takes IO's puts.
    if `this === $gvars.stdout`
      `Opal.IO.$$prototype['$puts'].apply(this, strs)`
    else
      $stdout.puts(*strs)
    end
  end

  # CRuby's raise.c pieces that Kernel#raise below needs as JS helpers; a
  # statement x-string in the class body splices JS shared by every x-string
  # of this file.
  %x{
    // a distinct object telling "cause: nil was given" from "no cause key"
    Opal.$$cause_absent = {};

    // V8 stack captured at the Kernel#raise call site, for re-raising an
    // exception whose backtrace was cleared (CRuby fills nil backtraces
    // afresh at each raise). The boundary function hides itself, and the
    // $raise frame is dropped by name so the trace starts at the caller.
    function _opal_raise_stack_() {
      var err = {};
      Error.captureStackTrace(err, _opal_raise_stack_);
      var lines = [], stack = String(err.stack).split('\n');
      for (var i = 0; i < stack.length; i++) {
        if (stack[i].indexOf('_opal_raise_') === -1 && stack[i].indexOf('$raise') === -1) {
          lines.push(stack[i]);
        }
      }
      return lines.join('\n');
    }

    // raise.c's check_loop: walking the given cause chain up to its end;
    // circular when it reaches the raised exception (or loops forever).
    // The temporary marks are the cycle detector for chains that loop
    // without reaching exc. Only the explicit cause: kwarg is checked,
    // and checked before the cause is attached, as CRuby does.
    function _opal_raise_circular_(start, exc) {
      var c = start, marked = [], circular = false;
      while (c !== nil && c !== undefined && c.$$is_exception) {
        if (c === exc || c.$$circular_check) {
          circular = true;
          break;
        }
        c.$$circular_check = true;
        marked.push(c);
        c = c.cause;
      }
      for (var i = 0; i < marked.length; i++) delete marked[i].$$circular_check;
      return circular;
    }
  }

  def raise(*args)
    # Raises an exception
    %x{
      // CRuby's extract_raise_options runs rb_scan_args("*:"), which in 3.x+
      // only captures a trailing Hash written in KEYWORD form (the $$is_kwargs
      // mark the call site stamps). So `raise("message", cause: e)` sets the
      // cause and answers the RuntimeError, while the positional literal
      // `raise("message", {cause: e})` stays an argument: make_exception then
      // misses #exception on the String and answers "exception class/object
      // expected". Only a flagged hash is pulled out here, which also keeps
      // `raise(data_error, {data: 42})` a positional message hash for
      // #initialize.
      var cause = Opal.$$cause_absent, last = args.length > 0 ? args[args.length - 1] : null;
      if (last != null && last.$$is_hash && last.$$is_kwargs && !last.$$is_exception) {
        var got = Opal.hash_get(last, 'cause');
        if (got !== undefined) {
          cause = got;
          last['delete']('cause');
          if (last.size === 0) args.pop();
        }
      }
      if (args.length === 0 && cause !== Opal.$$cause_absent) {
        Opal.raise(Opal.ArgumentError, 'only cause is given with no arguments');
      }

      var exception;
      if (args.length > 3) {
        // after the :cause extraction, as CRuby's extract_raise_options
        // trims the keyword hash before rb_error_arity
        Opal.raise(Opal.ArgumentError, 'wrong number of arguments (given ' + args.length + ', expected 0..3)');
      }
      if (args.length === 0) {
        // bare raise: re-throw $!, or an empty RuntimeError outside a rescue.
        // The re-raise throws as-is (CRuby's raise_raise): no cause attach,
        // no $! push either. Opal's compiled rescue pops one stack entry per
        // catch, paired with Kernel#raise's push below; a re-raise that also
        // pushed would leave that entry to keep a stale $! alive forever
        exception = $gvars['!'];
        // outside a rescue $! can be JS undefined as well as Opal nil (the
        // exception stack popping empty); CRuby starts a fresh RuntimeError
        // for a bare raise that has nothing to re-throw
        if (exception != null && exception !== nil) throw exception;
        exception = Opal.RuntimeError.$new('');
      } else {
        var first = args[0];
        if (args.length === 1 && first !== nil) {
          // make_exception's single-argument message form
          var mesg = $coerce_to_or_nil(first, Opal.String, 'to_str');
          if (mesg !== nil && mesg !== undefined) exception = Opal.RuntimeError.$new(mesg);
        }
        if (exception === undefined) {
          // the #exception protocol (make_exception): the object's public
          // #exception is called with the remaining arguments, and its
          // result must be an Exception. Exception classes and instances
          // are here too, through self.exception(*args). Opal compiles
          // without arity checks, so the arity answer is made by hand.
          if (!$respond_to(first, '$exception')) {
            Opal.raise(Opal.TypeError, 'exception class/object expected');
          }
          var rest = args.slice(1), arity;
          try { arity = first.$method('exception').$arity(); } catch ($err) { $pop_exception($err); }
          if (typeof arity === 'number' && arity >= 0 && arity !== rest.length) {
            Opal.raise(Opal.ArgumentError,
              'wrong number of arguments (given ' + rest.length + ', expected ' + arity + ')');
          }
          // Opal.send/jsid wants the bare name: '$exception' would be
          // jsid'd to '$$exception' and fall through to method_missing
          exception = $send(first, 'exception', rest);
          if (exception === nil || exception === undefined || !exception.$$is_exception) {
            Opal.raise(Opal.TypeError, 'exception object expected');
          }
        }
      }

      // cause bookkeeping (raise.c's exc_setup_message/exc_setup_cause):
      // attach at RAISE, not at construction. An explicit `cause: nil`
      // never attaches and never overwrites (CRuby's exc_setup_cause skips
      // a nil cause entirely, so `raise e2, cause: nil` keeps e2's own
      // cause); a cause equal to the exception sets nil. The circular walk
      // runs before the attach (CRuby's order never forms a cyclic chain).
      // The implicit $! attach: only with a non-nil $!, and never onto the
      // exception itself (re-raising $! keeps its own cause); a nil $!
      // leaves an existing cause in place, so nothing is ever stamped nil
      if (cause !== Opal.$$cause_absent) {
        if (cause !== nil && !cause.$$is_exception) {
          Opal.raise(Opal.TypeError, 'exception object expected');
        }
        // a cause equal to the exception answers nil, as CRuby's self-guard
        if (cause === exception) {
          exception.cause = nil;
        } else if (cause !== nil) {
          if (_opal_raise_circular_(cause, exception)) {
            Opal.raise(Opal.ArgumentError, 'circular causes');
          }
          exception.cause = cause;
        }
      } else {
        // the implicit $! attach: only when the exception carries no cause
        // yet (never overwrites), never nil, never the exception itself,
        // and an attach that would form a cycle is silently skipped - only
        // an explicit cause: kwarg answers 'circular causes'
        var implicit_cause = $gvars['!'];
        if (!exception.hasOwnProperty('cause') && implicit_cause !== nil &&
            implicit_cause !== exception && !_opal_raise_circular_(implicit_cause, exception)) {
          exception.cause = implicit_cause;
        }
      }

      var bt = args.length > 2 ? args[2] : undefined;
      // the raise marker: from here on Exception#backtrace answers the
      // stack (CRuby's exceptions carry nil until raised)
      exception.$$bt_live = true;
      if (bt !== undefined && bt !== nil) {
        exception.$set_backtrace(bt);
      }
      else if (exception.backtrace === nil || exception.backtrace === null) {
        // CRuby fills a cleared backtrace afresh at each raise; only the
        // backtrace slot that set_backtrace(nil) cleared marks "cleared"
        // (Opal nil is truthy in JS, and reading the .stack accessor here
        // would format the whole V8 trace, source-map-support and all, on
        // every raise - which crashes when a loaded opal-parser embedded
        // a source-map footer in the program text)
        exception.stack = _opal_raise_stack_();
        exception.backtrace = undefined;
        // the Locations slot refills from the fresh trace too; delete keeps
        // it out of Marshal's ivar view until it is read (see #set_backtrace)
        delete exception.backtrace_locations;
        exception.$$bt_locs_set = false;
      }

      if ($gvars['!'] !== nil) {
        Opal.exceptions.push($gvars['!']);
      }

      $gvars['!'] = exception;

      throw exception;
    }
  end

  alias fail raise

  def rand(max = undefined)
    # If called without an argument, or if max.to_i.abs == 0,
    # rand returns a pseudo-random floating point number between 0.0 and 1.0, including 0.0 and excluding 1.0.
    # When max.abs is greater than or equal to 1,
    # rand returns a pseudo-random integer greater than or equal to 0 and less than max.to_i.abs.
    %x{
      if (max === undefined) {
        return #{::Random::DEFAULT.rand};
      }

      if (max.$$is_number) {
        if (max < 0) {
          max = Math.abs(max);
        }

        if (max % 1 !== 0) {
          max = max.$to_i();
        }

        if (max === 0) {
          max = undefined;
        }
      }
    }
    ::Random::DEFAULT.rand(max)
  end

  def readline(*args)
    # Equivalent to method Kernel#gets, except that it raises an exception if called at end-of-stream.
    # CRuby's reader is ARGF (the mock-based spec pins the send).
    ::ARGF.readline(*args)
  end

  def readlines(*args)
    # Returns an array containing the lines returned by calling Kernel#gets until the end-of-stream is reached.
    ::ARGF.readlines(*args)
  end

  def require(file)
    # If the file can be loaded from the existing Ruby loadpath as crystallized in Opal.modules, it is.
    %x{
      // As Object.require refers to Kernel.require once Kernel has been loaded the String
      // class may not be available yet, the coercion requires both String and Array to be loaded.
      if (typeof #{file} !== 'string' && Opal.String && Opal.Array) {
        file = $coerce_to_or_raise(file, Opal.String, "to_str");
      }
      return Opal.require(#{file})
    }
  end

  def require_relative(file)
    # Ruby tries to load the library named string relative to the directory containing the requiring file.
    ::Opal.try_convert!(file, ::String, :to_str)
    file = ::File.expand_path ::File.join(`Opal.current_file`, '..', file)

    `Opal.require(#{file})`
  end

  # select - not supported

  # set_trace_func - obsolete

  def singleton_class
    # Returns the singleton class of obj.
    `Opal.get_singleton_class(self)`
  end

  # CRuby's Kernel#singleton_method: the named method as a Method bound
  # to obj, but only from the singleton class chain - the singleton class
  # itself and the modules it includes (extend) or prepends. Methods of
  # the object's class chain are out of reach (CRuby raises NameError for
  # them even though the lookup walks through them), so the found body's
  # $$owner must sit before the boundary in the singleton's ancestors:
  # the object's class, or its first own prepended module (that module
  # belongs to the class chain - the walk `singleton_methods` above uses).
  # No singleton class materialization on a miss: an object without one
  # has no singleton methods to find, and primitives answer NameError too
  # (CRuby's singleton_method(:abs) on 1 raises).
  def singleton_method(name)
    %x{
      var klass = self.$$meta, meth, owner, anc, oi, bi, origin;

      if (klass) {
        meth = klass.$$prototype[$jsid(name)];

        if (meth && !meth.$$stub) {
          owner = meth.$$owner || klass;
          anc = $Opal.ancestors(klass);
          oi = anc.indexOf(owner);
          origin = self.$class();
          if (origin.$$own_prepended_modules && origin.$$own_prepended_modules.length)
            origin = origin.$$own_prepended_modules[0];
          bi = anc.indexOf(origin);

          if (oi !== -1 && (bi === -1 || oi < bi)) {
            return #{::Method.new(self, `owner`, `meth`, name)};
          }
        }
      }

      #{::Kernel.raise ::NameError.new("undefined singleton method `#{name}' for #{self.inspect}", name)};
    }
  end

  def sleep(seconds = nil)
    # Suspends execution of the current thread for the number of seconds specified by numeric argument secs,
    # or forever if secs is nil; returns the integer number of seconds suspended (rounded)
    %x{
      // CRuby's rb_time_interval: Floats/Integers/Rationals convert directly and
      // any other object goes through divmod(1) (sum of quotient and remainder).
      // Negative intervals are an ArgumentError.
      var num;
      if (seconds === nil) {
        // CRuby sleeps forever, but Opal has no Thread#wakeup to end a
        // forever-sleep and the fork blocks that reach it run in-process -
        // an endless Atomics.wait would hang the harness, so error instead
        // (every spec pinning the forever behavior gates on Thread).
        #{::Kernel.raise ::TypeError, "can't convert NilClass into time interval"};
      }
      if (seconds.$$is_number) {
        num = seconds;
      } else if (Opal.is_a(seconds, #{::Rational})) {
        num = seconds.$to_f();
      } else if (seconds['$respond_to?']('divmod')) {
        var dm = seconds.$divmod(1);
        if (dm instanceof Array) num = dm[0] + dm[1];
      }
      if (typeof num !== 'number' || num !== num) {
        #{::Kernel.raise ::TypeError, "can't convert #{seconds.class} into time interval"};
      }
      if (num < 0) {
        #{::Kernel.raise ::ArgumentError, 'time interval must not be negative'};
      }
      $platform.sleep(num);
      return Math.round(num);
    }
  end

  def spawn(*argv)
    # Creates a new child process by doing one of the following in that process:
    #   Passing string command_line to the shell.
    #   Invoking the executable at exe_path.
    ::Process.spawn(*argv)
  end

  # sprintf - is in corelib/kernel/format.rb

  def srand(seed = ::Random.new_seed)
    # Seeds the system pseudo-random number generator, with number. The previous seed value is returned.
    ::Random.srand(seed)
  end

  # sub - not supported

  # syscall - not supported

  if `$platform.process_spawn`
    def system(*argv, exception: false, **rest)
      # Creates a new child process by doing one of the following in that process:
      #   Passing string command_line to the shell.
      #   Invoking the executable at exe_path.
      ::Opal.check_spawn_bool_opt('exception', exception)
      # every other keyword is a spawn option: hand the options Hash back to
      # the seam as the trailing positional argument it pops (exception:
      # alone was consumed by this signature, as in CRuby).
      argv.push(rest) unless rest.empty?
      cmdname, out = ::Opal.process_spawn_opts_and_execute(
        argv,
        # wait: the spawn is synchronous; no_raise: CRuby's system answers
        # nil (+ a 127 in $?) for every pre-exec failure instead of the
        # Errno::ENOENT-style raise spawn/backticks/popen answer.
        `{ stdio: [#{$stdin.fileno}, #{$stdout.fileno}, #{$stderr.fileno}], wait: true, no_raise: true }`
      )
      status = `out.status > 128 ? out.status - 128 : out.status`
      pid = `out.pid == null ? nil : out.pid`
      `Opal.gvar_set_child_status(#{::Process::Status.new(`{ status: status, flags: 4 }`, pid)})`

      if exception
        raise ::Errno::ENOENT if `out.status == 126 || out.status == 127`
        raise "Command failed with exit #{status}: #{cmdname}" if status != 0
        raise `out.error` if `out.error`
      end

      return nil if `out.error || out.status > 125`

      status == 0
    end
  else
    alias system __not_implemented__
  end

  def tap(&block)
    # Yields self to the block and then returns self.
    yield self
    self
  end

  # test - in corelib/file_test.rb

  # then - aliased to yield_self below

  def throw(tag, obj = nil)
    # Transfers control to the end of the active catch block waiting for tag.
    error = ::UncaughtThrowError.new(tag, obj)
    # While a catch with a matching tag is on the stack this is a jump, not an
    # exception: Opal.rescue refuses every candidate match for the flagged
    # object, so no rescue clause - not even `rescue Exception` - can swallow
    # it, and only the catch handler takes it. With no matching catch active
    # the object stays the ordinary UncaughtThrowError CRuby answers for an
    # uncaught throw, rescuable like any other StandardError.
    %x{
      var tags = Opal.catch_tags;
      if (tags) {
        for (var i = 0; i < tags.length; i++) {
          if (tags[i] === #{tag} || tags[i]['$=='](#{tag})) {
            error.$$throw_flow = true;
            break;
          }
        }
      }
    }
    raise error
  end

  # trace_var - not supported

  def trap(signal, command = nil, &block)
    if signal.is_a?(::Integer)
      signal = ::Signal.signame(signal)
      raise(::ArgumentError, 'unknown signal') unless signal
    elsif signal.is_a?(::String)
      signal = signal[1..] if signal[0] == '-'
      raise(::ArgumentError, 'unknown signal') if signal != signal.upcase
      signal = signal[3..] if signal.start_with?('SIG')
      raise(::ArgumentError, 'unknown signal') unless ::Signal.list.key?(signal)
    else
      raise(::ArgumentError, 'signal must be Integer or String')
    end
    if command.is_a?(::Proc)
      block = command
      command = nil
    end
    `$platform.process_trap(signal.toString(), command, block)` || nil
  end

  # untrace_var - not supported

  def warn(*strs, uplevel: nil, category: nil)
    # If warnings have been disabled (for example with the -W0 flag), does nothing.
    # Otherwise, converts each of the messages to strings,
    # appends a newline character to the string if the string does not end in a newline,
    # and calls Warning.warn with the string.
    #
    # CRuby 4's shape (the built-in warning.rb + rb_warn_m in error.c):
    # the category is converted and gated FIRST (an unknown category
    # raises even with $VERBOSE nil), then the messages are joined
    # puts-style into ONE string - Array elements (and to_ary answers)
    # flatten, nil prints a bare newline, each line gains a newline
    # unless it ends in one - and the uplevel prefix sits once at the
    # head. A lone message that already ends in a newline skips the
    # join outright. The one string goes to Warning.warn in the shape
    # rb_warn_category picks from that method's arity (arity 1 gets one
    # argument, anything else takes the category: keyword), and a
    # receiver that IS the Warning module writes $stderr directly
    # (rb_warn_m's self == rb_mWarning arm - the guard that keeps a
    # `def Warning.warn` override from recursing).
    if category != nil
      # both layers gate: Kernel#warn skips the call outright for a
      # disabled category (Ruby >= 3.4) and Warning.warn gates standalone
      return nil unless Warning[category]
    end

    return nil if `$gvars.VERBOSE === nil || $gvars.VERBOSE === undefined || strs.length === 0`

    if uplevel != nil
      uplevel = `$coerce_to_or_raise(uplevel, Opal.Integer, "to_int")`
      ::Kernel.raise ::ArgumentError, "negative level (#{uplevel})" if uplevel < 0
      # caller answers nil for a level past the stack, and warn then simply
      # prepends the bare "warning: " (CRuby's rb_warn_m without a path)
      location = caller(uplevel + 1, 1)&.first&.split(':in ')&.first
      prefix = location ? "#{location}: warning: " : 'warning: '
    end

    str = nil
    %x{
      var s0 = strs[0];
      if (prefix === undefined && strs.length === 1 &&
          (typeof s0 === 'string' || (s0 && s0.$$is_string)) &&
          s0.length > 0 && s0.charAt(s0.length - 1) === '\n') {
        str = s0;
      } else {
        str = prefix === undefined ? '' : prefix;
        var flat = strs.$flatten(), i, s;
        for (i = 0; i < flat.length; i++) {
          var v = flat[i];
          s = (v === nil || v === undefined) ? '' : v.$to_s();
          str += s;
          if (s.length === 0 || s.charAt(s.length - 1) !== '\n') str += '\n';
        }
      }
      var slot = Opal.Warning['$warn'];
      var one_arg = slot !== undefined && slot !== null &&
        (slot.$$arity !== undefined ? slot.$$arity === 1 : slot.length === 1);
    }

    if `self === Opal.Warning`
      `$gvars.stderr.$write(str)`
    elsif `one_arg`
      Warning.warn(str)
    else
      Warning.warn(str, category: category)
    end
    nil
  end

  # y - not supported

  def yield_self
    # Yields self to the block and returns the result of the block.
    return enum_for(:yield_self) { 1 } unless block_given?
    yield self
  end

  alias then yield_self

  #
  # methods of BasicObject
  #

  def equal?(other)
    # Equality — At the Object level, == returns true only if obj and other are the same object. Typically,
    # this method is overridden in descendant classes to provide class-specific meaning.
    `self === other`
  end

  #
  # methods of Object
  #

  def dup
    # Produces a shallow copy of obj—the instance variables of obj are copied, but not the objects they reference.
    # (the internal allocator, as clone: a user-level `def self.allocate` is
    # never consulted)
    copy = ::Opal.internal_copy_allocate(self)

    copy.copy_instance_variables(self)
    copy.initialize_dup(self)

    copy
  end

  def enum_for(method = :each, *args, &block)
    # Creates a new Enumerator which will enumerate by calling method on obj, passing args if any.
    %x{
      return $send(#{::Enumerator}, 'for', [self, method, ...args], block);
    }
  end

  def extend(*mods)
    # Adds to obj the instance methods from each module given as a parameter.
    %x{
      if (mods.length == 0) {
        #{raise ::ArgumentError, 'wrong number of arguments (given 0, expected 1+)'}
      }

      $deny_frozen_access(self);

      // CRuby's rb_obj_extend (eval.c): every argument is type-checked
      // (and refusal of a refinement named) in a first pass, then each
      // module gets extend_object and extended in reverse order. The
      // default Module#extend_object does the singleton inclusion itself -
      // append_features is NOT part of the extend chain.
      var i, mod;
      for (i = 0; i < mods.length; i++) {
        mod = mods[i];
        if (!mod.$$is_module) {
          #{::Kernel.raise ::TypeError, "wrong argument type #{`mod`.class} (expected Module)"};
        }
        // CRuby names this one too, and it runs before extend_object
        if (mod.$$is_refinement) {
          #{::Kernel.raise ::TypeError, 'Cannot extend object with refinement'}
        }
      }

      for (i = mods.length - 1; i >= 0; i--) {
        #{`mods[i]`.extend_object self};
        #{`mods[i]`.extended self};
      }
    }

    self
  end

  def freeze
    # Prevents further modifications to obj.
    return self if frozen?

    %x{
      if (typeof(self) === "object" || typeof(self) === "function") {
        $freeze_props(self);
        return $freeze(self);
      }
      return self;
    }
  end

  `var inspect_stack = []`

  def inspect
    # Returns a string containing a human-readable representation of obj.
    # CRuby 4.0's rb_obj_inspect: the instance variables render as
    # @name=value.inspect joined with ", " (older CRuby used single
    # spaces), the optional instance_variables_to_inspect hook answers
    # which ones to show (an Array of ivar names filters, kept in the
    # object's own ivar order; nil shows all; any other answer raises a
    # TypeError), and the class name is read without sending #class to
    # the receiver - which may be a BasicObject (the hook is looked up
    # the same way, never through respond_to?).
    %x{
      var id = #{__id__},
          head = "#<" + self.$$class.$to_s() + ":0x" + id.toString(16);

      if (inspect_stack.indexOf(id) !== -1) {
        return head + " ...>";
      }

      var shown = null,
          hook = self['$instance_variables_to_inspect'];
      if (typeof hook === 'function' && !hook.$$stub) {
        var ret = hook.call(self);
        if (ret === nil || ret === undefined) {
          // nil shows every instance variable
        } else if (ret.$$is_array) {
          shown = new Set(ret);
        } else {
          #{::Kernel.raise ::TypeError,
            `('Expected #instance_variables_to_inspect to return an Array or nil, but it returned ' + ret.$$class.$to_s())`};
        }
      }

      var parts = [];
      inspect_stack.push(id);
      try {
        $each_ivar(self, function (prop) {
          var name = prop;
          if (name[name.length - 1] === '$') name = name.slice(0, name.length - 1);
          var full = '@' + name;
          if (shown !== null && !shown.has(full)) return;
          parts.push(full + '=' + Opal.$inspect(self[prop]));
        });
      } catch {
        // a value that fails to inspect leaves the variables out, as before
        parts = [];
      } finally {
        inspect_stack.pop();
      }

      if (parts.length > 0) head += ' ' + parts.join(', ');
      return head + '>';
    }
  end

  def instance_of?(klass)
    # Returns true if obj is an instance of the given class.
    %x{
      if (!klass.$$is_class && !klass.$$is_module) {
        #{::Kernel.raise ::TypeError, 'class or module required'};
      }

      return self.$$class === klass;
    }
  end

  def instance_variable_defined?(name)
    # Returns true if the given instance variable is defined in obj.
    name = ::Opal.instance_variable_name!(name)

    `Opal.hasOwnProperty.call(self, name.slice(1))`
  end

  def instance_variable_get(name)
    # Returns the value of the given instance variable, or nil if the instance variable is not set.
    name = ::Opal.instance_variable_name!(name)

    %x{
      var ivar = self[Opal.ivar(name.slice(1))];

      return ivar == null ? nil : ivar;
    }
  end

  def instance_variable_set(name, value)
    # Sets the instance variable named by symbol to the given object.
    # CRuby checks the name before the frozen state: a bad name on a frozen
    # object answers NameError, a good one FrozenError.
    name = ::Opal.instance_variable_name!(name)
    `$deny_frozen_access(self)`

    `self[Opal.ivar(name.slice(1))] = value`
  end

  def instance_variables
    # Returns an array of instance variable names for the receiver.
    %x{
      var result = [], name;

      $each_ivar(self, function(name) {
        if (name[name.length-1] === '$') {
          name = name.slice(0, name.length - 1);
        }
        result.push('@' + name);
      });

      return result;
    }
  end

  def is_a?(klass)
    # Returns true if class is the class of obj,
    # or if class is one of the superclasses of obj or modules included in obj.
    %x{
      if (!klass.$$is_class && !klass.$$is_module) {
        #{::Kernel.raise ::TypeError, 'class or module required'};
      }

      return Opal.is_a(self, klass);
    }
  end

  def itself
    # Returns the receiver.
    self
  end

  # CRuby models this pair as two method definitions that share one C
  # implementation: the UnboundMethods compare equal, yet each keeps its
  # own definition-site name (Method#original_name). The alias carries the
  # shared body (and Module#instance_method equality through $$alias_of),
  # and the name argument is the stamp for the name half.
  `Opal.alias(self, 'kind_of?', 'is_a?', 'kind_of?')`

  def method(name)
    # Looks up the named method as a receiver in obj, returning a Method object (or raising NameError).
    name = ::Opal.method_name!(name)
    %x{
      var meth = self[$jsid(name)];

      if (meth && !meth.$$stub) {
        return #{::Method.new(self, `meth.$$owner || #{self.class}`, `meth`, name)};
      }

      var respond_to_missing = self['$respond_to_missing?'];
      if (respond_to_missing.$$pristine || !respond_to_missing.call(self, name, true)) {
        #{::Kernel.raise ::NameError.new("undefined method `#{name}' for class `#{self.class}'", name)};
      }

      meth = function wrapper() {
        var method_missing = self.$method_missing;
        if (method_missing == null) {
          #{::Kernel.raise ::NameError.new("undefined method `#{name}' for class `#{self.class}'", name)};
        }
        method_missing.$$p = wrapper.$$p;
        return method_missing.apply(self, [name, ...$slice(arguments)]);
      };
      meth.$$parameters = [['rest']]
      meth.$$arity = -1;
      return #{::Method.new(self, self.class, `meth`, name)};
    }
  end

  def public_method(name)
    # Like #method, but refusing a method that isn't publicly reachable:
    # CRuby answers NameError naming the visibility (the mark tables the
    # respond_to? family reads).
    name = ::Opal.method_name!(name)
    %x{
      var jsid = $jsid(name),
          body = self[jsid];
      if (body && !body.$$stub) {
        var vis = Opal.receiver_visibility(self, jsid);
        if (vis === 'private' || vis === 'protected')
          Opal.$raise(Opal.NameError, "method '" + name + "' for class '" + String(self.$$class.$to_s()) +
            "' is " + vis);
      } else if (!$truthy(self['$respond_to?'](name, false))) {
        // the respond_to_missing? hook answers no public method here (CRuby
        // asks respond_to? with include_all false, then falls to #method)
        Opal.$raise(Opal.NameError,
          "undefined method '" + name + "' for class '" + String(self.$$class.$to_s()) + "'");
      }
      return self['$method'](name);
    }
  end

  def methods(all = true)
    # Returns a list of the names of public and protected methods of obj.
    %x{
      if ($truthy(#{all})) {
        return Opal.methods(self);
      } else {
        return Opal.own_methods(self);
      }
    }
  end

  def nil?
    # Only the object nil responds true to nil?.
    false
  end

  alias object_id __id__ # Returns an integer identifier for obj.

  def public_methods(all = true)
    # The list of public methods accessible to obj: the methods() list minus
    # what the receiver resolves protected (the same shape
    # Module#public_instance_methods uses; private names never enter it).
    %x{
      var list = $truthy(all) ? Opal.methods(self) : Opal.receiver_methods(self),
          prot = Opal.receiver_visibility_methods(self, 'protected', all);
      return list.filter(function (n) { return prot.indexOf(n) === -1; });
    }
  end

  # CRuby's receiver-side private list: the per-module mark tables along the
  # singleton chain (all=true) or just the singleton and the receiver's own
  # class (all=false - included and prepended module marks stay out). A name
  # only reports when the RECEIVER resolves it private, the same rule
  # Module#private_instance_methods applies.
  def private_methods(all = true)
    `Opal.receiver_visibility_methods(self, 'private', all)`
  end

  def protected_methods(all = true)
    `Opal.receiver_visibility_methods(self, 'protected', all)`
  end

  # CRuby's public_send refuses a name the receiver resolves non-public
  # (the check rides the mark-table resolution - general dispatch stays
  # permissive, the visibility-enforcement model gap).
  def public_send(name, *args, &block)
    vis = `(Opal.receiver_visibility(self, $jsid(name)) || '')`
    if vis == 'private' || vis == 'protected'
      raise ::NoMethodError.new(nil, name, args, receiver: self, visibility: vis)
    end
    __send__(name, *args, &block)
  end

  def remove_instance_variable(name)
    # Removes the named instance variable from obj, returning that variable’s value.
    name = ::Opal.instance_variable_name!(name)
    # CRuby refuses on a frozen receiver before looking the name up, so a
    # frozen object answers FrozenError even for an uninitialized variable.
    `$deny_frozen_access(self)`

    %x{
      var key = Opal.ivar(name.slice(1)),
          val;
      if (self.hasOwnProperty(key)) {
        val = self[key];
        delete self[key];
        return val;
      }
    }

    ::Kernel.raise ::NameError, "instance variable #{name} not defined"
  end

  def respond_to?(name, include_all = false)
    # Returns true if obj responds to the given method.
    # Private and protected methods are included in the search only if the optional second parameter evaluates to true.
    # CRuby converts the name first: an object answering #to_str is a legal
    # name, anything else answers TypeError.
    name = ::Opal.method_name!(name) if `typeof name !== 'string' && !(name && name.$$is_string)`
    %x{
      var jsid = $jsid(name);
      var body = self[jsid];

      if (typeof(body) === "function") {
        if (body.$$alias_of == self.$__not_implemented__) return false;
        else if (!body.$$stub) {
          // CRuby's visibility rule: a non-public answer only counts with
          // include_all; otherwise the search falls through to the
          // respond_to_missing? hook (the mock pins keep it called for a
          // hidden method). A null resolution (stub nearer, etc) keeps the
          // found-body answer.
          var vis = Opal.receiver_visibility(self, jsid);
          if (vis === null || vis === 'public' || $truthy(include_all))
            return true;
        }
      }

      if (typeof(self['$respond_to_missing?']) !== 'function' ||
          self['$respond_to_missing?'].$$stub) {
        // The hook itself is undefined: CRuby answers false without sending.
        return false;
      }
      if (self['$respond_to_missing?'].$$pristine === true) {
        return false;
      } else {
        // CRuby RTESTs the hook's answer - a nil/false hook answer is
        // false, never the raw value (a mock returning nil pins this).
        return $truthy(#{respond_to_missing?(name, include_all)});
      }
    }
  end

  def respond_to_missing?(method_name, include_all = false)
    # Hook method to return whether the obj can respond to id method or not.
    false
  end

  ::Opal.pristine(self, :respond_to?, :respond_to_missing?)

  alias send __send__ # Invokes the method identified by symbol, passing it any arguments specified.

  def singleton_methods(all = true)
    # Returns an array of the names of singleton methods for obj. If the optional all parameter is true, the list will include methods in modules included in obj.
    # Only public and protected singleton methods are returned.
    res = []
    origin = self.class
    singleton = singleton_class

    if singleton
      if all
        mods = singleton.ancestors
        prep_mods = `origin.$$own_prepended_modules`
        origin = prep_mods.first if prep_mods.any?
        mods.each do |mod|
          break if mod == origin
          res.concat(`Opal.own_instance_methods(mod)`)
        end
      else
        res.concat(`Opal.own_instance_methods(singleton)`)
      end
    end

    res.uniq!
    res
  end

  alias to_enum enum_for

  def to_s
    # Returns a string representing obj.
    `Opal.fallback_to_s(self)`
  end

  #
  # Opal specific helpers
  #


  def copy_instance_variables(other)
    %x{
      var keys = Object.keys(other), i, ii, name;
      for (i = 0, ii = keys.length; i < ii; i++) {
        name = keys[i];
        if (name[0] !== '$') {
          self[name] = other[name];
        }
      }
    }
  end

  def copy_singleton_methods(other)
    %x{
      var i, name, names, length;

      if (other.hasOwnProperty('$$meta') && other.$$meta !== null) {
        var other_singleton_class = Opal.get_singleton_class(other);
        var self_singleton_class = Opal.get_singleton_class(self);
        names = Object.getOwnPropertyNames(other_singleton_class.$$prototype);

        for (i = 0, length = names.length; i < length; i++) {
          name = names[i];
          if (Opal.is_method(name)) {
            self_singleton_class.$$prototype[name] = other_singleton_class.$$prototype[name];
          }
        }

        self_singleton_class.$$const = { ...other_singleton_class.$$const };
        Object.setPrototypeOf(
          self_singleton_class.$$prototype,
          Object.getPrototypeOf(other_singleton_class.$$prototype)
        );
      }

      for (i = 0, names = Object.getOwnPropertyNames(other), length = names.length; i < length; i++) {
        name = names[i];
        if (name[0] === '$' && name[1] !== '$') {
          self[name] = other[name];
        }
      }
    }
  end

  def initialize_clone(other, freeze: nil)
    initialize_copy(other)
    self
  end

  def initialize_copy(other)
    %x{
      // CRuby's rb_obj_initialize_copy: identity answers self (before any
      // frozen check, so a frozen receiver copying itself is fine), a
      // frozen receiver (primitives included) answers FrozenError, a
      // different class answers the named TypeError, then the ivars ride.
      if (self === other) return self;
      $deny_frozen_access(self);
      if (self.$$class !== other.$$class)
        Opal.$raise(Opal.TypeError, "initialize_copy should take same class object");
      var keys = Object.keys(other), i, ii, name;
      for (i = 0, ii = keys.length; i < ii; i++) {
        name = keys[i];
        if (name[0] !== '$') self[name] = other[name];
      }
      return self;
    }
  end

  def initialize_dup(other)
    initialize_copy(other)
  end

  def hash
    __id__
  end

  # `path` should be the full path to be found in registered modules (`Opal.modules`)
  def require_tree(path, autoload: false)
    %x{
      var result = [];

      path = Opal.expand_module_path(path);
      path = Opal.normalize(path);
      if (path === '.') path = '';
      for (var name in Opal.modules) {
        if (#{`name`.start_with?(path)}) {
          if(!#{autoload}) {
            result.push([name, Opal.require(name)]);
          } else {
            result.push([name, true]); // do nothing, delegated to a autoloading
          }
        }
      }

      return result;
    }
  end

  def to_proc
    self
  end

  %x{
    // CRuby 4's Kernel function protocol (ruby-4.0.9 probes): each name is a
    // private instance method of Kernel, and all but the initialize_* hooks,
    // pp, respond_to_missing? and instance_variables_to_inspect also have a
    // public singleton on the Kernel module. Names Opal never defines still
    // carry the private mark where the method exists at all (the list walk
    // drops unreachable entries); files that define or replace one later
    // (corelib/binding.rb, corelib/unsupported.rb, stdlib/pathname.rb,
    // stdlib/opal-parser.rb) call the helper at their end so the singleton
    // stays in step with the instance body.
    var kernel_fun = ['Array', 'Complex', 'Float', 'Hash', 'Integer', 'Pathname',
      'Rational', 'String', '__callee__', '__dir__', '__method__', '`', 'abort',
      'at_exit', 'autoload', 'autoload?', 'autoload_relative', 'binding', 'block_given?', 'caller',
      'caller_locations', 'catch', 'eval', 'exec', 'exit', 'exit!', 'fail',
      'fork', 'format', 'gets', 'global_variables', 'iterator?', 'lambda',
      'load', 'local_variables', 'loop', 'open', 'p', 'print', 'printf',
      'proc', 'putc', 'puts', 'raise', 'rand', 'readline', 'readlines',
      'require', 'require_relative', 'select', 'set_trace_func', 'sleep',
      'spawn', 'sprintf', 'srand', 'syscall', 'system', 'test', 'throw',
      'trace_var', 'trap', 'untrace_var', 'warn'];
    for (var i = 0; i < kernel_fun.length; i++)
      Opal.kernel_function(kernel_fun[i]);
    for (var extra of ['initialize_clone', 'initialize_copy', 'initialize_dup',
      'instance_variables_to_inspect', 'pp', 'respond_to_missing?'])
      Opal.mark_private(Opal.Kernel, '$' + extra);
  }
end

class ::Object
  # Object.require has been set to runtime.js Opal.require
  # Now we have Kernel loaded, make sure Object.require refers to Kernel.require
  # which is what ruby does and allows for overwriting by autoloaders
  `delete $Object.$$prototype.$require`
  include ::Kernel
end

require 'corelib/process/status'
