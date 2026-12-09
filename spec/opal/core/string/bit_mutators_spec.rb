require 'corelib/array/pack'
require 'spec_helper'

# Opal Strings are immutable: like #bytesplice and #append_as_bytes, the
# Ruby 4.1 bit mutators (bit_set/bit_clear/bit_flip and the bitwise bangs)
# answer the modified copy and never rewrite the receiver (CRuby mutates
# in place and returns self - those "returns self" pins stay filtered in
# spec/filters/bugs/string.rb). The copy keeps the receiver's encoding tag.
describe 'String bit mutators answer the modified copy' do
  it 'does not modify the receiver' do
    s = [0].pack('C*')
    s.bit_set(1)
    s.should == [0].pack('C*')

    s = [0xFF].pack('C*')
    s.bit_clear(1)
    s.should == [0xFF].pack('C*')

    s = [0x00].pack('C*')
    s.bit_flip(1)
    s.should == [0x00].pack('C*')

    s = [0x00, 0xAA].pack('C*')
    s.bitwise_not!
    s.should == [0x00, 0xAA].pack('C*')
  end

  it 'answers the modified copy with the receiver tag' do
    s = [0].pack('C*')
    copy = s.bit_set(1)
    copy.should == [2].pack('C*')
    copy.should_not.equal?(s)
    copy.encoding.should == Encoding::BINARY

    u = [0xFF, 0x00].pack('C*').force_encoding('US-ASCII')
    copy = u.bitwise_and!([0x0F, 0xF0].pack('C*'))
    copy.should == [0x0F, 0x00].pack('C*')
    copy.should_not.equal?(u)
    copy.encoding.should == Encoding::US_ASCII
  end
end
