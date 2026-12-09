require 'corelib/array/pack'
require 'spec_helper'

# The encoding-tag rules String#<< and String#* follow out of CRuby's
# rb_str_buf_append's rb_enc_check and str_mul: the compatible encoding is
# associated into the receiver, and multiplication keeps the receiver's tag.
describe 'String#<< associates the compatible encoding' do
  it 'adopts the argument tag for an empty receiver' do
    a = +''
    a << [207, 1].pack('C*')
    a.bytes.should == [207, 1]
    a.encoding.should == Encoding::BINARY
  end

  it 'retags the receiver when the compatible encoding is the argument one' do
    b = +'abc'
    b << [0x9C].pack('C*')
    b.encoding.should == Encoding::BINARY
    b.bytes.should == [97, 98, 99, 0x9C]
  end

  it 'keeps the receiver tag for an ASCII-only argument' do
    c = +'abc'
    c << 'x'.b
    c.encoding.should == Encoding::UTF_8
  end
end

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
