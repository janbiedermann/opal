describe 'Regexp named captures' do
  it 'indexes a named group by its position among all captures' do
    # the unnamed group in front shifts the named group's index
    pattern = /(?<outer>(?<inner>x))/
    pattern.named_captures.should == {'outer' => [1], 'inner' => [2]}

    match = pattern.match('x')
    match['outer'].should == 'x'
    match['inner'].should == 'x'
  end

  it 'counts unnamed groups when numbering the named ones' do
    pattern = /(a)(?<b>c)(d)(?<e>f)/
    pattern.named_captures.should == {'b' => [2], 'e' => [4]}

    match = pattern.match('acdf')
    match['b'].should == 'c'
    match['e'].should == 'f'
    match.names.should == ['b', 'e']
  end

  it 'reads the name defined by a branch that took part in the match' do
    # Onigmo allows one name twice; Ruby answers whichever group of that
    # name captured, the last one in the pattern when several did
    pattern = /(?<a>x)|(?<a>y)/
    pattern.named_captures.should == {'a' => [1, 2]}

    pattern.match('x')['a'].should == 'x'
    pattern.match('y')['a'].should == 'y'

    both = /(?<a>x)(?<a>y)?/
    both.match('xy')['a'].should == 'y'
    both.match('x')['a'].should == 'x'
    both.match('y').should == nil
  end

  it 'does not number the unnamed group of a name-capturing wrapper away' do
    # the shape rack 3.2's AUTHORITY constant builds around its port group
    pattern = /(?:(:(?<port>\d+)))/
    pattern.named_captures.should == {'port' => [2]}
    pattern.match(':8080')['port'].should == '8080'
  end

  it 'takes hyphenated names as definitions' do
    pattern = /(?<IP-literal>\d)/
    pattern.names.should == ['IP-literal']
    pattern.match('5')['IP-literal'].should == '5'
  end

  it 'is not fooled by angle brackets outside a group definition' do
    # a \g<name> call and literal <word> text name no groups
    pattern = /(?<d>\d)\g<d> <x>/
    pattern.names.should == ['d']
    pattern.named_captures.should == {'d' => [1]}
  end
end
