require_relative '../../../spec_helper'

describe "Module#method_defined?" do
  it "takes CRuby's optional inherit flag" do
    base = Class.new { def from_base; end }
    cls = Class.new(base) { def own; end }

    cls.method_defined?(:own, false).should == true
    cls.method_defined?(:from_base, false).should == false
    cls.method_defined?(:from_base, true).should == true
    cls.method_defined?(:to_s, false).should == false
    cls.method_defined?(:to_s, true).should == true

    # a module does not reach Object or Kernel
    mod = Module.new
    mod.method_defined?(:puts, true).should == false
  end

  it "converts the name with to_str and rejects non-string conversions" do
    cls = Class.new { def pinned_name; end }
    name = Object.new
    def name.to_str
      "pinned_name"
    end
    cls.method_defined?(name).should == true

    bad = Object.new
    def bad.to_str
      123
    end
    -> { cls.method_defined?(bad) }.should raise_error(TypeError)
    -> { cls.method_defined?("foo bar") }.should_not raise_error
  end
end
