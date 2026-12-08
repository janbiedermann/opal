# NOTE: run npm run format-filters after changing this file
opal_filter "Module" do
  fails "Module#autoload_relative can load nested directory paths" # File.exist? on a built-machine path is not available in the browser runtime
  fails "Module#autoload_relative loads the registered file when the constant is accessed" # fixture files cannot be loaded by the browser runtime
  fails "Module#autoload_relative registers a file to load relative to the current file the first time the named constant is accessed" # File.exist? on a built-machine path is not available in the browser runtime
  fails "Module#const_source_location does not search the singleton class of a Class or Module" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location raises a NameError if only '::' is passed" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location raises a NameError if the name does not start with a capital letter" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location raises a NameError if the name includes two successive scope separators" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location raises a NameError if the name starts with a non-alphabetic character" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location raises a TypeError if conversion to a String by calling #to_str fails" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location return empty path if constant defined in C code" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location returns nil if no constant is defined in the search path" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location returns nil if the constant is defined in the receiver's superclass and the inherit flag is false" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location returns nil when the receiver is a Class, the constant is defined at toplevel and the inherit flag is false" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location returns nil when the receiver is a Module, the constant is defined at toplevel and the inherit flag is false" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location returns updated location from const_set" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location with dynamically assigned constants returns path to a toplevel constant when the receiver is a Class" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location with dynamically assigned constants returns path to a toplevel constant when the receiver is a Module" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location with dynamically assigned constants searches a path in a module included in the immediate class before the superclass" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location with dynamically assigned constants searches a path in a module included in the superclass" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location with dynamically assigned constants searches a path in the immediate class or module first" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location with dynamically assigned constants searches a path in the superclass before a module included in the superclass" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location with dynamically assigned constants searches a path in the superclass chain" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#const_source_location works for eval with a given line" # ruby_exe probes and fixture files are not available in browsers
  fails "Module#define_method when name is not a special private name given an UnboundMethod and called from the target module sets the visibility of the method to the current visibility" # the spec fixtures fail to load in the browser runtime
  fails "Module#extend_object extends the given object with its constants and methods by default" # the spec fixtures fail to load in the browser runtime
  fails "Module#instance_methods makes a private Object instance method public in Kernel" # the spec fixtures fail to load in the browser runtime
  fails "Module#private makes a public Object instance method private in Kernel" # the spec fixtures fail to load in the browser runtime
  fails "Module#private makes a public Object instance method private in a new module" # the spec fixtures fail to load in the browser runtime
  fails "Module#protected makes a public Object instance method protected in Kernel" # the spec fixtures fail to load in the browser runtime
  fails "Module#protected makes a public Object instance method protected in a new module" # the spec fixtures fail to load in the browser runtime
  fails "Module#public makes a private Object instance method public in Kernel" # the spec fixtures fail to load in the browser runtime
  fails "Module#public makes a private Object instance method public in a new module" # the spec fixtures fail to load in the browser runtime
end
