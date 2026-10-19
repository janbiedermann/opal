require 'spec_helper'

# CRuby's Regexp#dup/#clone are C-level copies; Opal must rebuild the JS
# engine pattern (the slots are construction-time internals), so the shape
# is pinned here. The frozen model (every Regexp frozen since Ruby 4.1)
# makes the dup-unfreezes / clone-carries split observable.
describe "Regexp#dup" do
  it "copies the source and options and answers an unfrozen Regexp" do
    r = /\w/im
    d = r.dup
    d.source.should == r.source
    d.options.should == r.options
    d.should == r
    d.should_not.frozen?
  end

  it "answers an unfrozen copy even from a frozen receiver" do
    /\w/.frozen?.should == true
    /\w/.dup.frozen?.should == false
  end

  it "keeps the subclass and answers an unfrozen copy" do
    sub = Class.new(Regexp)
    s = sub.new("a", Regexp::IGNORECASE)
    d = s.dup
    d.class.should == sub
    d.source.should == "a"
    d.options.should == Regexp::IGNORECASE
    d.should_not.frozen?
  end

  it "can be extended (the copy is not frozen)" do
    mod = Module.new
    -> { /\w/.dup.extend(mod) }.should_not.raise(FrozenError)
  end
end

describe "Regexp#clone" do
  it "carries the frozen state of the receiver" do
    /\w/.clone.frozen?.should == true
    -> { /\w/.clone.extend(Module.new) }.should.raise(FrozenError)
  end

  it "answers an unfrozen clone with freeze: false" do
    -> { /\w/.clone(freeze: false).extend(Module.new) }.should_not.raise(FrozenError)
  end

  it "keeps the subclass and an unfrozen state for an unfrozen receiver" do
    sub = Class.new(Regexp)
    s = sub.new("a")
    c = s.clone
    c.class.should == sub
    c.should_not.frozen?
  end
end
