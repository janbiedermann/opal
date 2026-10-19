# backtick_javascript: true

require 'spec_helper'
require 'corelib/random/mersenne_twister'

describe 'Random.new_seed from the crypto platform seam' do
  before :each do
    Random.generator = Random::MERSENNE_TWISTER_GENERATOR
    @seam = `Opal.platform.crypto_get_random_values`
  end

  after :each do
    `Opal.platform.crypto_get_random_values = #{@seam}`
  end

  it 'fills its bytes from platform.crypto_get_random_values' do
    `Opal.platform.crypto_get_random_values = function(b) { for (var i = 0; i < b.length; i++) b[i] = i }`
    Random.new_seed.should == 138519019686
  end

  it 'answers MAX_INT when the seam fills only ones' do
    `Opal.platform.crypto_get_random_values = function(b) { b.fill(0xff) }`
    Random.new_seed.should == 9007199254740991
  end

  it 'answers distinct integers within MAX_INT from the real seam' do
    seeds = 5.times.map { Random.new_seed }
    seeds.each do |seed|
      seed.should be_kind_of(Integer)
      (seed >= 0 && seed <= 9007199254740991).should == true
    end
    seeds.uniq.length.should == 5
  end
end
