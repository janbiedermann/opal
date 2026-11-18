describe 'No-keyword definitions (**nil)' do
  it 'raises ArgumentError no keywords accepted for keyword-form arguments' do
    def opal_nokey_m(x = :nokey, **nil)
      x
    end

    opal_nokey_m.should == :nokey
    opal_nokey_m({ "a" => 1 }).should == { 'a' => 1 }
    -> { opal_nokey_m("a" => 1) }.should raise_error(ArgumentError, 'no keywords accepted')
    -> { opal_nokey_m(**{ "a" => 1 }) }.should raise_error(ArgumentError, 'no keywords accepted')
  end

  it 'raises for lambdas and procs declaring **nil' do
    l = -> (a, **nil) { a }
    l.call({ 'a' => 1 }).should == { 'a' => 1 }
    -> { l.call(a: 1) }.should raise_error(ArgumentError, 'no keywords accepted')

    p = proc { |**nil| :ok }
    p.call.should == :ok
    -> { p.call(a: 1) }.should raise_error(ArgumentError, 'no keywords accepted')
  end

  it 'passes no arguments for a literal **{}' do
    def opal_nokey_m(x = :nokey, **nil)
      x
    end

    opal_nokey_m(**{}).should == :nokey
  end

  it 'does not flag a user hash passed positionally' do
    def opal_nokey_m(x = :nokey, **nil)
      x
    end

    h = { 'a' => 1 }
    begin
      opal_nokey_m(**h)
    rescue ArgumentError
      # the kwsplat duplicates before flagging, so h stays unflagged
    end
    opal_nokey_m(h).should == { 'a' => 1 }
  end

  it 'raises through send and Method#call keyword forms' do
    o = Object.new
    def o.nilkw_m(**nil)
      :ok
    end

    o.nilkw_m.should == :ok
    -> { o.send(:nilkw_m, a: 1) }.should raise_error(ArgumentError, 'no keywords accepted')
    -> { o.method(:nilkw_m).call(a: 1) }.should raise_error(ArgumentError, 'no keywords accepted')
  end
end
