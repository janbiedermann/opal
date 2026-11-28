# backtick_javascript: true

require 'spec_helper'

describe 'Number#to_i' do
  it "should not change huge number" do
    1504642339053716000000.to_i.should == 1504642339053716000000
  end

  it "should not change negative huge number" do
    -1504642339053716000000.to_i.should == -1504642339053716000000
  end

  it "equals Number#truncate(0) with huge number" do
    1504642339053716000000.to_i.should == 1504642339053716000000.truncate(0)
  end

  it "raises a FloatDomainError for Infinity" do
    -> { `Infinity`.to_i }.should raise_error(FloatDomainError)
  end

  it "raises a FloatDomainError for -Infinity" do
    -> { `-Infinity`.to_i }.should raise_error(FloatDomainError)
  end

  it "raises a FloatDomainError for NaN" do
    -> { `NaN`.to_i }.should raise_error(FloatDomainError)
  end
end
