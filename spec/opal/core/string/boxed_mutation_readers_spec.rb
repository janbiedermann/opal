require 'stringio'
require 'spec_helper'

# A boxed String rewritten in place (an in-place StringIO backend, or an
# IO#read/Array#pack out buffer written through corelib/string's
# $$chars seam) keeps its characters in an own $$chars property: the
# JavaScript base value and the length/index views of the String object are
# non-configurable and stay stale (the contract at the top of
# opal/corelib/string.rb). A reader that guards on the native `self.length`
# therefore answers about the stale view instead of the current characters -
# chomp returning self on a rewritten box is what took IRB's result echo
# down. These readers must go through valueOf; pinned here so a fast path
# cannot quietly re-introduce a native read. (String itself carries no
# mutable character API - the mutators are NotImplementedError stubs in
# corelib/unsupported.rb - so the box is rewritten through StringIO.)
describe 'String readers on an in-place rewritten boxed String' do
  def boxed(content)
    io = StringIO.new(+'')
    io << content.to_s unless content.nil?
    io.string
  end

  it 'answers #hash of the same content' do
    boxed('abc').hash.should == 'abc'.hash
    boxed('').hash.should == ''.hash
  end

  it 'concatenates with #+' do
    (boxed('abc') + 'd').should == 'abcd'
    (boxed('') + 'abc').should == 'abc'
    (boxed('abc') + '').should == 'abc'
  end

  it 'answers #bytesize from the current characters' do
    boxed('abc').bytesize.should == 3
    boxed('é').bytesize.should == 2
    boxed('').bytesize.should == 0
  end

  it 'reads a character with self[index]' do
    boxed('abc')[0].should == 'a'
    boxed('abc')[3].should == nil
  end

  it 'chomps the current characters' do
    boxed("2\n").chomp.should == '2'
    boxed("a\n\n").chomp('').should == 'a'
    boxed("ab\r\n").chomp("\r\n").should == 'ab'
    boxed('').chomp.should == ''
  end

  it 'capitalizes the current characters' do
    boxed('hELLO').capitalize.should == 'Hello'
    boxed('').capitalize.should == ''
  end

  it 'answers #chr of the first current character' do
    boxed('hi').chr.should == 'h'
    boxed('').chr.should == ''
  end

  it 'deletes prefixes and suffixes of the current characters' do
    boxed('file.rb').delete_suffix('.rb').should == 'file'
    boxed('file.rb').delete_prefix('file').should == '.rb'
    boxed('x').delete_suffix('xyz').should == 'x'
  end

  it 'splits the current characters' do
    boxed('a,b').split(',').should == %w[a b]
    boxed('').split(',').should == []
  end

  it 'answers #next of the current characters' do
    boxed('a9').next.should == 'b0'
    boxed('').next.should == ''
  end

  it 'walks each_line over the current characters' do
    boxed("a\nb").each_line.to_a.should == ["a\n", 'b']
    boxed("a\nb\n").each_line.to_a.should == %W[a\n b\n]
  end
end
