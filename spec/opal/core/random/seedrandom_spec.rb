# backtick_javascript: true
require 'corelib/random/seedrandom'
require 'corelib/random/mersenne_twister'

describe 'Random seedrandom generator' do
  before :each do
    Random.generator = Random::SEEDRANDOM_GENERATOR
  end

  after :all do
    # mspec runs every spec in one process: give the default generator back
    Random.generator = Random::MERSENNE_TWISTER_GENERATOR
  end

  it 'answers the same stream for an Integer seed' do
    Random.new(42).rand(1_000_000).should == 1634
    Random.new(42).rand.should == 0.001634193817153573
    Random.new(1234).rand.should == 0.33027547830715775
  end

  it 'replays a seeded sequence after Kernel#srand' do
    srand(7)
    rand.should == 0.5014920947141945
    rand.should == 0.8938361348118633
    rand(100).should == 66
  end

  it 'answers a bounded Integer from new_seed' do
    Random.new_seed.should >= 0
    Random.new_seed.should < 4294967296
  end

  it 'fills a buffer through the platform crypto_get_random_values seam' do
    bytes = `(function () { var b = new Uint8Array(32); Opal.platform.crypto_get_random_values(b); return Array.from(b); })()`
    bytes.size.should == 32
    bytes.all? { |byte| byte >= 0 && byte <= 255 }.should == true
    bytes.any? { |byte| byte != 0 }.should == true
  end
end
