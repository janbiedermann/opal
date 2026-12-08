# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Kernel" do
  fails "Kernel#__dir__ returns the expanded path of the directory when used in the main script" # File.realpath is not available in browsers
  fails "Kernel#__dir__ returns the real name of the directory containing the currently-executing file" # File.realpath is not available in browsers
  fails "Kernel#autoload can autoload in instance_eval" # fixture files cannot be loaded by the browser runtime
  fails "Kernel#autoload when called from included module's method the autoload relative to the included module works" # fixture files cannot be loaded by the browser runtime
  fails "Kernel#autoload_relative can autoload in instance_eval with a file context" # fixture files cannot be loaded by the browser runtime
  fails "Kernel#autoload_relative ignores $LOAD_PATH and uses only relative path resolution" # File.exist? on a built-machine path is not available in the browser runtime
  fails "Kernel#autoload_relative loads the file when the constant is accessed" # fixture files cannot be loaded by the browser runtime
  fails "Kernel#autoload_relative registers a file to load relative to the current file" # File.exist? on a built-machine path is not available in the browser runtime
  fails "Kernel#autoload_relative when Object is frozen raises a FrozenError before defining the constant" # ruby_exe cannot run in the browser runtime
  fails "Kernel#eval raises a LocalJumpError if there is no lambda-style closure in the chain" # ruby_exe is not available in browsers
  fails "Kernel#exit! exits with the given status" # NotImplementedError: NotImplementedError
  fails "Kernel#exit! skips at_exit handlers" # NotImplementedError: NotImplementedError
  fails "Kernel#exit! skips ensure clauses" # NotImplementedError: NotImplementedError
  fails "Kernel#p flushes output if receiver is a File" # NotImplementedError: NotImplementedError
  fails "Kernel#p is not affected by setting $\\, $/ or $," # NotImplementedError: NotImplementedError
  fails "Kernel#pp lazily loads the 'pp' library and delegates the call to that library" # ruby_exe is not available in browsers
  fails "Kernel#warn avoids recursion if Warning#warn is redefined and calls super" # ruby_exe is not available in browsers
  fails "Kernel#warn does not call Warning.warn if self is the Warning module" # ruby_exe is not available in browsers
  fails "Kernel.at_exit allows calling exit inside a handler" # NotImplementedError: NotImplementedError
  fails "Kernel.at_exit calls the nested handler right after the outer one if a handler is nested into another handler" # NotImplementedError: NotImplementedError
  fails "Kernel.at_exit decides the exit status if both at_exit and the main script raise SystemExit" # NotImplementedError: NotImplementedError
  fails "Kernel.at_exit runs after all other code" # NotImplementedError: NotImplementedError
  fails "Kernel.at_exit runs all handlers even if some raise exceptions" # NotImplementedError: NotImplementedError
  fails "Kernel.at_exit runs in reverse order of registration" # NotImplementedError: NotImplementedError
  fails "Kernel.autoload when called from included module's method the autoload relative to the included module works" # fixture files cannot be loaded by the browser runtime
  fails "Kernel.exit! exits with the given status" # NotImplementedError: NotImplementedError
  fails "Kernel.exit! skips at_exit handlers" # NotImplementedError: NotImplementedError
end
