# backtick_javascript: true
# helpers: platform, coerce_to, coerce_to_or_nil, coerce_to_or_raise, process_check_id

require 'corelib/process/tms'

module ::Process
  PRIO_PGRP = `$platform.PRIO_PGRP` || nil
  PRIO_PROCESS = `$platform.PRIO_PROCESS` || nil
  PRIO_USER = `$platform.PRIO_USER` || nil

  # TODO: remove Number() once we got BigInt support
  RLIM_INFINITY = `$platform.RLIM_INFINITY` ? `Number($platform.RLIM_INFINITY)` : nil
  RLIM_SAVED_MAX = `$platform.RLIM_SAVED_MAX` ? `Number($platform.RLIM_SAVED_MAX)` : nil
  RLIM_SAVED_CUR = `$platform.RLIM_SAVED_CUR` ? `Number($platform.RLIM_SAVED_CUR)` : nil
  RLIMIT_AS = `$platform.RLIMIT_AS` || nil
  RLIMIT_CORE = `$platform.RLIMIT_CORE` || nil
  RLIMIT_CPU = `$platform.RLIMIT_CPU` || nil
  RLIMIT_DATA = `$platform.RLIMIT_DATA` || nil
  RLIMIT_FSIZE = `$platform.RLIMIT_FSIZE` || nil
  RLIMIT_MEMLOCK = `$platform.RLIMIT_MEMLOCK` || nil
  RLIMIT_NOFILE = `$platform.RLIMIT_NOFILE` || nil
  RLIMIT_NPROC = `$platform.RLIMIT_NPROC` || nil
  RLIMIT_RSS = `$platform.RLIMIT_RSS` || nil
  RLIMIT_STACK = `$platform.RLIMIT_STACK` || nil
  if `$platform.ruby_platform.includes("freebsd")`
    RLIMIT_KQUEUES = `$platform.RLIMIT_KQUEUES` || nil
    RLIMIT_NPTS = `$platform.RLIMIT_NPTS` || nil
    RLIMIT_PIPEBUF = `$platform.RLIMIT_PIPEBUF` || nil
    RLIMIT_SBSIZE = `$platform.RLIMIT_SBSIZE` || nil
    RLIMIT_SWAP = `$platform.RLIMIT_SWAP` || nil
    RLIMIT_UMTXP = `$platform.RLIMIT_UMTXP` || nil
    RLIMIT_VMEM = `$platform.RLIMIT_VMEM` || nil
  elsif `$platform.ruby_platform.includes("linux")`
    RLIMIT_LOCKS = `$platform.RLIMIT_LOCKS` || nil
    RLIMIT_MSGQUEUE = `$platform.RLIMIT_MSGQUEUE` || nil
    RLIMIT_NICE = `$platform.RLIMIT_NICE` || nil
    RLIMIT_RTPRIO = `$platform.RLIMIT_RTPRIO` || nil
    RLIMIT_RTTIME = `$platform.RLIMIT_RTTIME` || nil
    RLIMIT_SIGPENDING = `$platform.RLIMIT_SIGPENDING` || nil
  end
  WNOHANG = 1
  WUNTRACED = 2

  @__clocks__ = []

  class << self
    def __register_clock__(name, func, id = @__clocks__.size)
      # ids follow the Linux clock_gettime(2) numbering when given
      const_set name, id
      @__clocks__[id] = func
    end

    # _fork - not supported, An internal API for fork. Do not call this method directly. But specs test it anyway ...

    def abort(msg = nil)
      # Terminates execution immediately, effectively by calling Kernel.exit(false).
      msg = `$coerce_to_or_raise(msg, Opal.String, "to_str")` if msg
      $stderr << msg if msg
      raise(::SystemExit.new(false, msg))
    end

    def argv0
      # Returns the path given for the main script - the same string as $0,
      # which the runners stamp from the program's argv/OPAL_PROGRAM_NAME
      # and hand out frozen (so the same object answers every call).
      $0
    end

    %x{
      function clock_unit_ms(unit, ms) {
        switch (unit) {
          case 'float_second':      return  (ms / 1000);         // number of seconds as a float (default)
          case 'float_millisecond': return  (ms / 1);            // number of milliseconds as a float
          case 'float_microsecond': return  (ms * 1000);         // number of microseconds as a float
          // (Math.trunc, not |0: the realtime clock's ms count passes 2^31,
          // and its nanoseconds pass 2^53 - the bitmask read garbage)
          case 'second':            return  Math.trunc(ms / 1000);    // number of seconds as an integer
          case 'millisecond':       return  Math.trunc(ms / 1);       // number of milliseconds as an integer
          case 'microsecond':       return  Math.trunc(ms * 1000);    // number of microseconds as an integer
          case 'nanosecond':        return  Math.trunc(ms * 1000000); // number of nanoseconds as an integer
          default: #{::Kernel.raise ::ArgumentError, "unexpected unit: #{`unit`}"}
        }
      }
    }

    def clock_getres(clock_id, unit = :float_second)
      # Returns a clock resolution as determined by POSIX function clock_getres():
      # the documented symbolic base clocks answer their own granularity;
      # the registered numeric ids all run on nanosecond-grade sources.
      ms = case clock_id
           when :GETTIMEOFDAY_BASED_CLOCK_REALTIME,
                :GETRUSAGE_BASED_CLOCK_PROCESS_CPUTIME_ID,
                :GETTIMEOFDAY_BASED_CLOCK_MONOTONIC then 0.001 # 1 microsecond
           when :TIME_BASED_CLOCK_REALTIME,
                :TIME_BASED_CLOCK_MONOTONIC then 1000 # 1 second
           else
             id = if clock_id.is_a?(::Symbol)
                    const_get(clock_id) rescue nil
                  else
                    clock_id
                  end
             raise ::Errno::EINVAL, 'unknown clock_id' unless id && @__clocks__[id]
             0.000001 # 1 nanosecond
           end
      `clock_unit_ms(unit, ms)`
    end

    def clock_gettime(clock_id, unit = :float_second)
      id = if clock_id.is_a?(::Symbol)
             const_get(clock_id) rescue nil
           else
             clock_id
           end
      clock = @__clocks__[id] if id
      ::Kernel.raise(::Errno::EINVAL, "clock_gettime(#{clock_id})") unless clock

      unit ||= :float_second
      `clock_unit_ms(unit, clock())`
    end

    # Detaches the current process from its controlling terminal and runs
    # it in the background as system daemon; returns zero.
    # Ruby implements this via fork(), which we cannot support yet in that way.
    # The argument checks CRuby performs before forking still answer here.
    def daemon(nochdir = nil, noclose = nil)
      unless nochdir == true || nochdir == false || nochdir.nil?
        raise ArgumentError, "expected true or false as nochdir: #{nochdir.inspect}"
      end
      unless noclose == true || noclose == false || noclose.nil?
        raise ArgumentError, "expected true or false as noclose: #{noclose.inspect}"
      end
      raise NotImplementedError, 'Process.daemon is not supported'
    end

    # Avoids the potential for a child process to become a zombie process.
    # Ruby implements this via Threads, which we cannot support yet.
    alias detach __not_implemented__

    if `$platform.getegid`
      def egid
        # Returns the effective group ID for the current process.
        `$platform.getegid()`
      end
    else
      alias egid __not_implemented__
    end

    if `$platform.setegid`
      def egid=(new_egid)
        # Sets the effective group ID for the current process.
        nid = `$process_check_id(new_egid)`
        `$platform.setegid(nid)`
        nid
      end
    else
      alias egid= __not_implemented__
    end

    if `$platform.geteuid`
      def euid
        # Returns the effective user ID for the current process.
        `$platform.geteuid()`
      end
    else
      alias euid __not_implemented__
    end

    if `$platform.seteuid`
      def euid=(new_euid)
        # Sets the effective user ID for the current process.
        nid = `$process_check_id(new_euid)`
        `$platform.seteuid(nid)`
        nid
      end
    else
      alias euid= __not_implemented__
    end

    if `$platform.process_spawn`
      def exec(*args)
        # CRuby replaces this process image with the command. We run the
        # command on this process's own stdio, then exit with its status:
        # the difference from exit is that no at_exit block runs, exactly
        # what exit!-style $platform.exit gives. A failed exec raises the
        # Errno with the bare subject and leaves $? untouched (CRuby's
        # answer, unlike spawn's 127).
        `Opal.io_flush_at_queue_tail()` # CRuby flushes the stdio buffers on exec
        cmdname, out = ::Opal.process_spawn_opts_and_execute(
          args,
          `{ stdio: [#{$stdin.fileno}, #{$stdout.fileno}, #{$stderr.fileno}], wait: true, exec: true }`
        )
        errcode = `out.error && (typeof out.error === 'string' ? out.error : String(out.error.code || 'EINVAL'))`
        if `errcode`
          klass = (Errno.const_get(errcode) rescue Errno::ENOENT)
          raise(klass, `out.exec_subject || cmdname.toString()`)
        end
        st = `out.status`
        if st.nil?
          # signal death: the wait status CRuby would carry
          sig = `out.signal`
          if `sig != null`
            st = 128 + (::Signal.list[`String(out.signal).replace(/^SIG/, '')`] || 9)
          else
            st = 1
          end
        end
        `$platform.exit(#{st})`
      end
    else
      alias exec __not_implemented__
    end

    def exit(status = true)
      # Initiates termination of the Ruby script by raising SystemExit;
      # the exception may be caught.
      # Returns exit status status to the underlying operating system.
      raise(::SystemExit.new(status, 'exit'))
    end

    def exit!(status = false)
      # Exits the process immediately; no exit handlers are called.
      # Returns exit status status to the underlying operating system.

      status = if status == true
                 0
               elsif status == false
                 1
               else
                 `$coerce_to(status, #{::Integer}, 'to_int')`
               end

      `$platform.exit(status)`
    end

    if `$platform.process_fork && $platform.process_is_primary` &&
       `$platform.process_is_worker && $platform.process_worker_pid`
      def fork(&block)
        # Creates a child process.
        `var worker`
        if block_given?
          %x{
            if ($platform.process_is_primary()) {
              worker = $platform.process_fork();
              return $platform.process_worker_pid(worker);
            } else if ($platform.process_is_worker()) {
              #{yield}
            }
          }
        else
          %x{
            if ($platform.process_is_primary()) {
              worker = $platform.process_fork();
              return $platform.process_worker_pid(worker);
            }
          }
        end
      end
    else
      alias fork __not_implemented__
    end

    if `$platform.getpgid`
      def getpgid(pid)
        # Returns the process group ID for the given process ID pid
        pid = `$coerce_to_or_raise(pid, Opal.Integer, "to_int")`
        Integer(`$platform.getpgid(pid)`)
      end

      def getpgrp
        # Returns the process group ID for the current process
        getpgid(0)
      end
    else
      alias getpgid __not_implemented__
      alias getpgrp __not_implemented__
    end

    if `$platform.getpriority`
      def getpriority(kind, id)
        # Returns the scheduling priority for specified process, process group, or user.
        kind = `$coerce_to_or_raise(kind, Opal.Integer, "to_int")`
        id = `$coerce_to_or_raise(id, Opal.Integer, "to_int")`
        Integer(`$platform.getpriority(kind, id)`)
      end
    else
      alias getpriority __not_implemented__
    end

    %x{
      // (an Opal x-string temp read of a JS null compiles to `v ??= nil`
      // first, so the null check has to stay inside the JavaScript)
      function $rlimit_or_inf(v, inf) { return v == null ? inf : v; }
    }

    def rlimit_resource(resource)
      # CRuby's rlimit id argument: an Integer, a String/Symbol name (the
      # RLIMIT_ prefix is implicit), or an object going through #to_str
      # first and #to_int only when that misses.
      return resource if resource.is_a?(::Integer)
      name = nil
      %x{
        if (resource.$$is_string) {
          name = resource;
        } else {
          var s = $coerce_to_or_nil(resource, Opal.String, 'to_str');
          if (s != null && s !== nil) name = s;
        }
      }
      unless name
        return `$coerce_to_or_raise(resource, Opal.Integer, "to_int")`
      end
      id = `Opal.Process["RLIMIT_" + name.toString()]`
      raise(::ArgumentError, "invalid resource name: #{name}") if `id === undefined`
      id
    end

    if `$platform.getrlimit`
      def getrlimit(resource)
        # Returns a 2-element array of the current (soft) limit and
        # maximum (hard) limit for the given resource. CRuby's message
        # for an unknown name is 'invalid resource name: NAME'.
        rsrc = rlimit_resource(resource)
        result = `$platform.getrlimit(rsrc)`
        raise(::Errno::EINVAL, 'invalid resource') if `result == null`
        inf = (1 << 64) - 1
        # the seam answers null for "unlimited"; RLIM_INFINITY as a Ruby
        # Integer (the JS number would round to 2**64)
        [`$rlimit_or_inf(result.cur, inf)`, `$rlimit_or_inf(result.max, inf)`]
      end
    else
      alias getrlimit __not_implemented__
    end

    if `$platform.getsid`
      def getsid(process_id = nil)
        # Returns the session ID of the given process ID pid,
        # or of the current process if not given.
        process_id = if process_id
                       `$coerce_to_or_raise(process_id, Opal.Integer, "to_int")`
                     else
                       pid
                     end
        `$platform.getsid(process_id)`
      end
    else
      alias getsid __not_implemented__
    end

    if `$platform.getgid`
      def gid
        # Returns the (real) group ID for the current process
        `$platform.getgid()`
      end
    else
      alias gid __not_implemented__
    end

    if `$platform.setgid`
      def gid=(new_gid)
        # Sets the group ID for the current process to new_gid.
        nid = `$process_check_id(new_gid)`
        `$platform.setgid(nid)`
        nid
      end
    else
      alias gid= __not_implemented__
    end

    if `$platform.getgroups`
      def groups
        # Returns an array of the group IDs in the supplemental
        # group access list for the current process
        `$platform.getgroups()`
      end
    else
      alias groups __not_implemented__
    end

    if `$platform.setgroups`
      def groups=(ary)
        # Sets the supplemental group access list to the given array of group IDs.
        `$platform.setgroups(ary)`
        ary
      end
    else
      alias groups= __not_implemented__
    end

    if `$platform.initgroups`
      def initgroups(name, gid)
        # Sets the supplemental group access list; the new list includes:
        # The group IDs of those groups to which the user given by username belongs.
        # The group ID gid
        name = `$coerce_to_or_raise(name, Opal.String, "to_str")`
        gid = `$coerce_to_or_raise(gid, Opal.Integer, "to_int")`
        `$platform.initgroups(name.toString(), gid)`
      end
    else
      alias initgroups __not_implemented__
    end

    if `$platform.kill`
      def kill(signal, *ids)
        # Sends a signal to each process specified by ids
        # (which must specify at least one ID);
        # returns the count of signals sent.
        if signal.is_a?(::Integer)
          signame = signal == 0 ? '0' : ::Signal.list.key(signal)
          raise(::ArgumentError, 'unknown signal') unless signame
        elsif signal.is_a?(::String)
          signal = signal[1..] if signal[0] == '-'
          raise(::ArgumentError, 'unknown signal') if signal != signal.upcase
          signal = signal[3..] if signal.start_with?('SIG')
          raise(::ArgumentError, 'unknown signal') unless ::Signal.list.key?(signal)
          signame = signal
        else
          raise(::ArgumentError, 'signal must be Integer or String')
        end
        own_pid = pid
        count = 0
        ids.each do |pd|
          if pd == own_pid
            # CRuby runs a registered Signal.trap handler synchronously at
            # the kill call - the handler's #caller shows this frame.
            handler = `$platform.process_trap_get ? $platform.process_trap_get(#{signame}.toString()) : null`
            if `handler != null && handler !== nil`
              handler.call(signame)
              count += 1
              next
            end
            # trap(sig, :IGNORE) installs SIG_IGN: the signal is dropped.
            # trap(sig, nil) installs a DO-NOTHING handler (same effect for
            # a self-signal). trap(sig, :DEFAULT) restores CRuby's OWN
            # startup handler - the same disposition as never trapping.
            disp = `$platform.process_trap_disposition ? $platform.process_trap_disposition(#{signame}.toString()) : null`
            if `disp === 'ignore'`
              count += 1
              next
            end
            # CRuby's own startup handler (Init_signal) decides: it installs
            # its raising handler for INT/HUP/QUIT/TERM/ALRM/USR1/USR2 -
            # Interrupt for SIGINT, SignalException for the others - treats
            # SIGPIPE/SIGSYS as no-ops, never raises for SIGCHLD, and leaves
            # the rest at SIG_DFL for the OS.
            case signame
            when 'INT'
              raise(::Interrupt)
            when 'HUP', 'QUIT', 'TERM', 'ALRM', 'USR1', 'USR2'
              raise(::SignalException, signame)
            when 'PIPE', 'SYS', 'CHLD', 'CLD', 'CONT', 'WINCH', 'EXIT'
              count += 1
              next
            end
            raise(::Errno::ESRCH) if `$platform.kill(pd, #{signame}.toString()) === 'ESRCH'`
            count += 1
            next
          end
          # ESRCH must reach the caller: ruby/spec uses kill(0, pid) as the
          # "process is gone" probe after waiting for it
          raise(::Errno::ESRCH) if `$platform.kill(pd, #{signame}.toString()) === 'ESRCH'`
          count += 1
        end
        count
      end
    else
      alias kill __not_implemented__
    end

    # Returns a Process::Status object representing the most recently
    # exited child process in the current thread, or nil if none.
    def last_status
      $?
    end

    if `$platform.sysconf`
      def maxgroups
        # Returns the maximum number of group IDs allowed in the supplemental group access list
        return @maxgroups if @maxgroups
        # TODO: remove Number() below, once we got BigInt support
        `Number($platform.sysconf($platform.SC_NGROUPS_MAX))`
      end
    else
      alias maxgroups __not_implemented__
    end

    if `$platform.setgroups` # thats what ruby does
      def maxgroups=(num)
        # Sets the maximum number of group IDs allowed in the supplemental group access list.
        max = maxgroups
        num = max if num > max
        @maxgroups = num
      end
    else
      alias maxgroups= __not_implemented__
    end

    if `$platform.getpid`
      def pid
        # Returns the process ID of the current process.
        `$platform.getpid()`
      end
    else
      alias pid __not_implemented__
    end

    if `$platform.getppid`
      def ppid
        # Returns the process ID of the parent of the current process.
        `$platform.getppid()`
      end
    else
      alias ppid __not_implemented__
    end

    if `$platform.setpgid`
      def setpgid(pid, pgid)
        # Sets the process group ID for the process given by process ID pid to pgid.
        pid = `$coerce_to_or_raise(pid, Opal.Integer, "to_int")`
        pgid = `$coerce_to_or_raise(pgid, Opal.Integer, "to_int")`
        `$platform.setpgid(pid, pgid)`
      end
    else
      alias setpgid __not_implemented__
    end

    def setpgrp
      # Equivalent to setpgid(0, 0)
      setpgid(0, 0)
    end

    if `$platform.setpriority`
      def setpriority(kind, id, prio)
        # See Process.getpriority.
        kind = `$coerce_to_or_raise(kind, Opal.Integer, "to_int")`
        id = `$coerce_to_or_raise(id, Opal.Integer, "to_int")`
        prio = `$coerce_to_or_raise(prio, Opal.Integer, "to_int")`
        `$platform.setpriority(kind, id, prio)`
      end
    else
      alias setpriority __not_implemented__
    end

    if `$platform.setproctitle`
      def setproctitle(string)
        # Sets the process title that appears on the ps(1) command.
        # Not necessarily effective on all platforms.
        `$platform.setproctitle(string.toString())`
        string
      end
    else
      alias setproctitle __not_implemented__
    end

    if `$platform.setrlimit`
      def setrlimit(resource, cur, max = nil)
        # Sets limits for the current process for the given resource
        # to cur_limit (soft limit) and max_limit (hard limit); returns nil.
        rsrc = rlimit_resource(resource)
        cur = `$coerce_to_or_raise(cur, Opal.Integer, "to_int")`
        max = max.nil? ? cur : `$coerce_to_or_raise(max, Opal.Integer, "to_int")`
        res = `$platform.setrlimit(rsrc, cur, max)`
        raise(::Errno::EINVAL, 'invalid resource') if `res === false`
        nil
      end
    else
      alias setrlimit __not_implemented__
    end

    if `$platform.setsid`
      def setsid
        # Establishes the current process as a new session and process group leader,
        # with no controlling tty; returns the session ID.
        `$platform.setsid()`
      end
    else
      alias setsid __not_implemented__
    end

    if `$platform.process_spawn`
      def spawn(*args)
        # Creates a new child process by doing one of the following in that process
        # - Passing string command_line to the shell.
        # - Invoking the executable at exe_path

        _cmdname, out = ::Opal.process_spawn_opts_and_execute(
          args,
          `{ stdio: [#{$stdin.fileno}, #{$stdout.fileno}, #{$stderr.fileno}], wait: false }`
        )
        # the sentinel seam answers a string Errno code when the shell could
        # not exec the command: CRuby has already reaped that child (its
        # Process.wait then raises ECHILD) and raises after leaving the
        # shell's exit status in $?; a fast clean exit stays managed for
        # Process.wait. SystemCallError prepends strerror to the message it
        # is given, so pass only the subject, like CRuby's spawn does.
        if `out.error && typeof out.error == 'string'`
          # $? keeps exit 127 whatever the shell answered: that is the code
          # CRuby's failed spawn child exits with, and the specs check it
          `Opal.gvar_set_child_status(#{::Process::Status.new(`{ status: 127, flags: 4 }`, `out.pid`)})`
          errcode = `out.error.toString()`
          klass = (Errno.const_get(errcode) rescue Errno::ENOENT)
          raise(klass, `out.exec_subject || #{cmdname}.toString()`)
        end
        return nil if `out.error`
        `out.pid == null ? nil : out.pid`
      end
    else
      alias spawn __not_implemented__
    end

    def times
      # Returns a Process::Tms structure that contains user and system CPU times
      # for the current process, and for its children processes
      t = ::Time.now.to_f
      ::Process::Tms.new(t, t, t, t)
    end

    if `$platform.getuid`
      def uid
        # Returns the (real) user ID of the current process.
        `$platform.getuid()`
      end
    else
      alias uid __not_implemented__
    end

    if `$platform.setuid`
      def uid=(new_uid)
        # Sets the (user) user ID for the current process to new_uid.
        nid = `$process_check_id(new_uid)`
        `$platform.setuid(nid)`
        nid
      end
    else
      alias uid= __not_implemented__
    end

    if `$platform.waitpid`
      def wait(pid = -1, flags = 0)
        # Waits for a suitable child process to exit, returns its process ID,
        # and sets $? to a Process::Status object containing information on
        # that process. Which child it waits for depends on the value of the given pid.
        pid = `$coerce_to_or_raise(pid, Opal.Integer, "to_int")`
        wp, status = wait2(pid, flags)
        `if (status !== nil) Opal.gvar_set_child_status(status)`
        wp
      end

      def wait2(pid = -1, flags = 0)
        # Like Process.waitpid, but returns an array containing
        # the integer pid and a Process::Status object for that child process
        result = `$platform.waitpid(pid, flags)`
        raise Errno::ECHILD if `result.pid == -1 && result.errno == 10`
        return [nil, nil] if `result.pid === null`
        pid = `result.pid`
        status = ::Process::Status.new(
          `{ status: result.status, flags: result.exited ? 4 : (result.signal == null ? 0 : 8), signal: result.signal }`,
          pid
        )
        `Opal.gvar_set_child_status(status)`
        [pid, status]
      end

      def waitall
        # Waits for all children, returns an array of 2-element arrays;
        # each subarray contains the integer pid and Process::Status
        # status for one of the reaped child processes
        res = []
        while true
          begin
            res << wait2
          rescue Errno::ECHILD
            break
          end
        end
        res
      end

      alias waitpid2 wait2
    else
      alias wait __not_implemented__
      alias wait2 __not_implemented__
      alias waitall __not_implemented__
    end

    alias waitpid wait

    def warmup
      # Notify the Ruby virtual machine that the boot sequence is finished,
      # and that now is a good time to optimize the application.
      # This is useful for long running applications.
      true
    end
  end

  # The Linux clock_gettime(2) ids; the coarse/raw/boottime variants ride
  # the same node sources (performance.now / Date.now), and the CPU clocks
  # exist only where the platform reports process CPU time.
  __register_clock__(:CLOCK_REALTIME, `$platform.clock_realtime`, 0)
  __register_clock__(:CLOCK_REALTIME_COARSE, `$platform.clock_realtime`, 5)
  if `$platform.clock_monotonic`
    __register_clock__(:CLOCK_MONOTONIC, `$platform.clock_monotonic`, 1)
    __register_clock__(:CLOCK_MONOTONIC_RAW, `$platform.clock_monotonic`, 4)
    __register_clock__(:CLOCK_MONOTONIC_COARSE, `$platform.clock_monotonic`, 6)
    __register_clock__(:CLOCK_BOOTTIME, `$platform.clock_monotonic`, 7)
  end
  if `$platform.clock_cputime`
    __register_clock__(:CLOCK_PROCESS_CPUTIME_ID, `$platform.clock_cputime`, 2)
    __register_clock__(:CLOCK_THREAD_CPUTIME_ID, `$platform.clock_cputime`, 3)
  end
end
