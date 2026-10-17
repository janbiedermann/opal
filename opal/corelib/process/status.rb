# backtick_javascript: true
# helpers: platform, coerce_to_or_raise

module ::Process
  class Status
    # status interpretation flags:
    # PROCESS_CONTINUED  1
    # PROCESS_COREDUMPED 2
    # PROCESS_EXITED     4
    # PROCESS_SIGNALED   8
    # PROCESS_STOPPED   16

    def self.wait(pid = -1, flags = 0)
      # Like Process.wait, but returns a Process::Status object (instead of
      # an integer pid or nil); unlike Process.wait it never touches $?.
      # With no child to wait for CRuby wraps the failed waitpid(2) into a
      # Status answering pid -1 and the exit-0 shape, not an ECHILD raise.
      pid = `$coerce_to_or_raise(pid, Opal.Integer, "to_int")`
      result = `$platform.waitpid(pid, flags)`
      return nil if `result.pid === null` # WNOHANG: the child is still running
      if `result.pid === -1`
        return new(`{ status: 0, flags: 4, signal: null }`, -1)
      end
      new(
        `{ status: result.status, flags: result.exited ? 4 : (result.signal == null ? 0 : 8), signal: result.signal }`,
        `result.pid`
      )
    end

    def initialize(status, pid)
      # status must be a JS object with keys:
      #   status: return code, integer
      #   flags: see flags above, integer, for normal exit use 4
      #   signal: only used if flags SIGNALED or STOPPED are used, integer
      @status = status
      @pid = pid
    end

    def ==(other)
      # Returns whether the value of to_i == other
      to_i == other
    end

    # Returns true if the process generated a coredump when it terminated, false if not.
    def coredump?
      @status.JS[:flags] & 2 == 2
    end

    # Returns true if the process exited normally (for example using an exit()
    # call or finishing the program), false if not.
    def exited?
      @status.JS[:flags] & 4 == 4
    end

    def exitstatus
      # Returns the least significant eight bits of the return code of the process if it has exited
      `#{@status.JS[:status]} ?? nil` if exited?
    end

    def inspect
      "#<Process::Status: #{to_s}>"
    end

    attr_reader :pid # Returns the process ID of the process

    # Returns true if the process terminated because of an uncaught signal, false otherwise.
    def signaled?
      @status.JS[:flags] & 8 == 8
    end

    # Returns true if this process is stopped, and if the corresponding wait call
    # had the Process::WUNTRACED flag set, false otherwise.
    def stopped?
      @status.JS[:flags] & 16 == 16
    end

    # Returns the number of the signal that caused the process to stop, or nil if the process is not stopped.
    def stopsig
      @status.JS[:signal] if stopped?
    end

    def success?
      # Returns:
      #   true if the process has completed successfully and exited.
      #   false if the process has completed unsuccessfully and exited.
      #   nil if the process has not exited.
      exited? ? @status.JS[:status] == 0 : nil
    end

    # Returns the number of the signal that caused the process to terminate
    # or nil if the process was not terminated by an uncaught signal.
    def termsig
      @status.JS[:signal] if signaled?
    end

    def to_i
      # The wait status word, as waitpid() reports it: the exit status in the
      # high byte and the signal that ended the process in the low one.
      ((exitstatus || 0) << 8) | (termsig || 0)
    end

    def >>(digits)
      # Shifts the status word right by digits bits, to pull out the signal
      # number (status >> 8) or the exit status (status >> 16).
      to_i >> digits.to_i
    end

    def to_s
      if signaled?
        "pid #{@pid} #{::Signal.signame(termsig)} (signal #{termsig})"
      else
        "pid #{@pid} exit #{exitstatus}"
      end
    end
  end
end
