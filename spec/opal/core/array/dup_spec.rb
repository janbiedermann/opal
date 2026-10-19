# backtick_javascript: true

describe "Array#dup" do
  it "should use slice optimization" do
    a = Array.new
    `a.slice = function() { return ['sliced'] }`
    lambda { a.dup }.should_not raise_error
    a.dup.should == ['sliced']
  end

  it "should use slice optimization on Array subclass" do
    subclass = Class.new(Array)
    a = subclass.new
    `a.slice = function() { return ['sliced'] }`
    lambda { a.dup }.should_not raise_error
    a.dup.should == ['sliced']
  end

  it "should use the internal allocator when allocation is redefined" do
    subclass = Class.new(Array)
    a = subclass.new
    subclass.define_singleton_method(:allocate) { raise 'Overriden method, no slice optimization for you!' }
    # CRuby's dup/clone allocate through the class' internal allocator, never
    # a user-level `def self.allocate` (as corelib/kernel.rb and ruby/spec's
    # "uses the internal allocator and does not call #allocate" pins).
    lambda { a.dup }.should_not raise_error
    a.dup.should == []
  end
end
