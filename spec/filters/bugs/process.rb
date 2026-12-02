# NOTE: run npm run format-filters after changing this file
opal_filter "Process" do
  fails "Process#last_status returns nil if no child process has been ever executed in the current thread" # Thread.new (the thread-local $?) is the shim's NotImplementedError
  fails "Process.daemon changes directory to the root directory if the first argument is false" # Process.daemon raises NotImplementedError
  fails "Process.daemon changes directory to the root directory if the first argument is nil" # Process.daemon raises NotImplementedError
  fails "Process.daemon changes directory to the root directory if the first argument is not given" # Process.daemon raises NotImplementedError
  fails "Process.daemon does not change to the root directory if the first argument is true" # Process.daemon raises NotImplementedError
  fails "Process.daemon does not run existing at_exit handlers when daemonizing" # Process.daemon raises NotImplementedError
  fails "Process.daemon has a different PID after daemonizing" # Process.daemon raises NotImplementedError
  fails "Process.daemon has a different process group after daemonizing" # Process.daemon raises NotImplementedError
  fails "Process.daemon returns 0" # Process.daemon raises NotImplementedError
  fails "Process.daemon runs at_exit handlers when the daemon exits" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is false does not close open files" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is false redirects stderr to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is false redirects stdin to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is false redirects stdout to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is nil does not close open files" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is nil redirects stderr to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is nil redirects stdin to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is nil redirects stdout to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is not given does not close open files" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is not given redirects stderr to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is not given redirects stdin to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is not given redirects stdout to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is true does not close open files" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is true does not redirect stderr to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is true does not redirect stdin to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.daemon when the second argument is true does not redirect stdout to /dev/null" # Process.daemon raises NotImplementedError
  fails "Process.detach calls #to_int to implicitly convert non-Integer pid to Integer" # Process.detach returns a Thread (no Thread creation)
  fails "Process.detach produces the exit Process::Status as the thread value" # Process.detach returns a Thread (no Thread creation)
  fails "Process.detach provides a #pid method on the returned thread which returns the PID" # Process.detach returns a Thread (no Thread creation)
  fails "Process.detach raises TypeError when #to_int returns non-Integer value" # Process.detach returns a Thread (no Thread creation)
  fails "Process.detach raises TypeError when pid argument does not have #to_int method" # Process.detach returns a Thread (no Thread creation)
  fails "Process.detach reaps the child process's status automatically" # Process.detach returns a Thread (no Thread creation)
  fails "Process.detach returns a thread" # Process.detach returns a Thread (no Thread creation)
  fails "Process.detach sets the :pid thread-local to the PID" # Process.detach returns a Thread (no Thread creation)
  fails "Process.detach tolerates not existing child process pid" # Process.detach returns a Thread (no Thread creation)
  fails "Process.exit raises the SystemExit in the main thread if it reaches the top-level handler of another thread" # Thread.new (the thread-local $?) is the shim's NotImplementedError
  fails "Process.exit! exits when called from a fiber" # the example runs exit! in Thread.new/Fiber.new, both unavailable
  fails "Process.exit! exits when called from a thread" # the example runs exit! in Thread.new/Fiber.new, both unavailable
  fails "Process.kill accepts a String as signal name" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill accepts a Symbol as a signal name" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill accepts a signal name with the 'SIG' prefix" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill accepts a signal name without the 'SIG' prefix" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill accepts an Integer as a signal value" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill calls #to_int to coerce the pid to an Integer" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill returns the number of processes signaled" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill runs a registered signal handler later on the main Thread if called with the current process PID on a non-main Thread" # Process.kill from a non-main Thread needs Thread.new
  fails "Process.kill signals multiple processes" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill signals the process group if the PID is zero" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill signals the process group if the full signal name starts with a minus sign" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill signals the process group if the short signal name starts with a minus sign" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.kill signals the process group if the signal number is negative" # the Signalizer fixture runs ruby_exe in a thread
  fails "Process.setsid establishes this process as a new session and process group leader" # Process.setsid raises NotImplementedError
  fails "Process.spawn defaults :close_others to false" # the spec's IO.pipe data cannot cross into the child (emulated pipe)
  fails "Process.spawn raises an ArgumentError when passed a string key in options" # Symbol is String: the argument cannot be refused as a non-String
  fails "Process.spawn when passed close_others: false does not close file descriptors >= 3 in the child process if fds are set close_on_exec=false" # the spec's IO.pipe data cannot cross into the child (emulated pipe)
  fails "Process.spawn with a command array raises a TypeError if an element in the Array does not respond to #to_str" # Symbol is String: the argument cannot be refused as a non-String
  fails "Process.spawn with a single argument raises a TypeError if the argument does not respond to #to_str" # Symbol is String: the argument cannot be refused as a non-String
  fails "Process.spawn with multiple arguments raises a TypeError if an argument does not respond to #to_str" # Symbol is String: the argument cannot be refused as a non-String
  fails "Process.wait doesn't block if no child is available when WNOHANG is used" # the example sets up its child with Process.fork
  fails "Process.wait2 returns nil if the child process is still running when given the WNOHANG flag" # a write-mode IO.popen child spawns lazily at the first write/close (a synchronous runner cannot stream stdin to an async child), so no child pid exists to wait on
  fails "Process.waitall with Fiber scheduler waits for each child through the scheduler" # uninitialized constant Fiber
end
