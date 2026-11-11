require 'spec_helper'
require 'securerandom'

# (the word random_float builds from four bytes must be masked and the
# integer product must stay under the limit: the unmasked top bit answered
# 1.0 or 2.0, and Math.floor could land onto the limit itself)
describe 'SecureRandom.random_number bounds' do
  before :each do
    @real = SecureRandom.method(:bytes)
  end

  after :each do
    SecureRandom.singleton_class.send :define_method, :bytes, @real
  end

  it 'stays below 1.0 on all-ones bytes' do
    SecureRandom.singleton_class.send :define_method, :bytes do |*|
      "\xff\xff\xff\xff".dup.force_encoding('BINARY')
    end
    f = SecureRandom.random_number
    f.should < 1.0
    0.0.should <= f
    SecureRandom.random_number(11).should < 11
  end
end
