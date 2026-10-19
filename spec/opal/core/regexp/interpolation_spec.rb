describe 'Regexp interpolation' do
  it 'can interpolate other regexps' do
    a = /a/

    /#{a}/.should =~ 'aaa'
    /a+/.should =~ 'aaa'
    /#{a}+/.should =~ 'aaa'
    /aa/.should =~ 'aaa'
    /#{a}a/.should =~ 'aaa'
  end

  it 'can interpolate objects' do
    a = Object.new
    def a.to_s; 'a'; end

    /#{a}/.should =~ 'aaa'
    /a+/.should =~ 'aaa'
    /#{a}+/.should =~ 'aaa'
    /aa/.should =~ 'aaa'
    /#{a}a/.should =~ 'aaa'
  end

  it 'can interpolate strings' do
    a = 'a'

    /#{a}/.should =~ 'aaa'
    /a+/.should =~ 'aaa'
    /#{a}+/.should =~ 'aaa'
    /aa/.should =~ 'aaa'
    /#{a}a/.should =~ 'aaa'
  end

  it 'can interpolate string literals' do
    /#{'a'}/.should =~ 'aaa'
    /a+/.should =~ 'aaa'
    /#{'a'}+/.should =~ 'aaa'
    /aa/.should =~ 'aaa'
    /#{'a'}a/.should =~ 'aaa'
  end

  it 'can interpolate integers, including 0' do
    /#{0}/.source.should == '0'
    /#{0}/.should =~ 'a0b'
    i = 1
    /#{i}/.source.should == '1'
    /#{i}/.should =~ 'a1b'
  end

  it 'keeps an interpolated /x part extended inside a host without x' do
    # CRuby carries the part's mode in its (?x-mi:...) to_s wrapper; the
    # JavaScript engine can not, so the assembler strips it (ruby/spec
    # builds its URI scan patterns this way, rack's lint constant too).
    extended = /foo bar/x

    /#{extended}/.should =~ 'foobar'
    (/#{extended}/ =~ 'foo bar').should == nil
  end

  it 'keeps the scope of an interpolated alternation' do
    # Unwrapped, x#{/a|b|c/}d would splice to xa|b|cd: the bare "b"
    # alternative alone would answer the match.
    alt = /a|b|c/
    leaky = /x#{alt}d/

    leaky.should =~ 'xad'
    leaky.should =~ 'xbd'
    leaky.should =~ 'xcd'
    (leaky =~ 'bad').should == nil

    ab = /ab/
    /#{ab}{2}/.should =~ 'abab'
    (/#{ab}{2}/ =~ 'abbb').should == nil
  end

  it 'keeps the scope in the source too, for a re-embedded pattern' do
    # Regexp.union and make_regexp embed Regexp#source; an interpolated
    # part without its group would let the host's quantifier bind only its
    # last piece (CRuby carries the group in its (?flags:...) wrapper).
    pair = /\.(ab)/
    source = /#{pair}{2}/.source
    re = Regexp.new(source)

    re.should =~ '.ab.ab'
    (re =~ '.ab').should == nil
  end
end
