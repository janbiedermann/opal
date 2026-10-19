describe 'Regexp anchors' do
  it 'matches ^ and $ at line boundaries of multi-line strings' do
    (/^bar/ =~ "foo\nbar").should == 4
    (/foo$/ =~ "foo\nbar").should == 0
  end

  it 'keeps \A and \z string anchors when the pattern also uses ^ and $' do
    /(^|[^\w])require\(? *\z/.match?("require\n").should == false
    /(^|[^\w])require\(? *\z/.match?("x = 1\nrequire ").should == true
    (/\Afoo|^bar/ =~ 'foo').should == 0
    (/\Afoo|^bar/ =~ "x\nfoo").should be_nil
    (/\Afoo|^bar/ =~ "x\nbar").should == 2
  end

  it 'counts only \n as a line break for ^ and $' do
    /^b/.match?("a\rb").should == false
    /a$/.match?("a\rb").should == false
    /^b/.match?("a\u2028b").should == false
    /a$/.match?("a\u2028b").should == false
    /a$/.match?("a\n").should == true
  end

  it 'keeps \Z optional-trailing-newline and \z strict string anchors' do
    /foo\Z/.match?('foo').should == true
    /foo\Z/.match?("foo\n").should == true
    /foo\Z/.match?("foo\nbar").should == false
    /foo\Z/.match?("foo\n\n").should == false
    /foo\z/.match?("foo\n").should == false
  end

  it 'keeps its anchors zero-width' do
    # \Z does not consume the trailing newline the match ends before
    /foo\Z/.match("foo\n")[0].should == 'foo'
    /(foo\Z)/.match("foo\n").to_a.should == ['foo', 'foo']
    # ^ does not match after a trailing newline: there is no empty last line
    /^$/.match?('foo').should == false
    /^$/.match?("foo\n").should == false
    /^$/.match?("foo\n\n").should == true
  end

  it 'leaves the anchors of character classes and escapes literal' do
    /[a$^]/.match?('a').should == true
    /[a$^]/.match?('$').should == true
    /x\^y/.match?('x^y').should == true
  end
end
