# NOTE: run npm run format-filters after changing this file
opal_filter "ObjectSpace" do
  fails "ObjectSpace.define_finalizer raises ArgumentError trying to define a finalizer on a non-reference" # Symbol==String residue
  fails "ObjectSpace.define_finalizer warns if the finalizer has the object as the receiver" # proc closures are not inspectable
  fails "ObjectSpace.define_finalizer warns if the finalizer was a block in the receiver" # block closures are not inspectable
  fails "ObjectSpace.each_object finds an object stored in a local variable captured in a Proc#binding" # eval on a Proc#binding is unsupported (Binding-eval model gap)
  fails "ObjectSpace.each_object finds an object stored in a thread local" # NotImplementedError: Thread creation not available
end
