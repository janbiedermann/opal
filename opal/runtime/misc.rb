# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: coerce_to_or_nil, coerce_to_or_raise, return_val, Object, platform, truthy

module ::Opal
  # Create a new range instance with first and last values, and whether the
  # range excludes the last value.
  def self.range(first, last, exc)
    %x{
      var range         = new Opal.Range();
          range.begin   = first;
          range.end     = last;
          range.excl    = exc;

      // CRuby 4 freezes literal Ranges at creation (range_init's
      // CLASS_OF == rb_cRange branch); this fast path skips initialize, so
      // stamp the flag here. The Ruby-level guards (Range#initialize,
      // deny_frozen_access) all read $$frozen.
      range.$$frozen = true;

      return range;
    }
  end

  # top is the main object. It is a `self` in a top level of a Ruby program
  %x{
    Opal.top.$to_s = Opal.top.$inspect = $return_val('main');
    Opal.top.$define_method = top_define_method;

    // Foward calls to define_method on the top object to Object
    function top_define_method() {
      var block = top_define_method.$$p;
      top_define_method.$$p = nil;
      return Opal.send($Object, 'define_method', arguments, block)
    };
  }

  # Exit handler, see #create_builder in lib/opal/cli.rb. The `uncaught`
  # argument is the exception that ended the program (nil on a plain exit):
  # CRuby runs the handlers with $! set to it and prints the report only
  # after the walk; a handler that dies has its report printed immediately
  # and leaves its exception in $! for the handlers that still run.
  def self.run_end_procs_and_exit(system_exit, uncaught = nil)
    # an uncaught exception exits 1 unless a handler asks for another
    # status; a previous sequence in this process (the uncaught path of a
    # queue entry, then the CLI's trailing Kernel#exit) carries its 1 over
    # through Opal.recorded_exit_status - CRuby has one exit_status through
    # the whole shutdown, later plain exits cannot downgrade it.
    recorded = `Opal.recorded_exit_status ?? system_exit.status`
    status = uncaught.nil? ? recorded : 1
    # $! is exception-machinery-only at the Ruby level (CRuby's read-only
    # global), so the uncaught exception is parked in the gvar table here.
    %x{ $gvars['!'] = #{uncaught.nil? ? nil : uncaught}; }

    $__at_exit__ ||= []

    # CRuby flushes the stdio buffer before running the handlers, so the
    # program's prints precede whatever the handlers print; the same flush
    # runs between handlers when one of them dies and its report goes out.
    `Opal.io_flush_at_queue_tail()`

    until $__at_exit__.empty?
      block = $__at_exit__.pop
      handler_error = nil
      begin
        block.call
      rescue ::SystemExit => e
        status = e.status
      rescue ::Exception => e
        `if (Opal.io_flush_at_queue_tail) Opal.io_flush_at_queue_tail()`
        `Opal.print_uncaught_exception(e)`
        # CRuby: a dying handler reports 1 (an earlier handler's explicit
        # exit status is overridden; a later one can still replace it).
        status = 1
        handler_error = e
      end
      # Opal's rescue epilogue restores the previous $! in its finally, so
      # the handler-error assignment must land after the begin/rescue block -
      # that is what makes "$!.message = foo" see the earlier handler's
      # exception (CRuby keeps the last handler error in $! for the rest).
      %x{ if (#{handler_error} !== nil) $gvars['!'] = #{handler_error}; }
    end

    # CRuby's shutdown runs the ObjectSpace finalizers after the at_exit
    # procs (the table is registered by corelib/object_space when
    # ObjectSpace is used; an exception there must not skip the exit).
    `if (Opal.run_finalizers) { try { Opal.run_finalizers(); } catch {} }`

    # CRuby's exit flushes the stdio buffers (and a flush raising EPIPE on a
    # broken pipe still runs the remaining exit cleanup); our write buffer
    # only reaches a Ruby-level fd through IO#flush, so do it here. The
    # $stderr buffer flushes too (Warning.warn writes through $gvars.stderr).
    [$stdout, $stderr].compact.each do |stream|
      begin
        stream.flush
      rescue
      end
    end

    # The uncaught exception's report goes out after the handlers ran (the
    # $uncaught_exception caller passed it in; its own printing moved here).
    unless uncaught.nil?
      `Opal.print_uncaught_exception(uncaught)` unless `Opal.signal_death_quiet === true`
    end

    `delete Opal.recorded_exit_status`
    # An uncaught SignalException (marked by $uncaught_exception): after the
    # at_exit blocks CRuby dies by the signal itself, so re-send it to this
    # process instead of taking an exit status. A platform without the kill
    # seam falls through to the exit below.
    %x{
      if (Opal.signal_death && $platform.kill) {
        try { $platform.kill($platform.getpid(), Opal.signal_death); } catch {}
      }
    }
    `$platform.exit(status)`
  end

  def self.process_check_id(id)
    nid = `$coerce_to_or_nil(id, Opal.String, "to_str")` || `$coerce_to_or_raise(id, Opal.Integer, "to_int")`
    nid = `nid.toString()` if `nid instanceof String`
    nid
  end

  # CRuby's parse_bool_option for the spawn option keywords: nil means
  # "not given"; anything but nil/true/false answers the ArgumentError.
  def self.check_spawn_bool_opt(name, value)
    return if value.nil? || value == true || value == false
    message = `('expected true or false as ' + #{name} + ': ') + value.$inspect().valueOf()`
    raise(::ArgumentError, message)
  end

  def self.process_spawn_opts_and_execute(args, js_opts)
    arg = args.shift
    coe_arg = `$coerce_to_or_nil(arg, Opal.Hash, "to_hash")`
    if coe_arg
      env = coe_arg.to_h do |k, v|
        if v.nil?
          [k, nil]
        else
          k = `$coerce_to_or_raise(k, Opal.String, "to_str")`
          raise(::ArgumentError, 'invalid env key') if `k.includes("\x00")` || `k.includes("=")`
          v = `$coerce_to_or_raise(v, Opal.String, "to_str")`
          raise(::ArgumentError, 'env value contains null byte') if `v.includes("\x00")`
          [k, v]
        end
      end
      arg = coe_arg = nil
    else
      env = {}
    end

    arg ||= args.shift
    coe_arg = `$coerce_to_or_nil(arg, Opal.Array, "to_ary")`
    if coe_arg
      raise(::ArgumentError, 'array must have 2 elements') unless coe_arg.size == 2
      `js_opts.argv0 = $coerce_to_or_raise(coe_arg[1], Opal.String, "to_str")`
      raise(::ArgumentError, 'cmd contains null byte') if `js_opts.argv0.includes("\x00")`
      cmdname = `$coerce_to_or_raise(coe_arg[0], Opal.String, "to_str")`
      arg = coe_arg = nil
    else
      raise(::ArgumentError, 'no cmd given') if !arg || arg.is_a?(::Hash)
      cmdname = `$coerce_to_or_raise(arg, Opal.String, "to_str")`
    end
    if cmdname.empty?
      if `js_opts.no_raise === true`
        # system("") answers nil with a 127 in $?, not the ENOENT spawn("")
        # raises (CRuby's doRaise split in rb_spawner).
        `Opal.gvar_set_child_status(#{::Process::Status.new(`{ status: 127, flags: 4 }`, nil)})`
        return [cmdname, `{ status: 127, error: null, stdout: '', stderr: '' }`]
      end
      raise Errno::ENOENT
    end

    raise(::ArgumentError, 'no command given') unless cmdname
    raise(::ArgumentError, 'cmd contains null byte') if `cmdname.includes("\x00")`

    opened_files = []
    merge_env = true
    close_others = nil
    spawn_umask = nil
    coe_arg = `$coerce_to_or_nil(#{args.last}, Opal.Hash, "to_hash")`
    if coe_arg
      args.pop
      opts = coe_arg

      handle_value = ->(v, i, m) do
        if v == :close
          # CRuby closes the fd in the child. node, bash and every other
          # launcher reopen a missing std descriptor at boot, so the
          # descriptor cannot stay absent - the faithful emulation is a
          # descriptor that refuses the direction the program uses it in:
          # reads/writes answer EBADF through the io_write/io_read seams.
          # (This test must stay first: Symbol is String, so the String
          # branch below would otherwise open a file named "close".)
          f = File.open(File::NULL, i == 0 ? 'w' : 'r')
          opened_files.push(f)
          `js_opts.stdio[i] = #{f.fileno}`
          `if (i === 2) js_opts.err_redirected = true`
        elsif v.is_a?(::IO)
          `js_opts.stdio[i] = #{v.fileno}`
        elsif v.is_a?(::Integer)
          `js_opts.stdio[i] = #{v}`
        elsif v.is_a?(::String)
          f = File.open(v, m)
          opened_files.push(f)
          `js_opts.stdio[i] = #{f.fileno}`
        elsif v.is_a?(::Array) && v.length == 2 && v[1].is_a?(::String) && v[0].is_a?(::String)
          # the [name, mode] form: open the file ourselves in that mode
          f = File.open(v[0], v[1])
          opened_files.push(f)
          `js_opts.stdio[i] = #{f.fileno}`
        elsif (f = `$coerce_to_or_nil(v, #{::IO}, "to_io")`)
          `js_opts.stdio[i] = #{f.fileno}`
        else
          raise(::ArgumentError, "cannot handle #{v.inspect}")
        end
        `if (i === 2) js_opts.err_redirected = true`
      end

      opts.each do |k, v|
        case k
        when :chdir
          d = opts[:chdir]
          # coerce_to_or_nil answers Opal nil (JS-truthy): test it, don't ||
          arg = coerce_to_or_nil(d, ::String, 'to_path')
          arg = coerce_to_or_raise(d, ::String, 'to_str') unless `$truthy(arg)`
          raise(::ArgumentError, 'chdir contains null byte') if `arg.includes("\x00")`
          `js_opts.cwd = #{arg}.toString()`
          # CRuby fails the spawn when the directory cannot be entered; the
          # sentinel's cd failure would only surface as a 127, so answer the
          # Errno synchronously, naming the bare path like CRuby does.
          bad = `$platform.precheck_chdir && $platform.precheck_chdir(#{arg}.toString())`
          if `bad != null`
            if `js_opts.no_raise === true`
              # system answers nil for a chdir failure too (127 in $?)
              `Opal.gvar_set_child_status(#{::Process::Status.new(`{ status: 127, flags: 4 }`, nil)})`
              return [cmdname, `{ status: 127, error: null, stdout: '', stderr: '' }`]
            end
            klass = (Errno.const_get(`bad[0]`) rescue Errno::ENOENT)
            raise(klass, `bad[1]`)
          end
        when :close_others
          # node's spawn only passes the stdio entries to the child, which
          # is the close_others: true behaviour; close_others: false (the
          # CRuby default) additionally carries the fds the program marked
          # close_on_exec=false - see the io_keep_on_exec registry below
          ::Opal.check_spawn_bool_opt('close_others', v)
          close_others = v
        when :in
          handle_value.call(v, 0, 'r')
        when :out
          if v.is_a?(::Array) && v[0] == :child
            # CRuby's [:child, :x] form wires the fd to the child's own
            # other stream; out: [:child, :out] is the cyclic answer
            raise(::ArgumentError, 'cyclic child fd redirection from 1') if v[1] == :out
            `js_opts.stdio[1] = js_opts.stdio[2]`
          else
            handle_value.call(v, 1, 'w')
          end
        when :err
          if v.is_a?(::Array) && v[0] == :child
            raise(::ArgumentError, 'cyclic child fd redirection from 2') if v[1] == :err
            # err: [:child, :out] merges at the fd level: fd 2 gets the
            # same description as fd 1, so the write order survives
            `js_opts.stdio[2] = js_opts.stdio[1]`
            `js_opts.err_redirected = true`
          else
            handle_value.call(v, 2, 'w')
          end
        when :pgroup
          # nil/false = stay in the calling process group (node's default);
          # 0/true = the child becomes a group leader (node detached: true);
          # a given pgid cannot be joined without a setpgid seam, but the
          # child already sits in the parent's group, which is the only
          # value the specs ask for.
          if v.nil? || v == false
            # default
          elsif v == true || v == 0
            `js_opts.detached = true`
          else
            v = `$coerce_to_or_raise(v, Opal.Integer, "to_int")`
            raise(::ArgumentError, 'negative process group') if v < 0
          end
        when :new_group
          raise ::NotImplementedError, ':new_group option is not available'
        when :umask
          # CRuby's rbConvertUmask: the argument goes through NUM2LONG -
          # non-numbers via #to_int (TypeError), NaN/Infinity as a Float and
          # values past the signed-long range answer RangeError.
          if `typeof v === 'number' && !Number.isInteger(v)`
            if `isNaN(v)`
              raise(::RangeError, 'float NaN out of range of integer')
            elsif `v === Infinity || v === -Infinity`
              raise(::RangeError, "float #{`v < 0 ? '-Infinity' : 'Infinity'`} out of range of integer")
            end
            v = v.to_i
          else
            v = `$coerce_to_or_raise(v, Opal.Integer, "to_int")`
          end
          if v >= 2**32
            raise(::RangeError, "integer #{v} too big to convert to 'unsigned int'")
          elsif v <= -(2**32)
            raise(::RangeError, "integer #{v} too small to convert to 'unsigned int'")
          end
          spawn_umask = v
        when :unsetenv_others
          ::Opal.check_spawn_bool_opt('unsetenv_others', v)
          merge_env = false if v
        else
          if k.to_s.start_with?('rlimit_')
            raise ::NotImplementedError, ':rlimit_* options are not available'
          elsif k.is_a?(::Integer)
            # any fd key maps to a child descriptor: node duplicates a
            # stdio array entry into the child at its array index
            raise(::ArgumentError, 'negative fd') if k < 0
            if v.is_a?(::Integer)
              `js_opts.stdio[k] = v`
            else
              handle_value.call(v, k, k == 0 ? 'r' : 'w')
            end
            `if (k === 2) js_opts.err_redirected = true`
          elsif k.is_a?(::Array)
            k.each { |ky| raise(::ArgumentError, 'invalid stdio key') unless ky == :err || ky == :out }
            handle_value.call(v, 1, 'w')
            `js_opts.stdio[2] = js_opts.stdio[1]`
          else
            raise ::ArgumentError, 'unknown option given'
          end
        end
      end
    end

    unless close_others == true
      %x{
        // CRuby's close_others default (false): the fds the program asked
        // to keep across exec reach the child. Opal's fds all carry
        // CLOEXEC at the OS level (node's default), so the spawn side
        // cannot read the flag - it reads the registry IO#close_on_exec=
        // maintains instead, and node duplicates a stdio entry into the
        // child clearing CLOEXEC itself.
        if (Opal.io_keep_on_exec && js_opts.stdio && typeof js_opts.stdio === 'object') {
          for (const fd of Opal.io_keep_on_exec) {
            if (fd > 2) js_opts.stdio[fd] = fd;
          }
        }
      }
    end

    args.map! do |ag|
      ag = `$coerce_to_or_raise(ag, Opal.String, "to_str")`
      raise(::ArgumentError, 'arg contains null byte') if `ag.includes("\x00")`
      # no #inspect here: shell_join_call quotes each word for sh itself,
      # and inspect-quotes would become literal quote characters
      ag
    end

    env = ::ENV.to_h.merge!(env) if merge_env
    js_env = `{}`
    env.each { |k, v| `js_env[k.toString()] = v.toString()` if v }
    `delete js_env["SHELL"]`
    `js_opts.env = js_env`
    `js_opts.shell = true` unless cmdname.match?(/^(\.\/|\/)/)
    if `$platform.alt_sep && !js_opts.shell` &&
       !cmdname.match?("^(\.\\#{`$platform.alt_sep`}|\\#{`$platform.alt_sep`})")
      `js_opts.shell = true`
    end

    # CRuby checks the command's executability before the spawn returns,
    # when the command line reaches exec directly (no shell pattern in
    # the single-string form); a missing command answers ENOENT naming
    # the bare token - and leaves $? at 127 - before spawn ever returns.
    # (The seam skips the check for a command line starting with a POSIX
    # shell builtin word, which takes the shell path like a metacharacter
    # line does - spawn("exit 0") runs.)
    if `$platform.precheck_exec` && !cmdname.match?(/[<>|&;*?\\$(){}\[\]!~\x60'"=]/)
      cmdtok = cmdname.split(/\s+/).first
      # the search honours a PATH the program passed in the env Hash
      bad = `$platform.precheck_exec(#{cmdtok}.toString(), js_env["PATH"] != null ? String(js_env["PATH"]) : null)`
      if `bad != null`
        # spawn leaves the reaped child's 127 in $?; exec leaves $? alone
        unless `js_opts.exec === true`
          `Opal.gvar_set_child_status(#{::Process::Status.new(`{ status: 127, flags: 4 }`, nil)})`
        end
        # Kernel#system (the seam's no_raise caller) answers nil with that
        # 127 status instead of raising: hand back the failed status and
        # skip the spawn (CRuby never runs the shell for a prechecked miss,
        # which is why system writes nothing to stderr).
        if `js_opts.no_raise === true`
          return [cmdname, `{ status: 127, error: null, stdout: '', stderr: '' }`]
        end
        errcode = `bad[0]`
        klass = (Errno.const_get(errcode) rescue Errno::ENOENT)
        raise(klass, `bad[1]`)
      end
    end

    # without out raises error 'Unsupported xstr part: js_return (RuntimeError)', so we need to set out
    # (both seam modes create the child synchronously (uv_spawn), so the
    # umask swap around the call is exactly what the child inherits)
    out = if spawn_umask
            # node's process.umask takes the mode_t as an unsigned word -
            # CRuby's C cast gives the same for negatives
            old_umask = `process.umask(#{spawn_umask & 0xffffffff})`
            begin
              `$platform.process_spawn(#{cmdname}.toString(), #{args}, js_opts)`
            ensure
              `process.umask(#{old_umask})`
            end
          else
            `$platform.process_spawn(#{cmdname}.toString(), #{args}, js_opts)`
          end
    [cmdname, out]
  ensure
    opened_files&.each(&:close)
  end
end

::Opal
