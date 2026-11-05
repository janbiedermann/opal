describe 'Regexp possessive quantifiers' do
  # JavaScript has no possessive repeat; the transpiler rewrites X*+ to
  # X*(?!X), X++ to X+(?!X) and X?+ to its take-or-not-take form, which
  # match the same language.

  it 'matches what a greedy repeat matches when nothing must be given back' do
    /a++b/.should =~ 'aaab'
    /(?:ab)*+c/.should =~ 'ababc'
  end

  it 'refuses to give anything back where a greedy repeat would' do
    # /a+a/ backtracks one a to feed the second literal a; /a++a/ can not
    (/a++a/ =~ 'aa').should == nil
    /a+a/.should =~ 'aa'

    # /ab?b/ gives the optional b back; /ab?+b/ commits to it
    (/ab?+b/ =~ 'ab').should == nil
    /ab?b/.should =~ 'ab'

    (/(?:ab)*+ab/ =~ 'abab').should == nil
    /(?:ab)*ab/.should =~ 'abab'
  end

  it 'still reads the quantifier characters inside a character class' do
    /[+*?]/.should =~ '+'
  end

  it 'shows the quantifier it was written with' do
    /a++b/.source.should == 'a++b'
  end

  it 'keeps {n,m}+ an error, bounded as the bare engine has it too' do
    # the bounded possessive has no assertion equivalent; the engine error
    # (a bare Exception, as Opal raises no RegexpError here) is the answer
    -> { Regexp.new('a{2,3}+b') }.should raise_error(Exception)
  end
end
