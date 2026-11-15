# NOTE: run npm run format-filters after changing this file
opal_filter "UnboundMethod" do
  fails "UnboundMethod#clone copies the finalizer" # ObjectSpace.define_finalizer + GC-at-exit finalization of UnboundMethod objects is not ported
  fails "UnboundMethod#dup copies the finalizer" # ObjectSpace.define_finalizer + GC-at-exit finalization of UnboundMethod objects is not ported
  fails "UnboundMethod#source_location sets the first value to the path of the file in which the method was defined" # Opal identifies files by their requirable name: source_location carries it, as __FILE__ does; CRuby loads a require_relative'd fixture by its real path, so this realpath expectation is the foreign spelling
  fails "UnboundMethod#to_s returns a String including all details" # Expected "#<UnboundMethod:0x10a92>".start_with? "#<UnboundMethod: UnboundMethodSpecs::Methods(UnboundMethodSpecs::Mod)#from_mod" to be truthy but was false
end
