# NOTE: run npm run format-filters after changing this file
opal_filter "language" do
  fails "Global variable $0 is the path given as the main script and the same as __FILE__" # ruby_exe is not available in browsers
  fails "The alias keyword can create a new global variable, synonym of the original" # ruby_exe is not available in browsers
  fails "The alias keyword can override an existing global variable and make them synonyms" # ruby_exe is not available in browsers
  fails "The alias keyword on top level defines the alias on Object" # ruby_exe is not available in browsers
  fails "The alias keyword supports aliasing twice the same global variables" # ruby_exe is not available in browsers
  fails "The break statement in a lambda created at the toplevel returns a value when invoking from a block" # NotImplementedError: NotImplementedError
  fails "The break statement in a lambda created at the toplevel returns a value when invoking from a method" # ruby_exe is not available in browsers
  fails "The break statement in a lambda created at the toplevel returns a value when invoking from the toplevel" # NotImplementedError: NotImplementedError
  fails "The predefined global constant ARGV contains Strings encoded in locale Encoding" # ruby_exe is not available in browsers
  fails "The predefined global constant STDERR has the encodings set by #set_encoding" # ruby_exe is not available in browsers
  fails "The predefined global constant STDIN has the encodings set by #set_encoding" # ruby_exe is not available in browsers
  fails "The predefined global constant STDIN retains the encoding set by #set_encoding when Encoding.default_external is changed" # ruby_exe is not available in browsers
  fails "The predefined global constant STDOUT has the encodings set by #set_encoding" # ruby_exe is not available in browsers
  fails "The return keyword at top level return with argument warns but does not affect exit status" # ruby_exe is not available in browsers
  fails "The return keyword at top level within BEGIN is allowed" # ruby_exe is not available in browsers
  fails "The return keyword at top level within a block within a class is not allowed" # ruby_exe is not available in browsers
end
