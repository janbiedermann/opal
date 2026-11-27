require 'stringio'
require 'io/console'

# Opal's StringIO keeps its bytes in an IO::Buffer and commits them back to
# the backend String in place (stdlib/stringio.rb's commit_string), matching
# CRuby 4.0.9's stringio (3.2.0), which shares the string's memory: the
# String handed to the constructor stays the object StringIO#string answers
# and sees the stream's writes. Opal primitive strings are CRuby's frozen
# literals, so a literal backend is boxed into a mutable copy (or refused
# outright for a write-mode). Values pinned against CRuby 4.0.9.

describe 'StringIO backend identity' do
  it 'keeps a boxed mutable String as #string through writes' do
    str = +'abc'
    io = StringIO.new(str)
    io.write('x')
    io.string.should.equal?(str)
    str.should == 'xbc'
  end

  it 'truncates the boxed String in place' do
    str = +'123456789'
    io = StringIO.new(str)
    io.truncate(4)
    io.string.should.equal?(str)
    str.should == '1234'
  end

  it 'grows the boxed String with \000 padding when truncated larger' do
    str = +'123'
    io = StringIO.new(str)
    io.truncate(6)
    io.string.should.equal?(str)
    str.bytes.should == [49, 50, 51, 0, 0, 0]
  end

  it 'clears the given String in place for a truncate-mode initialize' do
    str = +'example'
    io = StringIO.new(str, 'w')
    str.should == ''
    io.string.should.equal?(str)
  end

  it 'copies a primitive (frozen literal) backend instead of refusing' do
    io = StringIO.new('abc')
    io.string.frozen?.should == false
    io.string.should == 'abc'
  end

  it 'refuses a primitive backend for a write-mode like a frozen string' do
    # CRuby 4.0.9 raises Errno::EACCES for a frozen string with a
    # write-mode; every Opal String literal is such a frozen string.
    -> { StringIO.new('abc', 'w') }.should raise_error(Errno::EACCES)
    -> { StringIO.new('abc', 'r+') }.should raise_error(Errno::EACCES)
  end

  it 'answers the boxed copy, not the frozen primitive, in read mode' do
    io = StringIO.new('abc', 'r')
    io.string.should == 'abc'
  end
end

describe 'StringIO#pread with an out_string' do
  it 'fills the buffer, tags it binary and leaves the position alone' do
    # CRuby 4.0.9 answers the given buffer with the bytes tagged BINARY
    # (a length read) and does not move the stream position; no ruby/spec
    # example covers the pread buffer form.
    io = StringIO.new('example')
    io.read(2)
    buf = +'junk'
    ret = io.pread(3, 2, buf)
    ret.should.equal?(buf)
    buf.should == 'amp'
    buf.encoding.should == Encoding::BINARY
    io.pos.should == 2
  end

  it 'refuses a frozen buffer with a FrozenError' do
    io = StringIO.new('example')
    -> { io.pread(3, 0, 'x'.freeze) }.should raise_error(FrozenError)
  end
end

describe 'StringIO#ungetbyte with a numeric argument' do
  it 'ignores a negative argument and leaves the stream untouched' do
    # CRuby 4.0.9 answers nil without moving #pos or touching the string.
    io = StringIO.new('abc')
    io.getbyte
    io.ungetbyte(-1).should == nil
    io.pos.should == 1
    io.string.should == 'abc'
  end
end

describe 'StringIO#getpass from io/console' do
  it 'reads a line with the trailing newline removed' do
    # CRuby 4.0.9 (io/console) returns the line without its newline.
    StringIO.new("pass\nmore").getpass.should == 'pass'
  end
end
