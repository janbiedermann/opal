require 'spec_helper'

# Opal-specific seams of Kernel#caller that ruby/spec's
# core/kernel/caller_spec.rb doesn't pin (its caller_locations_spec is not
# in the selection either): the runtime/ frames never reach the answer, and
# the start/length window counts over that filtered list, which is what
# makes the nil-past-the-end and Range shapes hold.
describe "Kernel#caller" do
  it "never answers a runtime frame" do
    frames = caller(0)
    frames.should_not.empty?
    frames.each do |line|
      line.should_not.include?("<internal:runtime/")
    end
  end

  it "answers nil for a start past the end and [] exactly at it" do
    caller(1000).should == nil
    caller(caller(0).length).should == []
  end

  it "counts the start over the filtered list, so a Range slices the plain answer" do
    # index 0-1 hold this file's own frame (the two calls sit on different
    # lines), so the slices start past it
    all = caller(0)
    caller(2..3).should == all[2..3]
    caller(2...4).should == all[2...4]
    caller(2..).should == all[2..]
  end
end

describe "Kernel#caller_locations" do
  it "answers nil for a start past the end instead of raising" do
    caller_locations(1000).should == nil
    caller_locations(1000..-1).should == nil
  end
end
