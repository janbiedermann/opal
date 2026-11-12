require 'spec_helper'

# Opal-specific seams of the Kernel#raise rewrite that ruby/spec's
# core/kernel/raise_spec.rb doesn't pin: when the cause is attached, the
# arity of the #exception protocol under the harness's arity checks, the
# Thread::Backtrace::Location acceptance of #set_backtrace, and the fresh
# backtrace captured when re-raising a cleared exception.
describe "Kernel#raise" do
  it "attaches the cause at raise time, not at construction" do
    exc = nil
    begin
      raise "outer"
    rescue
      exc = RuntimeError.new("made inside a rescue")
    end

    begin
      raise exc
    rescue => raised
      raised.should == exc
      raised.cause.should == nil
    end

    begin
      begin
        raise "outer"
      rescue
        raise RuntimeError.new("made and raised inside a rescue")
      end
    rescue => raised
      raised.cause.message.should == "outer"
    end
  end

  it "discards an explicit cause equal to the raised exception" do
    begin
      raise "one"
    rescue => e
      begin
        raise e, cause: e
      rescue => raised
        raised.should == e
        raised.cause.should == nil
      end
    end
  end

  it "answers an empty RuntimeError for a bare raise outside a rescue" do
    begin
      raise
    rescue => e
      e.should.is_a?(RuntimeError)
      e.message.should == ""
    end
  end

  it "passes the message and backtrace arguments through the variadic #exception" do
    exc = RuntimeError.new("original")
    exc.set_backtrace(["old line"])

    begin
      raise exc, "replacement", ["line1", "line2"]
    rescue => raised
      raised.message.should == "replacement"
      raised.backtrace.should == ["line1", "line2"]
    end
  end

  it "answers an ArgumentError when given more than three arguments" do
    -> { raise RuntimeError, "m", ["a"], "extra" }.should raise_error(
      ArgumentError, "wrong number of arguments (given 4, expected 0..3)")
  end

  it "fills a cleared backtrace with a fresh one at re-raise" do
    exc = nil
    begin
      raise "first"
    rescue => exc
    end
    exc.set_backtrace(nil)

    begin
      raise exc
    rescue => raised
      raised.backtrace.should.is_a?(Array)
      raised.backtrace.length.should > 0
    end
  end
end

describe "Exception#set_backtrace" do
  it "accepts an Array of Thread::Backtrace::Location" do
    require 'thread'
    locations = caller_locations(1, 2)
    exc = RuntimeError.new("x")
    exc.set_backtrace(locations)
    exc.backtrace.length.should == 2
    exc.backtrace.first.should == locations.first.to_s
  end

  it "refuses other elements with CRuby's message" do
    -> { RuntimeError.new("x").set_backtrace([42]) }.should raise_error(
      TypeError, 'backtrace must be an Array of String or an Array of Thread::Backtrace::Location')
  end
end
