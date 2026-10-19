require 'corelib/array/pack'
require 'spec_helper'

# String#* keeps the receiver's encoding tag (CRuby's str_mul tags the
# answer with the receiver's encoding, the empty answer of zero included).
describe 'String#* keeps the encoding tag' do
  it 'preserves the receiver tag' do
    s = [207].pack('C*')
    (s * 2).bytes.should == [207, 207]
    (s * 2).encoding.should == Encoding::BINARY
  end

  it 'tags the empty answer of zero too' do
    s = [207].pack('C*')
    (s * 0).bytes.should == []
    (s * 0).encoding.should == Encoding::BINARY
  end
end
