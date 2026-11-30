# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "privacy" do
  fails "A method definition always resets the visibility to public for nested definitions at the toplevel" # nested def defines on the receiver's singleton; calling it privately needs the dispatch gate
  fails "A method definition always resets the visibility to public for nested definitions in Class.new" # same nested-def singleton shape in a Class.new body
  fails "Kernel#respond_to? does not change method visibility when finding private method" # the example's follow-up call must raise NoMethodError, which needs the dispatch gate
  fails "Module#define_method when given an UnboundMethod sets the new method's visibility to the current frame's visibility" # the private re-call must raise NoMethodError, which needs the dispatch gate
  fails "Module#module_function with specific method names makes the instance methods private" # the module copy answers; refusing the instance call needs the dispatch gate
  fails "Module#private makes the target method uncallable from other types" # the refused cross-object call needs the dispatch gate
  fails "Module#private only makes the method private in the class it is called on" # the marks and clones are per-table and correct; the refused call needs the dispatch gate
  fails "Module#private_class_method accepts more than one method at a time" # the singleton-level marks are correct; the refused singleton call needs the dispatch gate
  fails "Module#private_class_method makes a class method private" # the singleton-level marks are correct; the refused singleton call needs the dispatch gate
  fails "Module#private_class_method makes an existing class method private up the inheritance tree" # the singleton-chain clone/mark is correct; the refused singleton call needs the dispatch gate
  fails "Module#private_class_method makes an existing class method private" # the singleton-level marks are correct; the refused singleton call needs the dispatch gate
  fails "Module#private_constant marked constants remain private even when updated" # Opal never warns "already initialized constant" on re-assignment
  fails "Module#protected makes an existing class method protected" # the singleton-level mark is correct; the refused singleton call needs the dispatch gate
  fails "Module#public_class_method accepts more than one method at a time" # the mark/clone walk is correct; the re-privated call's refusal needs the dispatch gate
  fails "Module#public_class_method makes an existing class method public up the inheritance tree" # the mark/clone walk is correct; the re-privated call's refusal needs the dispatch gate
  fails "Module#public_class_method makes an existing class method public" # the mark/clone walk is correct; the re-privated call's refusal needs the dispatch gate
  fails "NoMethodError#message for an protected method match /protected method/" # no NoMethodError is ever produced for a protected refusal, so the message example has no behavior to check
  fails "NoMethodError#message for private method match /private method/" # no NoMethodError is ever produced for a private refusal, so the message example has no behavior to check
end
