require_relative '../../../spec_helper'

# Random.urandom is core in CRuby; Opal rides the stdlib SecureRandom, so
# these pins keep the method self-contained and pin the 4.1 size gate.
# CRuby 4.1.0-preview1 reference: urandom(2**63) answers the NUM2LONG
# conversion RangeError BEFORE the negative-argument guard (-2**64 is
# RangeError, -2**63 is the ArgumentError).
describe 'Random.urandom' do
  it 'answers size bytes with no prior require of securerandom' do
    Random.urandom(15).bytesize.should == 15
  end

  it 'raises RangeError for sizes past the signed-long range' do
    -> { Random.urandom(2**63) }.should raise_error(
      RangeError, "bignum too big to convert into 'long'")
  end

  it 'raises RangeError (not ArgumentError) for a negative count past it' do
    -> { Random.urandom(-2**64) }.should raise_error(
      RangeError, "bignum too big to convert into 'long'")
  end

  it 'keeps the allocation ArgumentError inside the conversion range' do
    -> { Random.urandom(-2**63) }.should raise_error(
      ArgumentError, 'negative string size (or size too big)')
  end

  it 'gates SecureRandom.bytes through the same seam' do
    require 'securerandom'
    -> { SecureRandom.bytes(2**63) }.should raise_error(
      RangeError, "bignum too big to convert into 'long'")
  end
end
