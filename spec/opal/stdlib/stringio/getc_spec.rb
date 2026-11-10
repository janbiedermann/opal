require 'stringio'

# StringIO#getc moves the position in BYTES of one character (or one invalid
# byte when the external encoding cannot decode one), not in the UTF-16 units
# or decoded characters an implementation shortcut would count. The values
# below are pinned against CRuby 4.0.9's stringio (3.2.0).
describe 'StringIO#getc' do
  it 'advances one character beyond the BMP and counts its bytes' do
    io = StringIO.new("\u{10100}a")
    c = io.getc
    c.codepoints.should == [0x10100]
    io.pos.should == 4
    io.getc.should == 'a'
    io.pos.should == 5
  end

  it 'reads an invalid byte sequence one byte at a time, advancing one byte' do
    # raw bytes, not a decoded literal: Opal compiles hex escapes as UTF-8
    io = StringIO.new([0xFF, 0xFE, 0x61].pack('C*').force_encoding('UTF-8'))
    io.getc.bytes.should == [0xFF]
    io.pos.should == 1
    io.getc.bytes.should == [0xFE]
    io.pos.should == 2
    io.getc.should == 'a'
    io.pos.should == 3
    io.getc.should == nil
  end

  it 'reads a multibyte sequence truncated at EOF one dangling byte at a time' do
    io = StringIO.new([0xE2, 0x88].pack('C*').force_encoding('UTF-8'))
    io.getc.bytes.should == [0xE2]
    io.pos.should == 1
    io.getc.bytes.should == [0x88]
    io.pos.should == 2
    io.getc.should == nil
  end

  it 'reads a lone invalid byte pushed back with ungetbyte as one byte' do
    io = StringIO.new('x')
    io.ungetbyte(0xF0)
    io.getc.bytes.should == [0xF0]
    io.pos.should == 1
  end

  it 'keeps each_char and each_codepoint aligned after mixed input' do
    io = StringIO.new("a\uFFFDb")
    io.each_char.map { |c| c.codepoints }.should == [[0x61], [0xFFFD], [0x62]]
    io = StringIO.new("a\uFFFDb")
    io.each_codepoint.to_a.should == [0x61, 0xFFFD, 0x62]
  end
end
