require_relative '../../../spec_helper'

# Opal's eval special form compiles the string with the caller's locals as
# scope_variables; these pin the seams that got that wrong.
describe "Kernel#eval scope and naming" do
  it "answers nil for an empty or comment-only string" do
    eval("").should == nil
    eval("# just a comment\n").should == nil
  end

  it "keeps a call on a receiver when the caller has a local of that name" do
    # the scope_variables shadow must not eat Process.pid
    pid = eval("Process.pid")
    pid.should == Process.pid

    x = 1
    eval("x").should == 1
    eval("x = 2")
    x.should == 2
  end

  it "names a file-less eval (eval at FILE:LINE) after the call site" do
    eval("__FILE__").should == "(eval at #{__FILE__}:#{__LINE__})"
    eval("eval '__FILE__', binding").should == "(eval at (eval at #{__FILE__}:#{__LINE__}):1)"
  end

  it "names a binding-based eval after the binding's location" do
    eval("__FILE__", binding).should == "(eval at #{__FILE__}:#{__LINE__})"
    eval("__FILE__", binding, "success").should == "success"
  end

  it "defines through Method#call on the definee, not a singleton" do
    cls = Class.new do
      method(:eval).call("def eval_spec_method; 5; end")
    end
    cls.new.eval_spec_method.should == 5
  end
end
