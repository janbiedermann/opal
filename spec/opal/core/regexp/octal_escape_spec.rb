describe 'Regexp octal escapes' do
  it 'matches the characters the \0NN octal values name' do
    # JS rejects every octal escape under the u flag, so the transpiler
    # spells them \xHH
    /[\000-\037]/.should =~ "\x01"
    /[\000-\037]/.should =~ "\x1f"
    (/[\000-\037]/ =~ "\x20").should == nil
  end

  it 'reads \0 as the NUL character' do
    /\0/.should =~ "\x00"
  end

  it 'takes two octal digits at most and leaves the rest literal' do
    # octal 010 then a literal 1, as in Ruby
    /\0101/.should =~ "\x08" + '1'
    (/\0101/ =~ "\x08" + '1x').should == 0
  end

  it 'keeps \1 a backreference' do
    /(a)\1/.should =~ 'aa'
    (/(a)\1/ =~ 'ab').should == nil
  end

  it 'shows the escape it was written with' do
    /[\000-\037]/.source.should == '[\000-\037]'
  end
end
