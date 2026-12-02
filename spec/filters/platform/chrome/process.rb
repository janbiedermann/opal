# NOTE: run npm run format-filters after changing this file
opal_filter "Process" do
  fails "Process.argv0 is the path given as the main script and the same as __FILE__" # NotImplementedError: NotImplementedError
  fails "Process.clock_gettime supports the platform clocks mentioned in the documentation CLOCK_PROCESS_CPUTIME_ID" # NameError: uninitialized constant Process::CLOCK_PROCESS_CPUTIME_ID
  fails "Process.clock_gettime supports the platform clocks mentioned in the documentation CLOCK_THREAD_CPUTIME_ID" # NameError: uninitialized constant Process::CLOCK_THREAD_CPUTIME_ID
  fails "Process.exit! exits with the given status" # NotImplementedError: NotImplementedError
  fails "Process.exit! skips at_exit handlers" # NotImplementedError: NotImplementedError
  fails "Process.exit! skips ensure clauses" # NotImplementedError: NotImplementedError
  fails "Process.getpgid coerces the argument to an Integer" # NotImplementedError: NotImplementedError
  fails "Process.getpgid returns the process group ID for the calling process id when passed 0" # NotImplementedError: NotImplementedError
  fails "Process.getpgid returns the process group ID for the given process id" # NotImplementedError: NotImplementedError
  fails "Process.getrlimit returns a two-element Array of Integers" # NotImplementedError: NotImplementedError
  fails "Process.getrlimit when passed a String coerces the short name into the full RLIMIT_ prefixed name" # NotImplementedError: NotImplementedError
  fails "Process.getrlimit when passed a String raises ArgumentError when passed an unknown resource" # Expected ArgumentError but got: NotImplementedError
  fails "Process.getrlimit when passed a Symbol coerces the short name into the full RLIMIT_ prefixed name" # NotImplementedError: NotImplementedError
  fails "Process.getrlimit when passed a Symbol raises ArgumentError when passed an unknown resource" # Expected ArgumentError but got: NotImplementedError
  fails "Process.getrlimit when passed an Object calls #to_int to convert to an Integer" # Mock 'process getrlimit integer' expected to receive to_int("any_args") exactly 1 times but received it 0 times
  fails "Process.getrlimit when passed an Object raises a TypeError if #to_int does not return an Integer" # Expected TypeError but got: NotImplementedError
  fails "Process.getrlimit when passed on Object calls #to_int if #to_str does not return a String" # Mock 'process getrlimit string' expected to receive to_str("any_args") exactly 1 times but received it 0 times
  fails "Process.getrlimit when passed on Object calls #to_str to convert to a String" # Mock 'process getrlimit string' expected to receive to_str("any_args") exactly 1 times but received it 0 times
  fails "Process.maxgroups returns the maximum number of gids allowed in the supplemental group access list" # NotImplementedError: NotImplementedError
  fails "Process.maxgroups sets the maximum number of gids allowed in the supplemental group access list" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'AS' into RLIMIT_AS" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'CORE' into RLIMIT_CORE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'CPU' into RLIMIT_CPU" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'DATA' into RLIMIT_DATA" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'FSIZE' into RLIMIT_FSIZE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'MEMLOCK' into RLIMIT_MEMLOCK" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'MSGQUEUE' into RLIMIT_MSGQUEUE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'NICE' into RLIMIT_NICE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'NOFILE' into RLIMIT_NOFILE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'NPROC' into RLIMIT_NPROC" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'RSS' into RLIMIT_RSS" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'RTPRIO' into RLIMIT_RTPRIO" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'RTTIME' into RLIMIT_RTTIME" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'SIGPENDING' into RLIMIT_SIGPENDING" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String coerces 'STACK' into RLIMIT_STACK" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a String raises ArgumentError when passed an unknown resource" # Expected ArgumentError but got: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :AS into RLIMIT_AS" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :CORE into RLIMIT_CORE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :CPU into RLIMIT_CPU" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :DATA into RLIMIT_DATA" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :FSIZE into RLIMIT_FSIZE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :MEMLOCK into RLIMIT_MEMLOCK" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :MSGQUEUE into RLIMIT_MSGQUEUE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :NICE into RLIMIT_NICE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :NOFILE into RLIMIT_NOFILE" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :NPROC into RLIMIT_NPROC" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :RSS into RLIMIT_RSS" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :RTPRIO into RLIMIT_RTPRIO" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :RTTIME into RLIMIT_RTTIME" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :SIGPENDING into RLIMIT_SIGPENDING" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol coerces :STACK into RLIMIT_STACK" # NotImplementedError: NotImplementedError
  fails "Process.setrlimit when passed a Symbol raises ArgumentError when passed an unknown resource" # Expected ArgumentError but got: NotImplementedError
  fails "Process.wait waits for a child whose process group ID is that of the calling process" # NotImplementedError: NotImplementedError
  fails "Process.waitpid returns nil when the process has not yet completed and WNOHANG is specified" # NotImplementedError: NotImplementedError
  fails "Process::Constants has the correct constant values on Linux" # NameError: uninitialized constant Process::WUNTRACED
end
