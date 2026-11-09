require 'strscan'

# CRuby's strscan counts code points and bytes, but the JavaScript engine
# under this port counts UTF-16 units: 𠀀 (U+20000) is 4 UTF-8 bytes,
# 2 UTF-16 units and 1 Ruby character. The values below are pinned against
# CRuby 4.0.9's strscan (3.1.6).
describe 'StringScanner' do
  it 'counts #charpos in code points and #pos in bytes for astral characters' do
    s = StringScanner.new('𠀀x')
    s.scan(/𠀀/).should == '𠀀'
    s.charpos.should == 1
    s.pos.should == 4
    s.rest_size.should == 1
    s.rest.should == 'x'
    s.eos?.should == false
    # the engine must resume after the pair, not inside it
    s.scan(/x/).should == 'x'
    s.eos?.should == true
    s.charpos.should == 2
  end

  it 'anchors and searches with astral characters under the pointer' do
    s = StringScanner.new('a𠀀b')
    s.scan_until(/b/).should == 'a𠀀b'
    s.pos.should == 6
    s.charpos.should == 3
    s.matched.should == 'b'
    s.pre_match.should == 'a𠀀'
    s.post_match.should == ''

    t = StringScanner.new('𠀀abc')
    t.scan(/(𠀀)([a-c]+)/).should == '𠀀abc'
    t[1].should == '𠀀'
    t[2].should == 'abc'
    t.pre_match.should == ''
    t.post_match.should == ''
  end

  it 'advances whole astral characters with #getch' do
    s = StringScanner.new('𠀀x')
    s.getch.should == '𠀀'
    s.charpos.should == 1
    s.pos.should == 4
    s.getch.should == 'x'
  end

  it 'walks astral characters byte by byte, charpos adding the in-character byte offset' do
    s = StringScanner.new('𠀀')
    s.scan_byte.should == 240
    s.scan_byte.should == 160
    s.pos.should == 2
    s.charpos.should == 2
    s.peek_byte.should == 128
    s.scan_byte.should == 128
    s.scan_byte.should == 128
    s.charpos.should == 1
    s.pos.should == 4
    s.eos?.should == true
  end

  it 'positions #pos= byte-wise through an astral character' do
    s = StringScanner.new('a𠀀b')
    s.pos = 4
    s.charpos.should == 4
    s.peek_byte.should == 128
    s.scan(/b/).should be_nil
    s.pos = 2
    s.charpos.should == 2
    s.rest_size.should == 4
    s.pos = 1
    s.charpos.should == 1
    s.getch.should == '𠀀'
    s.pos.should == 5
    s.charpos.should == 2
  end

  it 'answers bytes for #skip, #match? and #exist?, moving only #skip' do
    s = StringScanner.new('𠀀abc')
    s.match?(/𠀀/).should == 4
    s.charpos.should == 0
    s.exist?(/c/).should == 7
    s.pos.should == 0
    s.skip(/𠀀/).should == 4
    s.pos.should == 4
    s.charpos.should == 1
    s.exist?('c').should == 3
    s.pos.should == 4
    s.skip(/abc/).should == 3
    s.eos?.should == true
  end

  it 'rewinds astral positions with #unscan' do
    s = StringScanner.new('𠀀x')
    s.scan('𠀀').should == '𠀀'
    s.pos.should == 4
    s.charpos.should == 1
    s.unscan
    s.pos.should == 0
    s.charpos.should == 0
  end

  it 'peeks astral bytes as whole characters' do
    s = StringScanner.new('𠀀x')
    s.peek(4).should == '𠀀'
    s.peek(5).should == '𠀀x'
    # CRuby cuts raw bytes here ("\xF0\xA0\x80"); a JavaScript string
    # cannot hold half a UTF-16 pair, so the cut lands on the boundary
    s.peek(3).should == ''
    s.scan(/𠀀/)
    s.peek(1).should == 'x'
    s.peek_byte.should == 120
  end

  it 'terminates at the astral end' do
    s = StringScanner.new('𠀀x')
    s.terminate
    s.pos.should == 5
    s.charpos.should == 2
    s.rest.should == ''
    s.eos?.should == true
  end

  it 'keeps #beginning_of_line? correct after an astral character' do
    s = StringScanner.new("𠀀\nx")
    s.scan(/𠀀\n/).should == "𠀀\n"
    s.charpos.should == 2
    s.pos.should == 5
    s.beginning_of_line?.should == true
  end

  it 'escapes astral bytes in #inspect' do
    s = StringScanner.new('𠀀x')
    s.inspect.should == '#<StringScanner 0/5 @ "\\xF0\\xA0\\x80\\x80x">'
    s.scan(/𠀀/)
    s.inspect.should == '#<StringScanner 4/5 "\\xF0\\xA0\\x80\\x80" @ "x">'
  end

  it 'bounds #charpos= (a port extension) by code points' do
    s = StringScanner.new('𠀀x')
    s.charpos = 1
    s.pos.should == 4
    s.charpos.should == 1
    s.charpos = -1
    s.charpos.should == 1
    -> { s.charpos = 3 }.should raise_error(RangeError)
    s.charpos = 0
    s.pos.should == 0
  end
end
