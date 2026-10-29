# backtick_javascript: true

require 'spec_helper'
require 'securerandom'

describe 'SecureRandom from the crypto platform seam' do
  before :each do
    @seam = `Opal.platform.crypto_get_random_values`
  end

  after :each do
    `Opal.platform.crypto_get_random_values = #{@seam}`
  end

  it 'answers the bytes the platform seam fills' do
    `Opal.platform.crypto_get_random_values = function(b) { for (var i = 0; i < b.length; i++) b[i] = (i + 1) * 17 }`
    SecureRandom.random_bytes(4).bytes.should == [17, 34, 51, 68]
  end

  it 'fills sixteen bytes when asked without an argument' do
    SecureRandom.random_bytes.bytes.length.should == 16
  end
end
