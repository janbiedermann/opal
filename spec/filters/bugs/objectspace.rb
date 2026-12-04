# NOTE: run npm run format-filters after changing this file
opal_filter "ObjectSpace" do
  fails "ObjectSpace.define_finalizer raises ArgumentError trying to define a finalizer on a non-reference" # the spec's non-reference is a Symbol, and Symbol is String - a String answers a real object here
  fails "ObjectSpace.define_finalizer warns if the finalizer has the object as the receiver" # a proc literal's capture-time self is never stamped on the JS function, so the receiver-reference is unobservable (only Method#receiver is)
  fails "ObjectSpace.define_finalizer warns if the finalizer was a block in the receiver" # a passed block's capture-time self is never stamped on the JS function, so the receiver-reference is unobservable
  fails "ObjectSpace.each_object finds an object stored in a local variable captured in a Proc#binding" # eval on a Proc#binding is unsupported (Binding-eval model gap)
  fails "ObjectSpace.each_object finds an object stored in a thread local" # NotImplementedError: Thread creation not available
end
