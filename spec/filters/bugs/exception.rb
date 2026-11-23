# NOTE: run npm run format-filters after changing this file
opal_filter "Exception" do
  fails "An Exception reaching the top level is printed on STDERR" # NoMethodError: undefined method `tmp' for #<MSpecEnv:0x830fa>
  fails "An Exception reaching the top level the Exception#cause is printed to STDERR with backtraces" # NoMethodError: undefined method `tmp' for #<MSpecEnv:0x830fa>
  fails "An Exception reaching the top level with a custom backtrace is printed on STDERR" # NoMethodError: undefined method `tmp' for #<MSpecEnv:0x830fa>
  fails "Exception#cause is set for internal errors caused by user errors" # Expected ZeroDivisionError but no exception was raised (Infinity was returned)
  fails "Exception#cause is set for user errors caused by internal errors" # Expected RuntimeError but no exception was raised (Infinity was returned)
  fails "Exception#set_backtrace raises a TypeError when passed a Symbol" # Expected TypeError but no exception was raised ("unhappy" was returned)
  fails "Exception#set_backtrace raises a TypeError when the Array contains a Symbol" # Expected TypeError but no exception was raised (["String", "unhappy"] was returned)
  fails "Exception#to_s calls #to_s on the message" # Mock 'message' expected to receive to_s("any_args") exactly 1 times but received it 2 times
  fails "FrozenError#receiver should return frozen object that modification was attempted on" # Expected #<Class:#<Object:0x174>> to be identical to #<Object:0x174>
  fails "Interrupt is raised on the main Thread by the default SIGINT handler" # NotImplementedError: NotImplementedError
  fails "KeyError accepts :receiver and :key options" # ArgumentError: no receiver is available
  fails "Modifying a frozen object #inspect is redefined and modifies the object returns ... instead of String representation of object" # compiled instance-variable writes are plain property writes: the $deny_frozen_access guard only lives in the shortcut bodies (-A disables them) and the attr/ivar-set seams, so the write on a frozen receiver answers quietly as in CRuby-free JS
  fails "NameError#dup copies the name and receiver" # NoMethodError: undefined method `receiver' for #<NoMethodError: undefined method `foo' for #<MSpecEnv:0x39754>>
  fails "NameError#name returns a class variable name as a symbol" # Expected nil == "@@doesnt_exist" to be truthy but was false
  fails "NameError#receiver raises an ArgumentError when the receiver is none" # NameError#receiver is not implemented (the set-receiver family is pending), so the getter answers NoMethodError where CRuby raises ArgumentError 'no receiver is available'
  fails "NameError#receiver returns a class when an undefined class variable is called in a subclass' namespace" # NoMethodError: undefined method `receiver' for #<NameError: uninitialized class variable @@doesnt_exist in NameErrorSpecs::ReceiverClass>
  fails "NameError#receiver returns a class when an undefined constant is called" # NoMethodError: undefined method `receiver' for #<NameError: uninitialized constant NameErrorSpecs::ReceiverClass::DoesntExist>
  fails "NameError#receiver returns the Object class when an undefined class variable is called" # NoMethodError: undefined method `receiver' for #<NameError: uninitialized class variable @@doesnt_exist in >
  fails "NameError#receiver returns the Object class when an undefined constant is called without namespace" # NoMethodError: undefined method `receiver' for #<NameError: uninitialized constant DoesntExist>
  fails "NameError#receiver returns the object that raised the exception" # NoMethodError: undefined method `receiver' for #<NoMethodError: undefined method `doesnt_exist' for #<Object:0x1a114>>
  fails "NameError#receiver returns the receiver when raised from #class_variable_get" # NoMethodError: undefined method `receiver' for #<NameError: `invalid_cvar_name' is not allowed as a class variable name>
  fails "NameError#receiver returns the receiver when raised from #instance_variable_get" # NoMethodError: undefined method `receiver' for #<NameError: 'invalid_ivar_name' is not allowed as an instance variable name>
  fails "NameError#to_s raises its own message for an undefined variable" # Expected "undefined method `not_defined' for #<MSpecEnv:0xb0b34>" =~ /undefined local variable or method `not_defined'/ to be truthy but was nil
  fails "NameError.new accepts a :receiver keyword argument" # ArgumentError: [NameError#initialize] wrong number of arguments (given 3, expected -2)
  fails "NoMethodError#dup copies the name, arguments and receiver" # NoMethodError: undefined method `receiver' for #<NoMethodError: undefined method `foo' for #<Object:0x11274>>
  fails "NoMethodError#message uses a literal name when receiver is false" # passes isolated (the whole exception family leg, 209 examples, 0 failures); under the matrix shuffle an earlier file's residue lets false.foo answer without raising, so the rescue never runs and mspec reports no expectation
  fails "NoMethodError.new accepts a :receiver keyword argument" # NoMethodError: undefined method `receiver' for #<NoMethodError: msg>
  fails "SignalException cannot be trapped with Signal.trap" # NotImplementedError: NotImplementedError
  fails "SignalException runs after at_exit" # NotImplementedError: NotImplementedError
  fails "SignalException self-signals for USR1" # NotImplementedError: NotImplementedError
  fails "StopIteration#result returns the method-returned-object from an Enumerator" # Expected nil to be identical to "method_returned"
  fails "SyntaxError#path returns the file path that raised an exception" # the mspec runner pre-skips ruby/core/exception/fixtures/syntax_error, so require_relative compiles to a no-op (true) and the fixture never parses
  fails "SystemCallError.new raises TypeError if message is not a String" # Symbol is String in Opal, so :foo IS a valid message String and CRuby's conversion TypeError cannot be raised
end
