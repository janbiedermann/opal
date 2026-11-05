describe 'Regexp subexpression calls' do
  # \g<name> re-expands the named group's pattern at the call site,
  # without capturing; the transpiler splices a name-stripped copy.

  it 're-expands the group pattern, unlike a backreference' do
    # the call matches whatever the group matches, not the captured text,
    # so \g<name> here takes any two digits while \k<name> needs repeats
    /(?<d>\d)\g<d>/.should =~ '55'
    /(?<d>\d)\g<d>/.should =~ '56'

    /(?<d>\d)\k<d>/.should =~ '55'
    (/(?<d>\d)\k<d>/ =~ '56').should == nil
  end

  it 'captures in the group definition, not in the call' do
    match = /(?<d>\d)\g<d>/.match('35')
    match['d'].should == '3'
    match[0].should == '35'
    match.names.should == ['d']
  end

  it 'expands a call inside a called group body' do
    # the call copies the pattern, so group a is x, group b is (call of a)y
    # = xy, and the \g<b> call repeats that whole xy body
    /(?<a>x)(?<b>\g<a>y)\g<b>/.should =~ 'xxyxy'
    match = /(?<a>x)(?<b>\g<a>y)\g<b>/.match('xxyxy')
    match['a'].should == 'x'
    match['b'].should == 'xy'
  end

  it 'renames the hyphens a JavaScript group name rejects' do
    /(?<IP-literal>\d)\k<IP-literal>/.should =~ '55'
    /(?<IP-literal>\d)\g<IP-literal>/.should =~ '55'
    (/(?<IP-literal>\d)\k<IP-literal>/ =~ '56').should == nil
    /(?<IP-literal>\d)\k<IP-literal>/.match('55')['IP-literal'].should == '5'
  end

  it 'keeps a recursive definition an honest error' do
    -> { Regexp.new('(?<a>x\g<a>)') }.should raise_error(Exception)
  end
end

describe 'Regexp {,n} quantifier bounds' do
  it 'means {0,n}, repeating from nothing up to n times' do
    # JavaScript requires the zero written out; the transpiler adds it
    m = /a{,2}/.match('aaa')
    m[0].should == 'aa'

    # a match of zero repetitions, as {0,2} gives
    (/a{,2}/ =~ 'b').should == 0
    ('aaa' =~ /a{,2}/).should == 0
  end

  it 'keeps {,} a literal, as Ruby does' do
    /a{,}/.should =~ 'a{,}'
  end
end
