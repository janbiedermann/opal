describe 'Regexp /o flag' do
  it 'interpolates the literal only once' do
    i = 0
    seen = []
    2.times do
      seen << /#{i}/o.source
      i += 1
    end
    seen.should == ['0', '0']
  end

  it 'evaluates the interpolated expression only once' do
    $regexp_once_to_s_calls = 0
    o = Object.new
    def o.to_s
      $regexp_once_to_s_calls += 1
      'x'
    end
    2.times { /#{o}/o }
    $regexp_once_to_s_calls.should == 1
  end

  it 'answers the same Regexp object from every evaluation' do
    def regexp_once_rx(re)
      /#{re}/o
    end
    regexp_once_rx('b').should.equal?(regexp_once_rx('c'))
    # the first call's value is kept: /b/, not /c/
    regexp_once_rx('x').match?('abc').should == true
    regexp_once_rx('y').match?('xyz').should == false
  end

  it 'keeps the literal other flags' do
    s = 'a'
    matched = []
    2.times do
      # one literal, evaluated twice: /a/i (the i flag working), memoized,
      # so the second evaluation still tests against 'a'
      matched << /#{s}/oi.match?(s.upcase)
      s = 'b'
    end
    matched.should == [true, false]
  end

  it 'compiles a literal without interpolation as without the flag' do
    /foo/o.should == /foo/
  end
end
