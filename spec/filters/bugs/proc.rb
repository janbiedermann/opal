# NOTE: run npm run format-filters after changing this file
opal_filter "Proc" do
  fails "Proc#<< composition is a lambda when parameter is lambda" # Expected #<Proc:0x58f9a>.lambda? to be truthy but was false
  fails "Proc#<< does not try to coerce argument with #to_proc" # Expected TypeError (callable object is expected) but no exception was raised (#<Proc:0x58f4c> was returned)
  fails "Proc#<< raises TypeError if passed not callable object" # Expected TypeError (callable object is expected) but no exception was raised (#<Proc:0x58f74> was returned)
  fails "Proc#>> composition is a lambda when self is lambda" # Expected #<Proc:0x5903a>.lambda? to be truthy but was false
  fails "Proc#>> does not try to coerce argument with #to_proc" # Expected TypeError (callable object is expected) but no exception was raised (#<Proc:0x58fe8> was returned)
  fails "Proc#>> raises TypeError if passed not callable object" # Expected TypeError (callable object is expected) but no exception was raised (#<Proc:0x59010> was returned)
  fails "Proc#arity for instances created with proc { || } returns positive values for definition \n    @a = proc { |(a, (*b, c)), d=1| }\n    @b = proc { |a, (*b, c), d, (*e), (*), **k| }" # Expected -2 == 1 to be truthy but was false
  fails "Proc#arity for instances created with proc { || } returns positive values for definition \n    @a = proc { |a, b=1| }\n    @b = proc { |a, b, c=1, d=2| }" # Expected -2 == 1 to be truthy but was false
  fails "Proc#arity for instances created with proc { || } returns zero for definition \n    @a = proc { |**k, &l| }\n    @b = proc { |a: 1, b: 2, **k| }" # Expected -1 == 0 to be truthy but was false
  fails "Proc#arity for instances created with proc { || } returns zero for definition \n    @a = proc { |a: 1| }\n    @b = proc { |a: 1, b: 2| }" # Expected -1 == 0 to be truthy but was false
  fails "Proc#arity for instances created with proc { || } returns zero for definition \n    @a = proc { |a=1, b: 2| }\n    @b = proc { |a=1, b: 2| }" # Expected -1 == 0 to be truthy but was false
  fails "Proc#arity for instances created with proc { || } returns zero for definition \n    @a = proc { |a=1| }\n    @b = proc { |a=1, b=2| }" # Expected -1 == 0 to be truthy but was false
  fails "Proc#binding returns the binding associated with self" # RuntimeError: Evaluation on a Proc#binding is not supported
  fails "Proc#call can call its block argument declared with a block argument" # Expected 6 == 10 to be truthy but was false
  fails "Proc#call on a Proc created with Kernel#lambda or Kernel#proc ignores excess arguments when self is a proc" # ArgumentError: expected kwargs
  fails "Proc#call on a Proc created with frozen_string_literal: true/false doesn't duplicate frozen strings" # Opal marks literals as frozen nowhere: the magic comment has no compiled effect (frozen-literal model gap)
  fails "Proc#call yields to the block given at declaration and not to the block argument" # Expected 3 == 7 to be truthy but was false
  fails "Proc#clone copies the finalizer" # ObjectSpace.define_finalizer + GC-at-exit finalization of Proc objects is not ported
  fails "Proc#curry with arity argument returns Procs with arities of -1 regardless of the value of _arity_" # ArgumentError: wrong number of arguments (3 for 1)
  fails "Proc#curry with arity argument returns a Proc if called on a lambda that requires fewer than _arity_ arguments but may take more" # ArgumentError: wrong number of arguments (4 for 5)
  fails "Proc#dup copies the finalizer" # ObjectSpace.define_finalizer + GC-at-exit finalization of Proc objects is not ported
  fails "Proc#refined activates the refinements of all the given modules when chained" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined activates the refinements of all the given modules" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined allows calling refine inside the body" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined applies the refinements to Symbol#to_proc blocks created inside the body" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined applies the refinements to operators and element access" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined does not change the receiver" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined does not copy singleton methods of the receiver" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined gives precedence to the module applied last for the same refined method, as with nested using" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined gives precedence to the module applied last when chained" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined keeps its hash and equality when first called, so it stays usable as a Hash key" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined keeps the refinements active in a class body opened with the class keyword inside the body" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined keeps the refinements active in blocks nested inside the body" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined keeps the refinements active in instance methods defined inside the body" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined keeps the refinements active in methods defined inside the body" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined keeps the refinements active when called via instance_eval, instance_exec and class_eval" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined keeps the refinements on dup and clone" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined preserves lambda-ness and arity" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined preserves the class of a Proc subclass instance" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined raises ArgumentError for a Proc not created from a Ruby block" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined raises ArgumentError when the result is passed to define_method" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined raises RuntimeError when the body calls using" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined raises TypeError when called with a non-Module argument" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined returns Procs that are not equal for different modules" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined returns a Proc that is not equal to the receiver" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined returns a new Proc with the refinements of the given module activated inside its body" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined returns the receiver when called with no modules" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#refined shares the closure environment with the receiver" # B7 pending: Ruby 4.1 Proc#refined
  fails "Proc#source_location sets the first value to the path of the file in which the proc was defined" # Opal identifies files by their requirable name: source_location carries it, as __FILE__ does; CRuby loads a require_relative'd fixture by its real path, so this realpath expectation is the foreign spelling
  fails "Proc.new with a block argument called indirectly from a subclass returns the passed proc created from a block" # Expected Proc == ProcSpecs::MyProc to be truthy but was false
  fails "Proc.new with a block argument called indirectly from a subclass returns the passed proc created from a method" # Expected Proc == ProcSpecs::MyProc to be truthy but was false
  fails "Proc.new with a block argument called indirectly from a subclass returns the passed proc created from a symbol" # Expected Proc == ProcSpecs::MyProc to be truthy but was false
  fails "Proc.new without a block raises an ArgumentError when passed no block" # Expected ArgumentError (tried to create Proc object without a block) but got: ArgumentError (tried to create a Proc object without a block)
end
