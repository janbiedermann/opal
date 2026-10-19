describe 'Regexp.union' do
  # CRuby keeps each part's flags in its own (?flags:...) group; the
  # JavaScript engine has no per-part flags, so the parts that disagree on
  # i have their ASCII letters case-folded into the pattern text instead.

  it 'merges parts that disagree on the i flag, folding the i parts' do
    u = Regexp.union(/b/i, /c/)

    u.should =~ 'b'
    u.should =~ 'B'
    u.should =~ 'c'
    (u =~ 'C').should == nil
    (u.options & Regexp::IGNORECASE).should == 0
  end

  it 'keeps quoted strings case sensitive among the i parts' do
    u = Regexp.union(/b/i, 'x')

    u.should =~ 'B'
    u.should =~ 'x'
    (u =~ 'X').should == nil
  end

  it 'keeps a shared i flag on the result itself' do
    u = Regexp.union(/a/i, /b/i)

    (u.options & Regexp::IGNORECASE).should == Regexp::IGNORECASE
    u.should =~ 'A'
    u.should =~ 'B'
  end

  it 'folds classes and ranges inside an i part' do
    u = Regexp.union(/[a-f]{2}/i, /g/)

    u.should =~ 'AB'
    u.should =~ 'ab'
    u.should =~ 'g'
    (u =~ 'G').should == nil
  end

  it 'extends an extended part with its whitespace dropped' do
    u = Regexp.union(/a b/x, /c/)

    u.should =~ 'ab'
    u.should =~ 'c'
    (u =~ 'a b').should == nil
  end

  it 'converts a part through to_regexp' do
    part = Object.new
    def part.to_regexp
      /q/i
    end
    u = Regexp.union(/a/, part)

    u.should =~ 'a'
    u.should =~ 'Q'
    (u =~ 'A').should == nil
  end

  it 'keeps the quantified scope of an interpolated part' do
    # the same scope a host literal gives it: the pattern text re-enters a
    # regexp, so an interpolated group must still be one group
    ipv4_octet = /\.(25[0-5]|2[0-4][0-9]|[01]?[0-9]?[0-9])/
    u = Regexp.union(/\A127#{ipv4_octet}{3}\z/, /\Alocalhost\z/i)

    u.should =~ '127.0.0.1'
    u.should =~ 'LOCALHOST'
    (u =~ '127.0.0').should == nil
  end

  it 'refuses an i part it can not fold instead of answering a wrong pattern' do
    # non-ASCII case pairs and backreferences follow folds the ASCII
    # synthesis can not keep
    -> { Regexp.union(/é/i, /b/) }.should raise_error(TypeError)
    -> { Regexp.union(/(a)\1/i, /b/) }.should raise_error(TypeError)
  end
end
